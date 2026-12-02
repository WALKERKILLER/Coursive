part of 'study_canvas.dart';

class _CanvasConversationArchive {
  final threads = <String, _CanvasThread>{};
  final bodies = <String, GlobalKey<_ConversationBodyState>>{};
  final initialData = <String, Map>{};
  String? current;
  bool open = false;
  final messageScroll = <String?, ScrollController>{};

  void close() {
    open = false;
    current = null;
  }
}
