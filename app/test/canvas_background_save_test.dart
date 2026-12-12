import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:coursive/core/api.dart';
import 'package:coursive/features/study_canvas/study_document.dart';
import 'package:coursive/features/study_canvas/study_recovery_draft.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MeasuredStroke extends StudyStroke {
  _MeasuredStroke()
    : super(
        id: 'trace',
        layer: 'main',
        color: 0xff003355,
        width: 3,
        points: [
          for (int i = 0; i < 65; i++) InkPoint(Offset(i.toDouble(), 50), .6),
        ],
      );
  int localEncodes = 0;
  @override
  Map<String, dynamic> json() {
    localEncodes++;
    return super.json();
  }
}

StudyDocument _original() => StudyDocument()
  ..revision = 15
  ..baseHash = 'base'
  ..cards.addAll([
    for (int i = 0; i < 40; i++)
      StudyCard(
        id: 'c$i',
        type: 'text',
        layer: 'main',
        title: '原始标题 $i',
        rect: Rect.fromLTWH(i * 450, 90, 400, 280),
      ),
  ])
  ..connections.add(StudyConnection('id', 'c1', 'c2', 'edge'))
  ..strokes.add(_MeasuredStroke());

void main() {
  test('packed samples preserve precision and stroke boundaries after the original is edited', () async {
    final doc = StudyDocument();
    addTearDown(doc.dispose);
    for (final size in [1, 2, 63, 64, 65, 66, 4097]) {
      doc.strokes.add(
        StudyStroke(
          id: 's$size',
          layer: 'main',
          width: 2.5,
          color: 0xff334455,
          tool: size > 65 ? 'highlighter' : 'pen',
          points: [
            for (var i = 0; i < size; i++)
              InkPoint(Offset(-i / 7.0, size + i / 31.0), (i % 11) / 11.0),
          ],
        ),
      );
    }
    final expected = jsonEncode(doc.json(includeView: false));
    final detached = doc.saveSnapshot();
    final original = doc.strokes.toList();
    doc.strokes.clear();
    for (final stroke in original) {
      stroke.points.clear();
    }
    expect(
      await Api('http://127.0.0.1:9', 'fixture').encodeCanvasText(detached),
      expected,
    );
  });

  test('real HTTP and recovery workers encode a stable revision without projecting any rows locally', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final api = Api('http://127.0.0.1:${server.port}', 'probe');
    final received = Completer<String>();
    server.listen((request) async {
      expect(request.method, 'PUT');
      expect(request.uri.path, endsWith('/document'));
      received.complete(await utf8.decoder.bind(request).join());
      request.response.write('{"revision":16,"base_hash":"next"}');
      await request.response.close();
    });
    final d = _original(), stroke = _MeasuredStroke();
    d.strokes[0] = stroke;
    final expected = jsonEncode(_original().json(includeView: false));
    final payload = d.saveSnapshot();
    d.cards.first.title = 'edited';
    d.connections.first.label = 'new';
    d.strokes.clear();
    d.changed();
    d.dispose();
    final output = await api.saveStudyCanvas('probe', payload);
    expect(output['revision'], 16);
    expect(await received.future, expected);
    expect(await api.encodeCanvasText(payload), expected);
    expect(stroke.localEncodes, 0);
  });

  test(
    'a reopened board cannot race a checkpoint, clear and newer save',
    () async {
      SharedPreferences.setMockInitialValues({});
      const key = 'draft-order';
      final first = Completer<void>();
      int writes = 0;
      Future<String> encode(Map<String, dynamic> p) async {
        if (++writes == 1) await first.future;
        return jsonEncode(p);
      }

      final old = StudyRecoveryDraft(key, encode),
          next = StudyRecoveryDraft(key, encode);
      final d = _original();
      final a = old.checkpoint(d);
      expect(old.checkpoint(d), same(a));
      final b = old.clear();
      d.cards.first.title = 'last';
      d.changed();
      final c = next.checkpoint(d), read = next.read();
      d.cards.first.title = 'unpublished';
      await Future<void>.delayed(Duration.zero);
      expect(writes, 1);
      first.complete();
      await Future.wait([a, b, c]);
      final decoded = jsonDecode((await read)!);
      expect(decoded['objects'][0]['title'], 'last');
      expect(decoded.containsKey('camera'), false);
      expect(writes, 2);
      await next.clear();
      expect(await old.read(), isNull);
    },
  );

  test(
    'a failed encoder leaves the prior draft intact and the queue retryable',
    () async {
      SharedPreferences.setMockInitialValues({'retry': 'prior'});
      int attempts = 0;
      final queue = StudyRecoveryDraft('retry', (data) async {
        if (attempts++ == 0) throw StateError('encode failed');
        return jsonEncode(data);
      });
      final d = _original();
      await expectLater(queue.checkpoint(d), throwsStateError);
      expect(await queue.read(), 'prior');
      await queue.checkpoint(d);
      expect(jsonDecode((await queue.read())!), d.json(includeView: false));
      await queue.clear();
    },
  );
}
