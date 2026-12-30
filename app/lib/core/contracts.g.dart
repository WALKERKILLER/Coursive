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

class DeletedCard {
  const DeletedCard({
    required this.id,
    required this.type,
    required this.title,
    required this.excerpt,
    required this.deletedAt,
    required this.revision,
  });

  factory DeletedCard.fromJson(Map json) => DeletedCard(
    id: json['id'] as String,
    type: json['type'] as String,
    title: json['title'] as String,
    excerpt: json['excerpt'] as String,
    deletedAt: json['deleted_at'] as int,
    revision: json['revision'] as String,
  );

  final String id;
  final String type;
  final String title;
  final String excerpt;
  final int deletedAt;
  final String revision;
}

class DeletedCards {
  const DeletedCards({
    required this.cards,
    required this.more,
  });

  factory DeletedCards.fromJson(Map json) => DeletedCards(
    cards: [for (final e in json['cards'] as List) DeletedCard.fromJson(e as Map)],
    more: json['more'] as bool,
  );

  final List<DeletedCard> cards;
  final bool more;
}

class RestoreCard {
  const RestoreCard({
    required this.revision,
    required this.requestId,
    this.layer,
  });

  final String revision;
  final String requestId;
  final String? layer;

  Map<String, Object?> toJson() => {
    'revision': revision,
    'request_id': requestId,
    'layer': ?layer,
  };
}

class RestoredCard {
  const RestoredCard({
    required this.card,
    required this.baseHash,
  });

  factory RestoredCard.fromJson(Map json) => RestoredCard(
    card: json['card'] as String,
    baseHash: json['base_hash'] as String,
  );

  final String card;
  final String baseHash;
}

class Device {
  const Device({
    required this.id,
    required this.name,
    required this.platform,
  });

  factory Device.fromJson(Map json) => Device(
    id: json['id'] as String,
    name: json['name'] as String,
    platform: json['platform'] as String,
  );

  final String id;
  final String name;
  final String platform;
}

class Grants {
  const Grants({
    required this.sync,
    required this.presence,
    required this.approve,
    required this.run,
  });

  factory Grants.fromJson(Map json) => Grants(
    sync: json['sync'] as bool,
    presence: json['presence'] as bool,
    approve: json['approve'] as bool,
    run: json['run'] as bool,
  );

  final bool sync;
  final bool presence;
  final bool approve;
  final bool run;

  Map<String, Object?> toJson() => {
    'sync': sync,
    'presence': presence,
    'approve': approve,
    'run': run,
  };
}

class LinkedDevice {
  const LinkedDevice({
    required this.id,
    required this.name,
    required this.platform,
    required this.grants,
    required this.offers,
    required this.state,
    required this.pairedAt,
    required this.lastSeen,
    required this.addresses,
  });

  factory LinkedDevice.fromJson(Map json) => LinkedDevice(
    id: json['id'] as String,
    name: json['name'] as String,
    platform: json['platform'] as String,
    grants: Grants.fromJson(json['grants'] as Map),
    offers: Grants.fromJson(json['offers'] as Map),
    state: json['state'] as String,
    pairedAt: json['paired_at'] as int,
    lastSeen: json['last_seen'] as int,
    addresses: [for (final e in json['addresses'] as List) e as String],
  );

  final String id;
  final String name;
  final String platform;
  final Grants grants;
  final Grants offers;
  final String state;
  final int pairedAt;
  final int lastSeen;
  final List<String> addresses;
}

class Joining {
  const Joining({
    required this.id,
    required this.state,
    required this.name,
    required this.error,
  });

  factory Joining.fromJson(Map json) => Joining(
    id: json['id'] as String,
    state: json['state'] as String,
    name: json['name'] as String,
    error: json['error'] as String,
  );

  final String id;
  final String state;
  final String name;
  final String error;
}

class Devices {
  const Devices({
    required this.self,
    required this.canInvite,
    required this.paired,
    required this.requests,
    this.joining,
  });

  factory Devices.fromJson(Map json) => Devices(
    self: Device.fromJson(json['self'] as Map),
    canInvite: json['can_invite'] as bool,
    paired: [for (final e in json['paired'] as List) LinkedDevice.fromJson(e as Map)],
    requests: [for (final e in json['requests'] as List) Device.fromJson(e as Map)],
    joining: json['joining'] == null ? null : Joining.fromJson(json['joining'] as Map),
  );

  final Device self;
  final bool canInvite;
  final List<LinkedDevice> paired;
  final List<Device> requests;
  final Joining? joining;
}

class Invitation {
  const Invitation({
    required this.link,
    required this.expiresAt,
  });

  factory Invitation.fromJson(Map json) => Invitation(
    link: json['link'] as String,
    expiresAt: json['expires_at'] as int,
  );

  final String link;
  final int expiresAt;
}

class InviteDevice {
  const InviteDevice({
    required this.usb,
  });

  final bool usb;

  Map<String, Object?> toJson() => {
    'usb': usb,
  };
}

class JoinDevice {
  const JoinDevice({
    required this.link,
  });

  final String link;

  Map<String, Object?> toJson() => {
    'link': link,
  };
}

class AnswerDevice {
  const AnswerDevice({
    required this.accept,
    required this.grants,
  });

  final bool accept;
  final Grants grants;

  Map<String, Object?> toJson() => {
    'accept': accept,
    'grants': grants.toJson(),
  };
}

class Unsent {
  const Unsent({
    required this.known,
    required this.items,
  });

  factory Unsent.fromJson(Map json) => Unsent(
    known: json['known'] as bool,
    items: json['items'] as int,
  );

  final bool known;
  final int items;
}

class TokenClient {
  const TokenClient({
    required this.name,
    required this.address,
    required this.lastSeen,
  });

  factory TokenClient.fromJson(Map json) => TokenClient(
    name: json['name'] as String,
    address: json['address'] as String,
    lastSeen: json['last_seen'] as int,
  );

  final String name;
  final String address;
  final int lastSeen;
}

class SharedToken {
  const SharedToken({
    required this.active,
    required this.since,
    required this.clients,
  });

  factory SharedToken.fromJson(Map json) => SharedToken(
    active: json['active'] as bool,
    since: json['since'] as int,
    clients: [for (final e in json['clients'] as List) TokenClient.fromJson(e as Map)],
  );

  final bool active;
  final int since;
  final List<TokenClient> clients;
}
