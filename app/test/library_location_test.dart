import 'package:coursive/core/api.dart';
import 'package:coursive/core/app_state.dart';
import 'package:coursive/core/daemon_service.dart';
import 'package:coursive/core/format.dart';
import 'package:coursive/features/settings/library_location.dart';
import 'package:coursive/features/settings/library_upgrade.dart';
import 'package:coursive/l10n/l10n.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

class _Api extends Api {
  _Api(this.place) : super('http://localhost', 'test');
  Map<String, dynamic> place;
  Map<String, dynamic> plan = {
    'folder': '/media/disk/Coursive',
    'same_volume': false,
    'needed': 3 << 20,
    'free': 9 << 20,
  };
  final List<String> calls = [];

  @override
  Future<Map<String, dynamic>> libraryLocation() async => place;
  @override
  Future<Map<String, dynamic>> checkLibraryMove(String folder) async {
    calls.add('check $folder');
    return plan;
  }

  @override
  Future<Map> moveLibrary(String folder) async {
    calls.add('move $folder');
    return const {};
  }

  @override
  Future<Map<String, dynamic>> forgetPreviousLibrary() async {
    calls.add('forget');
    return place = {...place, 'previous': ''};
  }
}

class _App extends AppState {
  _App(this._api, super.daemon);
  final Api _api;
  @override
  Api get api => _api;
}

Future<_App> _open(WidgetTester tester, _Api api, {Map<String, dynamic> status = const {'state': 'active'}}) async {
  final daemon = DaemonService()..libraryMoved('/home/me/Coursive');
  final app = _App(api, daemon)..upgrade = status;
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<DaemonService>.value(value: daemon),
        ChangeNotifierProvider<AppState>.value(value: app),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: LibraryLocationTile(pick: (_, {initial, title}) async => '/media/disk')),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
  return app;
}

void main() {
  testWidgets('a move names its target, size and what happens to the original before it starts', (tester) async {
    final api = _Api({'folder': '/home/me/Coursive', 'fixed': false, 'previous': ''});
    await _open(tester, api);
    expect(find.text('/home/me/Coursive'), findsOneWidget);
    await tester.tap(find.text(l10n.libraryMoveAction));
    await tester.pumpAndSettle();
    expect(api.calls, ['check /media/disk']);
    final body = tester
        .widget<Text>(find.descendant(of: find.byType(AlertDialog), matching: find.byType(Text)).at(1))
        .data!;
    expect(body, contains('/media/disk/Coursive'));
    expect(body, contains(l10n.libraryMoveCopy(fmtBytes(3 << 20), fmtBytes(9 << 20))));
    expect(body, contains(l10n.libraryMoveCloud));
    await tester.tap(find.text(l10n.commonCancel));
    await tester.pumpAndSettle();
    expect(api.calls, ['check /media/disk']);

    await tester.tap(find.text(l10n.libraryMoveAction));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.libraryMoveStart));
    await tester.pumpAndSettle();
    expect(api.calls.last, 'move /media/disk');
  });

  testWidgets('progress, failure and the kept folder are shown', (tester) async {
    final api = _Api({'folder': '/home/me/Coursive', 'fixed': false, 'previous': '/old/Coursive'});
    await _open(tester, api, status: {'state': 'upgrading', 'kind': 'move', 'stage': 'copying', 'done': 1, 'total': 3});
    expect(find.text(l10n.libraryMoveCopying(fmtBytes(1 << 20), fmtBytes(3 << 20))), findsOneWidget);
    expect(find.text(l10n.libraryMoveAction), findsNothing);
    expect(find.text(l10n.libraryMovePrevious('/old/Coursive')), findsOneWidget);

    await _open(tester, api, status: {'state': 'active', 'kind': 'move', 'stage': 'rolled_back', 'error': 'x'});
    expect(find.text(l10n.libraryMoveFailed), findsOneWidget);
    await tester.tap(find.text(l10n.libraryMoveForget));
    await tester.pumpAndSettle();
    expect(api.calls, ['forget']);
    expect(find.text(l10n.libraryMovePrevious('/old/Coursive')), findsNothing);
  });

  testWidgets('a fixed library explains itself', (tester) async {
    await _open(tester, _Api({'folder': '/data/Coursive', 'fixed': true, 'previous': ''}));
    expect(find.text(l10n.libraryLocationFixed), findsOneWidget);
    expect(find.text(l10n.libraryMoveAction), findsNothing);
  });

  testWidgets('a missing library offers a retry and asks before using the default folder', (tester) async {
    final calls = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: LibraryUpgradeView(
          status: const {'state': 'failed', 'stage': 'missing', 'error': 'x'},
          folder: '/media/disk/Coursive',
          onRetry: () async => calls.add('retry'),
          onDefault: () async => calls.add('default'),
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(find.text(l10n.libraryMissingBody('/media/disk/Coursive')), findsOneWidget);
    await tester.tap(find.text(l10n.commonRetry));
    await tester.pump(const Duration(milliseconds: 300));
    expect(calls, ['retry']);
    await tester.tap(find.text(l10n.libraryMissingDefault));
    await tester.pump(const Duration(milliseconds: 500));
    expect(calls, ['retry']);
    expect(find.text(l10n.libraryMissingDefaultBody), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, l10n.libraryMissingDefault));
    await tester.pump(const Duration(milliseconds: 500));
    expect(calls, ['retry', 'default']);
  });

  testWidgets('the overlay describes a move, not an import', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: LibraryUpgradeView(
            status: {'state': 'switching', 'kind': 'move', 'stage': 'verifying'},
            mode: UpgradeViewMode.overlay,
          ),
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(find.text(l10n.libraryMoveTitle), findsOneWidget);
    expect(find.text(l10n.libraryMoveStageVerify), findsOneWidget);
    expect(find.text(l10n.upgradeImportTitle), findsNothing);
  });
}
