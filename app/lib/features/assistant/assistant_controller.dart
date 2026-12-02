import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../core/activity_tracker.dart';
import '../../core/api.dart';
import '../../core/app_state.dart';
import '../../core/format.dart';
import 'bot_avatar.dart';
import '../../l10n/l10n.dart';

/// One rendered piece of an assistant turn.
class ChatBlock {
  ChatBlock.text([this.text = '']) : kind = 'text';
  ChatBlock.thinking([this.text = '']) : kind = 'thinking';
  ChatBlock.tool({required this.id, required this.name, this.args}) : kind = 'tool', text = '';

  final String kind; // text | thinking | tool
  String text;
  String id = '';
  String name = '';
  Object? args;
  bool running = false;
  bool error = false;
  String result = '';
  Map<String, dynamic>? details;
  int ms = 0;

  List<Map<String, dynamic>> get actions =>
      ((details?['actions'] as List?) ?? const []).whereType<Map>().map((e) => e.cast<String, dynamic>()).toList();

  /// An app operation the bot ran (`details.app`): open, player, prefs or done.
  Map<String, dynamic>? get appOp => (details?['app'] as Map?)?.cast<String, dynamic>();

  /// A change waiting on a card (`details.proposal`), with its current state.
  Map<String, dynamic>? get proposal => (details?['proposal'] as Map?)?.cast<String, dynamic>();
}

class ChatMessage {
  ChatMessage.user(this.text, {this.canvas}) : role = 'user';
  ChatMessage.assistant() : role = 'assistant', text = '', canvas = null;
  final Map<String, dynamic>? canvas;

  String? evidenceCanvas;
  List<Map> evidence = const [];
  void readEvidence(Map data) {
    if (data['canvas_id'] is! String || data['evidence'] is! List) return;
    evidenceCanvas = data['canvas_id'] as String;
    evidence = (data['evidence'] as List).whereType<Map>().toList();
  }

  final String role;
  final String text;
  final List<ChatBlock> blocks = [];
  bool streaming = false;
  String? error;
  String? status;
  String? model;
  Map<String, dynamic>? usage;

  ChatBlock? get lastBlock => blocks.isEmpty ? null : blocks.last;
}

class ChatSession {
  ChatSession(this.j);
  final Map<String, dynamic> j;
  String get id => '${j['id']}';
  String get title => '${j['title'] ?? l10n.chatNew}';
  String get kind => '${j['kind'] ?? 'chat'}';
  String get courseId => '${j['course_id'] ?? ''}';
  String get course => '${j['course'] ?? ''}';
  DateTime get modified => DateTime.tryParse('${j['modified']}')?.toLocal() ?? DateTime.fromMillisecondsSinceEpoch(0);
  int get messages => (j['messages'] as num?)?.toInt() ?? 0;
}

/// Talks to the embedded Pi agent host (proxied by daemon under /agent).
class AssistantController extends ChangeNotifier {
  AssistantController(this.app, this.screen, this.players) {
    app.addListener(_onApp);
    _events = app.events.listen(_onAppEvent);
  }
  final AppState app;
  final ScreenContext screen;
  final PlayerHub players;

  List<ChatSession> sessions = [];
  String? sessionId;
  List<ChatMessage> messages = [];
  bool loadingSession = false;

  /// Token, cost and context usage of the open session (from Pi's session stats).
  Map<String, dynamic>? stats;
  bool compacting = false;
  Map<String, dynamic>? models;
  Object? modelsError;
  StreamSubscription? _stream;
  Completer<void>? _turnDone;
  StreamSubscription? _events;
  bool _wasReady = false;
  bool _disposed = false;

  bool get ready => app.agentReady;
  bool get busy => messages.isNotEmpty && messages.last.streaming;
  String get agentState => '${app.agent['state'] ?? 'starting'}';
  String get agentError => '${app.agent['error'] ?? ''}';

  Map<String, dynamic>? get selected => models?['selected'] as Map<String, dynamic>?;
  String get modelLabel {
    final s = selected;
    if (s == null) return l10n.modelNone;
    return '${s['model']}';
  }

  String get thinking => '${(models?['prefs'] as Map?)?['thinking'] ?? 'medium'}';

  /// How the assistant's changes run: 'auto' at once with 撤销, 'ask' as
  /// cards the user applies (docs/specs/0016-agent-acts.md).
  String get approval => (models?['prefs'] as Map?)?['approval'] == 'ask' ? 'ask' : 'auto';

  /// Switches [approval], showing the new mode before the agent answers.
  Future<void> setApproval(String mode) async {
    final prefs = models?['prefs'];
    final was = approval;
    if (prefs is Map) {
      prefs['approval'] = mode;
      notifyListeners();
    }
    try {
      await setPrefs({'approval': mode});
    } catch (_) {
      if (prefs is Map) prefs['approval'] = was;
      notifyListeners();
      rethrow;
    }
  }

  void _onApp() {
    if (ready && !_wasReady) {
      _wasReady = true;
      unawaited(refreshSessions());
      unawaited(loadModels());
      unawaited(loadBot(openThread: _selection == 0));
      if (_appState != null) unawaited(pushAppState(_appState!));
    } else if (!ready) {
      _wasReady = false;
    }
  }

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  // ---- models ----

  Future<void> _preferenceWrite = Future.value();
  int _prefsGeneration = 0;
  Object? _preferenceError;

  Future<void> loadModels() async {
    final generation = _prefsGeneration;
    await _preferenceWrite;
    try {
      final result = (await app.api.get('/agent/models') as Map).cast<String, dynamic>();
      if (generation != _prefsGeneration) return;
      models = result;
      modelsError = null;
    } catch (e) {
      modelsError = e;
    }
    notifyListeners();
  }

  Future<void> waitForPreferences() async {
    await _preferenceWrite;
    if (_preferenceError != null) throw StateError(l10n.modelPrefsSaveFailed);
  }

  Future<void> setPrefs(Map<String, dynamic> patch) {
    final changesModel = patch.containsKey('provider') || patch.containsKey('model');
    ++_prefsGeneration;
    final write = _preferenceWrite.then((_) async {
      models = (await app.api.put('/agent/prefs', patch) as Map).cast<String, dynamic>();
      modelsError = null;
      if (changesModel) _preferenceError = null;
      notifyListeners();
    });
    _preferenceWrite = write.catchError((Object e) {
      modelsError = e;
      if (changesModel) _preferenceError = e;
      notifyListeners();
    });
    return write;
  }

  Future<void> setKey(String provider, String key) async {
    models = (await app.api.put('/agent/providers/${Uri.encodeComponent(provider)}/key', {'api_key': key}) as Map).cast<String, dynamic>();
    notifyListeners();
  }

  Future<void> upsertProvider(String id, Map<String, dynamic> body) async {
    models = (await app.api.put('/agent/providers/${Uri.encodeComponent(id)}', body) as Map).cast<String, dynamic>();
    notifyListeners();
  }

  Future<void> removeProvider(String id) async {
    models = (await app.api.delete('/agent/providers/${Uri.encodeComponent(id)}') as Map).cast<String, dynamic>();
    notifyListeners();
  }

  /// Model IDs offered by an endpoint, enriched with models.dev metadata.
  Future<List<Map<String, dynamic>>> discover({String? provider, String? baseUrl, String? api, String? apiKey, String? catalogId}) async {
    final r = await app.api.post('/agent/discover', {
      'provider': ?provider,
      'base_url': ?baseUrl,
      'api': ?api,
      'api_key': ?apiKey,
      'catalog_id': ?catalogId,
    }) as Map;
    return jsonList(r['models']).whereType<Map>().map((e) => e.cast<String, dynamic>()).toList();
  }

  List<Map<String, dynamic>>? _catalog;

  /// models.dev provider directory (cached by the agent host for a day).
  Future<List<Map<String, dynamic>>> catalogProviders({bool refresh = false}) async {
    if (_catalog != null && !refresh) return _catalog!;
    final r = await app.api.get('/agent/catalog/providers', refresh ? {'refresh': '1'} : null) as Map;
    return _catalog = jsonList(r['providers']).whereType<Map>().map((e) => e.cast<String, dynamic>()).toList();
  }

  Future<List<Map<String, dynamic>>> catalogModels(String id) async {
    final r = await app.api.get('/agent/catalog/providers/${Uri.encodeComponent(id)}/models') as Map;
    return jsonList(r['models']).whereType<Map>().map((e) => e.cast<String, dynamic>()).toList();
  }

  /// Metadata of the selected model from the provider registry.
  Map<String, dynamic>? get selectedModelInfo {
    final s = selected;
    if (s == null) return null;
    for (final p in jsonList(models?['providers']).whereType<Map>()) {
      if (p['id'] != s['provider']) continue;
      for (final m in jsonList(p['models']).whereType<Map>()) {
        if (m['id'] == s['model']) return m.cast<String, dynamic>();
      }
    }
    return null;
  }

  Future<Map<String, dynamic>> testProvider(String id, String model) async =>
      (await app.api.post('/agent/providers/${Uri.encodeComponent(id)}/test', {'model': model}) as Map).cast<String, dynamic>();

  /// Copies custom providers and API keys from the Pi CLI; returns a summary.
  Future<String> importPi() async {
    final r = (await app.api.post('/agent/import/pi') as Map).cast<String, dynamic>();
    models = (r['models'] as Map).cast<String, dynamic>();
    notifyListeners();
    final imp = (r['imported'] as Map?) ?? const {};
    return l10n.modelsImported(imp['providers'] ?? 0, imp['keys'] ?? 0);
  }

  // ---- the resident bot (docs/specs/0007-resident-bot-and-course-agents.md) ----

  /// GET /agent/bot: name, shape, color, persona, session_id, memory switches.
  Map<String, dynamic> bot = const {};
  String get botName => '${bot['name'] ?? l10n.botDefaultName}';
  String get botShape => '${bot['shape'] ?? kDefaultBotShape}';
  String get botColor => '${bot['color'] ?? 'theme'}';
  bool consolidating = false;

  // An explicit selection supersedes outstanding startup and history reads.
  int _selection = 0;
  String _sessionKind = 'chat';
  String? _lastGlobalSession;

  bool get _globalSession => _sessionKind == 'chat' || _sessionKind == 'bot';

  Future<bool> prepareCanvasChat() async {
    if (loadingSession) return false;
    if (_globalSession) return true;
    if (busy) return false;
    final id = _lastGlobalSession ?? bot['session_id'] as String?;
    if (id == null || id.isEmpty) {
      newPlainChat();
      return true;
    }
    await openSession(id);
    return !_disposed && sessionId == id && !loadingSession && _globalSession;
  }
  ({String id, String title})? course;

  bool composerFocused = false;
  DateTime? _happyUntil, _confusedUntil;
  Timer? _moodTimer;

  /// Memory files changed (by the bot or a consolidation run); the bot page reloads.
  final memoryChanged = ValueNotifier<int>(0);

  final _appOps = StreamController<Map<String, dynamic>>.broadcast();

  /// App operations from tool results as they happen (never from history).
  Stream<Map<String, dynamic>> get appOps => _appOps.stream;

  BotMood get mood {
    final now = DateTime.now();
    if (busy) {
      final r = messages.last;
      if (r.blocks.any((b) => b.kind == 'tool' && b.running)) return BotMood.working;
      final b = r.lastBlock;
      if (b != null && b.kind == 'text' && b.text.isNotEmpty) return BotMood.talking;
      return BotMood.thinking;
    }
    if (_confusedUntil != null && now.isBefore(_confusedUntil!)) return BotMood.confused;
    if (_happyUntil != null && now.isBefore(_happyUntil!)) return BotMood.happy;
    if (consolidating) return BotMood.dreaming;
    if (pendingProposals > 0) return BotMood.notify;
    if (composerFocused) return BotMood.listening;
    return BotMood.idle;
  }

  /// Cards in the open conversation that still wait for the user.
  int get pendingProposals {
    var n = 0;
    for (final m in messages) {
      for (final b in m.blocks) {
        if (b.proposal?['state'] == 'pending') n++;
      }
    }
    return n;
  }

  void _flash({bool happy = false, bool confused = false}) {
    final until = DateTime.now().add(const Duration(milliseconds: 2400));
    if (happy) _happyUntil = until;
    if (confused) _confusedUntil = until;
    _moodTimer?.cancel();
    _moodTimer = Timer(const Duration(milliseconds: 2500), notifyListeners);
  }

  void setComposerFocused(bool v) {
    if (v == composerFocused) return;
    composerFocused = v;
    notifyListeners();
  }

  void _onAppEvent(Map<String, dynamic> e) {
    if (e['type'] != 'bot_event') return;
    final d = (e['data'] as Map?)?.cast<String, dynamic>() ?? const {};
    switch (d['kind']) {
      case 'consolidating':
        consolidating = true;
      case 'consolidated':
      case 'failed':
        consolidating = false;
        memoryChanged.value++;
        unawaited(loadBot());
      case 'memory_changed':
        memoryChanged.value++;
    }
    notifyListeners();
  }

  Future<void> loadBot({bool openThread = false}) async {
    try {
      bot = (await app.api.get('/agent/bot') as Map).cast<String, dynamic>();
      consolidating = bot['consolidating'] == true;
      notifyListeners();
      final id = bot['session_id'];
      if (openThread && id is String && id.isNotEmpty && _selection == 0 && !_disposed && !busy) await openSession(id);
    } catch (_) {}
  }

  Future<void> updateBot(Map<String, dynamic> patch) async {
    bot = (await app.api.put('/agent/bot', patch) as Map).cast<String, dynamic>();
    notifyListeners();
  }

  /// Starts a new bot thread; memory stays.
  Future<void> resetBot() async {
    final previous = bot['session_id'];
    bot = (await app.api.post('/agent/bot/reset') as Map).cast<String, dynamic>();
    if (previous != null && previous == sessionId && !busy) newPlainChat();
    notifyListeners();
  }

  Future<void> consolidateNow() async {
    bot = (await app.api.post('/agent/bot/memory/consolidate') as Map).cast<String, dynamic>();
    consolidating = bot['consolidating'] == true;
    notifyListeners();
  }

  Future<List<Map<String, dynamic>>> memoryFiles() async =>
      jsonList(await app.api.get('/agent/bot/memory')).whereType<Map>().map((e) => e.cast<String, dynamic>()).toList();

  Future<Map<String, dynamic>> readMemory(String path) async =>
      (await app.api.get('/agent/bot/memory/file', {'path': path}) as Map).cast<String, dynamic>();

  Future<void> writeMemory(String path, String content, {String? baseHash}) async {
    await app.api.put('/agent/bot/memory/file', {'path': path, 'content': content, 'base_hash': ?baseHash});
    memoryChanged.value++;
  }

  Future<void> deleteMemory(String path) async {
    await app.api.call('DELETE', '/agent/bot/memory/file?path=${Uri.encodeQueryComponent(path)}');
    memoryChanged.value++;
  }

  Future<List<Map<String, dynamic>>> memoryRuns() async =>
      jsonList(await app.api.get('/agent/bot/memory/runs')).whereType<Map>().map((e) => e.cast<String, dynamic>()).toList();

  Map<String, dynamic>? _appState;

  /// Sends the app preferences the bot may read (PUT /agent/app-state).
  Future<void> pushAppState(Map<String, dynamic> prefs) async {
    _appState = prefs;
    if (!ready) return;
    try {
      await app.api.put('/agent/app-state', prefs);
    } catch (_) {}
  }

  /// Opens the most recent session for this pack, or prepares a new one.
  Future<void> openCourseAgent(String courseId, String title, {bool fresh = false}) async {
    if (busy) return;
    final selection = _select(pack: (id: courseId, title: title), loading: !fresh);
    if (fresh) return;
    await refreshSessions();
    if (_disposed || _selection != selection) return;
    final latest = sessions.where((s) => s.kind == 'course' && s.courseId == courseId).firstOrNull;
    if (latest != null) {
      await openSession(latest.id);
    } else {
      loadingSession = false;
      notifyListeners();
    }
  }

  int _select({String? id, ({String id, String title})? pack, bool loading = false}) {
    if (_globalSession && sessionId != null) _lastGlobalSession = sessionId;
    _sessionKind = id != null ? 'loading' : pack == null ? 'chat' : 'course';
    final selection = ++_selection;
    sessionId = id;
    course = pack;
    messages = [];
    stats = null;
    compacting = false;
    loadingSession = loading;
    notifyListeners();
    return selection;
  }

  Future<Map<String, dynamic>> _proposal(ChatBlock b, String action) async {
    final id = '${b.proposal?['id']}';
    final r = (await app.api.post('/agent/proposals/$id/$action') as Map).cast<String, dynamic>();
    final p = {...?b.proposal, 'state': r['state']};
    b.details = {...?b.details, 'proposal': p};
    notifyListeners();
    final result = (r['result'] as Map?)?.cast<String, dynamic>();
    if (result?['app'] is Map) _appOps.add({'op': 'prefs', 'set': result!['app'], 'silent': true});
    return r;
  }

  Future<void> applyProposal(ChatBlock b) async {
    await _proposal(b, 'apply');
    _flash(happy: true);
  }

  Future<void> dismissProposal(ChatBlock b) => _proposal(b, 'dismiss');

  Future<void> undoProposal(ChatBlock b) => _proposal(b, 'undo');

  /// Undoes an operation applied at once (its chip's 撤销).
  Future<void> undoApplied(ChatBlock b) async {
    final id = '${b.appOp?['proposal_id'] ?? ''}';
    if (id.isEmpty) return;
    final r = (await app.api.post('/agent/proposals/$id/undo') as Map).cast<String, dynamic>();
    b.details = {...?b.details, 'app': {...?b.appOp, 'undone': true}};
    final result = (r['result'] as Map?)?.cast<String, dynamic>();
    if (result?['app'] is Map) _appOps.add({'op': 'prefs', 'set': result!['app'], 'silent': true});
    notifyListeners();
  }

  // ---- sessions ----

  Future<void> refreshSessions() async {
    try {
      sessions = jsonList(await app.api.get('/agent/sessions')).map((e) => ChatSession((e as Map).cast<String, dynamic>())).toList();
      notifyListeners();
    } catch (_) {}
  }

  void newPlainChat() {
    if (!busy) _select();
  }

  Future<void> openSession(String id) async {
    if (busy) return;
    final selection = _select(id: id, loading: true);
    try {
      final r = (await app.api.get('/agent/sessions/$id') as Map).cast<String, dynamic>();
      if (_disposed || selection != _selection) return;
      messages = _fromHistory(jsonList(r['messages']));
      stats = (r['stats'] as Map?)?.cast<String, dynamic>();
      final cid = '${r['course_id'] ?? ''}';
      _sessionKind = '${r['kind'] ?? (cid.isEmpty ? 'chat' : 'course')}';
      course = cid.isEmpty ? null : (id: cid, title: '${r['course'] ?? ''}');
    } catch (e) {
      if (_disposed || selection != _selection) return;
      messages = [ChatMessage.assistant()..error = l10n.chatOpenFailed(e)];
    }
    loadingSession = false;
    notifyListeners();
  }

  Future<void> deleteSession(String id) async {
    await app.api.deleteAssistantSession(id);
    sessions.removeWhere((s) => s.id == id);
    if (sessionId == id) newPlainChat();
    if (_lastGlobalSession == id) _lastGlobalSession = null;
    notifyListeners();
  }

  List<ChatMessage> _fromHistory(List raw) {
    final out = <ChatMessage>[];
    final toolIndex = <String, ChatBlock>{};
    for (final m in raw.whereType<Map>()) {
      switch (m['role']) {
        case 'user':
          out.add(ChatMessage.user('${m['text'] ?? ''}', canvas: (m['canvas'] as Map?)?.cast<String, dynamic>()));
        case 'assistant':
          // Consecutive assistant/tool messages render as one turn.
          final turn = out.isNotEmpty && out.last.role == 'assistant' ? out.last : (ChatMessage.assistant()..also(out.add));
          turn.readEvidence(m);
          for (final b in jsonList(m['blocks']).whereType<Map>()) {
            switch (b['type']) {
              case 'text':
                if ('${b['text']}'.trim().isNotEmpty) turn.blocks.add(ChatBlock.text('${b['text']}'));
              case 'thinking':
                if ('${b['text']}'.trim().isNotEmpty) turn.blocks.add(ChatBlock.thinking('${b['text']}'));
              case 'tool':
                final tb = ChatBlock.tool(id: '${b['id']}', name: '${b['name']}', args: b['args']);
                toolIndex[tb.id] = tb;
                turn.blocks.add(tb);
            }
          }
          if (m['error'] != null) turn.error = '${m['error']}';
          if (m['usage'] is Map) turn.usage = (m['usage'] as Map).cast<String, dynamic>();
          turn.model = m['model']?.toString();
        case 'tool':
          final tb = toolIndex['${m['id']}'];
          if (tb != null) {
            tb.result = '${m['text'] ?? ''}';
            tb.error = m['error'] == true;
            if (m['details'] is Map) tb.details = (m['details'] as Map).cast<String, dynamic>();
          }
      }
    }
    return out;
  }

  // ---- chat ----

  Map<String, String> _context() {
    final c = <String, String>{...screen.value};
    final p = players.value;
    if (p != null) {
      c['player_lecture_id'] = p.lectureId;
      c['player_position'] = '${fmtClock(p.positionMs)} (${p.positionMs ~/ 1000}s)';
    }
    c['now'] = DateTime.now().toIso8601String().substring(0, 16);
    return c;
  }

  Future<void> send(String text, {Map<String, dynamic>? canvas, VoidCallback? onStarted}) async {
    final msg = text.trim();
    if (msg.isEmpty || loadingSession || busy || !ready) return;
    if (canvas != null && !_globalSession && !await prepareCanvasChat()) return;
    final selection = _selection;
    await _preferenceWrite;
    if (_disposed || selection != _selection || busy || !ready || loadingSession || canvas != null && !_globalSession) return;
    if (_selection == 0) _selection++;
    if (_preferenceError != null) {
      final reply = ChatMessage.assistant()..error = l10n.modelPrefsSaveFailed;
      messages = [...messages, reply];
      notifyListeners();
      return;
    }
    final canvasId = canvas?['id'] as String?;
    ActivityTracker.instance?.count('ask', lectureId: canvasId == null
        ? players.value?.lectureId ?? '' : canvasId.startsWith('lec:') ? canvasId.substring(4) : '');
    final reply = ChatMessage.assistant()..streaming = true;
    messages = [...messages, ChatMessage.user(msg, canvas: canvas), reply];
    onStarted?.call();
    final done = _turnDone = Completer<void>();
    _stream = app.api.sse('/agent/chat', method: 'POST', body: {
      'session_id': ?sessionId,
      if (sessionId == null) 'course_id': ?course?.id,
      if (selected case final choice?) 'model_choice': {'provider':choice['provider'],'model':choice['model']},
      'message': msg,
      if (canvas == null) 'context': _context() else 'canvas': canvas,
    }).listen(
      (e) { if (_turnDone == done) _onEvent(reply, e); },
      onError: (Object e) {
        if (_turnDone != done) return;
        reply.error = e is ApiError ? e.message : '$e';
        _finish(reply, done);
      },
      onDone: () => _finish(reply, done),
      cancelOnError: true,
    );
    notifyListeners();
    await done.future;
    if (!_disposed) unawaited(refreshSessions());
  }

  void _onEvent(ChatMessage r, Map<String, dynamic> e) {
    switch (e['type']) {
      case 'start':
        sessionId = '${e['session_id']}';
        _sessionKind = e['kind'] as String? ?? _sessionKind;
        r.model = e['model']?.toString();
        if (e['kind'] == 'bot') bot = {...bot, 'session_id': sessionId};
      case 'block':
        r.error = null;
        r.blocks.add(e['kind'] == 'thinking' ? ChatBlock.thinking() : ChatBlock.text());
        r.status = null;
      case 'text':
        r.readEvidence(e);
        final b = r.lastBlock;
        if (b == null || b.kind != 'text') r.blocks.add(ChatBlock.text());
        r.lastBlock!.text += '${e['delta']}';
      case 'thinking':
        final b = r.lastBlock;
        if (b == null || b.kind != 'thinking') r.blocks.add(ChatBlock.thinking());
        r.lastBlock!.text += '${e['delta']}';
      case 'tool_call':
        r.blocks.add(ChatBlock.tool(id: '${e['id']}', name: '${e['name']}', args: e['args']));
      case 'tool_start':
        final b = _tool(r, '${e['id']}') ?? (ChatBlock.tool(id: '${e['id']}', name: '${e['name']}', args: e['args'])..also(r.blocks.add));
        b.running = true;
      case 'tool_end':
        final b = _tool(r, '${e['id']}');
        if (b != null) {
          b.running = false;
          b.error = e['error'] == true;
          b.result = '${e['text'] ?? ''}';
          b.ms = (e['ms'] as num?)?.toInt() ?? 0;
          if (e['details'] is Map) b.details = (e['details'] as Map).cast<String, dynamic>();
          final op = b.appOp;
          if (op != null && !b.error) _appOps.add(op);
        }
      case 'message_end':
        if (e['usage'] is Map) {
          final u = (e['usage'] as Map).cast<String, dynamic>();
          final prev = r.usage;
          r.usage = prev == null
              ? u
              : {
                  'input': ((prev['input'] as num?) ?? 0) + ((u['input'] as num?) ?? 0),
                  'output': ((prev['output'] as num?) ?? 0) + ((u['output'] as num?) ?? 0),
                  'cost': ((prev['cost'] as num?) ?? 0) + ((u['cost'] as num?) ?? 0),
                };
        }
        r.error = e['error']?.toString();
      case 'status':
        if (e['retrying'] == true) r.error = null;
        r.status = '${e['text']}';
      case 'error':
        r.error = '${e['message']}';
      case 'done':
        if (e['stats'] is Map) stats = (e['stats'] as Map).cast<String, dynamic>();
    }
    notifyListeners();
  }

  ChatBlock? _tool(ChatMessage r, String id) {
    for (final b in r.blocks.reversed) {
      if (b.kind == 'tool' && b.id == id) return b;
    }
    return null;
  }

  void _finish(ChatMessage r, Completer<void> done) {
    if (_turnDone != done) return;
    _turnDone = null;
    done.complete();
    if (r.streaming) r.error == null ? _flash(happy: true) : _flash(confused: true);
    r.streaming = false;
    r.status = null;
    for (final b in r.blocks) {
      b.running = false;
    }
    _stream = null;
    notifyListeners();
  }

  Future<void> stop() async {
    final done = _turnDone, stream = _stream;
    if (done == null || stream == null) return;
    final reply = messages.last, id = sessionId;
    if (id != null) {
      try {
        await app.api.post('/agent/sessions/$id/abort');
      } catch (_) {}
    }
    if (_turnDone != done) return;
    await stream.cancel();
    _finish(reply, done);
  }

  /// Summarises older turns so the conversation fits the context window again.
  Future<void> compact() async {
    final id = sessionId;
    if (id == null || busy || compacting || loadingSession) return;
    final selection = _selection;
    compacting = true;
    notifyListeners();
    try {
      final r = await app.api.post('/agent/sessions/$id/compact') as Map;
      if (selection == _selection) stats = (r['stats'] as Map?)?.cast<String, dynamic>();
    } finally {
      if (selection == _selection) {
        compacting = false;
        notifyListeners();
      }
    }
  }

  /// Regenerate: resend the last user message in a fresh turn.
  Future<void> retryLast({Map<String, dynamic>? canvas}) async {
    final last = messages.lastWhere((m) => m.role == 'user', orElse: () => ChatMessage.user(''));
    if (last.text.isEmpty) return;
    await send(last.text, canvas: last.canvas ?? canvas);
  }

  @override
  void dispose() {
    _disposed = true;
    _turnDone?.complete();
    _turnDone = null;
    app.removeListener(_onApp);
    _stream?.cancel();
    _events?.cancel();
    _moodTimer?.cancel();
    _appOps.close();
    memoryChanged.dispose();
    super.dispose();
  }
}

extension _Also<T> on T {
  void also(void Function(T) f) => f(this);
}
