import 'package:flutter/material.dart';

import 'chat_turn_actions.dart';
import '../study_canvas/study_citations.dart';
import '../study_canvas/canvas_workspace.dart';
import '../../core/api.dart';
import '../../core/chat_core.dart';
import '../assistant/assistant_controller.dart';

/// A read projection and commands for an existing session. A surface may come
/// and go without cancelling a run, persisting a draft or replaying appOps.
abstract interface class ChatSessionAdapter<T> {
  Api get api;
  String get thread;
  ChatCoreController get core;
  bool get busy;
  List<T> get rows;
  ChatMessageModel project(int index);
  String? get canvas;
  String? get space;
  List files(T row);
  bool running(T row);
  Future<bool> detach(T row, Map file);
  Future<void> submit(String text, {T? retry});
  Future<void> stop();
}

class AssistantSessionAdapter implements ChatSessionAdapter<ChatMessage> {
  AssistantSessionAdapter(this.session, {this.space, this.onAction})
    : rows = List.unmodifiable(session.messages);
  final AssistantController session;
  final ValueChanged<Map<String, dynamic>>? onAction;
  @override
  ChatMessageModel project(int index) {
    final m = rows[index];
    if (m.role == 'user') return ChatMessageModel(question: m.text);
    ChatMessage? user;
    for (var i = index - 1; i >= 0; i--) {
      if (rows[i].role == 'user') {
        user = rows[i];
        break;
      }
    }
    return ChatMessageModel(
      blocks: m.blocks,
      assistant: m,
      user: user,
      onAction: onAction,
      streaming: m.streaming,
      error: m.error,
      status: m.status,
    );
  }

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
  Future<void> submit(String text, {ChatMessage? retry}) =>
      retry == null ? session.send(text) : session.submitTurn(text, replace: retry);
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
    this.bind,
    this.live,
    this.progress,
  }) : rows = List.unmodifiable(turns.whereType<Map>());
  final CanvasTurnLinks Function(Map turn, bool newest)? bind;
  final Map? live;
  final String? progress;
  @override
  ChatMessageModel project(int index) {
    final t = rows[index], newest = index == rows.length - 1;
    return ChatMessageModel.canvas(
      t,
      links: bind?.call(t, newest),
      running: running(t),
      newest: newest,
      busy: busy,
      live: live,
      progress: progress,
    );
  }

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
  bool running(Map row) => row['state'] == 'preparing' || row['state'] == 'running';
  @override
  List files(Map row) => row['files'] as List? ?? const [];
  @override
  Future<void> submit(String text, {Map? retry}) => send(text, retry);
  @override
  Future<void> stop() => cancel();
}

/// Data and navigation for a projected turn. A paired canvas turn contributes
/// both sides, a chat history entry contributes just its own side.
class ChatMessageModel {
  factory ChatMessageModel.canvas(
    Map t, {
    CanvasTurnLinks? links,
    bool running = false,
    bool newest = false,
    bool busy = false,
    Map? live,
    String? progress,
  }) {
    final failed = t['error'] != null || const {'interrupted', 'error', 'cancelled'}.contains(t['state']);
    final answer = '${t['answer'] ?? ''}';
    final pending = !failed && (running || newest && busy && answer.isEmpty && live != null);
    final text = answer.isEmpty && newest && pending ? '${live?['partial_answer'] ?? ''}' : answer;
    final result = t['result'] as Map?;
    return ChatMessageModel(
      question: t['question'] as String?,
      id: '${t['id'] ?? ''}',
      turn: t,
      links: links,
      blocks: [if (text.isNotEmpty) ChatBlock.text(text)],
      streaming: pending,
      status: pending && text.isEmpty ? progress : null,
      error: failed ? '${t['error'] ?? ''}' : null,
      evidence: studyTurnEvidence(t),
      activities: ((t['activities'] ?? result?['activities']) as List? ?? const []).whereType<Map>().toList(),
    );
  }
  const ChatMessageModel({
    this.id = '',
    this.question,
    this.blocks = const [],
    this.assistant,
    this.user,
    this.turn,
    this.streaming = false,
    this.error,
    this.status,
    this.evidence,
    this.activities = const [],
    this.links,
    this.onAction,
  });
  final String id;
  final String? question, status, error;
  final List<ChatBlock> blocks;
  final bool streaming;
  final ChatMessage? assistant, user;
  final Map? turn;
  final List<Map>? evidence;
  final List<Map> activities;
  final CanvasTurnLinks? links;
  final ValueChanged<Map<String, dynamic>>? onAction;
}

/// Capabilities are optional, in particular for read-only historical messages.
class CanvasTurnLinks {
  const CanvasTurnLinks(
    this.owner, {
    this.anchor,
    this.answerAnchor,
    this.minimumHeight = 0,
    this.branch,
    this.onFollowup,
    this.onHover,
    this.focusSource,
    this.pinConversation,
    this.history = const [],
    this.thinkingOpen = false,
    this.toggleThinking,
    this.activityOpen = false,
    this.toggleActivity,
    this.enableVisuals,
    this.copied,
    this.keep,
    this.correct,
    this.regenerate,
    this.cite,
    this.undoQuiz,
    this.retry,
    this.binding = false,
  });
  final CanvasWorkspace owner;
  final Key? anchor, answerAnchor;
  final double minimumHeight;
  final ChatBranch? branch;
  final String? pinConversation, focusSource;
  final List history;
  final bool activityOpen, thinkingOpen, binding;
  final VoidCallback? toggleActivity, toggleThinking, enableVisuals, copied, keep, retry;
  final ValueChanged<String>? correct, onFollowup;
  final ValueChanged<String?>? onHover;
  final Future<void> Function()? regenerate;
  final ValueChanged<Map>? cite, undoQuiz;
}
