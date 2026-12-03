part of 'study_canvas.dart';

class _PDFBody extends StatefulWidget {
  const _PDFBody({required this.owner, required this.card});
  final StudyCanvasState owner;
  final StudyCard card;
  @override
  State<_PDFBody> createState() => _PDFBodyState();
}

class _PDFBodyState extends State<_PDFBody> {
  bool busy = false;
  String? error;
  Future<void> page(int number) async {
    if (busy || number < 1 || number > widget.card.pageCount) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final out = await widget.owner._papers.page(
        widget.card,
        number,
      );
      if (!mounted) return;
      final d = widget.owner.document!;
      d.checkpoint();
      widget.card
        ..pageAspect = (out['width'] as num) / (out['height'] as num)
        ..page = number
        ..path = '${out['file']}'
        ..text = '${out['text']}'
        ..textBoxes = (out['boxes'] as List? ?? []).cast<Map>();
      d.changed();
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final card = widget.card;
    return Column(
      children: [
        Expanded(
          child: Stack(
            children: [
              Positioned.fill(
                child: Image(
                  image: ResizeImage(
                    NetworkImage(widget.owner.widget.api.fileUrl(card.path)),
                    width: 1500,
                    height: 1500,
                    policy: ResizeImagePolicy.fit,
                  ),
                  fit: BoxFit.contain,
                  errorBuilder: (_, e, s) => Center(
                    child: TextButton(
                      onPressed: () => page(card.page),
                      child: const Text('重载此页'),
                    ),
                  ),
                ),
              ),
              if (busy) const Center(child: CircularProgressIndicator()),
            ],
          ),
        ),
        if (error != null)
          Text(
            error!,
            maxLines: 2,
            style: const TextStyle(fontSize: 11, color: Colors.red),
          ),
        SizedBox(
          height: 36,
          child: Row(
            children: [
              IconButton(
                tooltip: '上一页',
                onPressed: busy || card.page <= 1
                    ? null
                    : () => page(card.page - 1),
                icon: const Icon(Icons.chevron_left, size: 18),
              ),
              Text(
                '${card.page} / ${card.pageCount}',
                style: const TextStyle(fontSize: 12),
              ),
              IconButton(
                tooltip: '下一页',
                onPressed: busy || card.page >= card.pageCount
                    ? null
                    : () => page(card.page + 1),
                icon: const Icon(Icons.chevron_right, size: 18),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The local screenshot deck uses one page per timestamped slide, in order.
int? studySlidePage(String path,List<Slide> slides,int pages,int ms){
  if(!path.endsWith('_课件截图版.pdf') || pages!=slides.length || slides.isEmpty) return null;
  final directory=slides.first.path.split('/slides/');
  if(directory.length!=2 || !path.startsWith('${directory.first}/courseware/')) return null;
  int selected=1;
  for(var i=0;i<slides.length;i++){
    final s=slides[i];
    if(s.idx!=i+1 || !s.path.startsWith('${directory.first}/slides/')) return null;
    if(s.tSec*1000<=ms) selected=i+1;
  }
  return selected;
}

/// A paper viewport inside a canvas card. Its parent owns the frame and title bar.
class _CanvasPdf extends StatefulWidget {
  const _CanvasPdf({
    super.key,
    required this.owner,
    required this.card,
  });
  final StudyCanvasState owner;
  final StudyCard card;
  @override
  State<_CanvasPdf> createState() => _CanvasPdfState();
}

class _CanvasPdfState extends State<_CanvasPdf> {
  final _reader = GlobalKey<PDFDockState>();
  LecturePlayer? _linked;
  int? _pendingMs;
  bool _scheduled=false;
  void _scheduleFollow() {
    if(_pendingMs==null || _scheduled) return;
    _scheduled=true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled=false;
      if(!mounted || _pendingMs==null) return;
      final player=_linked;
      final reader=_reader.currentState;
      if(player==null || reader==null || player.slides.isEmpty || _doc==null) return;
      final ms=_pendingMs!;
      _pendingMs=null;
      final card=widget.card;
      if(!player.prefs.slideFollow || card.pageOnly || card.collapsed || reader.writing) return;
      final page=studySlidePage(card.originalPath,player.slides,_doc!.sizes.length,ms);
      if(page!=null) reader.jumpToPage(page);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }
  void _seek(){ _pendingMs=_linked?.positionMs; _scheduleFollow(); }
  void _bind(){
    final next=!widget.card.pageOnly && widget.card.originalPath.endsWith('_课件截图版.pdf') ? widget.owner.widget.host.player : null;
    if(identical(next,_linked)) return;
    _linked?.seekEvents.removeListener(_seek);
    _linked?.removeListener(_scheduleFollow);
    _linked=next;
    next?.seekEvents.addListener(_seek);
    next?.addListener(_scheduleFollow);
    _seek();
  }
  @override
  void initState(){super.initState();_bind();}
  @override
  void didUpdateWidget(_CanvasPdf old){super.didUpdateWidget(old);_bind();}
  @override
  void dispose(){
    _linked?.seekEvents.removeListener(_seek);
    _linked?.removeListener(_scheduleFollow);
    unawaited(_lease?.release());
    super.dispose();
  }
  late Future<DockPDF> _opening = _open();
  DockPDF? _doc;
  Future<bool> flush() async => await _reader.currentState?.flush() ?? true;

  StudyPaperLease? _lease;

  Future<DockPDF> _open() async {
    final lease = widget.owner._papers.acquire(widget.card);
    _lease = lease;
    try {
      return await lease.document;
    } catch (_) {
      await lease.release();
      rethrow;
    }
  }

  void _eraseLegacy(
    int page,
    List<Offset> trail,
    Size size,
    double radius,
    String mode,
  ) {
    widget.owner.document!.erasePDFInk(
      widget.card,
      page,
      _doc!.sizes[page - 1].aspectRatio,
      trail,
      size,
      radius,
      mode,
    );
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<DockPDF>(
    future: _opening,
    builder: (context, s) {
      if (s.hasError) {
        return Center(
          child: TextButton(
            onPressed: () {
              final opening = _open();
              setState(() {
                _opening = opening;
              });
            },
            child: Text('${s.error}\n${l10n.commonRetry}'),
          ),
        );
      }
      if (!s.hasData) return const Center(child: CircularProgressIndicator());
      _doc = s.data!;
      _scheduleFollow();
      return PDFDock(
        key: _reader,
        freezeScroll: widget.owner._contacts.pdfPinching,
        embedded: true,
        shapeAssist:
            widget.owner._palette.presets[widget.owner._palette.presetIndex].shapeAssist,
        pressureThreshold: widget.owner._palette.pressureEraser
            ? widget.owner._palette.pressureThreshold
            : null,
        canvasZoom: widget.owner.document!.zoom * widget.card.contentScale,
        pdf: s.data!,
        horizontal: widget.card.pdfPaged,
        firstPage: widget.card.page,
        singlePage: widget.card.pageOnly ? widget.card.page : null,
        allowMouseInk:
            widget.owner._palette.isInk ||
            widget.owner._palette.tool == StudyTool.eraser,
        erasing: widget.owner._palette.tool == StudyTool.eraser,
        inkColor: Color(widget.owner._palette.color)
            .withValues(alpha: widget.owner._palette.brush.opacity),
        penWidth: widget.owner._palette.penWidth,
        squareTip: widget.owner._palette.brush.squareTip,
        marker: widget.owner._palette.brush.family == 'highlighter',
        eraseMode: widget.owner._palette.eraserMode,
        eraseRadius: widget.owner._palette.eraserSize / (widget.owner.document!.zoom * widget.card.contentScale),
        onTool: (eraser) =>
            widget.owner._chooseTool(eraser ? StudyTool.eraser : StudyTool.pen),
        onEraseLegacy: _eraseLegacy,
        onPage: (page) {
          if (widget.card.pageOnly || widget.card.page == page) return;
          widget.card.page = page;
          widget.owner.document!.changed();
        },
        legacyInk: (page, size) {
          final card = widget.card, doc = widget.owner.document!;
          final strokes = doc.inkOnCard(card.id)
              .where(
                (s) =>
                    doc.visible(s.layer) &&
                    (s.page == page || (s.page == 0 && card.page == page)),
              )
              .toList();
          if (strokes.isEmpty) return null;
          return _LegacyPageInk(
            studyOriginalPaper(card, size.aspectRatio),
            strokes,
            card.rect.center,
            card.rotation + card.quarterTurns * math.pi / 2,
          );
        },
      );
    },
  );
}

class _LegacyPageInk extends CustomPainter {
  const _LegacyPageInk(this.paper, this.strokes, this.center, this.angle);
  final Offset center;
  final double angle;
  final Rect paper;
  final List<StudyStroke> strokes;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.scale(size.width / paper.width, size.height / paper.height);
    canvas.translate(center.dx - paper.left, center.dy - paper.top);
    canvas.rotate(-angle);
    canvas.translate(-center.dx, -center.dy);
    for (final stroke in strokes) {
      stroke.paint(canvas);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_LegacyPageInk old) =>
      paper != old.paper || center != old.center || angle != old.angle ||
      !listEquals(strokes, old.strokes);
}

extension _StudyPDFLayout on StudyCanvasState {
  Future<void> _setPDFView(StudyCard c, String view) async {
    if (_importing ||
        !await flush() ||
        !mounted ||
        !document!.cards.contains(c)) {
      return;
    }
    if (view == 'column') {
      await _expandPDFColumn(c);
      return;
    }
    try {
      if (c.pdfColumn.isNotEmpty) {
        document!.collapsePDFColumn(c.id);
      } else {
        document!.checkpoint();
      }
      c.pdfPaged = view == 'paged';
      if (c.collapsed) {
        c.collapsed = false;
        c.rect = Rect.fromLTWH(
          c.rect.left,
          c.rect.top,
          c.rect.width,
          math.max(240, c.expandedH),
        );
      }
      document!.changed();
      await flush();
    } catch (e) {
      if (mounted) _toast('$e');
    }
  }

  Future<void> _expandPDFColumn(StudyCard root) async {
    if (_importing) return;
    final d = document!;
    _update(() => _importing = true);
    try {
      d.beginPDFColumn(root);
      if (!await flush()) return;
      for (var page = 1; page <= root.pageCount; page++) {
        if (!mounted || !d.cards.contains(root) || root.pdfColumn != root.id) {
          return;
        }
        if (d.pdfPages(root.id).any((c) => c.page == page)) continue;
        _update(() => _status = '正在展开课件 $page / ${root.pageCount} 页');
        final data = await _papers.expandedPage(root, page, native: _inlinePDF);
        if (!mounted || !d.cards.contains(root) || root.pdfColumn != root.id) {
          return;
        }
        d.appendPDFPage(root, page, data);
        if (!await flush()) return;
      }
    } catch (e) {
      if (mounted) _toast(l10n.studyPageColumnInterrupted('$e'));
    } finally {
      if (mounted) {
        _update(() {
          _importing = false;
        });
      }
    }
  }

  Future<void> _collapsePDFColumn(String id) async {
    try {
      document!.collapsePDFColumn(id);
      await flush();
    } catch (e) {
      if (mounted) _toast('$e');
    }
  }
}
