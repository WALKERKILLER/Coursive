import 'package:flutter/widgets.dart';

/// Supplies the full recording page for a canvas request that already owns
/// a playback ticket. A null start offset lets the player resume normally.
typedef RecordingPageBuilder = Widget Function({
  required String lectureId,
  int? startMs,
  required int playbackTicket,
});

/// Reports the position reached in a recording opened from a canvas.
typedef CanvasRecordingPosition = void Function(String lectureId, Duration position);
