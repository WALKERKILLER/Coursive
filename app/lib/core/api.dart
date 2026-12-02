import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../l10n/l10n.dart';

class ApiError implements Exception {
  ApiError(this.status, this.message, {this.captcha = false});
  final int status;
  final String message;
  final bool captcha;
  @override
  String toString() => message;
}

typedef ApiCall = Future<dynamic> Function(
  String method,
  String path, [
  Object? body,
]);

/// HTTP client for daemon (and the agent host behind /agent).
class Api {
  Api(this.baseUrl, this.token);
  final String baseUrl;
  final String token;
  final _client = http.Client();

  Map<String, String> get _headers => {
    'Authorization': 'Bearer $token',
    'Content-Type': 'application/json',
  };

  Uri uri(String path, [Map<String, String>? query]) =>
      Uri.parse('$baseUrl$path')
          .replace(queryParameters: query?.isEmpty ?? true ? null : query);

  /// URL usable by media players and image loaders.
  String fileUrl(String rel) =>
      '$baseUrl/files/${rel.split('/').map(Uri.encodeComponent).join('/')}?token=$token';

  /// Local approved material bytes for a recoverable canvas crop. Credentials
  /// remain in the header; bound the stream before decoding an image.
  Future<Uint8List> studyImageBytes(String rel) async {
    final request = http.Request(
      'GET',
      uri('/files/${rel.split('/').map(Uri.encodeComponent).join('/')}'),
    )..headers['Authorization'] = 'Bearer $token';
    final response = await _client
        .send(request)
        .timeout(const Duration(seconds: 30));
    if (response.statusCode >= 400) {
      await response.stream.listen(null).cancel();
      throw ApiError(response.statusCode, l10n.studyVisualReadFailed);
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.stream.timeout(
      const Duration(seconds: 30),
    )) {
      if (bytes.length + chunk.length > 8 * 1024 * 1024) {
        throw FormatException(l10n.studyVisualFileTooLarge);
      }
      bytes.add(chunk);
    }
    return bytes.takeBytes();
  }

  /// One request by method; paths may carry a query string. Widgets take
  /// this as an [ApiCall] so tests can answer without a daemon.
  Future<dynamic> call(String method, String path, [Object? body]) {
    final u = Uri.parse(path);
    return _send(
      method,
      u.path,
      body: method == 'GET' || method == 'DELETE' ? null : body ?? const {},
      query: u.queryParameters,
    );
  }

  Future<dynamic> _send(
    String method,
    String path, {
    Object? body,
    Map<String, String>? query,
    Duration? timeout,
  }) async {
    final req = http.Request(method, uri(path, query))
      ..headers.addAll(_headers);
    if (body != null) req.body = jsonEncode(body);
    final streamed = await _client
        .send(req)
        .timeout(timeout ?? const Duration(seconds: 90));
    final res = await http.Response.fromStream(streamed);
    final text = utf8.decode(res.bodyBytes);
    dynamic data;
    try {
      data = text.isEmpty ? null : jsonDecode(text);
    } catch (_) {
      data = text;
    }
    if (res.statusCode >= 400) {
      final msg = data is Map && data['error'] != null
          ? data['error'].toString()
          : 'HTTP ${res.statusCode}';
      throw ApiError(
        res.statusCode,
        msg,
        captcha: data is Map && data['captcha'] == true,
      );
    }
    return data;
  }

  Future<dynamic> get(String path, [Map<String, String>? query]) =>
      _send('GET', path, query: query);
  Future<dynamic> post(String path, [Object? body, Duration? timeout]) =>
      _send('POST', path, body: body ?? const {}, timeout: timeout);
  Future<dynamic> put(String path, Object body) =>
      _send('PUT', path, body: body);
  Future<dynamic> patch(String path, Object body) =>
      _send('PATCH', path, body: body);
  Future<dynamic> delete(String path) => _send('DELETE', path);

  /// The host removes the session and updates its private daemon index.
  Future<dynamic> deleteAssistantSession(String id) =>
      delete('/agent/sessions/${Uri.encodeComponent(id)}');

  String canvasPath(String id) => '/api/canvases/${Uri.encodeComponent(id)}';

  Future<dynamic> applyCanvasDraft(String id,String draft,{List<String>? operations}) =>
      post('${canvasPath(id)}/drafts/${Uri.encodeComponent(draft)}/apply',{'accept_op_ids':?operations});
  Future<dynamic> canvasCommits(String id) => get('${canvasPath(id)}/commits');
  Future<dynamic> revertCanvasCommit(String id,String commit) => post('${canvasPath(id)}/commits/${Uri.encodeComponent(commit)}/revert');
  Future<dynamic> canvasSidebarThreads(String id) => get('${canvasPath(id)}/conversations');
  Future<int> exportCanvasBundle(String id,File dest,{bool withMedia=false}) =>
      download('${canvasPath(id)}/bundle',{'media':withMedia?'1':'0'},dest);
  Future<dynamic> importCanvasBundle(Stream<List<int>> data,int length) =>
      upload('/api/canvases/import-bundle',{},data,length);
  Future<dynamic> courseReviewTarget(String course) =>
      get('/api/courses/${Uri.encodeComponent(course)}/review-drafts');
  Future<dynamic> stageCourseReview(String course, String canvas, String session, String turn, String text) =>
      post('/api/courses/${Uri.encodeComponent(course)}/review-drafts', {
        'canvas_id': canvas, 'session_id': session, 'turn_id': turn, 'text': text,
      });
  Future<dynamic> listCanvasDrafts(String id) => get('${canvasPath(id)}/drafts');
  Future<dynamic> createCanvasDraft(String id, Map<String, dynamic> data, {String? baseHash}) =>
      post('${canvasPath(id)}/drafts', {...data, 'base_hash': ?baseHash});
  Future<dynamic> rejectCanvasDraft(String id, String draft, {List<String>? operations}) =>
      post('${canvasPath(id)}/drafts/${Uri.encodeComponent(draft)}/reject',{'reject_op_ids':?operations});

  Future<dynamic> reportCanvasTrace(String id, Map<String,dynamic> event) =>
      post('${canvasPath(id)}/trace',event);

  Future<dynamic> unifiedSearch(String q,{String? canvasId,String? packId,int limit=40}) =>
      get('/api/unified-search',{'q':q,'canvas_id':?canvasId,'pack_id':?packId,'limit':'$limit'});
  Future<dynamic> canvasMemory(String id) => get('${canvasPath(id)}/memory');
  Future<dynamic> saveCanvasMemory(String id, Map data) => put('${canvasPath(id)}/memory',data);
  Future<dynamic> patchCardMemory(String id,String card,Map data) =>
      patch('${canvasPath(id)}/memory/cards/${Uri.encodeComponent(card)}',data);
  Future<dynamic> forkCard(String id,String source,String card,double x,double y) =>
      post('${canvasPath(id)}/fork-card',{'source_canvas_id':source,'source_card_id':card,'x':x,'y':y});

  Future<dynamic> listCanvases({String? packId, String? query, int? limit}) =>
      get('/api/canvases', {
        if (packId != null) 'pack_id': packId,
        if (query != null) 'q': query,
        if (limit != null) 'limit': limit.toString(),
      });

  Future<dynamic> createCanvas({String? title, List<String>? packIds, List<String>? initialFiles, String? lectureId}) =>
      post('/api/canvases', {
        if (title != null) 'title': title,
        if (packIds != null) 'pack_ids': packIds,
        if (lectureId != null) 'lecture_id': lectureId,
        if (initialFiles != null) 'initial_files': initialFiles,
      });

  Future<dynamic> patchCanvas(String id, Map<String, dynamic> changes) =>
      patch(canvasPath(id), changes);
  Future<dynamic> deleteCanvas(String id, {bool onlyEmpty=false}) =>
      _send('DELETE',canvasPath(id), query:onlyEmpty ? {'only_empty':'1'} : null);
  String _cardNotePath(String id, String card) =>
      '${canvasPath(id)}/cards/${Uri.encodeComponent(card)}/note';
  Future<Map> readCanvasOriginal(String id, String card) async =>
      await get('${canvasPath(id)}/cards/${Uri.encodeComponent(card)}/original') as Map;
  Future<Map> readCanvasCardNote(String id, String card) async =>
      await get(_cardNotePath(id, card)) as Map;
  Future<Map> saveCanvasCardNote(String id, String card, String documentId,
          String baseBody, String body) async =>
      await put(_cardNotePath(id, card), {
        'document_id': documentId, 'base_body': baseBody, 'body': body,
      }) as Map;
  Future<Map> courseCanvasHome(String id) async =>
      await post('/api/courses/${Uri.encodeComponent(id)}/canvas-home') as Map;
  Future<Map> canvasTabs(String id) async => await get('${canvasPath(id)}/tabs') as Map;
  Future<Map> createCanvasTab(String id, String title) async =>
      await post('${canvasPath(id)}/tabs', {'title': title}) as Map;

  Future<Map> listCanvasFolder(String id, [String path = '', String query = '']) async =>
      await get('${canvasPath(id)}/folder', {'path': path, if (query.isNotEmpty) 'q': query}) as Map;

  Future<Map> createCanvasFolder(String id, String path) async =>
      await post('${canvasPath(id)}/folder', {'path': path}) as Map;

  Future<Map> moveCanvasFile(String id, String path, String to) async =>
      await patch('${canvasPath(id)}/folder', {'path': path, 'to': to}) as Map;

  Future<dynamic> uploadCanvasFile(String id, String path, Stream<List<int>> bytes, int length) =>
      upload('${canvasPath(id)}/folder/file', {'path': path}, bytes, length);

  Future<http.StreamedResponse> readCanvasFile(String id, String path) async {
    final req = http.Request('GET', uri('${canvasPath(id)}/folder/file', {'path': path}))
      ..headers['Authorization'] = 'Bearer $token';
    final response = await req.send();
    if (response.statusCode != 200) {
      throw ApiError(response.statusCode, await response.stream.bytesToString());
    }
    return response;
  }

  Future<Map> parseFolderPDF(String id, String path) async =>
      await post('${canvasPath(id)}/folder/parse', {'path': path}, const Duration(minutes: 20)) as Map;

  Future<Map> placeCanvasFile(String id, String path) async =>
      await post('${canvasPath(id)}/folder/place', {'path': path}) as Map;

  Future<dynamic> readCanvasDocument(String id) => get('${canvasPath(id)}/document');
  /// Saves card header titles, edge anchors and connector styles with the document.
  Future<dynamic> saveCanvasDocument(String id, Map document) => put('${canvasPath(id)}/document', document);
  Future<dynamic> readCanvasViewport(String id) => get('${canvasPath(id)}/viewport');
  Future<dynamic> saveCanvasViewport(String id, Map viewport) => put('${canvasPath(id)}/viewport', viewport);

  Future<dynamic> prepareCanvasMedia(String id,Map query) => post('${canvasPath(id)}/media',query);
  Future<dynamic> canvasMediaTask(String id,String task) => get('${canvasPath(id)}/media/${Uri.encodeComponent(task)}');
  Future<dynamic> cancelCanvasMedia(String id,String task) => delete('${canvasPath(id)}/media/${Uri.encodeComponent(task)}');
  String canvasMediaUrl(String id,String object) => uri('${canvasPath(id)}/media-file/${Uri.encodeComponent(object)}',{'token':token}).toString();

  /// The selection may bind up to 24 sources, including grouped ink.
  Future<dynamic> canvasContext(String id, Map selection) => post('${canvasPath(id)}/context', selection);
  Future<dynamic> importCanvasAsset(String id, String name, Stream<List<int>> bytes, int length) =>
      upload('${canvasPath(id)}/assets', {'name': name}, bytes, length);
  Future<dynamic> attachCanvasLecture(String id,String pack,String lecture) =>
      post('${canvasPath(id)}/materials/attach',{'pack_id':pack,'lecture_id':lecture});
  Future<dynamic> attachCanvasMaterial(String id,String pack,String path) =>
      post('${canvasPath(id)}/materials/attach',{'pack_id':pack,'path':path});
  Future<dynamic> importCanvasMaterial(String id, String path) => post('${canvasPath(id)}/material', {'path': path});
  Future<dynamic> canvasPdfPage(String id, String source, int page) =>
      get('${canvasPath(id)}/pdf-page', {'source': source, 'page': page.toString()});
  Future<dynamic> canvasConversation(String id, String conversation) =>
      get('${canvasPath(id)}/conversations/${Uri.encodeComponent(conversation)}');
  Future<dynamic> saveCanvasConversation(String id, String conversation, Map data) =>
      put('${canvasPath(id)}/conversations/${Uri.encodeComponent(conversation)}', data);
  Future<dynamic> uploadCanvasAttachment(String id, Uint8List bytes, Map selection) =>
      _uploadAttachment('${canvasPath(id)}/attachments', bytes, selection);
  Future<dynamic> readCanvasAttachment(String id, String attachment) =>
      get('${canvasPath(id)}/attachments/${Uri.encodeComponent(attachment)}');
  String canvasAttachmentUrl(String id,String attachment) =>
      uri('${canvasPath(id)}/attachments/${Uri.encodeComponent(attachment)}/image', {'token':token}).toString();
  Future<dynamic> searchCanvasSources(String id,String q) => post('${canvasPath(id)}/sources/search', {'query':q});
  Future<dynamic> readCanvasSource(String id,Map source,{int offset=0,int limit=12000}) =>
      post('${canvasPath(id)}/sources/read',{'source':source,'offset':offset,'limit':limit});
  Future<dynamic> resolveCanvasSource(String id,Map source) => post('${canvasPath(id)}/sources/resolve',{'source':source});

  Future<dynamic> previewFolderSync(Map<String, dynamic> settings) =>
      post('/api/sync/folder/preview', settings);
  Future<dynamic> configureFolderSync(Map<String, dynamic> settings) =>
      put('/api/sync', {'kind': 'folder', ...settings});
  Future<dynamic> syncNow() => post('/api/sync/run');
  Future<dynamic> libraryCatalog({String? courseId}) => get(
    '/api/library/catalog${courseId == null ? '' : '?course_id=${Uri.encodeComponent(courseId)}'}',
  );
  Future<dynamic> createLocalCourse(String title, {String teacher = ''}) =>
      post('/api/local-courses', {'title': title, 'teacher': teacher});
  Future<dynamic> importLocalVideo(
    String course,
    String name,
    Stream<List<int>> data,
    int length,
  ) => upload(
    '/api/courses/${Uri.encodeComponent(course)}/local-videos',
    {'name': name},
    data,
    length,
  );
  Future<dynamic> uploadStudyAttachment(
    String lecture,
    Uint8List bytes,
    Map selection,
  ) => _uploadAttachment('/api/lectures/${Uri.encodeComponent(lecture)}/study-canvas/attachments', bytes, selection);

  Future<dynamic> _uploadAttachment(String path, Uint8List bytes, Map selection) async {
    final request = http.MultipartRequest('POST', uri(path))
          ..headers['Authorization'] = 'Bearer $token'
          ..fields['selection'] = jsonEncode(selection)
          ..files.add(
            http.MultipartFile.fromBytes(
              'image',
              bytes,
              filename: 'selection.png',
            ),
          );
    final response = await _client
        .send(request)
        .timeout(const Duration(seconds: 60));
    final text = await response.stream.bytesToString();
    final result = jsonDecode(text);
    if (response.statusCode >= 400)
      throw ApiError(response.statusCode, '${result['error']}');
    return result;
  }

  String studyAttachmentUrl(String lecture, String id) => uri(
    '/api/lectures/${Uri.encodeComponent(lecture)}/study-canvas/attachments/${Uri.encodeComponent(id)}/image',
    {'token': token},
  ).toString();
  Future<dynamic> searchStudySources(String lecture, String query) => post(
    '/api/lectures/${Uri.encodeComponent(lecture)}/study-canvas/sources/search',
    {'query': query},
  );
  Future<dynamic> readStudySource(
    String lecture,
    Map source, {
    int offset = 0,
    int limit = 12000,
  }) => post(
    '/api/lectures/${Uri.encodeComponent(lecture)}/study-canvas/sources/read',
    {'source': source, 'offset': offset, 'limit': limit},
  );
  Future<dynamic> resolveStudySource(String lecture, Map source) => post(
    '/api/lectures/${Uri.encodeComponent(lecture)}/study-canvas/sources/resolve',
    {'source': source},
  );
  Future<dynamic> studyConversation(String lecture, String id) => get(
    '/api/lectures/${Uri.encodeComponent(lecture)}/study-canvas/conversations/${Uri.encodeComponent(id)}',
  );
  Future<dynamic> saveStudyConversation(
    String lecture,
    String id,
    Map data,
  ) => put(
    '/api/lectures/${Uri.encodeComponent(lecture)}/study-canvas/conversations/${Uri.encodeComponent(id)}',
    data,
  );
  Future<dynamic> importStudyMaterial(String lecture, String path) => post(
    '/api/lectures/${Uri.encodeComponent(lecture)}/study-canvas/material',
    {'path': path},
  );
  String studyMediaUrl(String id, String object) => uri(
    '/api/lectures/${Uri.encodeComponent(id)}/study-canvas/media-file/${Uri.encodeComponent(object)}',
    {'token': token},
  ).toString();
  Future<dynamic> prepareStudyMedia(String id, Map query) => post(
    '/api/lectures/${Uri.encodeComponent(id)}/study-canvas/media',
    query,
  );
  Future<dynamic> studyMediaTask(String id, String task) => get(
    '/api/lectures/${Uri.encodeComponent(id)}/study-canvas/media/${Uri.encodeComponent(task)}',
  );
  Future<dynamic> cancelStudyMedia(String id, String task) => delete(
    '/api/lectures/${Uri.encodeComponent(id)}/study-canvas/media/${Uri.encodeComponent(task)}',
  );
  Future<dynamic> studyPDFPage(String id, String source, int page) => get(
    '/api/lectures/${Uri.encodeComponent(id)}/study-canvas/pdf-page?source=${Uri.encodeComponent(source)}&page=$page',
  );
  Future<dynamic> studyCanvas(String id) =>
      get('/api/lectures/${Uri.encodeComponent(id)}/study-canvas');
  Future<dynamic> studyContext(String id, Map<String, dynamic> selection) =>
      post(
        '/api/lectures/${Uri.encodeComponent(id)}/study-canvas/context',
        selection,
      );
  Future<dynamic> startCanvasRun(Map<String, dynamic> request) =>
      post('/agent/canvas/runs', request);
  Future<dynamic> openExternalCanvas(String id,{String? attachment}) => post('/agent/canvas/desk',{'canvas_id':id,'attachment_id':?attachment});
  Future<dynamic> closeExternalCanvas(String session) => delete('/agent/canvas/desk/${Uri.encodeComponent(session)}');
  Future<dynamic> canvasSkills() => get('/agent/canvas/skills');
  Future<dynamic> runCanvasSkill(Map<String,dynamic> skill) => post('/agent/canvas/skills/run',skill);
  Future<dynamic> canvasRun(String id) =>
      get('/agent/canvas/runs/${Uri.encodeComponent(id)}');
  Future<dynamic> cancelCanvasRun(String id) =>
      delete('/agent/canvas/runs/${Uri.encodeComponent(id)}');

  /// Whole-document saves retain version-4 image quarter_turns, sources and page-bound ink.
  Future<dynamic> saveStudyCanvas(String id, Map<String, dynamic> document) =>
      put('/api/lectures/${Uri.encodeComponent(id)}/study-canvas', document);
  Future<dynamic> importStudyAsset(
    String id,
    String name,
    Stream<List<int>> data,
    int length,
  ) => upload(
    '/api/lectures/${Uri.encodeComponent(id)}/study-canvas/assets',
    {'name': name},
    data,
    length,
  );
  Future<dynamic> importStudyCourseware(String id, String path) => post(
    '/api/lectures/${Uri.encodeComponent(id)}/study-canvas/assets?path=${Uri.encodeComponent(path)}',
  );

  /// Renders [page] of PDF bytes the app built, so the preview shows the
  /// file that will be saved.
  Future<dynamic> previewExportPDF(Uint8List pdf, int page) => upload(
    '/api/export/pdf-preview',
    {'page': '$page'},
    Stream.value(pdf),
    pdf.length,
  );
  Future<dynamic> transcriptReview(String id) =>
      get('/agent/transcript-review/${Uri.encodeComponent(id)}');
  Future<dynamic> startTranscriptReview(String id) =>
      post('/agent/transcript-review/${Uri.encodeComponent(id)}');
  Future<dynamic> cancelTranscriptReview(String id) =>
      delete('/agent/transcript-review/${Uri.encodeComponent(id)}');
  Future<dynamic> dismissTranscriptSuggestion(String id, String suggestionId) =>
      patch('/api/lectures/${Uri.encodeComponent(id)}/transcript-review', {
        'suggestion_id': suggestionId,
      });

  /// Streams a file as the raw request body (courseware upload).
  Future<dynamic> upload(
    String path,
    Map<String, String> query,
    Stream<List<int>> data,
    int length,
  ) async {
    final req = _UploadRequest(uri(path, query), data)
      ..headers['Authorization'] = 'Bearer $token'
      ..headers['Content-Type'] = 'application/octet-stream';
    if (length >= 0) req.contentLength = length;
    final res = await http.Response.fromStream(
      await _client.send(req).timeout(const Duration(minutes: 10)),
    );
    final text = utf8.decode(res.bodyBytes);
    dynamic out;
    try {
      out = text.isEmpty ? null : jsonDecode(text);
    } catch (_) {
      out = text;
    }
    if (res.statusCode >= 400)
      throw ApiError(
        res.statusCode,
        out is Map && out['error'] != null
            ? '${out['error']}'
            : 'HTTP ${res.statusCode}',
      );
    return out;
  }

  /// Streams a response into [dest] through a temporary file, reporting the
  /// bytes written so far (backup export).
  Future<int> download(
    String path,
    Map<String, String> query,
    File dest, {
    void Function(int bytes)? onProgress,
  }) async {
    final req = http.Request('GET', uri(path, query))
      ..headers['Authorization'] = 'Bearer $token';
    final res = await _client.send(req).timeout(const Duration(minutes: 2));
    if (res.statusCode >= 400) {
      final text = await res.stream.bytesToString();
      String msg = 'HTTP ${res.statusCode}';
      try {
        final m = jsonDecode(text);
        if (m is Map && m['error'] != null) msg = '${m['error']}';
      } catch (_) {}
      throw ApiError(res.statusCode, msg);
    }
    final tmp = File('${dest.path}.part');
    final sink = tmp.openWrite();
    var n = 0;
    try {
      await for (final chunk in res.stream) {
        sink.add(chunk);
        n += chunk.length;
        onProgress?.call(n);
      }
      await sink.close();
    } catch (_) {
      await sink.close().catchError((_) {});
      await tmp.delete().catchError((_) => tmp);
      rethrow;
    }
    if (await dest.exists())
      await dest.delete(); // Windows cannot rename over a file
    await tmp.rename(dest.path);
    return n;
  }

  /// Server-Sent Events as decoded JSON objects. Cancel the subscription to
  /// close the connection.
  Stream<Map<String, dynamic>> sse(
    String path, {
    String method = 'GET',
    Object? body,
  }) {
    late StreamController<Map<String, dynamic>> ctrl;
    http.Client? client;
    ctrl = StreamController(
      onListen: () async {
        client = http.Client();
        try {
          final req = http.Request(method, uri(path))..headers.addAll(_headers);
          req.headers['Accept'] = 'text/event-stream';
          if (body != null) req.body = jsonEncode(body);
          final res = await client!.send(req);
          if (res.statusCode >= 400) {
            final text = await res.stream.bytesToString();
            String msg = 'HTTP ${res.statusCode}';
            try {
              msg = (jsonDecode(text) as Map)['error']?.toString() ?? msg;
            } catch (_) {}
            ctrl.addError(ApiError(res.statusCode, msg));
            await ctrl.close();
            return;
          }
          final fields = <String>[];
          final lines = res.stream.transform(utf8.decoder).transform(const LineSplitter());
          await for (final line in lines) {
            if (line.startsWith('data:')) {
              fields.add(line.substring(line.startsWith('data: ') ? 6 : 5));
            } else if (line.isEmpty && fields.isNotEmpty) {
              final data = fields.join('\n');
              fields.clear();
              try {
                final event = jsonDecode(data);
                if (event is Map<String, dynamic>) ctrl.add(event);
              } on FormatException {
                // A broken frame must not hide later events on this stream.
              }
            }
          }
          await ctrl.close();
        } catch (e) {
          if (!ctrl.isClosed) {
            ctrl.addError(e);
            await ctrl.close();
          }
        }
      },
      onCancel: () => client?.close(),
    );
    return ctrl.stream;
  }
}

/// Go encodes empty slices as null; treat that as an empty list.
List jsonList(dynamic v) => v is List ? v : const [];

/// Let the HTTP client own the source subscription, including cancellation and
/// errors. Picker byte streams can have a narrower element type at runtime.
class _UploadRequest extends http.BaseRequest {
  _UploadRequest(Uri uri, this.data) : super('POST', uri);

  final Stream<List<int>> data;

  @override
  http.ByteStream finalize() {
    super.finalize();
    return http.ByteStream(data.cast<List<int>>());
  }
}
