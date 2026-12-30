import 'dart:io';
import 'dart:ui' as ui;

import 'package:coursive/features/study_canvas/card_raster_cache.dart';
import 'package:coursive/features/study_canvas/model/study_document.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/study_ink.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory root, temporary, library, cache;
  late Uint8List png;
  late CardRasterCache disk;
  const key =
      '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
  bool idle() => true;
  File file(String name) => File('${cache.path}/$name.png');

  setUp(() async {
    root = await Directory.systemTemp.createTemp('coursive-card-test-');
    temporary = await Directory('${root.path}/local').create();
    library = await Directory('${root.path}/Coursive').create();
    cache = Directory('${temporary.path}/coursive-card-rasters');
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (call) async => call.method == 'getTemporaryDirectory'
          ? temporary.path
          : library.path,
    );
    disk = CardRasterCache();
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawColor(const ui.Color(0xff123456), ui.BlendMode.src);
    final picture = recorder.endRecording();
    final image = await picture.toImage(8, 8);
    picture.dispose();
    png = (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer
        .asUint8List();
    image.dispose();
  });
  tearDown(() async {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    await root.delete(recursive: true);
  });

  test(
    'only temporary storage is used, with no fallback on failure or a symlink',
    () async {
      await disk.write(key, png, () => false);
      expect(await cache.exists(), isFalse);
      await Link(cache.path).create(library.path);
      await disk.write(key, png, idle);
      expect(library.listSync(), isEmpty);
      await Link(cache.path).delete();
      await disk.write(key, png, idle);
      expect(await file(key).readAsBytes(), png);
      expect(cache.listSync().where((f) => f.path.endsWith('.tmp')), isEmpty);
      final decoded = await CardRasterCache().read(key, 8, idle);
      expect(decoded?.width, 8);
      decoded?.dispose();
      binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        (call) async => null,
      );
      await CardRasterCache().write('f' * 64, png, idle);
      expect(file('f' * 64).existsSync(), isFalse);
      expect(library.listSync(), isEmpty);
    },
  );

  test(
    'reading updates recency and eviction reserves the entire pending PNG',
    () async {
      await disk.write(key, png, idle);
      await file(key).setLastModified(DateTime(2000));
      final oldest = file('a' * 64);
      final fillers = [
        oldest,
        for (var i = 1; i < 11; i++) file(i.toString().padLeft(64, '0')),
      ];
      for (final (i, f) in fillers.indexed) {
        final stream = await f.open(mode: FileMode.write);
        await stream.truncate(
          (i == 10 ? 8 : 12) * 1024 * 1024 - (i == 10 ? png.length : 0),
        );
        await stream.close();
        await f.setLastModified(DateTime(2001 + i));
      }
      final read = await disk.read(key, 8, idle);
      read!.dispose();
      await disk.maintain(idle);
      await disk.write('f' * 64, png, idle);
      expect(oldest.existsSync(), isFalse);
      expect(file(key).existsSync(), isTrue);
      expect(file('f' * 64).existsSync(), isTrue);
      expect(fillers.skip(1).every((f) => f.existsSync()), isTrue);
      expect(
        cache.listSync().fold<int>(0, (n, f) => n + f.statSync().size),
        lessThanOrEqualTo(128 * 1024 * 1024),
      );
    },
  );

  test(
    'corrupt files and excessive lengths are removed only while idle',
    () async {
      await cache.create();
      for (final size in [40, 129 * 1024 * 1024]) {
        final stream = await file(key).open(mode: FileMode.write);
        await stream.truncate(size);
        await stream.close();
        expect(await disk.read(key, 8, () => false), isNull);
        expect(file(key).existsSync(), isTrue);
        await disk.maintain(idle);
        expect(file(key).existsSync(), isFalse);
      }
    },
  );

  test(
    'only matching card, appearance, resolution and local ink can reuse a PNG',
    () async {
      final d = sheet();
      addTearDown(d.dispose);
      final card = StudyCard(
        id: 'note',
        type: 'text',
        layer: 'main',
        text: 'Lesson',
        rect: const ui.Rect.fromLTWH(0, 0, 250, 280),
      );
      d.cards.add(card);
      String fingerprint([String style = 'light|white', int edge = 8]) =>
          rasterKey(rasterContent(d, card, style, edge));
      final clean = fingerprint();
      await disk.write(clean, png, idle);
      d.camera = const ui.Offset(100, 100);
      expect(fingerprint(), clean);
      expect(fingerprint('dark|gray'), isNot(clean));
      expect(fingerprint('light|white', 16), isNot(clean));
      card.text = 'Changed';
      expect(await disk.read(fingerprint(), 8, idle), isNull);
      card.text = 'Lesson';
      final pen = stroke('pen');
      d.strokes.add(pen.withPoints(pen.points, anchor: card.id));
      final written = fingerprint();
      expect(await disk.read(written, 8, idle), isNull);
      d.strokes[0] = d.strokes[0].withPoints(pen.points.take(3).toList());
      expect(fingerprint(), isNot(written));
      d.strokes.clear();
      expect(fingerprint(), clean);
    },
  );
}
