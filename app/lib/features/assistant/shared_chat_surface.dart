import 'package:flutter/material.dart';

import 'attachment_composer.dart';
import 'attachment_preview.dart';
import 'chat_session_adapter.dart';

/// Layout and accessibility are common. Renderers supply native tool,
/// evidence and approval widgets without serializing them into Markdown.
class ChatRow<T> {
  const ChatRow(this.session, this.index);
  final ChatSessionAdapter<T> session;
  final int index;
  T get value => session.rows[index];
  bool get newest => index == session.rows.length - 1;
  bool get running => session.running(value);
  Iterable<T> get predecessors sync* {
    for (var i = index - 1; i >= 0; i--) {
      yield session.rows[i];
    }
  }

  Widget attachments({PlaceCards? place, bool Function(String)? contains}) {
    final files = session.files(value);
    if (files.isEmpty) return const SizedBox.shrink();
    return AttachmentChips(
      session.api,
      files,
      space: session.space,
      canvas: session.canvas,
      place: place,
      contains: contains,
      remove: session.busy ? null : (file) => session.detach(value, file),
    );
  }
}

class SharedChatSurface<T> extends StatelessWidget {
  const SharedChatSurface({
    super.key,
    required this.session,
    required this.controller,
    required this.message,
    this.empty,
    this.padding = EdgeInsets.zero,
    this.shrinkWrap = false,
    this.anchored = false,
    this.actions,
  });
  final ChatSessionAdapter<T> session;
  final ScrollController controller;
  final Widget Function(BuildContext, ChatRow<T>) message;
  final Widget Function(T)? actions;
  final Widget? empty;
  final EdgeInsets padding;
  final bool shrinkWrap;

  /// A canvas drawer pins arbitrary anchors and needs its full column mounted.
  final bool anchored;
  @override
  Widget build(BuildContext context) {
    final count = session.rows.length;
    Widget buildRow(BuildContext context, int i) {
      final row = ChatRow<T>(session, i);
      final content = message(context, row);
      return Semantics(
        container: true,
        liveRegion: row.newest && row.running,
        child: actions == null
            ? content
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [content, actions!(row.value)],
              ),
      );
    }

    if (anchored) {
      return SingleChildScrollView(
        controller: controller,
        padding: padding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (count == 0 && empty != null) empty!,
            for (var i = 0; i < count; i++) buildRow(context, i),
          ],
        ),
      );
    }
    if (count == 0 && empty != null) return empty!;
    return ListView.builder(
      controller: controller,
      reverse: true,
      shrinkWrap: shrinkWrap,
      padding: padding,
      itemCount: count,
      itemBuilder: (context, i) => buildRow(context, count - i - 1),
    );
  }
}

class SharedChatComposer<T> extends StatelessWidget {
  const SharedChatComposer({
    super.key,
    required this.session,
    required this.input,
    required this.child,
    this.place,
  });
  final ChatSessionAdapter<T> session;
  final TextEditingController input;
  final Widget child;
  final PlaceCards? place;
  @override
  Widget build(BuildContext context) => AttachmentComposer(
    api: session.api,
    thread: session.thread,
    core: session.core,
    input: input,
    canvas: session.canvas,
    space: session.space,
    place: place,
    child: child,
  );
}
