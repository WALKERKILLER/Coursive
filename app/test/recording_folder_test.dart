import 'package:coursive/core/android_bridge.dart';
import 'package:coursive/core/api.dart';
import 'package:coursive/core/app_state.dart';
import 'package:coursive/core/daemon_service.dart';
import 'package:coursive/features/settings/recording_folder.dart';
import 'package:coursive/l10n/l10n.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

class _Api extends Api {
  _Api(this.place) : super('http://localhost', 'test');
  Map<String, Object?> place;
  final List<String> saved = [];
  String? refusal;

  @override
  Future<dynamic> get(String path, [Map<String, String>? query]) async => place;

  @override
  Future<dynamic> put(String path, Object body) async {
    expect(path, '/api/locations/recordings');
    if (refusal != null) throw ApiError(400, refusal!);
    final folder = (body as Map)['folder'] as String;
    saved.add(folder);
    return place = {'folder': folder.isEmpty ? '' : '$folder/Coursive Recordings', 'available': true};
  }
}

class _App extends AppState {
  _App(this._api) : super(DaemonService());
  final Api _api;
  @override
  Api get api => _api;
}

Future<void> _open(WidgetTester tester, _Api api, Widget tile) async {
  await tester.pumpWidget(
    ChangeNotifierProvider<AppState>.value(
      value: _App(api),
      child: MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: tile)),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a computer picks a folder, keeps it after a refusal and can return to the library', (tester) async {
    final api = _Api({'folder': '', 'available': true});
    await _open(tester, api, RecordingFolderTile(pick: (_, {initial, title}) async => '/media/disk'));
    expect(find.text(l10n.recordingFolderLibrary), findsOneWidget);
    expect(find.text(l10n.recordingFolderHint), findsOneWidget);
    await tester.tap(find.text(l10n.pickerChooseFolder));
    await tester.pumpAndSettle();
    expect(api.saved, ['/media/disk']);
    expect(find.text('/media/disk/Coursive Recordings'), findsOneWidget);

    api.refusal = '无法写入所选文件夹';
    await tester.tap(find.text(l10n.pickerChooseFolder));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('无法写入所选文件夹'), findsOneWidget);
    expect(find.text('/media/disk/Coursive Recordings'), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 1));

    api.refusal = null;
    await tester.tap(find.text(l10n.recordingFolderUseLibrary));
    await tester.pumpAndSettle();
    expect(api.saved.last, '');
    expect(find.text(l10n.recordingFolderLibrary), findsOneWidget);
  });

  testWidgets('an absent folder is named and explained', (tester) async {
    await _open(
      tester,
      _Api({'folder': '/media/away/Coursive Recordings', 'available': false}),
      const RecordingFolderTile(),
    );
    expect(find.text('/media/away/Coursive Recordings'), findsOneWidget);
    expect(find.text(l10n.recordingFolderUnavailable), findsOneWidget);
  });

  testWidgets('Android offers its storage volumes instead of a path', (tester) async {
    final api = _Api({'folder': '/storage/CARD/files/Coursive Recordings', 'available': true});
    await _open(
      tester,
      api,
      RecordingFolderTile(
        volumes: () async => const [
          AndroidVolume(path: '/storage/emulated/0/files', name: 'Phone', removable: false, free: 1 << 30),
          AndroidVolume(path: '/storage/CARD/files', name: 'Card', removable: true, free: 1 << 30),
        ],
      ),
    );
    await tester.tap(find.text(l10n.pickerChooseFolder));
    await tester.pumpAndSettle();
    expect(find.text(l10n.recordingFolderAndroidHint), findsOneWidget);
    expect(tester.widget<ListTile>(find.widgetWithText(ListTile, 'Card')).selected, isTrue);
    await tester.tap(find.text('Phone'));
    await tester.pumpAndSettle();
    expect(api.saved, ['/storage/emulated/0/files']);
  });

  testWidgets('a device with a fixed folder shows no choice', (tester) async {
    await _open(tester, _Api({'folder': '', 'available': true, 'fixed': true}), const RecordingFolderTile());
    expect(find.text(l10n.recordingFolderTitle), findsNothing);
  });
}
