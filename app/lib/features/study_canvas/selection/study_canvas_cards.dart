import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../../l10n/l10n.dart';
import '../../../theme/glass.dart';
import '../../../theme/tokens.dart';
import '../../../widgets/ui_fabric/fabric_chrome.dart';
import '../../player/video_recovery.dart';
import '../model/canvas_pointer_policy.dart';
import '../model/study_card.dart';
import '../model/study_document.dart';
import '../model/study_document_index.dart';
import '../model/study_transform.dart';
import '../readers/reference_picker.dart';
import '../scope/canvas_config.dart';
import '../scope/canvas_ports.dart';
import '../scope/canvas_tool_widgets.dart';
import '../scope/study_document_time.dart';
import 'canvas_action_menu.dart';
import 'canvas_actions.dart';
import 'study_widget_card.dart';

/// Blend the section color towards the theme ink until its label remains
/// readable on the actual paper, including warm paper and dark mode.
Color sectionTitleColor(Color tone, Color background, Color ink) {
  final paper = background.computeLuminance();
  for (var step = 0; step <= 10; step++) {
    final candidate = Color.lerp(tone, ink, step / 10)!;
    final value = candidate.computeLuminance();
    if ((math.max(value, paper) + .05) / (math.min(value, paper) + .05) >= 4.5) return candidate;
  }
  return paper > .18 ? Colors.black : Colors.white;
}

enum _AsideAction { center, reader, source, fold, more }

List<_AsideAction> _asideActions(StudyCard card) => [
  _AsideAction.center,
  _AsideAction.reader,
  if (card.sources.isNotEmpty) _AsideAction.source,
  _AsideAction.fold,
  _AsideAction.more,
];

/// Header actions share the canvas Material. Only the icon colour changes
/// with input, so each action needs neither an animated theme nor a surface.
class _CardAction extends StatefulWidget {
  const _CardAction(this.tooltip, this.icon, this.onPressed, this.style);
  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;
  final ButtonStyle style;

  @override
  State<_CardAction> createState() => _CardActionState();
}

class _CardActionState extends State<_CardAction> {
  final _states = WidgetStatesController();

  @override
  void dispose() {
    _states.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final padded = Theme.of(context).materialTapTargetSize == MaterialTapTargetSize.padded;
    final extent = (padded ? kMinInteractiveDimension : 32.0) + VisualDensity.compact.baseSizeAdjustment.dx;
    final enabled = widget.onPressed != null;
    return Semantics(
      container: true,
      button: true,
      enabled: enabled,
      child: Tooltip(
        message: widget.tooltip,
        child: InkWell(
          onTap: widget.onPressed,
          canRequestFocus: enabled,
          mouseCursor: WidgetStateMouseCursor.adaptiveClickable,
          statesController: _states,
          splashFactory: widget.style.splashFactory,
          overlayColor: widget.style.overlayColor,
          highlightColor: Colors.transparent,
          child: SizedBox.square(
            dimension: extent,
            child: ValueListenableBuilder(
              valueListenable: _states,
              builder: (context, states, _) => TweenAnimationBuilder<Color?>(
                tween: ColorTween(end: widget.style.iconColor!.resolve(states)),
                duration: widget.style.animationDuration ?? Duration.zero,
                builder: (_, color, _) => Center(child: Icon(widget.icon, size: 16, color: color)),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

mixin CanvasCards on SceneBase {
  @override
  String cardHeader(StudyCard card) {
    if (card.headerTitle.isNotEmpty) return card.headerTitle;
    if (card.type == 'video' && card.title.isEmpty) return l10n.assetVideo;
    // Older local recordings were imported under their private recovery filename.
    if (card.type == 'video' &&
        card.title.length == 68 &&
        card.title.endsWith('.m4a') &&
        card.title == '${takeKey(widget.apiWorkspace, card.id)}.m4a') {
      final micros = int.tryParse(card.id.split('-').first, radix: 36);
      if (micros != null && micros > 0 && micros <= 8640000000000000000) {
        return recordingTitle(DateTime.fromMicrosecondsSinceEpoch(micros));
      }
    }
    if (card.canvasAside) return _asideLabel(card);
    if (card.passageNote) {
      final quote = card.sources.firstOrNull?.quote.trim();
      if (quote != null && quote.isNotEmpty) {
        return quote.replaceAll(RegExp(r'\s+'), ' ').characters.take(60).toString();
      }
    }
    if (card.type == 'pdf' && card.pdfColumn.isNotEmpty) {
      return l10n.studyCardPdfPage(card.title, card.page, card.pageCount);
    }
    return card.title;
  }

  @override
  Future<String?> askCardTitle(String initial) async {
    var title = initial;
    return showDialog<String>(
      context: context,
      builder: (ctx) {
        void submit() {
          final value = title.trim();
          if (value.isNotEmpty && value.runes.length <= 240) {
            Navigator.pop(ctx, value);
          }
        }

        return StatefulBuilder(
          builder: (context, rebuild) => AlertDialog(
            title: Text(l10n.commonRename),
            content: TextFormField(
              initialValue: initial,
              autofocus: true,
              maxLength: 240,
              onChanged: (value) => rebuild(() => title = value),
              onFieldSubmitted: (_) => submit(),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: Text(l10n.commonCancel)),
              FilledButton(
                onPressed: title.trim().isEmpty || title.trim().runes.length > 240 ? null : submit,
                child: Text(l10n.commonSave),
              ),
            ],
          ),
        );
      },
    );
  }

  @override
  Future<void> renameCard(StudyCard card) async {
    final d = document!;
    final edit = d.edit;
    final initial = cardHeader(card);
    final value = await askCardTitle(initial);
    if (!mounted ||
        document != d ||
        edit != d.edit ||
        !d.cards.contains(card) ||
        !d.editable(card.layer) ||
        value == null ||
        value == initial) {
      return;
    }
    d.checkpoint();
    card.headerTitle = value;
    if (card.collapsed && card.derivedAsideCard) fitFoldedAside(card);
    d.changed();
  }

  String _asideLabel(StudyCard card) {
    final question = canvasScope.drawer.threadSummary[card.id]?['first'] as String?;
    return question == null || question.isEmpty ? l10n.studyHandoutAside : '${l10n.studyHandoutAside} · $question';
  }

  @override
  void fitFoldedAside(StudyCard card) {
    card.rect = StudyCardTransform(card).withLayoutHeight(asideCollapsedHeight);
    final expanded = card.unfoldedLayoutWidth ??= card.contentRect.width / card.contentScale;
    final title = TextPainter(
      text: TextSpan(text: cardHeader(card), style: Theme.of(context).textTheme.labelLarge),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    // Reserve the same button widths the header lays out on every platform.
    final chrome = Space.md + Space.sm + passageActionWidth * _asideActions(card).length;
    final titleBudget = math.max(40.0, expanded - chrome);
    final width = math.min(title.width.ceilToDouble() + 2, titleBudget) + chrome;
    title.dispose();
    if ((width * card.contentScale - card.contentRect.width).abs() > .01) {
      card.rect = card.withLayoutWidth(width);
    }
  }

  void _clearAsideOverlap(StudyCard card) {
    if (card.positionLocked || card.settledPlacement || card.collapsed) return;
    final bounds = card.visualBounds;
    final anchor = card.sources.firstOrNull;
    final source = anchor == null ? null : document!.cardById(anchor.objectId);
    final next = canvasScope.drawer.placeNear(source?.visualBounds, bounds.size, except: card, preferred: bounds);
    if (next != bounds) {
      card.rect = card.rect.shift(next.topLeft - bounds.topLeft);
    }
  }

  @override
  void setCardCollapsed(StudyCard card, bool collapsed) {
    if (card.derivedAsideCard) {
      if (collapsed && canvasScope.edits.editingPassage == card.id) {
        canvasScope.edits.editingPassage = null;
        canvasScope.edits.passageEditCheckpoint = null;
      }
      if (!collapsed && card.unfoldedLayoutWidth != null) {
        card.rect = card.withLayoutWidth(card.unfoldedLayoutWidth!);
        card.unfoldedLayoutWidth = null;
      }
      card.rect = StudyCardTransform(card).withLayoutHeight(
        collapsed
            ? asideCollapsedHeight
            : card.fitsAsideHeight
            ? asideOpeningHeight
            : card.expandedLayoutHeight,
      );
      card.collapsed = collapsed;
      if (collapsed) {
        fitFoldedAside(card);
      } else {
        _clearAsideOverlap(card);
      }
      return;
    }
    if (collapsed) card.expandedH = card.rect.height;
    final minHeight = card.type == 'conversation' ? 160.0 : 240.0;
    card
      ..collapsed = collapsed
      ..rect = Rect.fromLTWH(
        card.rect.left,
        card.rect.top,
        card.rect.width,
        collapsed ? 60 : math.max(minHeight, card.expandedH),
      );
  }

  @override
  void fitAsideHeight(StudyCard card, double bodyHeight) {
    final d = document;
    if (!mounted ||
        canvasScope.repository.disposed ||
        canvasScope.edits.selectionTransform.transformSession != null ||
        card.collapsed ||
        !card.fitsAsideHeight ||
        d?.cards.contains(card) != true) {
      return;
    }
    final transform = StudyCardTransform(card);
    final rect = transform.withLayoutHeight(
      (cardHeaderHeight + bodyHeight).clamp(card.canvasAside ? asideMinHeight : cardHeaderHeight + 24, asideMaxHeight),
    );
    final fittedHeight = card.quarterTurns.isEven ? rect.height : rect.width;
    if ((card.contentRect.height - fittedHeight).abs() <= .5 * card.contentScale) {
      return;
    }
    update(() {
      card.rect = rect;
      _clearAsideOverlap(card);
      if (canvasScope.edits.selection.contains(card.id)) {
        canvasScope.edits.selectionBounds = canvasScope.edits.boundsOfSelection();
        if (canvasScope.edits.selectionReady) {
          canvasScope.edits.regionSelection = canvasScope.edits.selectionBounds;
        }
      }
    });
    invalidateScene();
  }

  @override
  Widget plainCardText(StudyCard c) => Padding(
    key: ValueKey('${c.id}:$cardTextEpoch'),
    padding: EdgeInsets.all(c.passageNote ? Space.md : 20),
    child: Align(
      alignment: Alignment.topLeft,
      child: LinkedPlainText(
        card: c,
        owner: canvasScope.evidence,
        onSelectionChanged: (selection, cause) {
          if (!selection.isCollapsed) {
            canvasScope.edits.selection
              ..clear()
              ..add(c.id);
            canvasScope.edits.detail.clear();
            canvasScope.edits.detail
              ..objectId = c.id
              ..start = selection.start
              ..end = selection.end;
            canvasScope.edits.refreshSelection();
          }
        },
        style: TextStyle(fontSize: 16, height: 1.65, color: StudyChrome.of(context).paperInk),
      ),
    ),
  );

  @override
  Widget buildCard(StudyCard c) {
    final d = document!, chrome = StudyChrome.of(context), cs = Theme.of(context).colorScheme;
    final feedback = canvasToolFeedback(context, color: cs.onSurfaceVariant);
    Widget action(String tooltip, IconData icon, VoidCallback? onPressed) {
      final button = _CardAction(tooltip, icon, onPressed, feedback);
      return c.derivedAsideCard ? SizedBox(width: passageActionWidth, child: button) : button;
    }

    if (c.isSection) {
      final tone = Color(c.sectionColor!).withAlpha(255);
      final tint = tone.withValues(alpha: .08);
      final background = Color.alphaBlend(tint, studyPaperTone(canvasScope.tools.paperColor, cs));
      final foreground = sectionTitleColor(tone, background, cs.onSurface);
      final label = cardHeader(c);
      final decoration = fabricSurface(context);
      return DecoratedBox(
        decoration: ShapeDecoration(
          color: tint,
          shape: (decoration.shape as OutlinedBorder).copyWith(side: BorderSide(color: tone.withValues(alpha: .45))),
        ),
        child: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            height: Space.xxxl,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: Space.md),
              child: Row(
                children: [
                  Icon(Icons.dashboard_outlined, color: foreground, size: 16),
                  const SizedBox(width: Space.sm),
                  Expanded(
                    child: Tooltip(
                      message: label,
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(color: foreground),
                      ),
                    ),
                  ),
                  if (c.collapsed)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: Space.xs),
                      child: Text(
                        l10n.canvasSectionCount(d.cards.where((card) => card.sectionId == c.id).length),
                        style: fabricFigures(Theme.of(context).textTheme.labelSmall!.copyWith(color: foreground)),
                      ),
                    ),
                  Row(
                    key: cardHeaderActions.putIfAbsent(c.id, GlobalKey.new),
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      action(
                        c.collapsed ? l10n.canvasSectionOpen : l10n.canvasSectionClose,
                        c.collapsed ? Icons.unfold_more : Icons.unfold_less,
                        d.canTransformCard(c)
                            ? () {
                                selectCanvasCard(canvasScope, c);
                                unawaited(canvasActions(canvasScope).execute('canvas/toggle-section'));
                              }
                            : null,
                      ),
                      Builder(
                        builder: (ctx) => action(
                          l10n.studyCardMore,
                          Icons.more_horiz,
                          () => openCanvasMenu(canvasScope, anchor: ctx, card: c),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }
    final pdfColumn = c.type == 'pdfdoc' && c.pdfColumn.isNotEmpty;
    final aside = c.canvasAside;
    final fitAside = !c.collapsed && c.fitsAsideHeight;
    Widget titleLabel(String label) {
      final folded = c.derivedAsideCard && c.collapsed;
      final text = Text(
        folded ? label.replaceAll(RegExp(r'\s+'), ' ') : label,
        style: Theme.of(context).textTheme.labelLarge?.copyWith(color: chrome.ink),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      );
      return Tooltip(
        message: label,
        ignorePointer: true,
        waitDuration: const Duration(milliseconds: 600),
        child: folded ? SingleChildScrollView(scrollDirection: Axis.horizontal, primary: false, child: text) : text,
      );
    }

    Widget moreButton() => Builder(
      builder: (anchor) => action(
        l10n.studyCardMore,
        Icons.more_horiz_rounded,
        () => openCanvasMenu(canvasScope, anchor: anchor, card: c),
      ),
    );
    Widget surface({required Widget body}) {
      return Builder(
        builder: (_) {
          final isolate = (c.type == 'text' || c.generated) && !c.text.contains('![');
          // The paper transform spans the card's full width. A decoration
          // border adds implicit padding to Container, so even a one-pixel
          // stroke shifts ink further away as the reader scrolls.
          final flat =
              defaultTargetPlatform == TargetPlatform.android ||
              defaultTargetPlatform == TargetPlatform.iOS ||
              denseScene;
          final radius = BorderRadius.circular(Corners.lg);
          final OutlinedBorder outline = flat
              ? RoundedRectangleBorder(borderRadius: radius)
              : RoundedSuperellipseBorder(borderRadius: radius);
          return Container(
            foregroundDecoration: ShapeDecoration(
              shape: outline.copyWith(
                side: BorderSide(color: cs.onSurface.withValues(alpha: canvasScope.bars.dark ? .12 : .08)),
              ),
            ),
            decoration: ShapeDecoration(
              color: chrome.paper,
              shape: outline,
              shadows: flat || canvasScope.bars.dark
                  ? null
                  : [
                      BoxShadow(
                        color: chrome.shadow.withValues(alpha: .08),
                        blurRadius: 14,
                        offset: const Offset(0, 3),
                      ),
                    ],
            ),
            clipBehavior: flat ? Clip.hardEdge : Clip.antiAlias,
            child: isolate ? RepaintBoundary(child: body) : body,
          );
        },
      );
    }

    return IgnorePointer(
      ignoring: !d.editable(c.layer),
      child: surface(
        body: Column(
          children: [
            SizedBox(
              height: cardHeaderHeight,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: c.type == 'lecture' || c.type == 'video' ? chrome.accentSoft : Colors.transparent,
                  border: Border(bottom: BorderSide(color: cs.onSurface.withValues(alpha: .08))),
                ),
                child: LayoutBuilder(
                  builder: (context, header) => Row(
                    children: [
                      const SizedBox(width: Space.md),
                      if (!c.derivedAsideCard && c.type != 'text') ...[
                        Icon(
                          switch (c.type) {
                            'lecture' || 'video' => Icons.smart_display_outlined,
                            'conversation' => Icons.forum_outlined,
                            'text' => Icons.sticky_note_2_outlined,
                            'image' => Icons.image_outlined,
                            'widget' => c.format == 'svg' ? Icons.polyline_outlined : Icons.widgets_outlined,
                            'note' || 'explanation' || 'knowledge' => Icons.lightbulb_outline_rounded,
                            'practice' => Icons.quiz_outlined,
                            _ => Icons.description_outlined,
                          },
                          size: 16,
                          color: c.type == 'conversation' ? cs.primary : cs.onSurfaceVariant,
                        ),
                        const SizedBox(width: Space.sm),
                      ],
                      Expanded(
                        child: aside
                            ? ValueListenableBuilder<int>(
                                valueListenable: canvasScope.drawer.threadTick,
                                builder: (_, _, _) {
                                  return titleLabel(cardHeader(c));
                                },
                              )
                            : titleLabel(cardHeader(c)),
                      ),
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: math.max(
                            0,
                            header.maxWidth -
                                Space.md -
                                Space.sm -
                                (!c.derivedAsideCard && c.type != 'text' ? 16 + Space.sm : 0),
                          ),
                        ),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Row(
                            key: cardHeaderActions.putIfAbsent(c.id, () => GlobalKey()),
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (!c.derivedAsideCard && canvasScope.edits.textCard != null)
                                ReferenceHandle(
                                  cardLink(
                                    widget.canvasId,
                                    c,
                                    ms:
                                        canvasScope.media.localVideoTimes[c.id] ??
                                        (c.type == 'lecture' ? widget.playheadMs : 0),
                                  ),
                                ),
                              if (c.derivedAsideCard)
                                for (final item in _asideActions(c))
                                  switch (item) {
                                    _AsideAction.center => action(
                                      l10n.studyCenterCard,
                                      Icons.center_focus_strong_rounded,
                                      () => canvasScope.viewport.centerCard(c),
                                    ),
                                    _AsideAction.reader => action(
                                      l10n.studyOpenMaterial,
                                      Icons.open_in_full_rounded,
                                      () => canvasScope.reader.openMaterialReader(c),
                                    ),
                                    _AsideAction.source => action(
                                      l10n.studyBackToPassage,
                                      Icons.reply_rounded,
                                      () => canvasScope.evidence.focusSource(c.sources.first),
                                    ),
                                    _AsideAction.fold => action(
                                      c.collapsed ? l10n.studyCardExpand : l10n.commonCollapse,
                                      c.collapsed ? Icons.keyboard_arrow_down_rounded : Icons.keyboard_arrow_up_rounded,
                                      () {
                                        d.checkpoint();
                                        setCardCollapsed(c, !c.collapsed);
                                        d.changed();
                                      },
                                    ),
                                    _AsideAction.more => moreButton(),
                                  }
                              else ...[
                                action(
                                  l10n.studyCenterCard,
                                  Icons.center_focus_strong_rounded,
                                  () => canvasScope.viewport.centerCard(c),
                                ),
                                if (c.type == 'video' && c.mediaRef != null)
                                  VideoRecovery(
                                    key: ValueKey('recover/${c.id}'),
                                    api: widget.api,
                                    compact: true,
                                    objectId: c.id,
                                    path: '${widget.api.canvasPath(widget.canvasId)}/media-binding',
                                    onNotice: canvasScope.toast,
                                    prepare: canvasScope.mount.flush,
                                    onReady: () async {
                                      if (!canvasScope.mounted || canvasScope.document?.cardById(c.id) != c) {
                                        return;
                                      }
                                      canvasScope.update(() => canvasScope.media.activeLocalVideo = null);
                                      await WidgetsBinding.instance.endOfFrame;
                                      if (canvasScope.mounted) {
                                        await canvasScope.reader.openVideo(c, expanded: false);
                                      }
                                    },
                                  ),
                                if (c.type == 'widget' && c.format == 'html')
                                  WidgetHeaderActions(canvasScope, c)
                                else
                                  action(
                                    l10n.studyOpenMaterial,
                                    Icons.open_in_full_rounded,
                                    () => canvasScope.reader.openMaterialReader(c),
                                  ),
                                if (c.originAnchor != null) canvasScope.reader.pageLinks(c),
                                if (c.nativePdf && c.source.isNotEmpty && c.pageCount > 0)
                                  action(
                                    l10n.studyConvertMarkdown,
                                    Icons.document_scanner_rounded,
                                    () => canvasScope.reader.convertPDF(d, c),
                                  ),

                                if (canvasScope.reader.inlinePDF && c.nativePdf)
                                  PopupMenuButton<String>(
                                    tooltip: l10n.pdfCardView,
                                    shape: canvasMenuShape(context),
                                    clipBehavior: canvasOverlayClip,
                                    style: canvasToolFeedback(context),
                                    iconSize: 16,
                                    icon: const Icon(Icons.view_carousel_outlined),
                                    enabled: !canvasScope.repository.importing,
                                    onSelected: (view) => canvasScope.edits.setPDFView(c, view),
                                    itemBuilder: (_) => [
                                      for (final entry in {
                                        'scroll': l10n.pdfCardScroll,
                                        'paged': l10n.pdfCardPaged,
                                        'column': l10n.pdfCardColumns,
                                      }.entries)
                                        CheckedPopupMenuItem(
                                          value: entry.key,
                                          checked:
                                              entry.key ==
                                              (pdfColumn
                                                  ? 'column'
                                                  : c.pdfPaged
                                                  ? 'paged'
                                                  : 'scroll'),
                                          child: Text(entry.value),
                                        ),
                                    ],
                                  ),
                                if (c.type == 'pdfdoc' &&
                                    !(canvasScope.reader.inlinePDF && c.nativePdf) &&
                                    (c.pdfColumn.isEmpty || d.pdfPages(c.id).length < c.pageCount))
                                  action(
                                    c.pdfColumn.isEmpty ? l10n.canvasPdfExpand : l10n.canvasPdfResume,
                                    Icons.view_agenda_outlined,
                                    canvasScope.repository.importing
                                        ? null
                                        : () => canvasScope.edits.expandPDFColumn(c),
                                  ),
                                if (c.type != 'conversation' && !c.passageNote)
                                  Draggable<String>(
                                    data: c.id,
                                    feedback: Material(
                                      type: MaterialType.transparency,
                                      child: GlassSurface(
                                        depth: GlassDepth.float,
                                        radius: Corners.full,
                                        padding: const EdgeInsets.symmetric(horizontal: Space.md, vertical: Space.sm),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(Icons.add_comment_outlined, size: 16, color: cs.primary),
                                            const SizedBox(width: Space.sm),
                                            ConstrainedBox(
                                              constraints: const BoxConstraints(maxWidth: 220),
                                              child: Text(cardHeader(c), maxLines: 1, overflow: TextOverflow.ellipsis),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                    child: action(
                                      c.passageNote ? l10n.studyThreadNew : l10n.studyCardAsk,
                                      Icons.add_comment_outlined,
                                      () => canvasScope.drawer.chooseConversation(c, newConversation: c.passageNote),
                                    ),
                                  ),
                                moreButton(),
                              ],
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: Space.sm),
                    ],
                  ),
                ),
              ),
            ),
            Expanded(
              child: OverflowBox(
                alignment: c.derivedAsideCard ? Alignment.topCenter : Alignment.center,
                minHeight: fitAside
                    ? 0
                    : c.collapsed
                    ? math.max(480, c.expandedLayoutHeight) - 56
                    : null,
                maxHeight: fitAside
                    ? asideMaxHeight - cardHeaderHeight
                    : c.collapsed
                    ? math.max(480, c.expandedLayoutHeight) - 56
                    : null,
                child: Offstage(
                  offstage: c.collapsed,
                  child: CanvasReaderSurface(
                    onDown: canvasScope.input.contacts.readerAxes,
                    child: canvasScope.reader.focusedMaterial == c && !c.markdownReader
                        ? const SizedBox.shrink()
                        : c.pdfSheet || c.readerCard
                        ? ListenableBuilder(
                            listenable: c.nativePdf ? canvasScope.tools.revision : canvasScope.tools.selectMode,
                            builder: (_, _) {
                              final body = canvasScope.reader.cardBody(d, c);
                              if (!c.markdownReader) return body;
                              final edits = canvasScope.edits;
                              return Focus(
                                canRequestFocus: false,
                                onFocusChange: (focused) {
                                  if (focused && edits.wholeCardSelected) edits.clearSelection();
                                },
                                child: body,
                              );
                            },
                          )
                        : canvasScope.reader.cardBody(d, c),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Observe taps without entering the selection, scroll or ink gesture arenas.
/// A second contact anywhere, even outside this paragraph, cancels the tap.
class AnchorHotspot extends StatefulWidget {
  const AnchorHotspot({super.key, required this.owner, required this.hit, required this.child});
  final EvidenceBase owner;
  final AnchorLink? Function(Offset) hit;
  final Widget child;

  @override
  State<AnchorHotspot> createState() => _AnchorHotspotState();
}

class _AnchorHotspotState extends State<AnchorHotspot> {
  PointerDownEvent? _down;
  AnchorLink? _edge;

  void _cancel() {
    if (_down != null) GestureBinding.instance.pointerRouter.removeGlobalRoute(_track);
    _down = null;
    _edge = null;
  }

  void _track(PointerEvent event) {
    final down = _down;
    if (down == null) return;
    if (event is PointerDownEvent && event.pointer != down.pointer ||
        event is PointerMoveEvent && event.pointer == down.pointer && (down.position - event.position).distance > 6 ||
        event is PointerPanZoomStartEvent ||
        event is PointerSignalEvent ||
        event is PointerCancelEvent) {
      _cancel();
    }
  }

  @override
  void dispose() {
    _cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TapRegion(
    groupId: widget.owner,
    child: Listener(
      onPointerHover: (e) {
        if (e.kind != PointerDeviceKind.mouse || e.buttons != 0) return;
        final edge = widget.hit(e.position);
        if (edge != null) widget.owner.previewLink(edge, e.position, tap: false);
      },
      onPointerDown: (e) {
        if (_down != null ||
            widget.owner.canvasScope.input.contacts.active ||
            e.buttons != kPrimaryButton ||
            !CanvasPointerPolicy(widget.owner.canvasScope.tools.activeTool).followsLinks(e.kind)) {
          _cancel();
          return;
        }
        final edge = widget.hit(e.position);
        if (edge == null) {
          widget.owner.closeAnchor();
          return;
        }
        _down = e;
        _edge = edge;
        GestureBinding.instance.pointerRouter.addGlobalRoute(_track);
      },
      onPointerUp: (e) {
        final down = _down, edge = _edge;
        _cancel();
        if (down == null ||
            edge == null ||
            down.pointer != e.pointer ||
            e.timeStamp - down.timeStamp >= kLongPressTimeout ||
            (down.position - e.position).distance > 6 ||
            widget.hit(e.position) != edge) {
          return;
        }
        widget.owner.previewLink(edge, e.position, tap: true);
      },
      onPointerCancel: (_) => _cancel(),
      child: widget.child,
    ),
  );
}

/// Keep native selection for plain text. Never infer the tapped range by
/// rounding to the nearest character in the white space after a line.
class LinkedPlainText extends StatelessWidget {
  const LinkedPlainText({
    super.key,
    required this.card,
    required this.owner,
    required this.style,
    required this.onSelectionChanged,
  });
  final StudyCard card;
  final EvidenceBase owner;
  final TextStyle style;
  final SelectionChangedCallback onSelectionChanged;

  @override
  Widget build(BuildContext context) =>
      ListenableBuilder(listenable: owner.canvasScope.tools.selectMode, builder: (context, _) => _text(context));

  Widget _text(BuildContext context) {
    final ranges = [
      for (final edge in owner.anchorGraph.outgoing(card.id))
        if (edge.source.kind == 'text')
          if (owner.anchorAt(edge.source, edge.id) case final anchor?) (edge: edge, anchor: anchor),
    ]..sort((a, b) => a.anchor.start.compareTo(b.anchor.start));
    if (ranges.isEmpty || owner.canvasScope.transfer.snapshotting) {
      if (owner.canvasScope.tools.activeTool != StudyTool.select) return Text(card.text, style: style);
      return SelectableText(card.text, style: style, onSelectionChanged: onSelectionChanged);
    }
    Widget content(Map? flash, double alpha) {
      final spans = <InlineSpan>[];
      var offset = 0;
      for (final item in ranges) {
        final a = item.anchor;
        if (a.start > offset) spans.add(TextSpan(text: card.text.substring(offset, a.start)));
        if (a.end <= offset) continue;
        final start = a.start > offset ? a.start : offset;
        final color = Theme.of(context).colorScheme.primary;
        final dim = owner.masteredTerms.value?.contains(item.edge.target.card) == true;
        spans.add(
          TextSpan(
            text: card.text.substring(start, a.end),
            style: TextStyle(
              backgroundColor: flash?['id'] == item.edge.id ? color.withValues(alpha: alpha) : null,
              decoration: TextDecoration.underline,
              decorationStyle: TextDecorationStyle.dashed,
              decorationColor: dim ? color.withValues(alpha: .38) : color,
            ),
          ),
        );
        offset = a.end;
      }
      spans.add(TextSpan(text: card.text.substring(offset)));
      return SelectableText.rich(
        TextSpan(children: spans),
        enableInteractiveSelection: owner.canvasScope.tools.selectMode.value,
        style: style,
        onSelectionChanged: onSelectionChanged,
      );
    }

    AnchorLink? hit(Offset global) {
      RenderEditable? editable;
      void visit(RenderObject object) {
        if (object is RenderEditable) {
          editable = object;
        } else if (editable == null) {
          object.visitChildren(visit);
        }
      }

      visit(context.findRenderObject()!);
      final field = editable;
      if (field == null) return null;
      final point = field.globalToLocal(global);
      for (final item in ranges) {
        final a = item.anchor;
        final boxes = field.getBoxesForSelection(TextSelection(baseOffset: a.start, extentOffset: a.end));
        if (boxes.any((box) => box.toRect().contains(point))) return item.edge;
      }
      return null;
    }

    return AnchorHotspot(
      owner: owner,
      hit: hit,
      child: ListenableBuilder(
        listenable: Listenable.merge([owner.masteredTerms, owner.evidenceFocus]),
        builder: (_, _) {
          final flash = owner.evidenceFocus.value?['anchor'] as Map?;
          final active = flash?['objectId'] == card.id;
          return TweenAnimationBuilder<double>(
            key: ObjectKey(active ? flash : null),
            tween: Tween(begin: active ? .24 : 0.0, end: 0.0),
            duration: const Duration(milliseconds: 1400),
            builder: (_, alpha, _) => content(active ? flash : null, alpha),
          );
        },
      ),
    );
  }
}
