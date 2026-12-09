import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'core/app_state.dart';

import 'l10n/l10n.dart';
import 'core/study_reference.dart';
import 'widgets/coursive_markdown.dart' show openLibraryFile;
import 'features/player/player_page.dart';
import 'features/library/markdown_material.dart';
import 'features/library/markdown_focus_reader.dart';
import 'features/library/notebooks.dart' show openNotebook;

/// Opens a reference where no supporting pane exists (chat, player panel):
/// timestamps seek, slides and courseware open in a sheet, lectures in the
/// player and library files in the viewer or the system's app.
void routeReference(
  BuildContext context,
  CoursiveRef ref, {
  String lectureId = '',
  void Function(TimeRef)? onSeek,
  void Function(String, int)? onPlay,
}) {
  if (ref is LectureRef) {
    Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute(builder: (_) => PlayerPage(lectureId: ref.lectureId)),
    );
    return;
  }
  if (ref is NoteRef) {
    Navigator.of(
      context,
      rootNavigator: true,
    ).push(MaterialPageRoute(builder: (_) => MarkdownMaterialPage.note(ref.noteId)));
    return;
  }
  if (ref is CanvasRef) {
    if (ref.notebook) {
      openNotebook(
        context,
        ref.lectureId,
        l10n.documentCanvas,
        initialCardId: ref.targetId,
      );
      return;
    }
    Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute(
        builder: (_) =>
            PlayerPage(lectureId: ref.lectureId, canvasCardId: ref.targetId),
      ),
    );
    return;
  }
  if (ref is FileRef) {
    final citation = ref.citation;
    if (citation == null) {
      openLibraryFile(context, ref.path);
    } else {
      final source = context.read<AppState>().api.get('/api/desk-bridge/material-citation',citation);
      showDialog<void>(context:context,builder:(ctx) => AlertDialog(
        title: Text(ref.path),
        content: SizedBox(width:700,child:FutureBuilder<dynamic>(future:source,builder:(ctx,snapshot){
          if(snapshot.hasError) return SelectableText(snapshot.error.toString());
          if(!snapshot.hasData) return const Center(child:CircularProgressIndicator());
          final data=snapshot.data as Map;
          return SingleChildScrollView(child:Column(mainAxisSize: MainAxisSize.min, children:[
            if(data['data'] case final String png) Image.memory(base64Decode(png)),
            SelectableText(data['text'] as String? ?? ''),
          ]));
        })),
        actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:Text(MaterialLocalizations.of(ctx).closeButtonLabel))],
      ));
    }
    return;
  }
  if (ref is TimeRef && ref.quote == null) {
    if (onSeek != null) {
      onSeek(ref);
    } else {
      seekOrOpen(
        context,
        ref.lectureId.isNotEmpty ? ref.lectureId : lectureId,
        ref.seconds,
      );
    }
    return;
  }
  showModalBottomSheet(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    constraints: const BoxConstraints(maxWidth: 720),
    builder: (sheet) => FractionallySizedBox(
      heightFactor: 0.85,
      child: SourcePane(
        ref: ref,
        lectureId: lectureId,
        onPlay: onPlay == null
            ? null
            : (id, ms) {
                Navigator.pop(sheet);
                onPlay(id, ms);
              },
      ),
    ),
  );
}
