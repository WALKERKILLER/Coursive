import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'core/app_state.dart';
import 'core/deep_links.dart';
import 'core/reference_navigation.dart';
import 'core/shell_navigation.dart';
import 'core/daemon_service.dart';
import 'features/assistant/assistant_panel.dart';
import 'features/assistant/assistant_presentation.dart';
import 'features/assistant/tasks_page.dart';
import 'features/study_canvas/canvas_page.dart';
import 'features/player/recording_page_builder.dart';
import 'features/setup/workspace_setup_page.dart';
import 'reference_routes.dart';
import 'shell.dart';
import 'theme/prefs.dart';
import 'theme/theme.dart';
import 'theme/tokens.dart';
import 'widgets/states.dart';
import 'l10n/l10n.dart';

/// App-wide snackbars and navigation for events that arrive on any screen.
final rootMessenger = GlobalKey<ScaffoldMessengerState>();

Widget _buildAssistantView(AssistantPlacement placement) => switch (placement) {
  AssistantPlacement.docked => const AssistantPanel(AssistantPlacement.docked),
  AssistantPlacement.fullscreen => const AssistantPanel(AssistantPlacement.fullscreen),
  AssistantPlacement.embedded => const AssistantPanel(AssistantPlacement.embedded),
};

class CoursiveApp extends StatelessWidget {
  const CoursiveApp({super.key});

  @override
  Widget build(BuildContext context) {
    final prefs = context.watch<UiPrefs>();
    return DynamicColorBuilder(
      builder: (light, dark) {
        final accent = light?.primary;
        final lightTheme = buildTheme(
          buildScheme(prefs, Brightness.light, systemAccent: accent),
          prefs,
        );
        final darkTheme = buildTheme(
          buildScheme(
            prefs,
            Brightness.dark,
            systemAccent: dark?.primary ?? accent,
          ),
          prefs,
        );
        return MaterialApp(
          onGenerateTitle: (context) => l10n.appTitle,
          debugShowCheckedModeBanner: false,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('zh'),
          scaffoldMessengerKey: rootMessenger,
          navigatorKey: rootNavigatorKey,
          theme: lightTheme,
          darkTheme: darkTheme,
          themeMode: prefs.themeMode,
          themeAnimationDuration: prefs.reduceMotion ? Duration.zero : Motion.durationOf(context, Motion.short4),
          themeAnimationCurve: Motion.standard,
          builder: (context, child) {
            l10n = AppLocalizations.of(context);
            final mq = MediaQuery.of(context);
            return MediaQuery(
              data: mq.copyWith(
                textScaler: TextScaler.linear(prefs.textScale),
                disableAnimations: prefs.reduceMotion || mq.disableAnimations,
              ),
              child: MultiProvider(
                providers: [
                  Provider<OpenReference>.value(value: routeReference),
                  Provider<AssistantViewBuilder>.value(value: _buildAssistantView),
                  Provider<RecordingPageBuilder>.value(value: ({required lectureId, startMs, required playbackTicket}) =>
                      CanvasPage(id: 'lec:$lectureId', startMs: startMs, playbackTicket: playbackTicket)),
                ],
                child: TaskRunListener(
                  messenger: rootMessenger,
                  navigator: rootNavigatorKey,
                  child: child!,
                ),
              ),
            );
          },
          home: const RootGate(),
        );
      },
    );
  }
}

/// Workspace setup → daemon error → shell, with a fade-through between them.
/// Nothing asks to sign in: sources sign in from 课程 → 来源 once installed.
class RootGate extends StatelessWidget {
  const RootGate({super.key});

  @override
  Widget build(BuildContext context) {
    final daemon = context.watch<DaemonService>();
    final app = context.watch<AppState>();
    Widget child;
    if (daemon.state == DaemonState.setup) {
      child = const WorkspaceSetupPage(key: ValueKey('setup'));
    } else if (daemon.state == DaemonState.failed) {
      child = Scaffold(
        key: const ValueKey('failed'),
        body: EmptyState(
          icon: Icons.power_off_rounded,
          title: l10n.appDaemonFailed,
          body: daemon.error,
          action: FilledButton.tonal(
            onPressed: daemon.restart,
            child: Text(l10n.appRestart),
          ),
        ),
      );
    } else if (!app.connected) {
      // daemon starts in about a second; pages need its connection.
      child = Scaffold(
        key: const ValueKey('starting'),
        body: CenteredLoader(label: l10n.commonStarting),
      );
    } else {
      child = const AppShell(key: ValueKey('shell'));
      WidgetsBinding.instance.addPostFrameCallback((_) => DeepLinks.ready());
    }
    // The switcher stays in the tree either way: toggling motion must not
    // remount the shell and drop every tab's navigation.
    final reduce = MediaQuery.disableAnimationsOf(context);
    return AnimatedSwitcher(
      duration: reduce ? Duration.zero : Motion.short4,
      reverseDuration: reduce ? Duration.zero : Motion.short2,
      layoutBuilder: (current, outgoing) => Stack(
        alignment: Alignment.center,
        children: [
          for (final old in outgoing)
            ExcludeFocus(child: ExcludeSemantics(child: IgnorePointer(child: old))),
          ?current,
        ],
      ),
      switchInCurve: Motion.emphasizedDecelerate,
      switchOutCurve: Motion.emphasizedAccelerate,
      transitionBuilder: (c, a) => FadeTransition(
        opacity: a,
        child: c,
      ),
      child: child,
    );
  }
}
