import '../../core/api.dart';
import '../../core/chat_core.dart';
import 'assistant_controller.dart';

/// A read projection and commands for an existing session. A surface may come
/// and go without cancelling a run, persisting a draft or replaying appOps.
abstract interface class ChatSessionAdapter<T> {
  Api get api;
  String get thread;
  ChatCoreController get core;
  bool get busy;
  List<T> get rows;
  String? get canvas;
  String? get space;
  List files(T row);
  bool running(T row);
  Future<bool> detach(T row, Map file);
  Future<void> submit(String text, {T? retry});
  Future<void> stop();
}

class AssistantSessionAdapter implements ChatSessionAdapter<ChatMessage> {
  AssistantSessionAdapter(this.session, {this.space})
    : rows = List.unmodifiable(session.messages);
  final AssistantController session;
  @override
  final List<ChatMessage> rows;
  @override
  final String? space;
  @override
  Api get api => session.app.api;
  @override
  String get thread => session.thread;
  @override
  String? get canvas => null;
  @override
  ChatCoreController get core => session.core;
  @override
  bool get busy => session.busy || session.loadingSession;
  @override
  bool running(ChatMessage m) => m.streaming || m.blocks.any((b) => b.running);
  @override
  List files(ChatMessage m) => m.files;
  @override
  Future<bool> detach(ChatMessage row, Map file) => session.detach(row, file);
  @override
  Future<void> submit(String text, {ChatMessage? retry}) => retry == null
      ? session.send(text)
      : session.submitTurn(text, replace: retry);
  @override
  Future<void> stop() => session.stop();
}

class CanvasConversationAdapter implements ChatSessionAdapter<Map> {
  CanvasConversationAdapter({
    required this.api,
    required this.thread,
    required this.canvas,
    required this.core,
    required Iterable turns,
    required this.busy,
    required this.send,
    required this.cancel,
    required this.remove,
  }) : rows = List.unmodifiable(turns.whereType<Map>());
  @override
  final Api api;
  @override
  final String thread, canvas;
  @override
  String? get space => null;
  @override
  final ChatCoreController core;
  @override
  final bool busy;
  @override
  final List<Map> rows;
  final Future<void> Function(String, Map?) send;
  final Future<void> Function() cancel;
  final Future<bool> Function(Map, Map) remove;
  @override
  Future<bool> detach(Map row, Map file) => remove(row, file);
  @override
  bool running(Map row) =>
      row['state'] == 'preparing' || row['state'] == 'running';
  @override
  List files(Map row) => row['files'] as List? ?? const [];
  @override
  Future<void> submit(String text, {Map? retry}) => send(text, retry);
  @override
  Future<void> stop() => cancel();
}
