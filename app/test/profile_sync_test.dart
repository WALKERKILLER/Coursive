import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:coursive/core/app_state.dart';
import 'package:coursive/core/daemon_service.dart';
import 'package:coursive/core/profile.dart';
import 'package:coursive/features/home/canvas_start.dart';
import 'package:coursive/features/home/home_layout.dart';
import 'package:coursive/features/home/home_modules.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/shell_fixture.dart';

class _ProfileApi extends ShellFixtureApi {
  Map remote = {
    'nickname': '',
    'kind': 'initial',
    'value': '',
    'tone': 0,
    'frame': 'circle',
    'show_quote': true,
    'quote_types': ['d', 'i', 'k'],
    'updated_at': 0,
  };
  Uint8List? photo;
  int writes = 0;

  @override
  Future<dynamic> get(String path, [Map<String, String>? query]) async =>
      path == '/api/profile' ? Map.of(remote) : super.get(path, query);

  @override
  Future<Map> putProfileAvatar(
    Uint8List image,
    Map profile,
    int expected, {
    bool adopt = false,
  }) async {
    expect(expected, remote['updated_at']);
    expect(adopt, isTrue);
    expect(profile['value'], '');
    writes++;
    photo = image;
    return remote = {
      ...profile,
      'kind': 'file',
      'value': 'avatar-${sha256.convert(image)}.png',
      'updated_at': 7,
    };
  }

  @override
  Future<Uint8List> profileAvatarBytes() async => photo!;
}

class _ProfileApp extends AppState {
  _ProfileApp(this.api) : super(DaemonService());
  @override
  final _ProfileApi api;
  @override
  bool get connected => true;
  @override
  Stream<Map<String, dynamic>> get events => api.syncEvents.stream;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('legacy nickname and local photo migrate together and survive an offline restart', () async {
    final dir = await Directory.systemTemp.createTemp('coursive-profile');
    addTearDown(() => dir.delete(recursive: true));
    final source = File('${dir.path}/old.png');
    final bytes = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+X2ZkAAAAASUVORK5CYII=',
    );
    await source.writeAsBytes(bytes);
    SharedPreferences.setMockInitialValues({
      'profile': jsonEncode({
        'nickname': 'Sky',
        'kind': 'file',
        'value': source.path,
        'tone': 7,
        'frame': 'flower',
        'showQuote': false,
        'quoteTypes': ['a'],
      }),
    });
    final cache = Directory('${dir.path}/cache');
    final profile = await UserProfile.load(cacheDirectory: cache);
    addTearDown(profile.dispose);
    expect(profile.avatarBytes, bytes);
    final api = _ProfileApi();
    profile.bind(_ProfileApp(api));
    await profile.refresh();
    expect(api.writes, 1);
    expect(api.remote, containsPair('nickname', 'Sky'));
    expect(api.remote, containsPair('quote_types', ['a']));
    expect(api.photo, bytes);
    expect(profile.value, startsWith('avatar-'));
    expect(await source.exists(), isTrue);
    await source.delete();
    final offline = await UserProfile.load(cacheDirectory: cache);
    final mirror = (await SharedPreferences.getInstance()).getString(
      "profile",
    )!;
    expect(jsonDecode(mirror), isNot(contains("image")));
    expect(mirror.length, lessThan(1024));
    expect(offline.nickname, 'Sky');
    expect(offline.avatarBytes, bytes);
    await profile.refresh();
    expect(api.writes, 1);
  });

  test('offline photo edit survives a peer update and can be restored after restart', () async {
    final dir = await Directory.systemTemp.createTemp('coursive-offline');
    addTearDown(() => dir.delete(recursive: true));
    final api = _ProfileApi();
    final bytes = Uint8List(4 << 20)
      ..setAll(0, [0x47, 0x49, 0x46, 0x38, 0x39, 0x61]);
    final name = 'avatar-${sha256.convert(bytes)}.gif';
    SharedPreferences.setMockInitialValues({
      'profile': jsonEncode({
        ...api.remote,
        'nickname': 'Offline',
        'kind': 'file',
        'value': name,
        'pending': true,
        'updated_at': 3,
        'image': base64Encode(bytes),
      }),
    });
    final profile = await UserProfile.load(cacheDirectory: dir);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('profile')!.length, lessThan(1024));
    api.remote.addAll({
      'nickname': 'Peer',
      'kind': 'emoji',
      'value': '🌱',
      'updated_at': 7,
    });
    profile.bind(_ProfileApp(api));
    await profile.refresh();
    expect(profile.nickname, 'Peer');
    expect(profile.hasOfflineCopy, isTrue);
    expect(api.writes, 0);
    profile.dispose();
    final offline = await UserProfile.load(cacheDirectory: dir);
    addTearDown(offline.dispose);
    expect(offline.nickname, 'Peer');
    await offline.restoreOfflineEdit();
    expect(offline.nickname, 'Offline');
    expect(offline.value, name);
    expect(sha256.convert(offline.avatarBytes!), sha256.convert(bytes));
    expect(offline.hasOfflineCopy, isFalse);
    final restored = jsonDecode(prefs.getString('profile')!);
    expect(restored['updated_at'], 7);
    expect(restored['pending'], isTrue);
  });

  testWidgets(
    'profile and sync events refresh the greeting and recent canvases',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final api = _ProfileApi();
      api.remote.addAll({'nickname': 'Aster', 'updated_at': 1});
      api.canvases = [
        {'id': 'nb:first', 'title': 'First canvas', 'kind': 'notebook'},
      ];
      final app = _ProfileApp(api);
      final profile = await UserProfile.load()
        ..bind(app);
      addTearDown(profile.dispose);
      await profile.refresh();
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AppState>.value(value: app),
            ChangeNotifierProvider<UserProfile>.value(value: profile),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  SizedBox(
                    width: 500,
                    height: 120,
                    child: GreetingTile(form: TileForm.wide),
                  ),
                  SizedBox(width: 560, height: 235, child: CanvasGrid()),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.textContaining('Aster', findRichText: true), findsOneWidget);
      expect(find.text('First canvas'), findsOneWidget);
      api.remote.addAll({'nickname': 'Birch', 'updated_at': 2});
      api.syncEvents.add({'type': 'profile_changed'});
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('Birch', findRichText: true), findsOneWidget);
      api.remote.addAll({'nickname': 'Cedar', 'updated_at': 3});
      api.canvases = [
        {'id': 'nb:second', 'title': 'New recent canvas', 'kind': 'notebook'},
      ];
      api.syncEvents.add({'type': 'sync_done'});
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('Cedar', findRichText: true), findsOneWidget);
      expect(find.text('New recent canvas'), findsOneWidget);
      expect(find.text('First canvas'), findsNothing);
    },
  );
}
