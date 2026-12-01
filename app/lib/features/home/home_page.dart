import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../../core/format.dart';
import '../../widgets/states.dart';
import '../../core/hitokoto.dart';
import '../../core/profile.dart';
import '../../shell.dart';
import '../../theme/tokens.dart';
import '../../widgets/organic_shapes.dart';
import '../../widgets/user_avatar.dart';
import '../activity/activity_page.dart';
import '../notifications/notification_center.dart';
import 'first_course.dart';
import 'canvas_start.dart';
import '../profile/profile_dialog.dart';
import '../schedule/schedule_page.dart';
import '../schedule/schedule_store.dart';
import '../schedule/schedule_widgets.dart';
import '../../l10n/l10n.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int _gridRevision = 0;
  String _greeting() {
    final h = DateTime.now().hour;
    if (h < 5) return l10n.homeGreetingNight;
    if (h < 11) return l10n.homeGreetingMorning;
    if (h < 13) return l10n.homeGreetingNoon;
    if (h < 18) return l10n.homeGreetingAfternoon;
    return l10n.homeGreetingEvening;
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final compact = context.isCompact;
    final pad = compact ? Space.lg : Space.xl;
    final now = DateTime.now();
    // Without any course, starting one is the whole point of the page.
    final first =
        app.courses.isEmpty && !app.coursesLoading && app.coursesError == null;

    return RefreshIndicator(
      onRefresh: () async {
        await app.loadCourses(sync: true);
        if (mounted) setState(() => _gridRevision++);
      },
      child: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: ContentWidth(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  pad,
                  compact ? Space.xl : Space.xxl,
                  pad,
                  Space.lg,
                ),
                child: _Welcome(
                  greeting: _greeting(),
                  now: now,
                  compact: compact,
                ),
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: ContentWidth(
              child: Padding(
                padding: EdgeInsets.fromLTRB(pad, 0, pad, Space.sm),
                child: CanvasGrid(key: ValueKey(_gridRevision)),
              ),
            ),
          ),
          if (first)
            SliverToBoxAdapter(
              child: ContentWidth(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(pad, Space.sm, pad, Space.lg),
                  child: const FirstCoursePanel(),
                ),
              ),
            ),
          if (context.watch<ScheduleStore>().upcoming().isNotEmpty) ...[
            _header(
              context,
              l10n.homeUpNext,
              pad,
              action: TextButton(
                onPressed: () => ShellScope.of(context).goTo(Tabs.schedule),
                child: Text(l10n.commonSchedule),
              ),
            ),
            SliverToBoxAdapter(
              child: ContentWidth(
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: pad),
                  child: UpcomingSchedule(
                    onOpen: (d) {
                      context.read<ScheduleFocus>().value = d;
                      ShellScope.of(context).goTo(Tabs.schedule);
                    },
                  ),
                ),
              ),
            ),
          ],
          _header(
            context,
            l10n.commonActivity,
            pad,
            action: TextButton(
              onPressed: () => Navigator.of(
                context,
              ).push(MaterialPageRoute(builder: (_) => const ActivityPage())),
              child: Text(l10n.homeStatistics),
            ),
          ),
          SliverToBoxAdapter(
            child: ContentWidth(
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: pad),
                child: const ActivityCard(),
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: SizedBox(
              height: Space.huge + MediaQuery.paddingOf(context).bottom,
            ),
          ),
        ],
      ),
    );
  }

  Widget _header(
    BuildContext context,
    String title,
    double pad, {
    Widget? action,
  }) => SliverToBoxAdapter(
    child: ContentWidth(
      child: Padding(
        padding: EdgeInsets.fromLTRB(pad, Space.xl, pad - Space.sm, Space.md),
        child: Row(
          children: [
            Expanded(
              child: Text(title, style: Theme.of(context).textTheme.titleLarge),
            ),
            ?action,
          ],
        ),
      ),
    ),
  );

}

/// Greeting header: the user's avatar and nickname with a line of 一言.
class _Welcome extends StatelessWidget {
  const _Welcome({
    required this.greeting,
    required this.now,
    required this.compact,
  });
  final String greeting;
  final DateTime now;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final name = userDisplayName(context);
    final showQuote = context.select<UserProfile, bool>((p) => p.showQuote);
    final avatar = compact ? 56.0 : 72.0;
    final gap = compact ? Space.lg : Space.xl;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            _AvatarButton(size: avatar),
            SizedBox(width: gap),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.homeDate(
                      now.month,
                      now.day,
                      weekdayNames[now.weekday - 1],
                    ),
                    style: tt.labelLarge?.copyWith(
                      color: cs.primary,
                      letterSpacing: 0.4,
                    ),
                  ),
                  const SizedBox(height: Space.xxs),
                  Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: l10n.homeGreeting(greeting),
                          style: TextStyle(color: cs.onSurfaceVariant),
                        ),
                        TextSpan(text: name),
                      ],
                    ),
                    style: compact ? tt.headlineMedium : tt.displaySmall,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            // The navigation rail carries the bell on wider windows.
            if (compact) const NotificationBell(),
          ],
        ),
        AnimatedSize(
          duration: Motion.medium4,
          curve: Motion.emphasized,
          alignment: Alignment.topLeft,
          child: showQuote
              ? Padding(
                  padding: const EdgeInsets.only(top: Space.md),
                  child: _QuoteLine(lead: avatar, gap: gap),
                )
              : const SizedBox(width: double.infinity),
        ),
      ],
    );
  }
}

class _AvatarButton extends StatefulWidget {
  const _AvatarButton({required this.size});
  final double size;
  @override
  State<_AvatarButton> createState() => _AvatarButtonState();
}

class _AvatarButtonState extends State<_AvatarButton> {
  bool _hover = false;
  @override
  Widget build(BuildContext context) => Tooltip(
    message: l10n.profileEdit,
    waitDuration: const Duration(milliseconds: 500),
    child: MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: () => showProfileDialog(context),
        child: AnimatedRotation(
          turns: _hover ? -0.02 : 0,
          duration: Motion.medium2,
          curve: Motion.emphasized,
          child: AnimatedScale(
            scale: _hover ? 1.06 : 1,
            duration: Motion.medium2,
            curve: Motion.emphasized,
            child: UserAvatar(size: widget.size),
          ),
        ),
      ),
    ),
  );
}

/// One line of 一言 set into the header grid: an organic quote mark under the
/// avatar (tap for another line; it morphs while loading) and the text under
/// the greeting.
class _QuoteLine extends StatefulWidget {
  const _QuoteLine({required this.lead, required this.gap});
  final double lead, gap;
  @override
  State<_QuoteLine> createState() => _QuoteLineState();
}

class _QuoteLineState extends State<_QuoteLine>
    with SingleTickerProviderStateMixin {
  Quote? _q = Hitokoto.current;
  bool _loading = false;
  bool _hover = false;
  late final _spin = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );

  @override
  void initState() {
    super.initState();
    if (_q == null) {
      Hitokoto.cached().then((c) {
        if (mounted && _q == null && c != null) setState(() => _q = c);
      });
    }
    // _load reads MediaQuery, which is only available once mounted.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _load();
    });
  }

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  Future<void> _load({bool refresh = false}) async {
    if (_loading) return;
    setState(() => _loading = true);
    if (!MediaQuery.disableAnimationsOf(context)) _spin.repeat();
    final q = await Hitokoto.get(
      types: context.read<UserProfile>().quoteTypes,
      refresh: refresh,
    );
    if (!mounted) return;
    // Let the mark finish its current cycle so it settles back to rest.
    _spin
        .animateTo(1, duration: _spin.duration! * (1 - _spin.value))
        .then((_) => _spin.value = 0);
    setState(() {
      _q = q;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final q = _q;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: widget.lead,
          child: Center(
            child: Tooltip(
              message: l10n.homeNextQuote,
              waitDuration: const Duration(milliseconds: 500),
              child: MouseRegion(
                cursor: SystemMouseCursors.click,
                onEnter: (_) => setState(() => _hover = true),
                onExit: (_) => setState(() => _hover = false),
                child: GestureDetector(
                  onTap: () => _load(refresh: true),
                  child: AnimatedScale(
                    scale: _hover ? 1.08 : 1,
                    duration: Motion.medium2,
                    curve: Motion.emphasized,
                    child: TweenAnimationBuilder<double>(
                      tween: Tween(end: _hover ? 1 : 0),
                      duration: Motion.long2,
                      curve: Motion.emphasized,
                      builder: (_, h, _) => AnimatedBuilder(
                        animation: _spin,
                        builder: (_, _) => CustomPaint(
                          size: const Size.square(40),
                          painter: _QuoteMarkPainter(
                            morph: math.max(
                              h * 0.35,
                              math.sin(_spin.value * math.pi),
                            ),
                            turn: _spin.value + h * 0.04,
                            fill: Color.lerp(
                              cs.tertiaryContainer,
                              cs.tertiary,
                              _loading ? 1 : h,
                            )!,
                          ),
                          child: SizedBox.square(
                            dimension: 40,
                            child: Icon(
                              Icons.format_quote_rounded,
                              size: 20,
                              color: Color.lerp(
                                cs.onTertiaryContainer,
                                cs.onTertiary,
                                _loading ? 1 : h,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        SizedBox(width: widget.gap),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(top: 2),
            child: AnimatedSwitcher(
              duration: Motion.medium4,
              switchInCurve: Motion.emphasizedDecelerate,
              switchOutCurve: Motion.emphasizedAccelerate,
              transitionBuilder: (c, a) => FadeTransition(
                opacity: a,
                child: SlideTransition(
                  position: Tween(
                    begin: const Offset(0, 0.12),
                    end: Offset.zero,
                  ).animate(a),
                  child: c,
                ),
              ),
              layoutBuilder: (cur, prev) => Stack(
                alignment: Alignment.topLeft,
                children: [...prev, ?cur],
              ),
              child: q == null
                  ? const SizedBox(key: ValueKey(''), height: 40)
                  : Column(
                      key: ValueKey(q.text),
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SelectableText(
                          q.text,
                          style: tt.titleMedium?.copyWith(
                            fontWeight: FontWeight.w400,
                            color: cs.onSurface,
                            height: 1.55,
                            letterSpacing: 0.2,
                          ),
                        ),
                        if (q.source.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: Space.xxs),
                            child: Text(
                              q.source,
                              style: tt.bodySmall?.copyWith(
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ),
                      ],
                    ),
            ),
          ),
        ),
      ],
    );
  }
}

class _QuoteMarkPainter extends CustomPainter {
  _QuoteMarkPainter({
    required this.morph,
    required this.turn,
    required this.fill,
  });
  final double morph, turn;
  final Color fill;
  @override
  void paint(Canvas canvas, Size size) {
    final radii = morphRadii(
      OrganicShape.cookie6,
      OrganicShape.softBurst,
      morph.clamp(0.0, 1.0),
    );
    canvas.drawPath(
      shapePath(radii, Offset.zero & size, rotation: turn * math.pi * 2 / 3),
      Paint()..color = fill,
    );
  }

  @override
  bool shouldRepaint(_QuoteMarkPainter o) =>
      o.morph != morph || o.turn != turn || o.fill != fill;
}
