part of 'study_document.dart';

class _PassageFrame {
  const _PassageFrame(this.shared, this.display, this.scale, this.turns, this.rotation, this.folded);
  final Rect shared, display;
  final double scale, rotation;
  final int turns;
  final bool folded;

  Size get layoutSize => (turns.isEven ? shared.size : shared.size.flipped) / scale;
}

/// The reading surface is independent of the on-disk object type and generation.
enum StudyCardFamily { note, paper, recording, image, group, liveCard, aside, file }

class StudyCard {
  StudyCard({
    required this.id,
    required this.type,
    required this.layer,
    required this.rect,
    this.widget,
    this.origin, this.commitId = '',
    this.headerTitle = '',
    this.title = '',
    String text = '',
    this.path = '',
    this.source = '',
    this.documentId = '',
    this.page = 0,
    this.pageCount = 0,
    this.pageAspect = .75,
    this.textBoxes = const [],
    this.generation = '',
    this.conversationId = '',
    this.sourceLectureId = '',
    this.originalPath = '',
    this.pdfColumn = '',
    this.pdfPaged = false,
    this.collapsed = false,
    this.positionLocked = false,
    this.expandedH = 0,
    this.quarterTurns = 0,
    this.rotation = 0,
    this.contentScale = 1,
    List<StudyBlock>? blocks,
    List<StudyAnchor>? sources,
    Map<String, String>? responses,
  }) : _storedText = text,
       responses = responses ?? {},
       blocks = blocks ?? [],
       sources = sources ?? [];
  final String id, type;
  final Map<String,dynamic>? widget, origin;
  final String commitId;
  String layer, title, headerTitle, path, source;
  String _storedText;
  String? _originalPreview;
  String get text => _originalPreview ?? _storedText;
  set text(String value) { _originalPreview = null; _storedText = value; }

  bool get needsOriginalPreview => generation == 'office-original' &&
      _storedText.isEmpty && _originalPreview == null;
  void showOriginalPreview(String body) {
    if (needsOriginalPreview) _originalPreview = body;
  }
  Rect rect;
  // The shared frame before a passage was fitted or folded on this device.
  // Dimensions are in card layout units so a group scale applies only once.
  _PassageFrame? _passageFrame;

  Rect _frameAtSize(Size size, Rect from) {
    final current = quarterTurns.isEven ? from.size : from.size.flipped;
    final next = size * contentScale;
    if (current == next) return from;
    final delta = Offset((next.width - current.width) / 2, (next.height - current.height) / 2);
    final angle = rotation + quarterTurns * math.pi / 2;
    final shift = Offset(delta.dx * math.cos(angle) - delta.dy * math.sin(angle),
        delta.dx * math.sin(angle) + delta.dy * math.cos(angle));
    return Rect.fromCenter(center: from.center + shift,
        width: quarterTurns.isEven ? next.width : next.height,
        height: quarterTurns.isEven ? next.height : next.width);
  }

  Rect get _sharedFrame {
    final base = _passageFrame;
    if (base == null) return rect;
    if (contentScale == base.scale && rotation == base.rotation && quarterTurns == base.turns &&
        rect.size == base.display.size) {
      // Avoid round-tripping an unchanged position through trigonometry on save.
      return base.shared.shift(rect.topLeft - base.display.topLeft);
    }
    return _frameAtSize(base.layoutSize, rect);
  }

  Size get passageOpenSize {
    final base = _passageFrame;
    final size = base?.layoutSize ?? contentRect.size / contentScale;
    if (!(base?.folded ?? collapsed)) return size;
    return Size(size.width, expandedH > 0 ? expandedH / contentScale : (passageAside ? 160 : 120));
  }

  void displayPassage(Size size, {required bool folded}) {
    final shared = _sharedFrame, sharedFold = _passageFrame?.folded ?? collapsed;
    rect = _frameAtSize(size, shared);
    _passageFrame = _PassageFrame(shared, rect, contentScale, quarterTurns, rotation, sharedFold);
    collapsed = folded;
  }

  void resizePassageFrom(StudyCard original) {
    _passageFrame = original._passageFrame;
    final base = _passageFrame;
    if (base == null) return;
    final before = original.contentRect.size / original.contentScale;
    final after = contentRect.size / contentScale;
    if (before == after) return;
    if (!collapsed && (after.height - before.height).abs() > .5) {
      // An explicit vertical resize sets the user's preferred open height.
      _passageFrame = null;
    } else {
      final size = Size(
        math.max(24, base.layoutSize.width + after.width - before.width),
        math.max(24, base.layoutSize.height + after.height - before.height),
      );
      _passageFrame = _PassageFrame(_frameAtSize(size, rect), rect, contentScale, quarterTurns, rotation, base.folded);
    }
  }
  String documentId, generation, conversationId, sourceLectureId, originalPath;
  String pdfColumn;
  bool pdfPaged;
  bool collapsed;
  bool positionLocked;
  double expandedH;
  int page, pageCount, quarterTurns;
  double rotation, contentScale;
  double pageAspect;
  Offset mapWorld(Offset world, double angle) {
    final v = world - rect.center;
    return rect.center +
        Offset(
          v.dx * math.cos(angle) - v.dy * math.sin(angle),
          v.dx * math.sin(angle) + v.dy * math.cos(angle),
        );
  }

  List<Offset> get corners => [
    for (final p in [
      rect.topLeft,
      rect.topRight,
      rect.bottomRight,
      rect.bottomLeft,
    ])
      mapWorld(p, rotation),
  ];
  Rect get visualBounds {
    if (rotation == 0) return rect;
    final points = corners;
    return points
        .skip(1)
        .fold(
          Rect.fromPoints(points.first, points.first),
          (r, p) => r.expandToInclude(Rect.fromPoints(p, p)),
        );
  }

  /// Contact with the boundary counts, including the lasso's closing segment.
  bool touchesLasso(List<Offset> polygon, Path loop, Rect bounds) {
    if (polygon.length < 3) return false;
    const tolerance = 1e-7;
    if (!visualBounds.inflate(tolerance).overlaps(bounds)) return false;
    final frame = corners;
    if (groupFrame) return frame.every(loop.contains);
    if (loop.contains(frame.first) || containsWorld(polygon.first)) return true;
    for (var i = 0; i < polygon.length; i++) {
      final a = polygon[i], b = polygon[(i + 1) % polygon.length];
      for (var j = 0; j < frame.length; j++) {
        if (_segmentsNear(a, b, frame[j], frame[(j + 1) % frame.length], tolerance)) {
          return true;
        }
      }
    }
    return false;
  }

  Rect get contentRect => quarterTurns.isEven
      ? rect
      : Rect.fromCenter(
          center: rect.center,
          width: rect.height,
          height: rect.width,
        );
  Offset contentPoint(Offset p) =>
      mapWorld(p, -rotation - quarterTurns * math.pi / 2);
  bool containsWorld(Offset p) => rect.contains(mapWorld(p, -rotation));
  List<Map> textBoxes;
  List<StudyBlock> blocks;
  List<StudyAnchor> sources;
  Map<String, String> responses;
  bool get groupFrame => type == 'text' && generation == 'group-frame';
  bool get fileCard => type == 'text' && generation == 'file-original';
  StudyCardFamily get family => switch (type) {
    'text' when groupFrame => StudyCardFamily.group,
    'text' when fileCard => StudyCardFamily.file,
    'text' when officeOriginal && const {'.ppt', '.pptx'}.any(source.toLowerCase().endsWith) => StudyCardFamily.paper,
    'text' || 'note' || 'explanation' || 'knowledge' || 'practice' =>
      StudyCardFamily.note,
    'pdfdoc' || 'pdf' => StudyCardFamily.paper,
    'video' => StudyCardFamily.recording,
    'image' => StudyCardFamily.image,
    'conversation' => StudyCardFamily.aside,
    'widget' => StudyCardFamily.liveCard,
    _ => StudyCardFamily.file,
  };

  bool get lessonNote => type == 'text' && generation == 'lesson-note' && RegExp(r'^lesson-[0-9a-f]{32}$').hasMatch(documentId);
  bool get externalNote => lessonNote || linkedNote;
  bool get linkedNote => type == 'text' && generation == 'linked-note' && documentId.isNotEmpty;
  bool get officeOriginal => type == 'text' &&
      (generation == 'office-original' || generation == 'office-edited');
  bool get markdownReader =>
      type == 'text' &&
      (externalNote || officeOriginal || generation == 'markdown' || pinnedAnswer || generation == 'lecture-reference' ||
          source.toLowerCase().endsWith('.md') ||
          source.toLowerCase().endsWith('.markdown'));
  bool get passageAside => type == 'conversation' && generation == 'markdown-aside';
  bool get passageNote => type == 'text' && generation == 'markdown-annotation';
  bool get passageLinked => passageAside || passageNote;
  bool get onCanvas => type != 'conversation' || passageAside;
  bool get courseStream => type == 'video' && sourceLectureId.isNotEmpty && path.isEmpty && originalPath.isEmpty;
  bool get duplicable => type != 'conversation';
  bool get readerCard => generated || markdownReader;
  bool get readingSurface =>
      readerCard || passageAside || type == 'text' || type == 'pdf' || type == 'pdfdoc';
  bool get pinnedAnswer =>
      (type == 'text' || type == 'practice') &&
      generation.startsWith('canvas-turn:');
  bool get handout => type == 'practice' && pinnedAnswer;
  bool get generated =>
      const {'note', 'explanation', 'knowledge', 'practice'}.contains(type);
  String get contentStamp => jsonEncode({
    "type": type,
    "text": text,
    "path": path,
    "source": source,
    "page": page,
    "blocks": blocks.map((b) => b.json()).toList(),
    "responses": responses,
  });
  String get contentText {
    final value = generated ? blocks.map((b) => b.plainText).join('\n') : text;
    final keys = responses.keys.toList()..sort();
    return responses.isEmpty
        ? value
        : '$value\n用户作答\n${keys.map((k) => '$k: ${responses[k]}').join('\n')}';
  }

  factory StudyCard.fromJson(Map m) => StudyCard(
    id: '${m['id']}',
    type: '${m['type']}',
    layer: '${m['layer']}',
    rect: Rect.fromLTWH(
      _n(m['x']),
      _n(m['y']),
      _n(m['w'], 600),
      _n(m['h'], 440),
    ),
    origin: (m['origin'] as Map?)?.cast<String,dynamic>(), commitId:m['commit_id'] as String? ?? '',
    widget: (m['widget'] as Map?)?.cast<String,dynamic>(),
    headerTitle: '${m['header_title'] ?? ''}',
    title: '${m['title'] ?? ''}',
    text: '${m['text'] ?? ''}',
    path: '${m['path'] ?? ''}',
    source: '${m['source'] ?? ''}',
    documentId: '${m['document_id'] ?? m['source'] ?? ''}',
    page: (m['page'] as num? ?? 0).toInt(),
    pageCount: (m['page_count'] as num? ?? 0).toInt(),
    pageAspect: _n(m['page_aspect'], .75),
    textBoxes: (m['text_boxes'] as List? ?? []).cast<Map>(),
    generation: '${m['generation'] ?? ''}',
    conversationId: '${m['conversation_id'] ?? ''}',
    sourceLectureId: '${m['source_lecture_id'] ?? ''}',
    originalPath: '${m['original_path'] ?? ''}',
    pdfColumn: '${m['pdf_column'] ?? ''}',
    pdfPaged: m['pdf_paged'] == true,
    collapsed: m['collapsed'] == true,
    positionLocked: m['position_locked'] == true,
    expandedH: _n(m['expanded_h']),
    rotation: _n(m['rotation']),
    contentScale: _n(m['content_scale'], 1),
    quarterTurns: (m['quarter_turns'] as num? ?? 0).toInt(),
    responses: Map<String, String>.from(m['responses'] as Map? ?? {}),
    blocks: [
      for (final b in m['blocks'] as List? ?? []) StudyBlock.fromJson(b as Map),
    ],
    sources: [
      for (final a in m['sources'] as List? ?? [])
        StudyAnchor.fromJson(a as Map),
    ],
  );
  StudyCard copy() => StudyCard(
    id: id,
    type: type,
    layer: layer,
    rect: rect,
    origin: origin == null ? null : Map.of(origin!),commitId:commitId,
    widget: widget == null ? null : jsonDecode(jsonEncode(widget)) as Map<String,dynamic>,
    headerTitle: headerTitle,
    title: title,
    text: _storedText,
    path: path,
    source: source,
    documentId: documentId,
    page: page,
    pageCount: pageCount,
    pageAspect: pageAspect,
    textBoxes: textBoxes,
    generation: generation,
    conversationId: conversationId,
    sourceLectureId: sourceLectureId,
    originalPath: originalPath,
    pdfColumn: pdfColumn,
    pdfPaged: pdfPaged,
    collapsed: collapsed,
    positionLocked: positionLocked,
    expandedH: expandedH,
    quarterTurns: quarterTurns,
    rotation: rotation,
    contentScale: contentScale,
    blocks: [for (final block in blocks) block.copy()],
    sources: List.of(sources),
    responses: Map.of(responses),
  ).._passageFrame = _passageFrame
   .._originalPreview = _originalPreview;
  Map<String, dynamic> json() {
    final base = _passageFrame;
    final frame = _sharedFrame;
    return {
    'id': id,
    'type': type,
    if (widget != null) 'widget': widget,
    if (origin != null) 'origin':origin,
    if (commitId.isNotEmpty) 'commit_id':commitId,
    'layer': layer,
    'x': frame.left,
    'y': frame.top,
    'w': frame.width,
    'h': frame.height,
    if (headerTitle.isNotEmpty) 'header_title': headerTitle,
    'title': title,
    'text': linkedNote ? '' : _storedText,
    'path': path,
    'source': source,
    'document_id': documentId,
    'page': page,
    'page_count': pageCount,
    'page_aspect': pageAspect,
    'text_boxes': textBoxes,
    'generation': generation,
    'conversation_id': conversationId,
    'source_lecture_id': sourceLectureId,
    'original_path': originalPath,
    if (pdfColumn.isNotEmpty) 'pdf_column': pdfColumn,
    if (pdfPaged) 'pdf_paged': true,
    'collapsed': base?.folded ?? collapsed,
    if (positionLocked) 'position_locked': true,
    'expanded_h': expandedH,
    if (rotation != 0) 'rotation': rotation,
    if (contentScale != 1) 'content_scale': contentScale,
    if (quarterTurns != 0) 'quarter_turns': quarterTurns,
    'responses': responses,
    'blocks': blocks.map((b) => b.json()).toList(),
    'sources': sources.map((a) => a.json()).toList(),
    };
  }
}
