import 'scope/canvas_config.dart';
import 'scope/canvas_ports.dart';
import '../../core/ui_slots.dart';
import '../../l10n/l10n.dart';
import '../../widgets/markdown_editing.dart' show MarkdownToolbar;
import '../player/pdf_dock.dart';
import '../plugins/plugin_contributions.dart' show PluginViewPatchScope;
import '../plugins/selection_context.dart';

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import 'readers/pdf_selection.dart';
import 'model/study_document.dart';
import 'study_plugin_ui.dart';

enum _PaperAction { annotate, ask, link }

Widget passageSelectionToolbar(
  BuildContext source,
  SelectionContext? selection,
  TextSelectionToolbarAnchors anchors,
  List<ContextMenuButtonItem> actions, {
  List<Widget>? markdownTools,
}) {
  final scope = PluginViewPatchScope.maybeOf(source);
  final registry = source.read<UiSlotRegistry?>();
  final key = selection == null ? null : ValueKey('selection-actions/${selection.cardId}');
  Widget menu([List<Widget> extensions = const []]) {
    if (markdownTools != null) {
      return MarkdownToolbar(
        key: key,
        anchors: anchors,
        tools: markdownTools,
        actions: actions,
        extensions: extensions,
      );
    }
    return AdaptiveTextSelectionToolbar(
      key: key,
      anchors: anchors,
      children: [...AdaptiveTextSelectionToolbar.getAdaptiveButtons(source, actions), ...extensions],
    );
  }

  if (selection == null || registry == null || scope == null) return menu();
  return ListenableBuilder(
    listenable: registry,
    builder: (context, _) {
      final slots = registry.contributions('selection.actions');
      if (slots.isEmpty) return menu();
      return PluginViewPatchScope(
        onPatch: scope.onPatch,
        child: menu([
          for (final slot in slots)
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 240, maxHeight: 180),
              child: CanvasSlot(slot, {'selection': selection.toJson()}),
            ),
        ]),
      );
    },
  );
}

mixin CanvasPaperSelection on MaterialReaderBase {
  @override
  Widget pdfTextLayer(StudyCard card, int page, {StudyCard? root, DockPDF? pdf}) {
    final source = root ?? card;
    // Resolve extension actions inside the card's plugin scope.
    return Builder(
      builder: (context) {
        if (canvasScope.tools.activeTool != StudyTool.select ||
            canvasScope.transfer.snapshotting) {
          return const SizedBox.shrink();
        }
        return PdfTextSurface(
          key: ValueKey('pdf-selection/${card.id}/$page'),
          cardId: card.id,
          page: page,
          load: () async {
            final data = source.type == 'pdfdoc'
                ? await canvasScope.edits.loadPDFPage(source, page) as Map
                : {'text': card.text, 'boxes': card.textBoxes};
            final text = data['text'] as String? ?? '';
            var boxes = data['boxes'] as List? ?? [];
            if (Platform.isAndroid && pdf != null && text.isNotEmpty) {
              try {
                final native = await pdf.textBoxes(page);
                final aligned = alignPdfBoxes(text, native['boxes'] as List);
                if (aligned.isNotEmpty) boxes = aligned;
              } on Exception {
                // Poppler's boxes already address the daemon's canonical text.
              }
            }
            return PdfTextGeometry(text, boxes);
          },
          onFrame: focusedMaterial == null ? _framePage : null,
          unavailable: (empty) {
            if (mounted) {
              toast(empty ? l10n.studyPdfScanHint : l10n.studyEvidenceMissing);
            }
          },
          toolbar: (selection, at, dismiss) {
            ContextMenuButtonItem action(String label, _PaperAction command) => ContextMenuButtonItem(
              label: label,
              onPressed: () {
                dismiss();
                unawaited(_applyPdfSelection(card, selection, command));
              },
            );
            return passageSelectionToolbar(
              context,
              selection,
              TextSelectionToolbarAnchors(primaryAnchor: at),
              [
                action(l10n.studyPdfAnnotate, _PaperAction.annotate),
                action(l10n.studyPdfAsk, _PaperAction.ask),
                ContextMenuButtonItem(
                  type: ContextMenuButtonType.copy,
                  onPressed: () {
                    dismiss();
                    unawaited(Clipboard.setData(ClipboardData(text: selection.quote)));
                  },
                ),
                action(l10n.studyPdfLink, _PaperAction.link),
              ],
            );
          },
        );
      },
    );
  }

  /// A scan has no words to select. Continue with the region tool, so its
  /// handles and question bar work on the framed part.
  void _framePage(Offset from, Offset to) {
    final surface = canvasScope.input.inputSurface.currentContext?.findRenderObject() as RenderBox?;
    final d = document;
    if (!mounted || surface == null || d == null) return;
    final viewport = canvasScope.viewport;
    final r = Rect.fromPoints(
      viewport.toWorld(surface.globalToLocal(from)),
      viewport.toWorld(surface.globalToLocal(to)),
    );
    if (r.width * d.zoom < 5 || r.height * d.zoom < 5) return;
    canvasScope.tools.chooseTool(StudyTool.region);
    canvasScope.edits.setRegionSelection(r, canvasScope.edits.rectCorners(r), keepCrop: true);
    canvasScope.scene.invalidateScene();
    update(() {});
  }

  Future<void> _applyPdfSelection(StudyCard card, SelectionContext selection, _PaperAction action) async {
    final d = document;
    if (!mounted ||
        d == null ||
        !d.cards.contains(card) ||
        canvasScope.tools.activeTool != StudyTool.select) {
      return;
    }
    final data = selection.toJson(), range = data['utf16_range'] as List<int>, page = data['page'] as int;
    final oldPage = card.page;
    try {
      if (selection.quote.length > 1500) {
        throw FormatException(l10n.studyPaperExcerptLimit);
      }
      final query = <String, dynamic>{
        'objects': [card.id],
        'object_pages': {card.id: page},
        'include_video': false,
        'selection': {'object_id': card.id, 'start': range.first, 'end': range.last},
      };
      final anchor = (await canvasScope.edits.selectionSources(query)).singleOrNull;
      if (!mounted ||
          document != d ||
          !d.cards.contains(card) ||
          card.page != oldPage ||
          canvasScope.tools.activeTool != StudyTool.select ||
          anchor == null ||
          anchor.objectId != card.id ||
          anchor.kind != 'pdf' ||
          anchor.page != page ||
          anchor.start != range.first ||
          anchor.end != range.last ||
          anchor.quote != selection.quote) {
        throw FormatException(l10n.studySelectionChanged);
      }
      if (action == _PaperAction.ask) {
        await canvasScope.drawer.startConversation(
          beside: card,
          passageAnchor: anchor,
          passageQuote: selection.quote,
          sourceQuery: query,
        );
        return;
      }
      if (!d.editable(card.layer)) throw FormatException(l10n.studyLocked);
      if (!d.canAddObjects()) {
        throw FormatException(l10n.studyCardLimit);
      }
      final note = action == _PaperAction.annotate;
      final created = StudyCard(
        id: studyId(),
        type: 'text',
        layer: card.layer,
        rect: canvasScope.drawer.placeNear(card.visualBounds, const Size(320, 180)),
        title: note ? selection.quote.characters.take(60).toString() : l10n.studyExcerpt,
        text: note ? '' : selection.quote,
        generation: note ? 'pdf-annotation' : '',
        sources: [anchor],
      );
      d.checkpoint();
      d.cards.add(created);
      if (!note) {
        d.connections.add(StudyConnection(studyId(), card.id, created.id, l10n.studyPdfLink));
      }
      d.changed();
      if (note) {
        if (focusedMaterial != null) closeMaterialReader();
        canvasScope.edits.passageEditCheckpoint = null;
        canvasScope.edits.editingPassage = created.id;
      }
      showPassageCard(created);
    } catch (e) {
      if (mounted) {
        toast(e is FormatException ? e.message : l10n.studySelectionChanged);
      }
    }
  }
}
