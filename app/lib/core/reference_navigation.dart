import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import '../widgets/coursive_markdown.dart' show CoursiveRef, TimeRef;

typedef OpenReference = void Function(
  BuildContext context,
  CoursiveRef ref, {
  String lectureId,
  ValueChanged<TimeRef>? onSeek,
  void Function(String, int)? onPlay,
});

/// Uses the caller's route context. The app supplies the destinations above
/// the root navigator, including for links opened from an overlay.
void openRef(
  BuildContext context,
  CoursiveRef ref, {
  String lectureId = '',
  ValueChanged<TimeRef>? onSeek,
  void Function(String, int)? onPlay,
}) => context.read<OpenReference>()(
  context,
  ref,
  lectureId: lectureId,
  onSeek: onSeek,
  onPlay: onPlay,
);
