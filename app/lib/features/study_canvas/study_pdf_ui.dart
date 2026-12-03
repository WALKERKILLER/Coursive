part of 'study_canvas.dart';

class _PDFBody extends StatefulWidget {
  const _PDFBody({required super.key, required this.owner, required this.card});
  final StudyCanvasState owner;
  final StudyCard card;
  @override
  State<_PDFBody> createState() => _PDFBodyState();
}

class _PDFBodyState extends State<_PDFBody> {
  bool busy = false;
  String? error;
  Future<void> page(int number) async {
    final doc = widget.owner.document!;
    final card = widget.card, source = card.source, previous = card.page;
    if (busy || number < 1 || number > card.pageCount) return;
    bool current() =>
        mounted &&
        widget.owner.document == doc &&
        doc.cards.contains(card) &&
        card.source == source &&
        card.page == previous;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final result = await widget.owner._readPaperPage(card, number);
      if (!current()) return;
      doc.checkpoint();
      card._renderedPage = result;
      doc.changed();
    } catch (e) {
      if (current()) setState(() => error = '$e');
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
                      child: Text(l10n.pdfCardReload),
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
                tooltip: l10n.pdfCardPrevious,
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
                tooltip: l10n.pdfCardNext,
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
  (String?, String?, String, String)? _openedMaterial;
  void _bind(){
    final canvas = widget.owner.widget, card = widget.card;
    final material = (canvas.pdfLibraryRoot, canvas.host.storageDirectory, card.source, card.title);
    if (_openedMaterial != material) {
      _openedMaterial = material;
      unawaited(_lease?.release());
      _doc = null;
      _opening = _open();
    }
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
  late Future<DockPDF> _opening;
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
      if (s.connectionState != ConnectionState.done) {
        return const Center(child: CircularProgressIndicator());
      }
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
      _doc = s.data!;
      _scheduleFollow();
      return PDFDock(
        key: _reader,
        freezeScroll: widget.owner._contacts.pdfPinching,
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
        inkColor: Color(widget.owner._palette.current.color)
            .withValues(alpha: widget.owner._palette.current.brush.opacity),
        penWidth: widget.owner._palette.current.width,
        squareTip: widget.owner._palette.current.brush.squareTip,
        marker: widget.owner._palette.current.brush.family == 'highlighter',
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
            StudyPDFPaper(card, size.aspectRatio).toPage,
            strokes,
          );
        },
      );
    },
  );
}

class _LegacyPageInk extends CustomPainter {
  const _LegacyPageInk(this.toPage, this.strokes);
  final Matrix4 toPage;
  final List<StudyStroke> strokes;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.scale(size.width, size.height);
    canvas.transform(toPage.storage);
    for (final stroke in strokes) {
      stroke.paint(canvas);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_LegacyPageInk old) =>
      toPage != old.toPage ||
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
        c.rect = expandedPDFFrame(c);
        c.collapsed = false;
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
        if (!mounted || document != d || !d.cards.contains(root) || root.pdfColumn != root.id) {
          return;
        }
        if (d.pdfPages(root.id).any((c) => c.page == page)) continue;
        _update(() => _status = l10n.studyExpandingPage(page, root.pageCount));
        final data = await _papers.expandedPage(root, page, native: _inlinePDF);
        if (!mounted || document != d || !d.cards.contains(root) || root.pdfColumn != root.id) {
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

typedef _PaperPage = ({int page, String path, String text, List<Map> boxes, double aspect});

extension on StudyCard {
  _PaperPage get _renderedPage =>
      (page: page, path: path, text: text, boxes: textBoxes, aspect: pageAspect);

  set _renderedPage(_PaperPage value) {
    page = value.page;
    path = value.path;
    text = value.text;
    textBoxes = value.boxes;
    pageAspect = value.aspect;
  }
}

extension _StudyPaperFocus on StudyCanvasState {
  Future<_PaperPage> _readPaperPage(StudyCard card, int number) async {
    final data = await _papers.page(card, number);
    return (
      page: number,
      path: data['file'] as String,
      text: data['text'] as String? ?? '',
      boxes: (data['boxes'] as List? ?? const []).cast<Map>(),
      aspect: (data['width'] as num) / (data['height'] as num),
    );
  }

  Widget _paperReader(StudyDocument d, StudyCard card, Widget body) {
    final paged = card.wholePdf;
    final native = paged && _inlinePDF;
    final page = paged ? math.max(1, card.page) : 1;
    final count = paged ? math.max(page, card.pageCount) : 1;

    final source = card.source;
    Future<_PaperPage> read(int number) =>
        _readPaperPage(card, card.pageOnly ? card.page : number);

    bool active() =>
        mounted &&
        document == d &&
        card.source == source &&
        d.cards.contains(card) &&
        _reader.current == card.id;

    return StudyPaperReader(
      key: ValueKey((card, source)),
      body: body,
      page: page,
      count: count,
      read: (number) async => (await read(number)).text,
      navigation: (query, first) async {
        if (native) {
          final state = _reader.pdfBodies[card.id]?.currentState;
          if (state == null) throw FormatException(l10n.pdfDockChanged);
          return (await state._opening).navigation(query, first);
        }
        if (query.isEmpty) return {'items': [], 'next': 0};
        final text = (await read(first)).text;
        final match = RegExp(
          RegExp.escape(query),
          caseSensitive: false,
        ).firstMatch(text);
        return {
          'items': [
            if (match != null)
              {
                'page': first,
                'title': text.substring(
                  math.max(0, match.start - 36),
                  math.min(text.length, match.end + 60),
                ),
              },
          ],
          'next': first < count ? first + 1 : 0,
        };
      },
      jump: (number) async {
        if (!active() || !paged) return;
        if (native) {
          final dock = _reader.pdfBodies[card.id]?.currentState?._reader.currentState;
          if (dock == null || !dock.jumpToPage(number)) {
            throw FormatException(l10n.pdfDockChanged);
          }
        } else {
          final data = await read(number);
          if (!active()) return;
          final moved = card.page != number;
          card._renderedPage = data;
          if (moved) d.changed();
          return;
        }
        if (card.page != number) {
          card.page = number;
          d.changed();
        }
      },
      useSelection: (number, range, quote, ask) async {
        if (quote.length > 1500) {
          throw FormatException(l10n.studyPaperExcerptLimit);
        }
        final actualPage = paged ? number : math.max(1, card.page);
        final query = <String, dynamic>{
          'objects': [card.id],
          'object_pages': {card.id: actualPage},
          'selection': {
            'object_id': card.id,
            'start': range.start,
            'end': range.end,
          },
        };
        final anchors = await _selectionSources(query);
        final a = anchors.singleOrNull;
        if (!active() ||
            !d.editable(card.layer) ||
            a == null ||
            a.objectId != card.id ||
            a.kind != 'pdf' ||
            a.page != actualPage ||
            a.start != range.start ||
            a.end != range.end ||
            a.quote != quote) {
          throw FormatException(l10n.studySelectionChanged);
        }
        if (ask) {
          await _startAside(beside: card, passageAnchor: a, sourceQuery: query);
          return;
        }
        if (d.cards.length >= 2000) throw FormatException(l10n.studyCardLimit);
        d.checkpoint();
        d.cards.add(
          StudyCard(
            id: studyId(),
            type: 'markdown',
            layer: card.layer,
            rect: _placeNear(card.visualBounds, const Size(360, 200)),
            title: l10n.studyExcerpt,
            text: quote,
            sources: [a],
          ),
        );
        d.changed();
      },
    );
  }
}
