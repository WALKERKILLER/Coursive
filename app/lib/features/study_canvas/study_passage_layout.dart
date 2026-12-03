part of 'study_canvas.dart';

const _passageHeaderHeight = 36.0;
const _passageMaxHeight = 440.0;
const _passageActionWidth = 40.0;

extension _PassageLayout on StudyCanvasState {
  Widget _selectableCardText(StudyCard c) => SelectableText(
    c.text,
    contextMenuBuilder: (_, editor) {
      final selection = editor.textEditingValue.selection;
      final text = c.text;
      final valid = selection.isValid && !selection.isCollapsed && selection.end <= text.length &&
          selection.end - selection.start <= 2000;
      return AdaptiveTextSelectionToolbar.buttonItems(
        anchors: editor.contextMenuAnchors,
        buttonItems: [
          if (valid) ContextMenuButtonItem(label: l10n.studyHandoutAside, onPressed: () {
            ContextMenuController.removeAny();
            if (c.text != text || document?.cards.contains(c) != true) {
              _toast(l10n.studyEvidenceStale);
              return;
            }
            final anchor = _passageAnchor(c, _MarkdownPassage(
              selection.textInside(text), 'md-0-${selection.start}-${selection.end}',
              studyTextFingerprint(text), selection,
            ));
            unawaited(_selectionJob(() => _startAside(
              beside: c, passageAnchor: anchor, sourceQuery: _passageQuery(anchor),
            )));
          }),
          ...editor.contextMenuButtonItems,
        ],
      );
    },
    onSelectionChanged: (selection, cause) {
      if (!selection.isCollapsed) _rememberTextSelection(c, selection);
    },
    style: TextStyle(
      fontSize: 16,
      height: 1.65,
      color: StudyChrome.of(context).paperInk,
    ),
  );

  void _rememberTextSelection(StudyCard card, TextRange? range) {
    if (document?.cards.contains(card) != true) return;
    _selected.cardIds
      ..clear()
      ..add(card.id);
    _selected.detail
      ..clear()
      ..objectId = card.id
      ..start = range?.start ?? 0
      ..end = range?.end ?? 0;
  }

  void _foldPassage(StudyCard card, bool folded) {
    final open = card.passageOpenSize;
    if (!folded) {
      card.displayPassage(open, folded: false);
      return;
    }
    final title = TextPainter(
      text: TextSpan(
        text: _cardHeader(card),
        style: Theme.of(context).textTheme.labelLarge,
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout(maxWidth: 288);
    final actions = 3 + (card.sources.isEmpty ? 0 : 1);
    final width =
        Space.md +
        Space.sm +
        actions * _passageActionWidth +
        title.width.ceilToDouble() +
        2;
    title.dispose();
    card.displayPassage(Size(math.min(width, open.width), 40), folded: true);
  }

  void _togglePassage(StudyCard card) {
    _update(() => _foldPassage(card, !card.collapsed));
    _scheduleViewport();
    _scene.value++;
  }

  void _fitPassage(StudyCard card, double bodyHeight) {
    if (!mounted ||
        !document!.cards.contains(card) ||
        card.collapsed ||
        card.expandedH > 0 ||
        _reader.aside == card.id ||
        _captureSession.rendering ||
        _grip.session != null) {
      return;
    }
    final height = (_passageHeaderHeight + bodyHeight)
        .clamp(card.passageAside ? 120.0 : 60.0, _passageMaxHeight)
        .toDouble();
    final size = card.contentRect.size / card.contentScale;
    if ((size.height - height).abs() <= .5) return;
    _update(() {
      card.displayPassage(Size(size.width, height), folded: false);
      if (_selected.cardIds.contains(card.id)) _selected.bounds = _boundsOfSelection();
    });
    _scene.value++;
  }
}

/// Measures the naturally laid out body rather than the canvas's clipped frame.
class _PassageMeasure extends SingleChildRenderObjectWidget {
  const _PassageMeasure({required this.onHeight, required super.child});
  final ValueChanged<double> onHeight;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _PassageMeasureBox(onHeight);

  @override
  void updateRenderObject(BuildContext context, _PassageMeasureBox box) =>
      box.onHeight = onHeight;
}

class _PassageMeasureBox extends RenderProxyBox {
  _PassageMeasureBox(this.onHeight);
  ValueChanged<double> onHeight;
  double? lastHeight;

  @override
  void performLayout() {
    super.performLayout();
    final height = size.height;
    if (lastHeight == height) return;
    lastHeight = height;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (attached && lastHeight == height) onHeight(height);
    });
  }
}
