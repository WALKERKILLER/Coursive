import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../../l10n/l10n.dart';
import '../../theme/glass.dart';
import '../../theme/tokens.dart';
import 'assistant_aurora.dart';
import 'assistant_controller.dart';
import 'assistant_presentation.dart';
import 'bot_avatar.dart';

/// The resident assistant while its panel is collapsed on wide windows: the
/// mascot in a glass capsule at the content's lower right, clear of every
/// page's own actions. The capsule says what the bot is doing while it works
/// or waits for a card, unfolds to 问 on hover, and on a page about a course
/// carries a second segment that opens that course's agent.
class AssistantLauncher extends StatefulWidget {
  const AssistantLauncher({super.key});

  @override
  State<AssistantLauncher> createState() => _AssistantLauncherState();
}

class _AssistantLauncherState extends State<AssistantLauncher> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final a = context.watch<AssistantController>();
    final screen = context.watch<ScreenContext>().value;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final mood = a.mood;
    final working = a.busy || mood == BotMood.dreaming;
    final status = switch (mood) {
      BotMood.idle ||
      BotMood.listening => _hover ? l10n.assistantLauncherAsk(a.botName) : null,
      BotMood.notify => kBotMoodLabels[mood],
      _ => l10n.assistantLauncherStatus(a.botName, kBotMoodLabels[mood]!),
    };
    final courseId = screen['course_id'] ?? '';
    final courseTitle = screen['course'] ?? '';
    final course = courseId.isNotEmpty && courseTitle.isNotEmpty && !a.busy;
    final duration = Motion.durationOf(context, Motion.medium2);

    final mascot = Semantics(
      button: true,
      label: l10n.botMoodLabel(a.botName, kBotMoodLabels[mood]!),
      child: InkWell(
        key: const ValueKey('shell-assistant-launcher'),
        customBorder: const StadiumBorder(),
        // 问 小 C asks the bot itself; the course segment opens a course agent.
        onTap: () {
          openAssistantPanel(context);
          a.showBot();
        },
        child: Padding(
          padding: const EdgeInsets.all(Space.xs + 2),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              BotAvatar(
                size: 40,
                shape: a.botShape,
                color: a.botColor,
                mood: mood,
              ),
              AnimatedSize(
                duration: duration,
                curve: Motion.emphasized,
                alignment: Alignment.centerLeft,
                child: AnimatedSwitcher(
                  duration: duration,
                  switchInCurve: Motion.emphasizedDecelerate,
                  transitionBuilder: (child, t) => FadeTransition(
                    opacity: t,
                    child: SlideTransition(
                      position: Tween(
                        begin: const Offset(0, 0.35),
                        end: Offset.zero,
                      ).animate(t),
                      child: child,
                    ),
                  ),
                  child: status == null
                      ? const SizedBox(key: ValueKey(''), height: 40)
                      : Padding(
                          key: ValueKey(status),
                          padding: const EdgeInsets.only(
                            left: Space.sm,
                            right: Space.sm + 2,
                          ),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 200),
                            child: AssistantLiveText(
                              status,
                              live: working,
                              style: tt.labelLarge?.copyWith(
                                color: cs.onSurface,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: _Arrival(
        child: AuroraEdge(
          active: working,
          strong: mood != BotMood.idle && mood != BotMood.listening,
          child: GlassSurface(
            radius: Corners.full,
            depth: GlassDepth.float,
            child: AnimatedSize(
              duration: duration,
              curve: Motion.emphasized,
              alignment: Alignment.centerRight,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  mascot,
                  if (course) ...[
                    Container(width: 1, height: 24, color: cs.outlineVariant),
                    Tooltip(
                      message: l10n.assistantLauncherCourse(courseTitle),
                      child: InkWell(
                        key: const ValueKey('shell-assistant-course'),
                        customBorder: const StadiumBorder(),
                        onTap: () =>
                            openCourseAssistant(context, courseId, courseTitle),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(
                            Space.md,
                            Space.sm,
                            Space.md + 2,
                            Space.sm,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.school_outlined,
                                size: 18,
                                color: cs.secondary,
                              ),
                              const SizedBox(width: Space.xs + 2),
                              ConstrainedBox(
                                constraints: const BoxConstraints(
                                  maxWidth: 168,
                                ),
                                child: Text(
                                  courseTitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: tt.labelLarge?.copyWith(
                                    color: cs.onSurfaceVariant,
                                  ),
                                ),
                              ),
                              const SizedBox(width: Space.xxs),
                              Icon(
                                Icons.north_east_rounded,
                                size: 14,
                                color: cs.onSurfaceVariant,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Grows the launcher in when the panel collapses into it.
class _Arrival extends StatelessWidget {
  const _Arrival({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 0, end: 1),
    duration: Motion.durationOf(context, Motion.long2),
    curve: Curves.easeOutBack,
    builder: (context, t, child) => Opacity(
      opacity: t.clamp(0.0, 1.0),
      child: Transform.scale(
        scale: 0.6 + 0.4 * t,
        alignment: Alignment.bottomRight,
        child: child,
      ),
    ),
    child: child,
  );
}
