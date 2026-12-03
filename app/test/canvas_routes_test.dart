import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:coursive/core/api.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'each canvas adapter sends the registered method and encoded path',
    () async {
      final fixture = jsonDecode(
        await File(
          '../daemon/internal/server/testdata/canvas-library/routes.json',
        ).readAsString(),
      ) as Map;
      final parameters = Map<String, String>.from(fixture['parameters']);
      final routes = Map<String, String>.from(fixture['routes']);
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final received =
          <({String method, Uri uri, String? auth, List<int> body})>[];
      server.listen((r) async {
        final bytes = await r.fold<List<int>>(
          [],
          (bytes, chunk) => bytes..addAll(chunk),
        );
        received.add((
          method: r.method,
          uri: r.uri,
          auth: r.headers.value('authorization'),
          body: bytes,
        ));
        r.response.headers.contentType = ContentType.json;
        r.response.write('{}');
        await r.response.close();
      });
      final base = 'http://127.0.0.1:${server.port}';
      final api = Api(base, 'fixture');
      final mediaClient = HttpClient();
      addTearDown(() => mediaClient.close(force: true));
      Future<void> loadUrl(String url) async {
        final uri = Uri.parse(url);
        expect(uri.origin, base);
        final request = await mediaClient.getUrl(uri);
        await (await request.close()).drain<void>();
      }

      final temp = await Directory.systemTemp.createTemp('coursive-route-');
      addTearDown(() => temp.delete(recursive: true));
      final id = parameters['id']!,
          card = parameters['card']!,
          draft = parameters['draft']!;
      final attachment = parameters['attachment']!,
          conversation = parameters['conversation']!;
      final media = parameters['media']!;
      const source = 'lectures/A + B.pdf';
      final bytes = Uint8List.fromList([1, 2, 3]);
      final calls = <String, Future<dynamic> Function()>{
        'courseReviewTarget': () => api.courseReviewTarget(id),
        'stageCourseReview': () => api.stageCourseReview(id, 'lec:one', 's1', 'u1', 'Why study this?'),
        'listCanvases': () =>
            api.listCanvases(packId: 'pack-A', query: '线索 +?#', limit: 7),
        'createCanvas': () => api.createCanvas(),
        'patchCanvas': () => api.patchCanvas(id, {}),
        'deleteCanvas': () => api.deleteCanvas(id, onlyEmpty: true),
        'courseCanvasHome': () => api.courseCanvasHome(id),
        'canvasTabs': () => api.canvasTabs(id),
        'createCanvasTab': () => api.createCanvasTab(id, 'Midterm'),
        'listCanvasFolder': () => api.listCanvasFolder(id, 'notes'),
        'createCanvasFolder': () => api.createCanvasFolder(id, 'notes'),
        'moveCanvasFile': () => api.moveCanvasFile(id, source, 'notes/book.pdf'),
        'uploadCanvasFile': () => api.uploadCanvasFile(id, source, Stream.value(bytes), bytes.length),
        'readCanvasFile': () async => (await api.readCanvasFile(id, source)).stream.drain<void>(),
        'parseFolderPDF': () => api.parseFolderPDF(id, source),
        'placeCanvasFile': () => api.placeCanvasFile(id, source),
        'readCanvasDocument': () => api.readCanvasDocument(id),
        'saveCanvasRecoveryCopy': () => api.saveCanvasRecoveryCopy(id, {}),
        'saveCanvasDocument': () => api.saveCanvasDocument(id, {}),
        'readCanvasViewport': () => api.readCanvasViewport(id),
        'saveCanvasViewport': () => api.saveCanvasViewport(id, {}),
        'readCanvasMemory': () => api.canvasMemory(id),
        'saveCanvasMemory': () => api.saveCanvasMemory(id, {}),
        'patchCardMemory': () => api.patchCardMemory(id, card, {}),
        'forkCard': () => api.forkCard(id, id, card, 1, 2),
        'readCanvasOriginal': () => api.readCanvasOriginal(id, card),
        'readCanvasCardNote': () => api.readCanvasCardNote(id, card),
        'saveCanvasCardNote': () =>
            api.saveCanvasCardNote(id, card, 'note', '', 'updated'),
        'listCanvasDrafts': () => api.listCanvasDrafts(id),
        'createCanvasDraft': () => api.createCanvasDraft(id, {
          'title': 'Review',
        }, baseHash: 'fixture-hash'),
        'applyCanvasDraft': () =>
            api.applyCanvasDraft(id, draft, operations: []),
        'rejectCanvasDraft': () =>
            api.rejectCanvasDraft(id, draft, operations: ['op-one']),
        'listCanvasCommits': () => api.canvasCommits(id),
        'revertCanvasCommit': () =>
            api.revertCanvasCommit(id, parameters['commit']!),
        'reportCanvasTrace': () => api.reportCanvasTrace(id, {}),
        'readCanvasContext': () => api.canvasContext(id, {
          'objects': ['lesson', 'copy'],
          'object_video_ms': {'lesson': 4500},
          'video_ranges': {'copy': [1000, 3000]},
        }),
        'listCanvasSidebarThreads': () => api.canvasSidebarThreads(id),
        'canvasConversation': () => api.canvasConversation(id, conversation),
        'saveCanvasConversation': () =>
            api.saveCanvasConversation(id, conversation, {}),
        'exportCanvasBundle': () => api.exportCanvasBundle(
          id,
          File('${temp.path}/out'),
          withMedia: true,
        ),
        'importCanvasBundle': () =>
            api.importCanvasBundle(Stream.value(bytes), bytes.length),
        'importCanvasAsset': () => api.importCanvasAsset(
          id,
          'A & B+图.png',
          Stream.value(bytes),
          bytes.length,
        ),
        'attachCanvasLecture': () =>
            api.attachCanvasLecture(id, 'pack-A', 'lecture-B'),
        'attachCanvasMaterial': () =>
            api.attachCanvasMaterial(id, 'pack-A', source),
        'listCanvasMaterials': () => api.listCanvasMaterials(id),
        'importCanvasMaterial': () => api.importCanvasMaterial(id, source),
        'readCanvasPDFPage': () => api.canvasPdfPage(id, source, 3),
        'prepareCanvasMedia': () => api.prepareCanvasMedia(id, {}),
        'canvasMediaTask': () => api.canvasMediaTask(id, media),
        'cancelCanvasMedia': () => api.cancelCanvasMedia(id, media),
        'canvasMediaFilePath': () =>
            loadUrl(api.canvasMediaUrl(id, parameters['object']!)),
        'uploadCanvasAttachment': () =>
            api.uploadCanvasAttachment(id, bytes, {}),
        'readCanvasAttachment': () => api.readCanvasAttachment(id, attachment),
        'canvasAttachmentImagePath': () =>
            loadUrl(api.canvasAttachmentUrl(id, attachment)),
        'searchCanvasSources': () => api.searchCanvasSources(id, 'needle'),
        'readCanvasSource': () => api.readCanvasSource(id, {}),
        'resolveCanvasSource': () => api.resolveCanvasSource(id, {}),
      };
      expect(calls.keys.toSet(), routes.keys.toSet());
      for (final entry in routes.entries) {
        final name = entry.key;
        await calls[name]!();
        expect(received, hasLength(1), reason: name);
        final request = received.removeLast();
        final parts = entry.value.split(' ');
        final segments = parts.last
            .split('/')
            .skip(1)
            .map(
              (s) => s.startsWith('{')
                  ? parameters[s.substring(1, s.length - 1)]!
                  : s,
            );
        expect(request.method, parts.first, reason: name);
        expect(request.uri.pathSegments, orderedEquals(segments), reason: name);
        final urlToken =
            name == 'canvasMediaFilePath' ||
            name == 'canvasAttachmentImagePath';
        expect(
          request.auth,
          urlToken ? isNull : 'Bearer fixture',
          reason: name,
        );
        expect(request.uri.queryParameters, {
          ...?fixture['queries'][name] as Map?,
          if (urlToken) 'token': 'fixture',
        }, reason: name);
        final body = fixture['bodies'][name];
        if (body != null) {
          expect(jsonDecode(utf8.decode(request.body)), body, reason: name);
        }
      }
    },
  );
}
