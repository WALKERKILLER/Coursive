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
    this.values,
  });

  final String view;
  final String state;
  final String? reason;
  final Object? values;

  Map<String, Object?> toJson() => {
    'view': view,
    'state': state,
    'reason': ?reason,
    'values': ?values,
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
    required this.relay,
    required this.relayed,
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
    relay: json['relay'] as String,
    relayed: json['relayed'] as bool,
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
  final String relay;
  final bool relayed;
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

class Relay {
  const Relay({
    required this.url,
    required this.state,
    required this.problem,
  });

  factory Relay.fromJson(Map json) => Relay(
    url: json['url'] as String,
    state: json['state'] as String,
    problem: json['problem'] as String,
  );

  final String url;
  final String state;
  final String problem;
}

class Devices {
  const Devices({
    required this.self,
    required this.canInvite,
    required this.paired,
    required this.requests,
    this.joining,
    this.relay,
  });

  factory Devices.fromJson(Map json) => Devices(
    self: Device.fromJson(json['self'] as Map),
    canInvite: json['can_invite'] as bool,
    paired: [for (final e in json['paired'] as List) LinkedDevice.fromJson(e as Map)],
    requests: [for (final e in json['requests'] as List) Device.fromJson(e as Map)],
    joining: json['joining'] == null ? null : Joining.fromJson(json['joining'] as Map),
    relay: json['relay'] == null ? null : Relay.fromJson(json['relay'] as Map),
  );

  final Device self;
  final bool canInvite;
  final List<LinkedDevice> paired;
  final List<Device> requests;
  final Joining? joining;
  final Relay? relay;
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

class PlaceElsewhere {
  const PlaceElsewhere({
    required this.deviceId,
    required this.deviceName,
    required this.platform,
    required this.title,
    this.lectureId,
    required this.positionMs,
    this.canvasId,
    this.viewport,
    required this.ageMs,
    required this.arrived,
  });

  factory PlaceElsewhere.fromJson(Map json) => PlaceElsewhere(
    deviceId: json['device_id'] as String,
    deviceName: json['device_name'] as String,
    platform: json['platform'] as String,
    title: json['title'] as String,
    lectureId: json['lecture_id'] == null ? null : json['lecture_id'] as String,
    positionMs: json['position_ms'] as int,
    canvasId: json['canvas_id'] == null ? null : json['canvas_id'] as String,
    viewport: json['viewport'] == null ? null : [for (final e in json['viewport'] as List) (e as num).toDouble()],
    ageMs: json['age_ms'] as int,
    arrived: json['arrived'] as bool,
  );

  final String deviceId;
  final String deviceName;
  final String platform;
  final String title;
  final String? lectureId;
  final int positionMs;
  final String? canvasId;
  final List<double>? viewport;
  final int ageMs;
  final bool arrived;
}

class PlacesElsewhere {
  const PlacesElsewhere({
    required this.places,
  });

  factory PlacesElsewhere.fromJson(Map json) => PlacesElsewhere(
    places: [for (final e in json['places'] as List) PlaceElsewhere.fromJson(e as Map)],
  );

  final List<PlaceElsewhere> places;
}

class PendingCard {
  const PendingCard({
    required this.deviceId,
    required this.deviceName,
    required this.id,
    required this.source,
    required this.digest,
    required this.request,
    required this.local,
    required this.expiresMs,
  });

  factory PendingCard.fromJson(Map json) => PendingCard(
    deviceId: json['device_id'] as String,
    deviceName: json['device_name'] as String,
    id: json['id'] as String,
    source: json['source'] as String,
    digest: json['digest'] as String,
    request: json['request'],
    local: json['local'] as bool,
    expiresMs: json['expires_ms'] as int,
  );

  final String deviceId;
  final String deviceName;
  final String id;
  final String source;
  final String digest;
  final Object? request;
  final bool local;
  final int expiresMs;
}

class PendingCards {
  const PendingCards({
    required this.cards,
  });

  factory PendingCards.fromJson(Map json) => PendingCards(
    cards: [for (final e in json['cards'] as List) PendingCard.fromJson(e as Map)],
  );

  final List<PendingCard> cards;
}

class WorkItem {
  const WorkItem({
    required this.id,
    required this.deviceId,
    required this.deviceName,
    required this.lectureId,
    required this.title,
    required this.kind,
    required this.state,
    required this.reason,
    required this.progress,
    required this.expiresAt,
  });

  factory WorkItem.fromJson(Map json) => WorkItem(
    id: json['id'] as String,
    deviceId: json['device_id'] as String,
    deviceName: json['device_name'] as String,
    lectureId: json['lecture_id'] as String,
    title: json['title'] as String,
    kind: json['kind'] as String,
    state: json['state'] as String,
    reason: json['reason'] as String,
    progress: (json['progress'] as num).toDouble(),
    expiresAt: json['expires_at'] as int,
  );

  final String id;
  final String deviceId;
  final String deviceName;
  final String lectureId;
  final String title;
  final String kind;
  final String state;
  final String reason;
  final double progress;
  final int expiresAt;
}

class WorkList {
  const WorkList({
    required this.work,
  });

  factory WorkList.fromJson(Map json) => WorkList(
    work: [for (final e in json['work'] as List) WorkItem.fromJson(e as Map)],
  );

  final List<WorkItem> work;
}

class CardAnswer {
  const CardAnswer({
    required this.digest,
    required this.accept,
  });

  final String digest;
  final bool accept;

  Map<String, Object?> toJson() => {
    'digest': digest,
    'accept': accept,
  };
}

class CardOutcome {
  const CardOutcome({
    required this.state,
    required this.reason,
  });

  factory CardOutcome.fromJson(Map json) => CardOutcome(
    state: json['state'] as String,
    reason: json['reason'] as String,
  );

  final String state;
  final String reason;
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

class UseRelay {
  const UseRelay({
    required this.url,
    required this.key,
  });

  final String url;
  final String key;

  Map<String, Object?> toJson() => {
    'url': url,
    'key': key,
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
