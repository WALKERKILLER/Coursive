part of 'study_canvas.dart';

enum _EdgePanel { label, color, direction }

class _ConnectionPress {
  _ConnectionPress(this.pointer, this.down, this.link, this.slop);
  final int pointer;
  final Offset down;
  final StudyConnection link;
  final double slop;
  bool dragged = false;
}

extension _StudyConnectionTools on StudyCanvasState {
  String? get _draggingConnectionId => _cardLinkTip.value == null
      ? null
      : _cardLinkDrag?.reconnect?.link.id;

  StudyCard? _editableConnectionCard(StudyDocument d, String id) => d.cards
      .where((c) => c.id == id && c.onCanvas && d.editable(c.layer))
      .firstOrNull;

  bool _beginConnectionPress(PointerDownEvent e, StudyDocument d, Offset point) {
    if (e.buttons != kPrimaryButton ||
        e.kind == PointerDeviceKind.invertedStylus ||
        d.connections.isEmpty ||
        d.pluginObjects.any((o) => o.rect.contains(point))) {
      return false;
    }
    final hit = _connectionAt(d, point);
    if (hit == null) return false;
    final link = hit.link;
    _connectionPress = _ConnectionPress(
      e.pointer,
      e.position,
      link,
      e.kind == PointerDeviceKind.touch ? kTouchSlop : 6,
    );
    final from = _editableConnectionCard(d, link.from);
    final to = _editableConnectionCard(d, link.to);
    if (from != null && to != null) {
      final fixed = hit.fromEnd ? to : from;
      final edge = hit.fromEnd ? link.toEdge : link.fromEdge;
      _cardLinkDrag = (
        pointer: e.pointer,
        document: d,
        card: fixed,
        edge: edge ?? _nearestCardEdge(StudyCardTransform(fixed), hit.fixedPoint),
        down: e.position,
        reconnect: (link: link, fromEnd: hit.fromEnd),
      );
    }
    return true;
  }

  bool _moveConnectionPress(PointerMoveEvent e) {
    final press = _connectionPress;
    if (press == null || press.pointer != e.pointer) return false;
    _pointers[e.pointer] = e.localPosition;
    final started =
        !press.dragged && (e.position - press.down).distance >= press.slop;
    if (started) press.dragged = true;
    if (press.dragged && _cardLinkDrag?.pointer == e.pointer) {
      _cardLinkTip.value = e.localPosition;
      if (started) _update(() {});
    }
    return true;
  }

  void _endConnectionPress(PointerEvent e) {
    final press = _connectionPress;
    if (press == null || press.pointer != e.pointer) return;
    _connectionPress = null;
    if (press.dragged) {
      _endCardLink(e);
    } else {
      _clearCardLink();
      if (e is PointerUpEvent &&
          (e.position - press.down).distance < press.slop &&
          document!.connections.contains(press.link)) {
        _update(() => _editingConnectionId = press.link.id);
      }
    }
  }

  void _dismissConnection() => _update(() {
    _editingConnectionId = null;
    _edgePanel = null;
  });

  Widget _connectionControls(StudyDocument d) {
    final link = d.connections
        .where((c) => c.id == _editingConnectionId)
        .firstOrNull;
    if (link == null) return const SizedBox.shrink();
    final cards = {
      for (final c in d.cards)
        if ((c.id == link.from || c.id == link.to) &&
            c.onCanvas &&
            d.visible(c.layer))
          c.id: c,
    };
    final bounds = {
      for (final c in cards.values) c.id: c.visualBounds,
      for (final p in d.pluginObjects)
        if (p.id == link.from || p.id == link.to) p.id: p.rect,
    };
    final from = bounds[link.from], to = bounds[link.to];
    if (from == null || to == null) return const SizedBox.shrink();
    final editable =
        cards.length == 2 && cards.values.every((c) => d.editable(c.layer));
    return Positioned.fill(
      child: AnimatedBuilder(
        animation: _camera,
        builder: (_, __) {
          final curve = _connectionPaths(
            d,
            cards,
            bounds,
            _visibleWorld,
            links: [link],
          ).firstOrNull;
          final metric = curve?.path.computeMetrics().firstOrNull;
          final middle = metric
              ?.getTangentForOffset(metric.length / 2)
              ?.position;
          if (middle == null) return const SizedBox.shrink();
          final anchor = middle * d.zoom + d.camera;
          final view = Offset.zero & _viewport;
          if (!curve!.path
              .getBounds()
              .inflate(12 / d.zoom)
              .overlaps(_visibleWorld)) {
            return const SizedBox.shrink();
          }
          Offset inside(Offset p, double w, double h) => Offset(
            p.dx.clamp(8.0, math.max(8.0, view.width - w - 8)),
            p.dy.clamp(8.0, math.max(8.0, view.height - h - 8)),
          );
          // Keep the controls near the visible line even when an endpoint is offscreen.
          final top = curve.path.getBounds().top * d.zoom + d.camera.dy;
          final width = editable ? 196.0 : 68.0;
          final bar = inside(
            Offset(
              anchor.dx - width / 2,
              math.max(
                64.0,
                math.min(anchor.dy - 58, math.max(top - 42, anchor.dy - 110)),
              ),
            ),
            width,
            80,
          );
          void change(VoidCallback action) {
            if (document != d || !d.connections.contains(link) || !editable)
              return;
            d.checkpoint();
            action();
            _update(() => _edgePanel = null);
            d.changed();
          }

          void panel(_EdgePanel next) =>
              _update(() => _edgePanel = _edgePanel == next ? null : next);
          final chrome = StudyChrome.of(context);
          Widget surface(Widget child) => Material(
            color: chrome.paper,
            elevation: 2,
            shadowColor: chrome.shadow,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(7),
              side: BorderSide(color: chrome.line),
            ),
            clipBehavior: Clip.antiAlias,
            child: child,
          );
          Widget button(
            String title,
            IconData icon,
            VoidCallback action, {
            bool active = false,
          }) => IconButton(
            tooltip: title,
            onPressed: action,
            icon: Icon(icon, size: 17),
            style:
                _canvasToolFeedback(
                  context,
                  color: active ? chrome.accent : chrome.inkSoft,
                ).merge(
                  IconButton.styleFrom(
                    backgroundColor: active
                        ? chrome.accent.withValues(alpha: .1)
                        : Colors.transparent,
                    padding: EdgeInsets.zero,
                    minimumSize: const Size.square(32),
                    fixedSize: const Size.square(32),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
          );
          final directions = {
            'none': l10n.studyConnectionNone,
            'forward': l10n.studyConnectionForward,
            'both': l10n.studyConnectionBoth,
          };
          final colors = {
            0: chrome.accent,
            0xffc64a4e: const Color(0xffc64a4e),
            0xffcf7733: const Color(0xffcf7733),
            0xff9c8734: const Color(0xff9c8734),
            0xff458669: const Color(0xff458669),
            0xff487eaf: const Color(0xff487eaf),
            0xff9864a3: const Color(0xff9864a3),
          };
          Widget at(Offset p, Widget child) =>
              Positioned(left: p.dx, top: p.dy, child: child);
          return Stack(
            children: [
              at(
                bar,
                surface(
                  Padding(
                    padding: const EdgeInsets.all(2),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (editable)
                          button(
                            l10n.studyConnectionRemove,
                            Icons.delete_outline,
                            () {
                              change(() => d.connections.remove(link));
                              _dismissConnection();
                            },
                          ),
                        if (editable)
                          button(
                            l10n.commonColor,
                            Icons.palette_outlined,
                            () => panel(_EdgePanel.color),
                            active: _edgePanel == _EdgePanel.color,
                          ),
                        button(l10n.studyConnectionReader, Icons.open_in_full_rounded,
                          () => _readConnection(d, link)),
                        button(
                          l10n.studyConnectionFit,
                          Icons.zoom_out_map,
                          () => _fitBounds(from.expandToInclude(to)),
                        ),
                        if (editable)
                          button(
                            l10n.outlineOrientation,
                            link.direction == 'both'
                                ? Icons.swap_horiz
                                : link.direction == 'none'
                                ? Icons.remove
                                : Icons.arrow_forward,
                            () => panel(_EdgePanel.direction),
                            active: _edgePanel == _EdgePanel.direction,
                          ),
                        if (editable)
                          button(
                            l10n.studyConnectionLabel,
                            Icons.edit_outlined,
                            () => panel(_EdgePanel.label),
                            active: _edgePanel == _EdgePanel.label,
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              if (_edgePanel == _EdgePanel.color && editable)
                at(
                  inside(bar + const Offset(0, 39), 200, 32),
                  surface(
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final entry in colors.entries)
                          IconButton(
                            key: ValueKey('connection-color-${entry.key}'),
                            style: _canvasToolFeedback(context)
                                .copyWith(backgroundBuilder: _artworkFeedback),
                            tooltip: entry.key == 0
                                ? l10n.studyDefaultLineColor
                                : '#${entry.key.toRadixString(16).substring(2)}',
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints.tightFor(
                              width: 28,
                              height: 32,
                            ),
                            onPressed: () => entry.key == link.color
                                ? panel(_EdgePanel.color)
                                : change(() => link.color = entry.key),
                            icon: DecoratedBox(
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: entry.value,
                              ),
                              child: SizedBox.square(
                                dimension: 17,
                                child: entry.key == link.color
                                    ? const Icon(
                                        Icons.check,
                                        size: 13,
                                        color: Colors.white,
                                      )
                                    : null,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              if (_edgePanel == _EdgePanel.direction && editable)
                at(
                  inside(bar + const Offset(75, 39), 96, 108),
                  surface(
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final entry in directions.entries)
                          _CanvasInkTool(
                            onTap: () => entry.key == link.direction
                                ? panel(_EdgePanel.direction)
                                : change(() => link.direction = entry.key),
                            child: SizedBox(
                              width: 96,
                              height: 34,
                              child: Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceEvenly,
                                children: [
                                  Text(entry.value),
                                  SizedBox(
                                    width: 16,
                                    child: entry.key == link.direction
                                        ? const Icon(Icons.check, size: 15)
                                        : null,
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              if (_edgePanel == _EdgePanel.label && editable)
                at(
                  inside(
                    Offset(
                      anchor.dx - 110,
                      math.max(anchor.dy - 15, bar.dy + 40),
                    ),
                    220,
                    32,
                  ),
                  SizedBox(
                    width: 220,
                    child: Center(
                      child: IntrinsicWidth(
                        child: surface(
                          TextFormField(
                            key: ValueKey('edit-edge-${link.id}'),
                            autofocus: true,
                            initialValue: link.label,
                            maxLength: 240,
                            textInputAction: TextInputAction.done,
                            textAlign: TextAlign.center,
                            style: TextStyle(color: chrome.ink, fontSize: 13),
                            decoration: InputDecoration(
                              hintText: l10n.studyConnectionLabel,
                              counterText: '',
                              isDense: true,
                              border: InputBorder.none,
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 7,
                              ),
                            ),
                            onFieldSubmitted: (value) {
                              final label = value.trim();
                              if (label == link.label &&
                                  link.showLabel == label.isNotEmpty) {
                                panel(_EdgePanel.label);
                                return;
                              }
                              change(() {
                                link.label = label;
                                link.showLabel = label.isNotEmpty;
                              });
                            },
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
