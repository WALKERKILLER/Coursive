import 'dart:collection';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart' show HSLColor;

import '../../l10n/l10n.dart';
import '../../core/ink_erase.dart';
import 'study_content.dart';
import 'study_brush.dart';
import 'study_plugin_objects.dart';
export 'study_content.dart';
export 'study_brush.dart';
export 'study_plugin_objects.dart';

part 'study_card.dart';
part 'study_stroke.dart';
part 'study_stroke_index.dart';
part 'study_group_geometry.dart';

/// Stable UTF-8 fingerprint used to relocate text selections after edits.
String studyTextFingerprint(String body) {
  var h = BigInt.parse('cbf29ce484222325', radix: 16);
  final prime = BigInt.parse('100000001b3', radix: 16);
  final mask = (BigInt.one << 64) - BigInt.one;
  for (final b in utf8.encode(body)) {
    h = ((h ^ BigInt.from(b)) * prime) & mask;
  }
  return h.toRadixString(16).padLeft(16, '0');
}

String studyId() =>
    '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}-${_nextId++}';
int _nextId = 0;
double _n(dynamic v, [double fallback = 0]) =>
    v is num && v.isFinite ? v.toDouble() : fallback;

class StudyLayer {
  StudyLayer(this.id, this.name, {this.visible = true, this.locked = false});
  final String id;
  String name;
  bool visible, locked;
  StudyLayer copy() => StudyLayer(id, name, visible: visible, locked: locked);
  Map<String, dynamic> json() => {
    'id': id,
    'name': name,
    'visible': visible,
    'locked': locked,
  };
}

/// Exact shared coordinates plus the device projection at the time it was fitted.
class _StudySnapshot {
  _StudySnapshot(StudyDocument d)
    : appliedRuns = Set.of(d.appliedRuns),
      layers = d.layers.map((a) => a.copy()).toList(),
      cards = d.cards.map((a) => a.copy()).toList(),
      connections = [
        for (final link in d.connections)
          link.copy(),
      ],
      strokes = d._ink.snapshot(),
      pluginObjects = List.of(d.pluginObjects);
  final Set<String> appliedRuns;
  final List<StudyLayer> layers;
  final List<StudyCard> cards;
  final List<StudyStroke> strokes;
  final List<StudyConnection> connections;
  final List<StudyPluginObject> pluginObjects;
}

class StudyDocument extends ChangeNotifier {
  static const currentFormatVersion = 9;
  static const _positionLockFormat = 8;
  int revision = 0, edit = 0, formatVersion = 3;

  /// The plugin-object revision a plugin batch is checked against. It moves on
  /// every change to [pluginObjects], undo and redo included, and is not saved.
  int pluginRevision = 0;
  String baseHash = "";
  Set<String> appliedRuns = {};
  Offset camera = const Offset(40, 70);
  double zoom = .75;
  String activeLayer = 'main';
  List<StudyLayer> layers = [StudyLayer('main', l10n.studyDefaultLayer)];
  List<StudyCard> cards = [];
  _IndexedStrokes _ink = _IndexedStrokes(const []);
  List<StudyStroke> get strokes => _ink;
  set strokes(List<StudyStroke> value) => _ink = _IndexedStrokes(value);
  Rect? linkedInkBounds(Iterable<String> ids, {Rect? region}) {
    Rect? bounds;
    for (final id in ids) {
      final stroke = _ink.byId(id);
      if (stroke == null || !visible(stroke.layer)) return null;
      bounds = bounds?.expandToInclude(stroke.bounds) ?? stroke.bounds;
    }
    if (bounds == null || region == null) return bounds;
    return Rect.fromLTWH(
      bounds.left + region.left * bounds.width,
      bounds.top + region.top * bounds.height,
      region.width * bounds.width,
      region.height * bounds.height,
    ).intersect(bounds);
  }

  int get inkPointCount => _ink.pointCount;
  Iterable<StudyStroke> inkIn(Rect area) =>
      _ink.intersecting(area).map((i) => _ink[i]);
  Iterable<StudyStroke> inkOnCard(String id) => _ink.anchored(id);
  List<StudyConnection> connections = [];

  /// Persistent plugin output (`pluginfabric.CanvasObject`), saved as
  /// `plugin_objects` in format 5. The canvas draws them and never hit-tests
  /// them, so they cannot take a stroke or a selection.
  List<StudyPluginObject> pluginObjects = [];
  final _undo = <_StudySnapshot>[], _redo = <_StudySnapshot>[];
  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;
  bool visible(String id) => layers.any((a) => a.id == id && a.visible);
  bool strokeVisible(StudyStroke s) {
    if (!visible(s.layer)) return false;
    if (s.anchor.isEmpty) return true;
    final card = cards.where((c) => c.id == s.anchor).firstOrNull;
    return card == null ||
        (!card.collapsed && (s.page == 0 || card.page == s.page));
  }

  bool editable(String id) =>
      layers.any((a) => a.id == id && a.visible && !a.locked);
  bool canTransformCard(StudyCard card) =>
      !card.positionLocked &&
      editable(card.layer) &&
      (!layers.any((l) => l.locked) ||
          !inkOnCard(card.id).any(
            (s) => layers.any((l) => l.id == s.layer && l.locked),
          ));
  bool canRemoveCard(StudyCard card) {
    bool removable(StudyCard c) => canTransformCard(c) &&
        inkOnCard(c.id).every((stroke) => editable(stroke.layer));
    return removable(card) && (card.pdfColumn != card.id ||
        cards.where((c) => c.pdfColumn == card.id).every(removable));
  }

  factory StudyDocument.fromJson(Map m) {
    final version = m['version'];
    if (version is! int || version < 1 || version > currentFormatVersion) {
      throw FormatException(l10n.studyUnknownVersion);
    }
    final d = StudyDocument();
    d.formatVersion = math.max(3, version);
    d.revision = (m['revision'] as num).toInt();
    d.baseHash = m['base_hash'] as String? ?? '';
    d.appliedRuns = (m['applied_runs'] as List? ?? []).cast<String>().toSet();
    final c = m['camera'] as Map;
    d.camera = Offset(_n(c['x']), _n(c['y']));
    d.zoom = _n(c['z'], 1).clamp(.05, 8);
    d.layers = [
      for (final a in m['layers'] as List)
        StudyLayer(
          '${a['id']}',
          '${a['name']}',
          visible: a['visible'] == true,
          locked: a['locked'] == true,
        ),
    ];
    d.activeLayer = d.layers.first.id;
    d.cards = [
      for (final a in m['objects'] as List) StudyCard.fromJson(a as Map),
    ];
    d.connections = [
      for (final a in m['connections'] as List? ?? [])
        StudyConnection.fromJson(a as Map),
    ];
    // Older files may contain long strokes; normalize their render/erase work into bounded chunks.
    d.strokes = [
      for (final a in m['strokes'] as List)
        ...chunks(StudyStroke.fromJson(a as Map)),
    ];
    d.pluginObjects = [
      for (final a in m['plugin_objects'] as List? ?? [])
        StudyPluginObject.fromJson(a),
    ];
    // A candidate wrote position locks before assigning them a format.
    if (d.cards.any((card) => card.positionLocked)) {
      d.formatVersion = math.max(d.formatVersion, _positionLockFormat);
    }
    return d;
  }
  StudyDocument();
  Map<String, dynamic> json() => {
    'version': math.max(
      formatVersion,
      cards.any((c) => c.widget != null) ? 9 : cards.any((c) => c.positionLocked)
          ? _positionLockFormat
          : cards.any((c) => c.contentScale != 1)
          ? 7
          : cards.any(
              (c) =>
                  c.rotation != 0 || (c.quarterTurns != 0 && c.type != 'image'),
            )
          ? 6
          : pluginObjects.isNotEmpty
          ? 5
          : cards.any((c) => c.quarterTurns != 0)
          ? 4
          : 3,
    ),
    'revision': revision,
    if (baseHash.isNotEmpty) 'base_hash': baseHash,
    'applied_runs': appliedRuns.toList(),
    'camera': {'x': camera.dx, 'y': camera.dy, 'z': zoom},
    'layers': layers.map((a) => a.json()).toList(),
    'objects': cards.map((a) => a.json()).toList(),
    'strokes': strokes.map((a) => a.json()).toList(),
    'connections': connections.map((a) => a.json()).toList(),
    if (pluginObjects.isNotEmpty)
      'plugin_objects': pluginObjects.map((a) => a.json()).toList(),
  };
  static List<StudyStroke> chunks(StudyStroke s) {
    // A translucent gesture must composite once, including after reopening.
    if (s.tool == 'highlighter' || s.points.length <= 65) return [s];
    return [
      for (var i = 0; i < s.points.length - 1; i += 64)
        StudyStroke(
          id: '${s.id}-$i',
          layer: s.layer,
          points: s.points.sublist(i, math.min(i + 65, s.points.length)),
          color: s.color,
          width: s.width,
          tool: s.tool,
          anchor: s.anchor,
          page: s.page,
          gesture: s.gesture,
          brush: s.brush,
        ),
    ];
  }

  void checkpoint() {
    _undo.add(_StudySnapshot(this));
    if (_undo.length > 40) _undo.removeAt(0);
    _redo.clear();
  }

  void changed() {
    edit++;
    notifyListeners();
  }

  void _restore(_StudySnapshot s) {
    appliedRuns = Set.of(s.appliedRuns);
    layers = s.layers.map((a) => a.copy()).toList();
    cards = s.cards.map((a) => a.copy()).toList();
    strokes = s.strokes;
    connections = [
      for (final link in s.connections)
        link.copy(),
    ];
    if (s.pluginObjects.length != pluginObjects.length ||
        Iterable.generate(pluginObjects.length)
            .any((i) => !identical(s.pluginObjects[i], pluginObjects[i]))) {
      pluginRevision++;
    }
    pluginObjects = List.of(s.pluginObjects);
    if (!layers.any((a) => a.id == activeLayer)) activeLayer = layers.first.id;
    changed();
  }

  void undo() {
    if (!canUndo) return;
    _redo.add(_StudySnapshot(this));
    _restore(_undo.removeLast());
  }

  void redo() {
    if (!canRedo) return;
    _undo.add(_StudySnapshot(this));
    _restore(_redo.removeLast());
  }

  void addStroke(StudyStroke s) {
    if (s.points.isEmpty) return;
    checkpoint();
    strokes.addAll(chunks(s));
    changed();
  }

  /// Checks a plugin's `CanvasBatch` against the current objects and
  /// [pluginRevision] without changing anything; see [commitPluginBatch].
  StudyPluginBatch checkPluginBatch(String pluginId, Object? raw) {
    final batch = StudyPluginBatch.check(
      pluginId,
      raw,
      {for (final o in pluginObjects) o.id: o},
      pluginRevision,
      taken: (id) => cards.any((c) => c.id == id),
    );
    if (cards.length +
            pluginObjects.length +
            batch.created.length -
            batch.deleted.length >
        2000) {
      throw const FormatException('画布对象数量超过限制');
    }
    return batch;
  }

  /// Commits a checked batch as one undo entry. A batch checked before
  /// another change to the plugin objects is refused whole.
  void commitPluginBatch(StudyPluginBatch batch) {
    if (batch.revision != pluginRevision) {
      throw const FormatException('画布已改变，请重新读取后再试');
    }
    final updated = {for (final o in batch.updated) o.id: o};
    final deleted = {for (final o in batch.deleted) o.id};
    checkpoint();
    pluginObjects = [
      for (final o in pluginObjects)
        if (!deleted.contains(o.id)) updated[o.id] ?? o,
      ...batch.created,
    ];
    connections.removeWhere(
      (c) => deleted.contains(c.from) || deleted.contains(c.to),
    );
    pluginRevision++;
    changed();
  }

  /// Removes one plugin object at the user's request, as one undo entry.
  void removePluginObject(String id) {
    if (!pluginObjects.any((o) => o.id == id)) return;
    checkpoint();
    pluginObjects = [
      for (final o in pluginObjects)
        if (o.id != id) o,
    ];
    connections.removeWhere((c) => c.from == id || c.to == id);
    pluginRevision++;
    changed();
  }

  /// Validate every staged operation before creating one undo entry.
  List<String> applyAgentBatch(
    Map result,
    int expectedEdit,
    Rect viewport, {
    bool allowUpdates = false,
    Map<String, String>? expectedContents,
  }) {
    if (appliedRuns.contains('${result['id']}')) return [];
    if (expectedContents != null) {
      for (final entry in expectedContents.entries) {
        if (entry.key.startsWith('ink/')) {
          final stroke = strokes
              .where((s) => s.id == entry.key.substring(4))
              .firstOrNull;
          if (stroke == null || jsonEncode(stroke.json()) != entry.value) {
            throw const FormatException('引用的笔迹已改变，请重新生成');
          }
          continue;
        }
        final card = cards.where((c) => c.id == entry.key).firstOrNull;
        if (card == null || card.contentStamp != entry.value) {
          throw const FormatException("引用资料或待修改内容已改变，请重新生成");
        }
      }
    }
    if (expectedContents == null && edit != expectedEdit) {
      throw const FormatException('画布在生成期间已改变，请重新生成以免覆盖你的编辑');
    }
    if (!editable(activeLayer)) throw const FormatException('请先选择可编辑图层');
    final ops = result['operations'] as List;
    if (ops.length > 20) throw const FormatException('单次最多 20 个画布操作');
    final anchors = {
      for (final a in result['sources'] as List)
        '${a['id']}': StudyAnchor.fromJson(a as Map),
    };
    final allowedEdits = (result['editable_ids'] as List? ?? [])
        .cast<String>()
        .toSet();
    final next = cards.map((c) => c.copy()).toList();
    final links = connections
        .map((c) => StudyConnection.fromJson(c.json()))
        .toList();
    final created = <String>[];
    List<StudyAnchor> citations(Map op) => [
      for (final id in op['source_ids'] as List? ?? [])
        anchors['$id'] ?? (throw const FormatException('生成物引用了本次没有提供的来源')),
    ];
    List<StudyBlock> blocks(Map op) {
      final values = op['blocks'] as List? ?? [];
      if (values.isEmpty || values.length > 32) {
        throw const FormatException('卡片内容结构无效');
      }
      final out = [for (final v in values) StudyBlock.fromJson(v as Map)];
      for (final b in out) {
        if (!const {
              'heading',
              'paragraph',
              'list',
              'steps',
              'table',
              'code',
              'math',
              'exercise',
            }.contains(b.type) ||
            b.plainText.length > 12000 ||
            b.items.length > 30 ||
            b.rows.length > 30 ||
            b.columns.length > 8 ||
            (b.type == 'table' &&
                (b.columns.isEmpty ||
                    b.rows.any((r) => r.length != b.columns.length)))) {
          throw const FormatException('卡片内容超过限制或结构无效');
        }
      }
      return out;
    }

    Rect place() {
      for (var i = 0; i < 150; i++) {
        final p =
            viewport.topLeft +
            Offset(30 + (i % 3) * 560.0, 30 + (i ~/ 3) * 480.0);
        final r = Rect.fromLTWH(p.dx, p.dy, 520, 440);
        if (!next.any(
          (c) => visible(c.layer) && c.rect.inflate(16).overlaps(r),
        )) {
          return r;
        }
      }
      throw const FormatException('附近空间不足，请移动到画布空白处重试');
    }

    for (final raw in ops) {
      final op = raw as Map, kind = op['op'];
      if (kind == 'create') {
        final id = '${op['id']}',
            title = '${op['title']}',
            type = '${op['kind']}';
        if (next.any((c) => c.id == id) ||
            !const {
              'note',
              'explanation',
              'knowledge',
              'practice',
            }.contains(type) ||
            title.length > 240) {
          throw const FormatException('生成卡片标识或类型无效');
        }
        next.add(
          StudyCard(
            id: id,
            type: type,
            layer: activeLayer,
            rect: place(),
            title: title,
            blocks: blocks(op),
            sources: citations(op),
            generation: '${result['id']}',
          ),
        );
        created.add(id);
      } else if (kind == 'update') {
        if (!allowUpdates) throw const FormatException('修改已有卡片前需要确认预览');
        final c = next.where((c) => c.id == op['object_id']).firstOrNull;
        if (c == null ||
            !c.generated ||
            !editable(c.layer) ||
            !allowedEdits.contains(c.id)) {
          throw const FormatException('只能修改本次选中的可编辑知识卡片');
        }
        final title = '${op['title']}';
        if (title.length > 240) throw const FormatException('标题过长');
        final cited = citations(op)
            .expand((a) => a.objectId == c.id ? c.sources : [a])
            .toList();
        c
          ..title = title
          ..blocks = blocks(op)
          ..responses = {}
          ..sources = cited;
      } else if (kind == 'connect') {
        final from = '${op['from']}',
            to = '${op['to']}',
            label = '${op['label']}';
        if (from == to ||
            !next.any((c) => c.id == from && editable(c.layer)) ||
            !next.any((c) => c.id == to && editable(c.layer)) ||
            label.length > 240) {
          throw const FormatException('关联对象或标签无效');
        }
        links.add(StudyConnection('${op['id']}', from, to, label));
      } else if (kind != 'focus') {
        throw const FormatException('未知画布操作');
      }
    }
    if (next.length > 2000 || links.length > 4000) {
      throw const FormatException('画布对象数量超过限制');
    }
    if (ops.any((o) => o['op'] != 'focus')) {
      checkpoint();
      appliedRuns.add('${result['id']}');
      if (appliedRuns.length > 256) appliedRuns.remove(appliedRuns.first);
      cards = next;
      connections = links;
      changed();
    }
    return created;
  }

  void transformCards(Set<String> ids, Rect from, Rect to) {
    final movable = cards
        .where((c) => ids.contains(c.id) && canTransformCard(c))
        .map((c) => c.id)
        .toSet();
    final sx = to.width / from.width, sy = to.height / from.height;
    Offset move(Offset p) => Offset(
      to.left + (p.dx - from.left) * sx,
      to.top + (p.dy - from.top) * sy,
    );
    for (final c in cards.where((a) => movable.contains(a.id))) {
      final tl = move(c.rect.topLeft), br = move(c.rect.bottomRight);
      c.rect = Rect.fromPoints(tl, br);
    }
    strokes = [
      for (final s in strokes)
        if (movable.contains(s.anchor))
          StudyStroke(
            id: s.id,
            layer: s.layer,
            points: [for (final p in s.points) InkPoint(move(p.p), p.pressure)],
            color: s.color,
            width: s.width * math.sqrt(sx * sy),
            tool: s.tool,
            anchor: s.anchor,
            page: s.page,
            gesture: s.gesture,
            brush: s.brush,
          )
        else
          s,
    ];
    changed();
  }

  /// Cards and attached ink share the selection pivot. A locked member blocks the group.
  bool canRotateSelection(Set<String> cardsIds, Set<String> inkIds) {
    final selected = cards.where((c) => cardsIds.contains(c.id)).toList();
    return (selected.isNotEmpty || inkIds.isNotEmpty) &&
        selected.every(
          (card) =>
              canTransformCard(card) &&
              (!layers.any((layer) => !layer.visible) ||
                  inkOnCard(card.id).every((stroke) => editable(stroke.layer))),
        ) &&
        (inkIds.isEmpty ||
            !layers.any((layer) => layer.locked || !layer.visible) ||
            strokes
                .where((stroke) => inkIds.contains(stroke.id))
                .every((stroke) => editable(stroke.layer)));
  }

  void rotateSelection(
    Set<String> cardIds,
    Set<String> inkIds,
    Offset pivot, {
    double? radians,
    bool recordUndo = true,
  }) {
    if (!canRotateSelection(cardIds, inkIds)) return;
    final quarter = radians == null;
    final angle = radians ?? math.pi / 2;
    if (!angle.isFinite || angle == 0) return;
    final cs = math.cos(angle), sn = math.sin(angle);
    Offset turn(Offset p) {
      final v = p - pivot;
      return pivot +
          (quarter
              ? Offset(-v.dy, v.dx)
              : Offset(cs * v.dx - sn * v.dy, sn * v.dx + cs * v.dy));
    }

    if (recordUndo) checkpoint();
    for (final c in cards.where((c) => cardIds.contains(c.id))) {
      c.rect = Rect.fromCenter(
        center: turn(c.rect.center),
        width: quarter ? c.rect.height : c.rect.width,
        height: quarter ? c.rect.width : c.rect.height,
      );
      if (quarter) {
        c.quarterTurns = (c.quarterTurns + 1) % 4;
      } else {
        c.rotation = math.atan2(
          math.sin(c.rotation + angle),
          math.cos(c.rotation + angle),
        );
      }
      formatVersion = math.max(
        formatVersion,
        quarter && c.type == 'image' ? 4 : 6,
      );
    }
    strokes = [
      for (final s in strokes)
        if (inkIds.contains(s.id) || cardIds.contains(s.anchor))
          StudyStroke(
            id: s.id,
            layer: s.layer,
            anchor: s.anchor,
            page: s.page,
            gesture: s.gesture,
            tool: s.tool,
            brush: s.brush,
            color: s.color,
            width: s.width,
            points: [for (final p in s.points) InkPoint(turn(p.p), p.pressure)],
          )
        else
          s,
    ];
    changed();
  }

  bool erase(Offset a, Offset b, double radius) {
    final hit = Rect.fromPoints(a, b).inflate(radius);
    final replacements = <(int, List<StudyStroke>)>[];
    for (final i in _ink.intersecting(hit)) {
      final s = strokes[i];
      if (!editable(s.layer) || !strokeVisible(s)) continue;
      final eraser = InkEraser(
        [a, b],
        const Size(1, 1),
        radius + s.width / 2,
        'partial',
      );
      final fragments = eraser.clipSamples(
        s.points,
        position: (sample) => sample.p,
        interpolate: InkPoint.lerp,
        bounds: s.bounds,
      );
      if (fragments.length == 1 && identical(fragments.first, s.points)) {
        continue;
      }
      replacements.add((i, [
        for (final fragment in fragments)
          StudyStroke(
            id: studyId(),
            layer: s.layer,
            points: fragment,
            color: s.color,
            width: s.width,
            tool: s.tool,
            anchor: s.anchor,
            page: s.page,
            gesture: s.gesture,
            brush: s.brush,
          ),
      ]));
    }
    if (replacements.isEmpty) return false;
    // Splits stay at their original paint position.
    if (replacements.length == 1) {
      final (i, pieces) = replacements.single;
      _ink.replaceRange(i, i + 1, pieces);
    } else {
      // A sweep through stacked ink can replace many strokes at once.
      final next = <StudyStroke>[];
      var start = 0;
      for (final (i, pieces) in replacements) {
        next.addAll(strokes.getRange(start, i));
        next.addAll(pieces);
        start = i + 1;
      }
      next.addAll(strokes.getRange(start, strokes.length));
      strokes = next;
    }
    changed();
    return true;
  }

  bool eraseWhole(Offset a, Offset b, double radius) {
    final hit = Rect.fromPoints(a, b).inflate(radius), gestures = <String>{};
    for (final s in inkIn(hit)) {
      if (!editable(s.layer) || !strokeVisible(s)) {
        continue;
      }
      if (s.points.length == 1 &&
          _distanceToSegment(s.points.first.p, a, b) <= radius + s.width / 2) {
        gestures.add(s.gesture);
      }
      for (var i = 1; i < s.points.length; i++) {
        if (_segmentsNear(
          s.points[i - 1].p,
          s.points[i].p,
          a,
          b,
          radius + s.width / 2,
        )) {
          gestures.add(s.gesture);
          break;
        }
      }
    }
    if (gestures.isEmpty) return false;
    strokes.removeWhere(
      (s) => editable(s.layer) && gestures.contains(s.gesture),
    );
    changed();
    return true;
  }

  bool eraseLasso(List<Offset> polygon) {
    if (polygon.length < 3) return false;
    var bounds = Rect.fromPoints(polygon.first, polygon.first);
    for (final p in polygon) {
      bounds = bounds.expandToInclude(Rect.fromPoints(p, p));
    }
    bool inside(Offset p) {
      var yes = false;
      for (var i = 0, j = polygon.length - 1; i < polygon.length; j = i++) {
        final a = polygon[i], b = polygon[j];
        if ((a.dy > p.dy) != (b.dy > p.dy) &&
            p.dx < (b.dx - a.dx) * (p.dy - a.dy) / (b.dy - a.dy) + a.dx) {
          yes = !yes;
        }
      }
      return yes;
    }

    final hit = <String>{};
    for (final s in inkIn(bounds)) {
      if (editable(s.layer) &&
          strokeVisible(s) &&
          s.points.any((p) => inside(p.p))) {
        hit.add(s.gesture);
      }
    }
    if (hit.isEmpty) return false;
    strokes.removeWhere((s) => editable(s.layer) && hit.contains(s.gesture));
    changed();
    return true;
  }

  /// Select whole physical strokes, including sparse segments crossing the loop.
  Set<String> strokesInPolygon(List<Offset> polygon) {
    if (polygon.length < 3) return {};
    var region = Rect.fromPoints(polygon.first, polygon.first);
    for (final p in polygon) {
      region = region.expandToInclude(Rect.fromPoints(p, p));
    }
    final loop = Path()..addPolygon(polygon, true);
    final hit = <String>{};
    for (final s in inkIn(region).where(strokeVisible)) {
      if (hit.contains(s.gesture) || s.points.isEmpty) continue;
      // An ink sample inside the lasso already proves an intersection.
      // Only edge grazes and segments crossing between samples need path ops.
      if (s.width > 0 && s.points.any((point) => loop.contains(point.p))) {
        hit.add(s.gesture);
        continue;
      }
      final intersection = Path.combine(
        PathOperation.intersect,
        loop,
        studyStrokeOutline(s),
      );
      if (!intersection.getBounds().isEmpty) hit.add(s.gesture);
    }
    if (hit.isEmpty) return {};
    return strokes
        .where((s) => hit.contains(s.gesture) && strokeVisible(s))
        .map((s) => s.id)
        .toSet();
  }

  /// Caller owns the gesture checkpoint; source IDs survive edits and undo.
  void transformInk(
    Set<String> ids,
    Rect from,
    Rect to, {
    int? color,
    double? width,
  }) {
    final sx = to.width / math.max(.001, from.width);
    final sy = to.height / math.max(.001, from.height);
    var touched = false;
    strokes = [
      for (final s in strokes)
        if (ids.contains(s.id) && editable(s.layer))
          (() {
            touched = true;
            return StudyStroke(
              id: s.id,
              layer: s.layer,
              anchor: s.anchor,
              page: s.page,
              gesture: s.gesture,
              tool: s.tool,
              brush: s.brush,
              color: color ?? s.color,
              width: (width ?? s.width * math.sqrt(sx * sy)).clamp(.2, 80),
              points: [
                for (final p in s.points)
                  InkPoint(
                    Offset(
                      to.left + (p.p.dx - from.left) * sx,
                      to.top + (p.p.dy - from.top) * sy,
                    ),
                    p.pressure,
                  ),
              ],
            );
          })()
        else
          s,
    ];
    if (touched) changed();
  }

  String contextText(Set<String> ids) {
    final out = StringBuffer('画布材料（文字内容，不含手写识别）：\n');
    for (final c in cards.where(
      (a) => visible(a.layer) && (ids.isEmpty || ids.contains(a.id)),
    )) {
      out.writeln('${c.title}\n${c.text}');
      if (out.length > 12000) break;
    }
    final value = out.toString();
    return value.length <= 12000 ? value : value.substring(0, 12000);
  }
}

double _distanceToSegment(Offset p, Offset a, Offset b) {
  final v = b - a;
  final t = v.distanceSquared == 0
      ? 0.0
      : (((p - a).dx * v.dx + (p - a).dy * v.dy) / v.distanceSquared).clamp(
          0.0,
          1.0,
        );
  return (p - a - v * t).distance;
}

bool _segmentsNear(Offset a, Offset b, Offset c, Offset d, double r) {
  double cross(Offset p, Offset q) => p.dx * q.dy - p.dy * q.dx;
  final v = b - a, w = d - c, denominator = cross(v, w);
  if (denominator.abs() > 1e-8) {
    final t = cross(c - a, w) / denominator, u = cross(c - a, v) / denominator;
    if (t >= 0 && t <= 1 && u >= 0 && u <= 1) return true;
  }
  return math.min(
        math.min(_distanceToSegment(a, c, d), _distanceToSegment(b, c, d)),
        math.min(_distanceToSegment(c, a, b), _distanceToSegment(d, a, b)),
      ) <=
      r;
}

/// Filled hit geometry matches the segment widths and caps used by paintInk.
/// Chunk grouping remains a separate selection policy in strokesInPolygon.
Path studyStrokeOutline(StudyStroke stroke) {
  final outline = Path();
  final points = stroke.points;
  if (points.isEmpty) return outline;
  if (points.length == 1) {
    return outline..addOval(
      Rect.fromCircle(center: points.first.p, radius: stroke.width / 2),
    );
  }
  for (var i = 1; i < points.length; i++) {
    final a = points[i - 1], b = points[i];
    final pressure = (a.pressure + b.pressure) / 2;
    final radius =
        stroke.width /
        2 *
        (stroke.tool == 'highlighter'
            ? 1
            : stroke.brush?.radiusScale(pressure) ?? (.35 + .65 * pressure));
    final delta = b.p - a.p;
    if (delta.distance == 0) {
      outline.addOval(Rect.fromCircle(center: a.p, radius: radius));
      continue;
    }
    final tangent = delta / delta.distance;
    final normal = Offset(-tangent.dy, tangent.dx) * radius;
    final square = stroke.brush?.squareTip == true;
    final start =
        a.p -
        (square && (stroke.tool != 'highlighter' || i == 1)
            ? tangent * radius
            : Offset.zero);
    final end =
        b.p +
        (square && (stroke.tool != 'highlighter' || i == points.length - 1)
            ? tangent * radius
            : Offset.zero);
    // Clockwise contours share a winding with addOval.
    outline.addPolygon([
      start - normal,
      end - normal,
      end + normal,
      start + normal,
    ], true);
    if (!square || stroke.tool == 'highlighter' && i > 1) {
      outline.addOval(Rect.fromCircle(center: a.p, radius: radius));
    }
    if (!square || stroke.tool == 'highlighter' && i < points.length - 1) {
      outline.addOval(Rect.fromCircle(center: b.p, radius: radius));
    }
  }
  return outline;
}

enum StudySelectionKind { ink, text, document, video, other }

StudySelectionKind studyCardSelectionKind(StudyCard card) =>
    switch (card.type) {
      'text' ||
      'note' ||
      'explanation' ||
      'knowledge' ||
      'practice' => StudySelectionKind.text,
      'pdfdoc' || 'pdf' || 'image' => StudySelectionKind.document,
      'video' => StudySelectionKind.video,
      _ => StudySelectionKind.other,
    };
