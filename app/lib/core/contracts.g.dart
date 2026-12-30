// Generated from the daemon's Go types by contracts_test.go. Do not edit.
// cd daemon && go test ./internal/server -run TestClientContracts -update-contracts
// dart format off

class UiDocument {
  const UiDocument({
    required this.cardId,
    required this.page,
  });

  final String cardId;
  final int page;

  Map<String, Object?> toJson() => {
    'card_id': cardId,
    'page': page,
  };
}

class UiPlayer {
  const UiPlayer({
    required this.lectureId,
    required this.positionMs,
    required this.playing,
  });

  final String lectureId;
  final int positionMs;
  final bool playing;

  Map<String, Object?> toJson() => {
    'lecture_id': lectureId,
    'position_ms': positionMs,
    'playing': playing,
  };
}

class UiView {
  const UiView({
    required this.page,
    required this.foreground,
    this.courseId,
    this.lectureId,
    this.noteId,
    this.canvasId,
    this.selectedCards,
    this.selectedStrokes,
    this.document,
    this.viewport,
    this.player,
  });

  final String page;
  final bool foreground;
  final String? courseId;
  final String? lectureId;
  final String? noteId;
  final String? canvasId;
  final List<String>? selectedCards;
  final int? selectedStrokes;
  final UiDocument? document;
  final List<double>? viewport;
  final UiPlayer? player;

  Map<String, Object?> toJson() => {
    'page': page,
    'foreground': foreground,
    'course_id': ?courseId,
    'lecture_id': ?lectureId,
    'note_id': ?noteId,
    'canvas_id': ?canvasId,
    'selected_cards': ?selectedCards,
    'selected_strokes': ?selectedStrokes,
    'document': ?document?.toJson(),
    'viewport': ?viewport,
    'player': ?player?.toJson(),
  };
}

class UiLease {
  const UiLease({
    required this.epoch,
  });

  factory UiLease.fromJson(Map json) => UiLease(
    epoch: json['epoch'] as String,
  );

  final String epoch;
}

class UiCommandEvent {
  const UiCommandEvent({
    required this.id,
    required this.view,
    required this.op,
    required this.deadlineMs,
    this.caller,
  });

  factory UiCommandEvent.fromJson(Map json) => UiCommandEvent(
    id: json['id'] as String,
    view: json['view'] as String,
    op: json['op'],
    deadlineMs: json['deadline_ms'] as int,
    caller: json['caller'] == null ? null : json['caller'] as String,
  );

  final String id;
  final String view;
  final Object? op;
  final int deadlineMs;
  final String? caller;
}

class UiCommandReport {
  const UiCommandReport({
    required this.view,
    required this.state,
    this.reason,
  });

  final String view;
  final String state;
  final String? reason;

  Map<String, Object?> toJson() => {
    'view': view,
    'state': state,
    'reason': ?reason,
  };
}
