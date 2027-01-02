import 'dart:convert';
import 'dart:ui' show PointerDeviceKind;

import 'package:coursive/features/study_canvas/model/study_document.dart';
import 'package:coursive/features/study_canvas/readers/material_shelf.dart';
import 'package:coursive/features/study_canvas/readers/reference_picker.dart';
import 'package:coursive/features/study_canvas/scope/canvas_ports.dart';
import 'package:coursive/features/study_canvas/scope/canvas_tool_widgets.dart';
import 'package:coursive/features/study_canvas/scope/card_raster_boundary.dart';
import 'package:coursive/features/study_canvas/scope/study_canvas_paint.dart';
import 'package:coursive/features/study_canvas/selection/canvas_action_menu.dart';
import 'package:coursive/features/study_canvas/selection/study_canvas_cards.dart';
import 'package:coursive/features/study_canvas/selection/markdown_selection.dart';
import 'package:coursive/features/study_canvas/selection/study_widget_card.dart';
import 'package:coursive/features/study_canvas/study_canvas.dart';
import 'package:coursive/l10n/l10n.dart';
import 'package:coursive/theme/glass.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/study_canvas.dart' as fixture;
import 'support/study_ink.dart' show sheet;
import 'support/study_plugins.dart' as plugins;

Finder _key(String id) => find.byKey(ValueKey(id));

StudyCard _note(String id, double x) => StudyCard(
  id: id,
  type: 'text',
  layer: 'main',
  format: id == 'md' ? 'markdown' : 'text',
  text: 'A short passage on $id',
  rect: Rect.fromLTWH(x, 240, 420, 360),
);

Future<CanvasScope> _open(WidgetTester t, {Brightness brightness = Brightness.light, bool empty = false}) async {
  final d = sheet();
  if (!empty) d.cards.addAll([_note('plain', 180), _note('md', 700)]);
  addTearDown(d.dispose);
  await fixture.open(t, fixture.FixtureApi(d.json()), brightness: brightness);
  return t.widget<WidgetWorkbench>(find.byType(WidgetWorkbench)).owner;
}

Future<void> _watch(
  WidgetTester t,
  CanvasScope scope,
  Future<void> Function() interact, {
  bool onlyPlain = false,
}) async {
  final boundaries = find.byType(CardRasterBoundary);
  final before = t.widgetList<CardRasterBoundary>(boundaries).toList();
  expect(before, hasLength(2));
  final pool = before.first.pool;
  var captures = 0;
  pool.debugCapture = (boundary, scale) async {
    captures++;
    return boundary.toImageSync(pixelRatio: scale);
  };
  // Finish a known capture on each card before measuring reuse.
  for (final face in before) {
    scope.document!.inkChanges.invalidatePaper(face.card.id);
  }
  await t.pumpAndSettle();
  expect(captures, 2);
  captures = 0;
  final bytes = pool.bytes;
  expect(bytes, isPositive);
  final rebuilt = <String>[];
  final previous = debugOnRebuildDirtyWidget;
  debugOnRebuildDirtyWidget = (element, built) {
    final w = element.widget;
    final key = w.key;
    if (w is StudyCanvas ||
        w is CardRasterBoundary ||
        w is LinkedPlainText ||
        (key is ValueKey<String> && key.value.startsWith('study-face/')) ||
        (onlyPlain && key == const ValueKey('study-outline-layer/md'))) {
      rebuilt.add('${w.runtimeType} ${w.key}');
    }
    previous?.call(element, built);
  };
  try {
    await interact();
    await t.pumpAndSettle();
    expect(rebuilt, isEmpty);
    expect(t.widgetList<CardRasterBoundary>(boundaries), orderedEquals(before));
    expect(captures, 0);
    expect(pool.bytes, bytes);
  } finally {
    debugOnRebuildDirtyWidget = previous;
    pool.debugCapture = null;
  }
}

Future<void> _dismiss(WidgetTester t) async {
  await t.tapAt(const Offset(5, 5));
  await t.pumpAndSettle();
}

void main() {
  for (final tool in [StudyTool.pen, StudyTool.highlighter, StudyTool.eraser, StudyTool.select]) {
    testWidgets('only the selected outline changes across card selections and popup routes with $tool', (t) async {
      final s = await _open(t);
      final cards = s.document!.cards;
      await _watch(t, s, () async {
        s.tools.chooseTool(tool);
        await t.pumpAndSettle();
        expect(s.tools.activeTool, tool);
        final markdown = find.byType(SelectableMarkdownPassage);
        final reader = t.widget(markdown);
        final controls = s.edits.selectionTransform.controls;
        final revision = controls.value;
        selectCanvasCard(s, cards.first);
        expect(controls.value, revision + 1);
        await t.pumpAndSettle();
        expect(_key('study-outline/plain'), findsOneWidget);
        await t.pump(const Duration(seconds: 6));
        final menu = openCanvasMenu(s, card: cards.last, at: const Offset(800, 400));
        await t.pumpAndSettle();
        expect(_key('study-outline/plain'), findsNothing);
        expect(_key('study-outline/md'), findsOneWidget);
        expect(find.text(l10n.canvasEdit), findsOneWidget);
        if (tool == StudyTool.select) {
          await t.sendKeyEvent(LogicalKeyboardKey.escape);
          await t.pumpAndSettle();
        } else {
          await _dismiss(t);
        }
        await menu;
        s.edits.clearSelection();
        await t.pumpAndSettle();
        expect(_key('study-outline/md'), findsNothing);
        expect(t.widget(markdown), same(reader));
      });
      await fixture.close(t);
    });
  }

  testWidgets('header and blank taps only rebuild the touched outline', (t) async {
    final s = await _open(t);
    await _watch(t, s, () async {
      final header = t.getTopLeft(_key('study-card/plain')) + const Offset(80, 17);
      for (final kind in [PointerDeviceKind.mouse, PointerDeviceKind.touch, PointerDeviceKind.stylus]) {
        await t.tapAt(header, kind: kind);
        await t.pumpAndSettle();
        expect(_key('study-outline/plain'), findsOneWidget);
        await t.tapAt(const Offset(660, 740), kind: kind);
        await t.pumpAndSettle();
        expect(_key('study-outline/plain'), findsNothing);
      }
    }, onlyPlain: true);
    await fixture.close(t);
  });

  testWidgets('drag a reference into Markdown and reject stale delete actions after selecting text', (t) async {
    final s = await _open(t);
    final d = s.document!, plain = d.cards.first, md = d.cards.last;
    final bar = _key('study-card-selection-bar');
    final handle = find.descendant(of: bar, matching: find.byType(ReferenceHandle));
    selectCanvasCard(s, plain);
    await t.pumpAndSettle();
    final passage = find.byType(SelectableMarkdownPassage);
    final drag = await t.startGesture(t.getCenter(handle));
    await drag.moveBy(const Offset(0, 50));
    await t.pump();
    await drag.moveTo(t.getCenter(passage));
    await t.pump();
    await drag.up();
    await t.pumpAndSettle();
    expect(md.text, contains('[A short passage on plain](coursive://canvas/'));
    selectCanvasCard(s, plain);
    await t.pumpAndSettle();
    final stale = t.widget<CanvasBarAction>(_key('canvas-delete')).onPressed!;
    final text = find.descendant(of: passage, matching: find.byType(RichText)).first;
    await t.longPressAt(t.getTopLeft(text) + const Offset(28, 10));
    await t.pumpAndSettle();
    expect(_key('mark-yellow'), findsOneWidget);
    expect(bar, findsNothing);
    selectCanvasCard(s, md);
    await t.pumpAndSettle();
    expect(_key('study-outline/md'), findsOneWidget);
    stale();
    await t.pumpAndSettle();
    expect(d.cards, [plain, md]);
    final selectable = find.descendant(of: find.byType(LinkedPlainText), matching: find.byType(SelectableText));
    t.widget<SelectableText>(selectable).onSelectionChanged!(
      const TextSelection(baseOffset: 2, extentOffset: 7),
      SelectionChangedCause.drag,
    );
    await t.pumpAndSettle();
    expect(bar, findsNothing);
    expect(_key('study-outline/plain'), findsOneWidget);
    expect(_key('study-outline/md'), findsNothing);
    await fixture.close(t);
  });

  testWidgets('actions after a drag use the committed edit and keep the reader mounted', (t) async {
    final s = await _open(t);
    final d = s.document!, card = d.cards.first;
    selectCanvasCard(s, card);
    await t.pumpAndSettle();
    final reader = find.byKey(const PageStorageKey('study-reader/plain'));
    final element = t.element(reader);
    final header = t.getTopLeft(_key('study-card/plain')) + const Offset(80, 17);
    final gesture = await t.startGesture(header, kind: PointerDeviceKind.mouse);
    await gesture.moveBy(const Offset(40, 35));
    await t.pump();
    expect(_key('canvas-duplicate'), findsNothing);
    await gesture.up();
    await t.pumpAndSettle();
    expect(d.edit, 1);
    expect(t.element(reader), same(element));
    await t.tap(_key('canvas-duplicate'));
    await t.pumpAndSettle();
    expect(d.cards.where((c) => c.text == card.text), hasLength(2));
    await fixture.close(t);
  });

  testWidgets('tool modes, dock and shelf update while the mounted readers stay in place', (t) async {
    final s = await _open(t);
    final item = plugins.object('move')..['interactionPolicy'] = {'mode': 'move'};
    s.document!
      ..pluginObjects.add(StudyPluginObject.fromJson(item))
      ..changed();
    await t.pumpAndSettle();
    Future<void> tap(Finder target) async {
      await t.tap(target);
      await t.pumpAndSettle();
    }

    void checkMode(bool select) {
      final gestures = find.descendant(of: _key('study-plugin/move'), matching: find.byType(GestureDetector));
      expect(t.widget<GestureDetector>(gestures.first).onPanStart != null, select);
      expect(t.widget<IconButton>(_key('study-tool-select')).isSelected, select);
      expect(t.widget<SelectableMarkdownPassage>(find.byType(SelectableMarkdownPassage)).selectable, select);
      final plain = find.descendant(of: find.byType(LinkedPlainText), matching: find.byType(SelectableText));
      expect(plain, select ? findsOneWidget : findsNothing);
    }

    await _watch(t, s, () async {
      checkMode(true);
      s.tools.pickPen(0);
      await t.pumpAndSettle();
      checkMode(false);
      s.tools.quickPen(width: 6, color: 0xff6254d7);
      await t.pumpAndSettle();
      expect(
        t.widget<IconButton>(find.ancestor(of: find.byTooltip('笔宽 6'), matching: find.byType(IconButton))).isSelected,
        isTrue,
      );
      await tap(find.byTooltip('收起笔盒'));
      expect(_key('study-tool-pen'), findsNothing);
      await tap(find.byTooltip('展开笔盒'));
      await tap(_key('study-tool-region'));
      await tap(find.byTooltip('矩形框选'));
      expect(t.widget<IconButton>(find.widgetWithIcon(IconButton, Icons.crop_free)).isSelected, isTrue);
      await tap(find.byTooltip(l10n.studyCaptureLasso));
      expect(s.edits.captureLasso, isTrue);
      await tap(find.byTooltip('自由套索'));
      await tap(_key('study-open-shelf'));
      expect(find.byType(MaterialShelf), findsOneWidget);
      await tap(_key('study-shelf-threads'));
      expect(s.bars.shelfTab, ShelfTab.threads);
      await tap(_key('study-open-shelf'));
      expect(s.bars.shelfTab, isNull);
      await tap(_key('study-tool-select'));
      checkMode(true);
      t.view.physicalSize = const Size(1450, 980);
    });
    await fixture.close(t);
  });

  testWidgets('advanced brush and eraser choices release a docked region toolbar', (t) async {
    final s = await _open(t);
    final size = s.viewport.size;
    for (final eraser in [false, true]) {
      s.tools.chooseTool(StudyTool.region);
      final bounds = s.viewport.visibleWorld;
      s.edits.setSelectionCrop(bounds, s.edits.rectCorners(bounds));
      s.edits.refreshSelection();
      await t.pumpAndSettle();
      expect(s.viewport.size.height, size.height - 56);
      s.tools.advancedPenSettings(eraser: eraser);
      await t.pumpAndSettle();
      await t.tap(eraser ? find.text(l10n.canvasEraseStrokeLabel) : find.widgetWithText(ChoiceChip, l10n.canvasPencil));
      await t.pumpAndSettle();
      expect(s.tools.activeTool, eraser ? StudyTool.eraser : StudyTool.pen);
      expect(s.viewport.size, size);
      await _dismiss(t);
    }
    await fixture.close(t);
  });

  testWidgets('width, pen, eraser and advanced sliders save only the final value', (t) async {
    final s = await _open(t);
    final prefs = await SharedPreferences.getInstance();
    String? saved() => prefs.getString('study.brush-presets.v1');
    Future<void> drag(double Function() current, double Function(Map data) stored) async {
      await t.pumpAndSettle();
      final before = saved();
      Slider slider() => t.widget<Slider>(find.byType(Slider).first);
      final start = slider().value, range = slider().max - slider().min;
      for (final v in [slider().min + range * .3, slider().min + range * .6, start]) {
        slider().onChanged!(v);
        await t.pump();
        expect(current(), closeTo(v, .051));
        expect(saved(), same(before));
      }
      slider().onChangeEnd!(current());
      await t.pumpAndSettle();
      final after = saved();
      expect(after, isNot(same(before)));
      expect(stored(jsonDecode(after!) as Map), current());
      await _dismiss(t);
      expect(saved(), same(after));
    }

    s.tools.pickPen(0);
    await t.pumpAndSettle();
    await _watch(t, s, () async {
      final initial = saved();
      await t.tap(find.byTooltip('笔宽 3'));
      await t.pumpAndSettle();
      expect(saved(), same(initial));
      await drag(() => s.tools.penWidth, (data) => data['quick_widths'][1] as double);
      s.tools.penSettings();
      await drag(() => s.tools.penWidth, (data) => data['presets'][0]['width'] as double);
      s.tools.chooseTool(StudyTool.eraser);
      s.edits.updateEraserCursor(const Offset(60, 180));
      s.tools.penSettings(eraser: true);
      await drag(() => s.input.cursorRadius, (data) => data['eraser_size'] as double);
      s.tools.advancedPenSettings(tab: 2);
      await drag(() => s.tools.penWidth, (data) => data['presets'][0]['width'] as double);
    });
    await fixture.close(t);
  });

  testWidgets('explicit paper and dots match in dark mode without replacing card images', (t) async {
    final s = await _open(t, brightness: Brightness.dark);
    final scheme = Theme.of(s.context).colorScheme;
    expect(scheme.brightness, Brightness.dark);
    const colors = [0xffffffff, 0xfffdfdfb, 0xfffff6dd, 0xffeef5e8, 0xffeef0f4, 0xff191c20];
    expect(paperColors.keys, orderedEquals(colors));
    CanvasPaper paper() => t
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((w) => w.painter)
        .whereType<CanvasPaper>()
        .singleWhere((p) => p.document == s.document);
    await _watch(t, s, () async {
      s.bars.paperSettings();
      await t.pumpAndSettle();
      for (final color in colors) {
        final choice = find.widgetWithText(ChoiceChip, paperColors[color]!);
        await t.ensureVisible(choice);
        await t.tap(choice);
        await t.pump();
        final dot = t.widget<ChoiceChip>(choice).avatar! as DecoratedBox;
        final expected = color == colors.first ? scheme.surfaceContainerLow : Color(color);
        expect((dot.decoration as BoxDecoration).color, expected);
        expect(studyPaperTone(color, scheme), expected);
        expect(inkPaperTone(s.context, color).canvas, color == colors.first || color == colors.last);
        expect(paper().color, color);
        expect(paper().scheme, scheme);
        final bar = find.ancestor(of: _key('study-tool-select'), matching: find.byType(GlassSurface)).first;
        final pane = Color.alphaBlend(GlassSurface.fillOf(t.element(bar)), expected).computeLuminance() + .05;
        final label = scheme.onSurfaceVariant.computeLuminance() + .05;
        expect(label / pane, greaterThan(4.5), reason: 'toolbar over ${paperColors[color]}');
      }
      final grid = find.text(l10n.canvasPaperGrid);
      await t.ensureVisible(grid);
      await t.tap(grid);
      await t.pumpAndSettle();
      expect(paper().style, 'grid');
      await _dismiss(t);
    });
    await fixture.close(t);
  });

  testWidgets('backdrop and menu geometry follow the platform through reader transitions', (t) async {
    final s = await _open(t, empty: true);
    final mobile = defaultTargetPlatform != TargetPlatform.macOS;
    void glass() {
      expect(t.widget<GlassBackdropScope>(find.byType(GlassBackdropScope)).enabled, !mobile);
      final pill = _key('drawer-capsule');
      expect(pill, findsOneWidget);
      expect(find.descendant(of: pill, matching: find.byType(AnimatedSize)), findsNothing);
      final filters = find.descendant(of: pill, matching: find.byType(BackdropFilter));
      expect(filters, mobile ? findsNothing : findsOneWidget);
    }

    glass();
    s.evidence.bookmarks.add(EvidenceReturnPoint(camera: Offset.zero, zoom: 1, selection: {}, reading: {}));
    final card = _note('plain', 200);
    s.document!
      ..cards.add(card)
      ..changed();
    await t.pumpAndSettle();
    glass();
    final back = _key('study-previous-view');
    expect(back, findsOneWidget);
    expect(find.ancestor(of: back, matching: find.byType(AnimatedSize)), findsNothing);
    final menu = t.widget<PopupMenuButton<String>>(_key('study-menu'));
    final shape = mobile ? isA<RoundedRectangleBorder>() : isA<RoundedSuperellipseBorder>();
    expect(menu.shape, shape);
    expect(menu.clipBehavior, mobile ? Clip.hardEdge : Clip.antiAlias);
    openCanvasMenu(s, card: card, at: const Offset(600, 360));
    await t.pumpAndSettle();
    final popup = find.ancestor(of: find.text(l10n.canvasEdit), matching: find.byType(Material));
    final surface = t.widgetList<Material>(popup).firstWhere((w) => w.shape != null);
    expect(surface.shape, shape);
    expect(surface.clipBehavior, menu.clipBehavior);
    await _dismiss(t);
    s.reader.openMaterialReader(card);
    await t.pumpAndSettle();
    glass();
    await fixture.close(t);
  }, variant: TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS, TargetPlatform.macOS}));

  testWidgets('in-place knowledge block edits invalidate the retained card face', (t) async {
    final s = await _open(t, empty: true);
    final d = s.document!;
    final card = StudyCard(
      id: 'knowledge',
      type: 'knowledge',
      layer: 'main',
      title: 'Concepts',
      rect: const Rect.fromLTWH(200, 220, 460, 420),
      blocks: [
        StudyBlock(type: 'list', items: ['alpha']),
        StudyBlock(
          type: 'table',
          columns: ['key'],
          rows: [
            ['v1'],
          ],
        ),
      ],
    );
    d.cards.add(card);
    d.changed();
    await t.pumpAndSettle();
    expect(find.textContaining('alpha'), findsOneWidget);
    expect(find.textContaining('beta'), findsNothing);
    expect(find.textContaining('v2'), findsNothing);

    card.blocks = [
      StudyBlock(type: 'list', items: ['alpha', 'beta']),
      StudyBlock(
        type: 'table',
        columns: ['key'],
        rows: [
          ['v2'],
        ],
      ),
    ];
    d.changed();
    await t.pumpAndSettle();
    expect(find.textContaining('beta'), findsOneWidget);
    expect(find.textContaining('v2'), findsOneWidget);
    await fixture.close(t);
  });
}
