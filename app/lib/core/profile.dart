import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;
import 'dart:typed_data' show BytesBuilder;
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

import 'api.dart';
import 'app_state.dart';

import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/l10n.dart';

/// Where the avatar comes from.
enum AvatarKind { initial, emoji, art, file, url }

/// Outline of the avatar.
enum AvatarFrame {
  circle,
  squircle,
  cookie,
  flower;

  String get label => switch (this) {
    circle => l10n.avatarShapeCircle,
    squircle => l10n.avatarShapeSquircle,
    cookie => l10n.avatarShapeCookie,
    flower => l10n.avatarShapePetal,
  };
}

/// The daemon owns the portable profile. Its local mirror can paint the first
/// frame and retain an offline edit until the next connection.
class UserProfile extends ChangeNotifier {
  UserProfile._(this._sp, this._cacheDirectory);
  Directory? _cacheDirectory;
  String? _imageFile;
  final SharedPreferences _sp;

  static Future<UserProfile> load({Directory? cacheDirectory}) async {
    final profile = UserProfile._(
      await SharedPreferences.getInstance(),
      cacheDirectory,
    );
    await profile._read();
    return profile;
  }

  String nickname = '';
  AvatarKind kind = AvatarKind.initial;
  String value = '';
  int tone = 0;
  AvatarFrame frame = AvatarFrame.circle;
  bool showQuote = true;
  List<String> quoteTypes = const ['d', 'i', 'k'];
  Uint8List? avatarBytes;
  int _version = 0;
  int _revision = 0;
  bool _pending = false;
  bool _legacy = false;
  bool _again = false;
  bool _disposed = false;
  AppState? _app;
  Api? _api;
  StreamSubscription? _events;
  Future<void>? _running;
  Timer? _retry;

  String displayName(String fallback) =>
      nickname.isNotEmpty ? nickname : fallback;

  void _apply(Map m) {
    nickname = (m['nickname'] ?? '') as String;
    kind = AvatarKind.values.byName((m['kind'] ?? 'initial') as String);
    value = (m['value'] ?? '') as String;
    tone = (m['tone'] ?? 0) as int;
    frame = AvatarFrame.values.byName((m['frame'] ?? 'circle') as String);
    showQuote = (m['show_quote'] ?? m['showQuote'] ?? true) as bool;
    quoteTypes = List<String>.from(
      (m['quote_types'] ?? m['quoteTypes'] ?? const ['d', 'i', 'k']) as Iterable<Object?>,
    );
    _version = (m['updated_at'] ?? 0) as int;
  }

  Map<String, dynamic> _document() => {
    'nickname': nickname,
    'kind': kind.name,
    'value': value,
    'tone': tone,
    'frame': frame.name,
    'show_quote': showQuote,
    'quote_types': quoteTypes,
    'updated_at': _version,
  };

  Future<void> _read() async {
    final raw = _sp.getString('profile');
    if (raw == null) return;
    try {
      final m = jsonDecode(raw) as Map;
      _apply(m);
      _pending = m['pending'] == true;
      _legacy = m['legacy'] == true || !m.containsKey('updated_at');
      if (kind == AvatarKind.file) {
        _imageFile = m['image_file'] as String?;
        if (_imageFile != null) {
          avatarBytes = await _readCached(_imageFile!);
        } else {
          final inline = m['image'] as String?;
          if (inline != null) {
            avatarBytes = base64Decode(inline);
          } else if (_legacy && p.isAbsolute(value)) {
            avatarBytes = await _readImage(value, legacy: true);
          }
          if (avatarBytes != null) {
            _imageFile = await _cache(avatarBytes!);
            await _mirror();
          }
        }
      }
    } catch (_) {
      // A missing legacy image may be available again at the next startup.
    }
  }

  static final _imageName = RegExp(
    r'^avatar-[0-9a-f]{64}\.(png|jpg|webp|gif)$',
  );
  Future<Directory> _cacheDir() async {
    return _cacheDirectory ??= Directory(
      p.join((await getApplicationSupportDirectory()).path, 'profile-images'),
    );
  }

  Future<Uint8List> _readCached(String name) async {
    if (!_imageName.hasMatch(name)) {
      throw const FormatException('Invalid avatar name');
    }
    final dir = await _cacheDir();
    final data = await _readImage(p.join(dir.path, name));
    if (!_matches(name, data)) {
      throw const FormatException('Invalid avatar cache');
    }
    return data;
  }

  Future<String> _cache(Uint8List bytes) async {
    final ext = _extension(bytes);
    if (ext == null || bytes.length > 4 << 20) {
      throw FormatException(l10n.studyVisualFileTooLarge);
    }
    final name = 'avatar-${sha256.convert(bytes)}.$ext';
    final dir = await _cacheDir();
    await dir.create(recursive: true);
    final target = File(p.join(dir.path, name));
    if (await target.exists()) {
      try {
        await _readCached(name);
        return name;
      } on Exception {
        /* Replace a damaged mirror. */
      }
    }
    final stage = await dir.createTemp('.write-');
    try {
      final file = File(p.join(stage.path, name));
      await file.writeAsBytes(bytes, flush: true);
      await file.rename(target.path);
    } finally {
      await stage.delete(recursive: true);
    }
    return name;
  }

  Map<String, dynamic> _snapshot() => {
    ..._document(),
    'pending': _pending,
    'legacy': _legacy,
    if (_imageFile != null) 'image_file': _imageFile,
  };
  Future<void> _mirror() async {
    if (!await _sp.setString('profile', jsonEncode(_snapshot()))) {
      throw StateError('Profile mirror write failed');
    }
  }

  static const _conflictKey = 'profile.offlineEdits';
  bool get hasOfflineCopy => (_sp.getStringList(_conflictKey) ?? []).isNotEmpty;

  Future<void> _keepOfflineEdit() async {
    final entry = jsonEncode(_snapshot());
    final copies = [...?_sp.getStringList(_conflictKey)];
    if (!copies.contains(entry) &&
        !await _sp.setStringList(_conflictKey, [...copies, entry])) {
      throw StateError('Offline profile copy failed');
    }
  }

  Future<void> restoreOfflineEdit() async {
    final copies = [...?_sp.getStringList(_conflictKey)];
    if (copies.isEmpty) return;
    final saved = jsonDecode(copies.last) as Map;
    final name = saved['image_file'] as String?;
    final image = name == null ? null : await _readCached(name);
    final current = _version;
    _apply(saved);
    _version = current;
    _imageFile = name;
    avatarBytes = image;
    _legacy = false;
    _pending = true;
    _revision++;
    await _mirror();
    await _sp.setStringList(_conflictKey, copies..removeLast());
    if (!_disposed) notifyListeners();
    await refresh();
  }

  void bind(AppState app) {
    _app?.removeListener(_connected);
    _events?.cancel();
    _app = app;
    app.addListener(_connected);
    _events = app.events.listen((event) {
      if (event.concerns(const {'hello', 'profile_changed', 'sync_done'})) {
        _connected();
        unawaited(refresh());
      }
    });
    _connected();
  }

  void _connected() {
    final app = _app;
    if (app == null || !app.connected || identical(app.api, _api)) return;
    _api = app.api;
    unawaited(refresh());
  }

  Future<void> refresh() {
    if (_disposed || _api == null) return Future.value();
    _again = true;
    return _running ??= _drain().whenComplete(() => _running = null);
  }

  Future<void> _drain() async {
    while (_again && !_disposed) {
      _again = false;
      final api = _api!;
      final revision = _revision;
      try {
        var remote = await api.get('/api/profile') as Map;
        if (_disposed || revision != _revision || !identical(api, _api)) {
          continue;
        }
        final version = remote['updated_at'] as int;
        final initialize =
            version == 0 && (_legacy || _pending || _version > 0);
        if (initialize || (_pending && version == _version)) {
          final adopt = initialize && !_pending;
          final document = _document();
          if (kind == AvatarKind.file &&
              (remote['kind'] != 'file' || remote['value'] != value)) {
            final image = avatarBytes;
            if (image == null) return;
            // The raw upload assigns the portable name. Host paths never leave Flutter.
            document['kind'] = 'initial';
            document['value'] = '';
            remote = await api.putProfileAvatar(
              image,
              document,
              version,
              adopt: adopt,
            );
          } else {
            remote = await api.call(
              'PUT',
              '/api/profile?expected_updated_at=$version${adopt ? "&adopt=1" : ""}',
              document,
            ) as Map;
          }
          if (_disposed || !identical(api, _api)) continue;
          if (revision != _revision) {
            _version = remote['updated_at'] as int;
            await _mirror();
            continue;
          }
        } else if (version == 0 ||
            (version == _version &&
                jsonEncode(_document()) == jsonEncode(remote) &&
                !_pending &&
                !_legacy &&
                (kind != AvatarKind.file || avatarBytes != null))) {
          continue;
        }
        final keepOffline = _pending && !initialize && version != _version;
        Uint8List? image;
        String? cacheName;
        if (remote['kind'] == 'file') {
          final name = remote['value'] as String;
          image = avatarBytes;
          if (image == null || !_matches(name, image)) {
            image = await api.profileAvatarBytes();
          }
          if (!_matches(name, image)) {
            throw const FormatException('Avatar changed during read');
          }
        }
        if (_disposed || revision != _revision || !identical(api, _api)) {
          continue;
        }
        if (image != null) {
          cacheName = identical(image, avatarBytes) && _imageFile != null
              ? _imageFile
              : await _cache(image);
        }
        if (_disposed || revision != _revision || !identical(api, _api)) {
          continue;
        }
        if (keepOffline) await _keepOfflineEdit();
        if (_disposed || revision != _revision || !identical(api, _api)) {
          continue;
        }
        _apply(remote);
        _imageFile = cacheName;
        avatarBytes = image;
        _pending = false;
        _legacy = false;
        await _mirror();
        if (!_disposed) notifyListeners();
      } catch (_) {
        // Keep the durable local edit across a busy sync, a stale version or a disconnect.
        if (!_disposed) {
          _retry?.cancel();
          _retry = Timer(const Duration(seconds: 5), refresh);
        }
      }
    }
  }

  static bool _matches(String name, Uint8List bytes) =>
      name == 'avatar-${sha256.convert(bytes)}.${_extension(bytes)}';

  void _save() {
    _revision++;
    _pending = true;
    unawaited(_mirror());
    notifyListeners();
    unawaited(refresh());
  }

  void setNickname(String v) {
    final name = String.fromCharCodes(v.trim().runes.take(24));
    if (name == nickname) return;
    nickname = name;
    _save();
  }

  void update(void Function(UserProfile p) f) {
    f(this);
    _save();
  }

  Future<void> _setAvatar(AvatarKind k, String v) async {
    kind = k;
    value = v;
    if (k != AvatarKind.file) {
      avatarBytes = null;
      _imageFile = null;
    }
    _save();
  }

  Future<void> setEmoji(String emoji, {int? tone}) {
    if (tone != null) this.tone = tone;
    return _setAvatar(AvatarKind.emoji, emoji);
  }

  Future<void> setArt(String seed) => _setAvatar(AvatarKind.art, seed);
  Future<void> setUrl(String url) => _setAvatar(AvatarKind.url, url);
  Future<void> setQQ(String qq) => _setAvatar(AvatarKind.url, qqAvatarUrl(qq));
  Future<void> reset() => _setAvatar(AvatarKind.initial, '');

  static Future<Uint8List> _readImage(
    String source, {
    bool legacy = false,
  }) async {
    final file = File(source);
    const limit = 4 << 20;
    if (await file.length() > limit) {
      if (!legacy) throw FormatException(l10n.studyVisualFileTooLarge);
      // Keep the original on disk and fit the migrated copy into the wire limit.
      return _portablePng(await ui.ImmutableBuffer.fromFilePath(source));
    }
    final builder = BytesBuilder(copy: false);
    await for (final chunk in file.openRead()) {
      if (builder.length + chunk.length > limit) {
        throw FormatException(l10n.studyVisualFileTooLarge);
      }
      builder.add(chunk);
    }
    final data = builder.takeBytes();
    if (_extension(data) != null) return data;
    // Older clients accepted BMP. Convert it locally before portable publication.
    return _portablePng(await ui.ImmutableBuffer.fromUint8List(data));
  }

  static Future<Uint8List> _portablePng(ui.ImmutableBuffer buffer) async {
    final ui.Codec codec;
    try {
      final descriptor = await ui.ImageDescriptor.encoded(buffer);
      try {
        final scale = math.min(
          1.0,
          800 / math.max(descriptor.width, descriptor.height),
        );
        codec = await descriptor.instantiateCodec(
          targetWidth: math.max(1, (descriptor.width * scale).round()),
          targetHeight: math.max(1, (descriptor.height * scale).round()),
        );
      } finally {
        descriptor.dispose();
      }
    } finally {
      buffer.dispose();
    }
    try {
      final frame = await codec.getNextFrame();
      try {
        final png = await frame.image.toByteData(
          format: ui.ImageByteFormat.png,
        );
        if (png == null || png.lengthInBytes > 4 << 20) {
          throw FormatException(l10n.studyVisualFileTooLarge);
        }
        return png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
      } finally {
        frame.image.dispose();
      }
    } finally {
      codec.dispose();
    }
  }

  static String? _extension(Uint8List b) {
    bool starts(List<int> prefix, [int at = 0]) =>
        b.length >= at + prefix.length &&
        listEquals(b.sublist(at, at + prefix.length), prefix);
    if (starts([137, 80, 78, 71, 13, 10, 26, 10])) return 'png';
    if (starts([255, 216, 255])) return 'jpg';
    if (starts(ascii.encode('GIF87a')) || starts(ascii.encode('GIF89a'))) {
      return 'gif';
    }
    if (starts(ascii.encode('RIFF')) && starts(ascii.encode('WEBP'), 8)) {
      return 'webp';
    }
    return null;
  }

  Future<void> setFile(String source) async {
    final image = await _readImage(source);
    _imageFile = await _cache(image);
    avatarBytes = image;
    await _setAvatar(AvatarKind.file, _imageFile!);
  }

  @override
  void dispose() {
    _disposed = true;
    _retry?.cancel();
    _events?.cancel();
    _app?.removeListener(_connected);
    super.dispose();
  }

  static String qqAvatarUrl(String qq) =>
      'https://q2.qlogo.cn/headimg_dl?dst_uin=$qq&spec=640';
  static final _qq = RegExp(r'^[1-9]\d{4,11}$');
  static bool validQQ(String s) => _qq.hasMatch(s.trim());

  static String randomSeed() =>
      math.Random().nextInt(1 << 31).toRadixString(36);
}
