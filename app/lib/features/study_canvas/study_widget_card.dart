import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import '../../core/study_reference.dart';
import '../../core/stylus_contact.dart';
import '../../l10n/l10n.dart';
import '../../theme/tokens.dart';
import 'canvas_config.dart';
import 'canvas_ports.dart';
import 'study_document.dart';
import 'study_transform.dart';
import 'study_ui_fabric_bridge.dart';
import 'widget_sandbox.dart';

// Capacity one. Keep only the token, never a canvas, view or controller.
final _active = ValueNotifier<Object?>(null);

void openWidgetFocus(BuildContext context, CanvasScope owner, StudyCard card) {
  if (!canvasFabricEnabled(owner) ||
      owner.document?.editable(card.layer) != true) {
    return;
  }
  _active.value = null;
  showDialog<void>(
    context: context,
    builder: (_) => Dialog.fullscreen(
      child: Scaffold(
        appBar: AppBar(title: Text(card.title), leading: const CloseButton()),
        body: StudyWidgetCard(owner: owner, card: card, focus: true),
      ),
    ),
  );
}

class StudyWidgetCard extends StatefulWidget {
  const StudyWidgetCard({
    super.key,
    required this.owner,
    required this.card,
    this.focus = false,
  });
  final CanvasScope owner;
  final StudyCard card;
  final bool focus;
  @override
  State<StudyWidgetCard> createState() => _StudyWidgetCardState();
}

class _StudyWidgetCardState extends State<StudyWidgetCard> {
  final _lease = Object();
  late String _source = widget.card.text;
  String? _vector;
  bool _pen = false;
  bool get live => _active.value == _lease;

  @override
  void initState() {
    super.initState();
    if (widget.focus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _active.value = _lease;
      });
    }
  }

  @override
  void dispose() {
    _release();
    if (_pointers.isNotEmpty) {
      widget.owner.input.contacts.controlPointers.removeAll(_pointers);
    }
    super.dispose();
  }

  void _release() {
    if (live) {
      scheduleMicrotask(() {
        if (live) _active.value = null;
      });
    }
  }

  void _expand() {
    if (!_pen) openWidgetFocus(context, widget.owner, widget.card);
  }

  final _pointers = <int>{};
  void _releasePointer(PointerEvent e) {
    if (_pointers.remove(e.pointer)) {
      widget.owner.input.contacts.controlPointers.remove(e.pointer);
    }
  }

  Widget _svg() {
    try {
      return SvgPicture.string(
        _vector ??= cleanWidgetSvg(widget.card.text),
        fit: BoxFit.contain,
        errorBuilder: (_, _, _) => Center(child: Text(l10n.widgetInvalid)),
      );
    } on FormatException {
      return Center(child: Text(l10n.widgetInvalid));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.card;
    final owner = widget.owner;
    if (c.type == 'widget' && c.format == 'svg') {
      if (_source != c.text) {
        _source = c.text;
        _vector = null;
      }
      return IgnorePointer(child: SizedBox.expand(child: _svg()));
    }
    if (c.format != 'html') return Center(child: Text(l10n.widgetInvalid));
    return ListenableBuilder(
      listenable: Listenable.merge([
        _active,
        owner.viewport.cameraRevision,
        owner.input.pinching,
      ]),
      builder: (context, _) {
        final available = widget.focus || canvasFabricScale(owner, c) >= .45;
        final enabled =
            owner.mounted &&
            owner.document?.cardById(c.id) == c &&
            owner.document!.editable(c.layer) &&
            !c.collapsed &&
            canvasFabricEnabled(owner);
        final running = live && enabled && available && _source == c.text;
        if (!running) _release();
        _source = c.text;
        final colors = Theme.of(context).colorScheme;
        return IgnorePointer(
          ignoring: !enabled,
          child: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: (e) {
              _pen = isPen(e);
              if (_pen) _release();
              if (!_pen && running && !widget.focus) {
                _pointers.add(e.pointer);
                owner.input.contacts.controlPointers.add(e.pointer);
              }
            },
            onPointerUp: _releasePointer,
            onPointerCancel: _releasePointer,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (running)
                  _LiveDemo(
                    owner: owner,
                    card: c,
                    lease: _lease,
                    focus: widget.focus,
                    source: c.text,
                  )
                else
                  ColoredBox(
                    color: colors.surfaceContainerLow,
                    child: Center(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Padding(
                          padding: const EdgeInsets.all(Space.md),
                          child: FilledButton.tonalIcon(
                            icon: const Icon(Icons.play_arrow_rounded),
                            label: Text(l10n.widgetRun),
                            onPressed: available
                                ? () {
                                    if (!_pen) _active.value = _lease;
                                  }
                                : _expand,
                          ),
                        ),
                      ),
                    ),
                  ),
                Positioned(
                  right: Space.xs,
                  top: Space.xs,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (running)
                        IconButton.filledTonal(
                          icon: const Icon(Icons.stop_rounded),
                          tooltip: l10n.widgetStop,
                          onPressed: () => _active.value = null,
                        ),
                      if (!widget.focus)
                        IconButton.filledTonal(
                          icon: const Icon(Icons.open_in_full),
                          tooltip: l10n.widgetFocus,
                          onPressed: _expand,
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _LiveDemo extends StatefulWidget {
  const _LiveDemo({
    required this.owner,
    required this.card,
    required this.lease,
    required this.focus,
    required this.source,
  });
  final CanvasScope owner;
  final StudyCard card;
  final Object lease;
  final bool focus;
  final String source;
  @override
  State<_LiveDemo> createState() => _LiveDemoState();
}

class _LiveDemoState extends State<_LiveDemo> {
  WebViewController? _controller;
  late Map<String, String> _theme;
  bool _started = false, _failed = false, _loaded = false;
  Timer? _throttle;
  double? _height;
  final _jumps = Stopwatch();
  late final _doc = widget.owner.document!;
  late final _card = widget.card;
  late final _source = widget.source;
  late final _owner = widget.owner;

  bool get current =>
      _owner.mounted &&
      _owner.document == _doc &&
      _doc.cardById(_card.id) == _card &&
      _card.text == _source &&
      _doc.editable(_card.layer);
  bool get active =>
      mounted && current && _active.value == widget.lease && !_failed;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = widgetColors(Theme.of(context).colorScheme);
    if (!_started) {
      _started = true;
      _theme = next;
      unawaited(_start());
    } else if (!mapEquals(_theme, next)) {
      _theme = next;
      if (_loaded) unawaited(_sendTheme());
    }
  }

  Future<void> _sendTheme() async {
    if (!active) return;
    try {
      await _controller?.runJavaScript(
        "document.querySelector('iframe')?.contentWindow.postMessage({theme:${jsonEncode(_theme)}},'*')",
      );
    } catch (_) {
      if (active) setState(() => _failed = true);
    }
  }

  Future<void> _start() async {
    if (!Platform.isAndroid && !Platform.isIOS && !Platform.isMacOS) return;
    try {
      final html = widgetPage(
        widget.source,
        _card.responses['widget_state'] ?? '{}',
        _theme,
      );
      final controller = WebViewController(
        onPermissionRequest: (r) => r.deny(),
      );
      _controller = controller;
      final platform = controller.platform;
      if (platform is AndroidWebViewController) {
        await Future.wait([
          platform.setAllowFileAccess(false),
          platform.setAllowContentAccess(false),
          platform.setGeolocationEnabled(false),
          platform.setMixedContentMode(MixedContentMode.neverAllow),
          platform.setOnShowFileSelector((_) async => []),
        ]);
        if (!active) return;
      }
      await controller.setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (r) =>
              !_loaded && (r.url == 'about:blank' || r.url == 'about:srcdoc')
              ? NavigationDecision.navigate
              : NavigationDecision.prevent,
          onPageFinished: (_) {
            if (!active) return;
            _loaded = true;
            unawaited(_sendTheme());
          },
          onWebResourceError: (e) {
            if (active && e.isForMainFrame == true) {
              setState(() => _failed = true);
            }
          },
        ),
      );
      if (!active) return;
      await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
      if (!active) return;
      await controller.addJavaScriptChannel(
        'WidgetBridge',
        onMessageReceived: (m) => _receive(m.message),
      );
      if (!active) return;
      await controller.loadHtmlString(html);
      if (active) setState(() {});
    } catch (_) {
      if (active) setState(() => _failed = true);
    }
  }

  // The native channel can be contacted directly on some platforms. Treat
  // every packet as hostile even if the outer page has already filtered it.
  void _receive(String raw) {
    if (!active || raw.length > 16416 || !canvasFabricEnabled(_owner)) return;
    try {
      final packet = jsonDecode(raw);
      if (packet is! Map || packet.length != 1) return;
      if (packet['jump'] case String link) {
        if (link.length <= 256 &&
            (!_jumps.isRunning || _jumps.elapsedMilliseconds >= 500)) {
          _jump(link);
        }
        return;
      }
      if (packet['state'] is Map) {
        _doc.saveWidgetState(_card, jsonEncode(packet['state']));
        return;
      } else if (packet['height'] case num h) {
        if (!h.isFinite || h <= 0 || widget.focus || _card.positionLocked) {
          return;
        }
        _height = (h + cardHeaderHeight + Space.xs).clamp(180, 1440).toDouble();
      } else {
        return;
      }
      _throttle ??= Timer(const Duration(milliseconds: 250), _flush);
    } on FormatException {
      return;
    } on JsonUnsupportedObjectError {
      return;
    } on StackOverflowError {
      return;
    }
  }

  void _flush() {
    _throttle = null;
    if (!current) return;
    final height = _height;
    _height = null;
    final edits = _owner.edits;
    if (height != null &&
        active &&
        !_card.collapsed &&
        !_card.positionLocked &&
        edits.selectionTransform.transformSession == null) {
      final transform = StudyCardTransform(_card);
      if ((height - transform.layoutSize.height).abs() > 1) {
        _card.rect = transform.withLayoutHeight(height);
        if (edits.selection.contains(_card.id)) {
          edits.selectionBounds = edits.boundsOfSelection();
          if (edits.selectionReady) {
            edits.regionSelection = edits.selectionBounds;
          }
        }
        _doc.changed();
      }
    }
  }

  void _jump(String raw) {
    final ref = widgetJump(raw);
    if (ref == null) return;
    _jumps
      ..reset()
      ..start();
    if (ref is TimeRef) {
      final id = _owner.widget.player?.lectureId;
      if (ref.lectureId.isEmpty && (id == null || id.isEmpty)) return;
      if (ref.lectureId.isNotEmpty &&
          ref.lectureId != id &&
          !_doc.cards.any(
            (c) =>
                c.type == 'lecture' &&
                _doc.visible(c.layer) &&
                c.sourceLectureId == ref.lectureId,
          )) {
        return;
      }
      _owner.reader.openMarkdownReference(ref);
      return;
    }
    if (ref is CanvasRef && ref.canvasId != _owner.widget.canvasId) return;
    final id = switch (ref) {
      CanvasRef r => r.cardId,
      LibraryRef r => r.uri.pathSegments.single,
      _ => '',
    };
    final target = _doc.cardById(id);
    if (target == null || !_doc.visible(target.layer) || !target.onCanvas) {
      return;
    }
    final page =
        int.tryParse(Uri.parse(raw).queryParameters['page'] ?? '') ?? 0;
    if (page > 0 &&
        (target.type != 'pdfdoc' && target.type != 'pdf' ||
            page > target.pageCount)) {
      return;
    }
    unawaited(
      _owner.evidence.focusSource(
        StudyAnchor(
          id: studyId(),
          objectId: id,
          kind: page > 0 ? 'pdf' : 'text',
          page: page,
        ),
      ),
    );
  }

  @override
  void dispose() {
    _throttle?.cancel();
    final controller = _controller;
    if (controller != null) unawaited(_close(controller));
    super.dispose();
  }

  Future<void> _close(WebViewController controller) async {
    try {
      await controller.removeJavaScriptChannel('WidgetBridge');
      await controller.loadHtmlString('');
    } catch (_) {
      /* Native view may already have detached. */
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) return Center(child: Text(l10n.widgetInvalid));
    final controller = _controller;
    if (controller == null) return Center(child: Text(l10n.widgetUnsupported));
    return WebViewWidget(controller: controller);
  }
}
