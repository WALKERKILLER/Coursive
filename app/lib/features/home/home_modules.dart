import 'dart:async';
import 'dart:math' as math;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/api.dart';
import '../../core/app_state.dart';
import '../../core/format.dart';
import '../../core/hitokoto.dart';
import '../../core/models.dart';
import '../../core/profile.dart';
import '../../core/shell_navigation.dart';
import '../../l10n/l10n.dart';
import '../../theme/tokens.dart';
import '../../widgets/course_visuals.dart';
import '../../widgets/heatmap.dart';
import '../../widgets/horizontal_scroller.dart';
import '../../widgets/organic_shapes.dart';
import '../../widgets/user_avatar.dart';
import '../activity/activity_page.dart';
import '../assistant/assistant_presentation.dart';
import '../courses/course_page.dart';
import '../library/notebooks.dart';
import '../notifications/notification_center.dart';
import '../player/player_page.dart';
import '../profile/profile_dialog.dart';
import '../schedule/schedule_kind.dart';
import '../schedule/schedule_store.dart';
import '../schedule/schedule_widgets.dart';
import 'canvas_start.dart';
import 'home_layout.dart';

/// The body of a home tile for [tile], at the size it is drawn, filling
/// the cell it was given. Each module has a layout per [TileForm]: one
/// figure on a small square, a row of items on a strip, the full module
/// under a header on larger tiles.
Widget buildHomeModule(BuildContext context, HomeTile tile, {VoidCallback? onCustomize}) {
  final form = tile.size.form;
  return switch (tile.module) {
    HomeModule.greeting => GreetingTile(form: form, onCustomize: onCustomize),
    HomeModule.quote => Selector<UserProfile, String>(
        selector: (_, profile) => profile.quoteTypes.join(),
        builder: (_, categories, _) => _QuoteTile(key: ValueKey(categories), form: form, categories: categories),
      ),
    HomeModule.canvases => HomeTileFrame(
      module: tile.module,
      dense: form.strip,
      padding: form.strip
          ? const EdgeInsets.fromLTRB(Space.md, Space.sm, 0, Space.md)
          : const EdgeInsets.fromLTRB(Space.lg, Space.md, 0, Space.md),
      action: IconButton(
        tooltip: l10n.homeImportFiles,
        visualDensity: form.strip ? VisualDensity.compact : null,
        icon: const Icon(Icons.upload_file_rounded),
        onPressed: () => pickCanvasFiles(context),
      ),
      child: CanvasGrid(dense: form.strip),
    ),
    HomeModule.continueWatching => _ContinueTile(form: form),
    HomeModule.upNext => _UpNextTile(form: form),
    HomeModule.downloads => _DownloadsTile(form: form),
    HomeModule.quickActions => _QuickTile(form: form),
    HomeModule.activity => _ActivityTile(form: form),
    HomeModule.courses => _CoursesTile(form: form),
  };
}

/// Opens the file picker and starts a canvas from the chosen files.
Future<void> pickCanvasFiles(BuildContext context) async {
  final files = await openFiles();
  if (!context.mounted || files.isEmpty) return;
  await importCanvasFiles(context, files);
}

void _go(int tab) => ShellNav.goTo(tab);

/// A home tile's surface: a tonal container with the module's mark, title
/// and one action, over a body that fills the rest. [dense] is for strips
/// one row high: a shorter header leaves the row its room.
class HomeTileFrame extends StatelessWidget {
  const HomeTileFrame({
    super.key,
    required this.module,
    required this.child,
    this.action,
    this.title,
    this.color,
    this.padding,
    this.dense = false,
  });

  final HomeModule module;
  final Widget child;
  final Widget? action;
  final String? title;
  final Color? color;
  final EdgeInsets? padding;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final pad = padding ??
        (dense
            ? const EdgeInsets.fromLTRB(Space.md, Space.sm, Space.md, Space.md)
            : const EdgeInsets.fromLTRB(Space.lg, Space.md, Space.lg, Space.lg));
    return Material(
      color: color ?? cs.surfaceContainerLow,
      borderRadius: BorderRadius.circular(Corners.xl),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: pad,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: dense ? 28 : 36,
              child: Padding(
                padding: EdgeInsets.only(right: pad.right == 0 ? Space.sm : 0),
                child: Row(
                  children: [
                    _Mark(icon: module.icon, size: dense ? 24 : 28),
                    SizedBox(width: dense ? Space.xs + 2 : Space.sm),
                    Expanded(
                      child: Text(
                        title ?? module.title,
                        style: (dense ? tt.titleSmall : tt.titleMedium)?.copyWith(fontWeight: FontWeight.w600),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    ?action,
                  ],
                ),
              ),
            ),
            SizedBox(height: dense ? Space.xs : Space.sm),
            Expanded(child: child),
          ],
        ),
      ),
    );
  }
}

/// A module's icon set in a small soft-cornered tonal shape.
class _Mark extends StatelessWidget {
  const _Mark({required this.icon, this.size = 28});
  final IconData icon;
  final double size;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: cs.secondaryContainer,
        borderRadius: BorderRadius.circular(Corners.sm),
      ),
      child: Icon(icon, size: size * 0.58, color: cs.onSecondaryContainer),
    );
  }
}

/// The text action at the end of a tile's header.
class _Link extends StatelessWidget {
  const _Link({required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => TextButton(
    style: TextButton.styleFrom(
      visualDensity: VisualDensity.compact,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      padding: const EdgeInsets.symmetric(horizontal: Space.sm),
    ),
    onPressed: onTap,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [Text(label), const Icon(Icons.chevron_right_rounded, size: 18)],
    ),
  );
}

/// A quiet line in an empty tile, with a way forward; on one line in a
/// [dense] strip.
class _Empty extends StatelessWidget {
  const _Empty({required this.icon, required this.text, this.action, this.onAction, this.dense = false});
  final IconData icon;
  final String text;
  final String? action;
  final VoidCallback? onAction;
  final bool dense;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final label = Text(
      text,
      textAlign: TextAlign.center,
      maxLines: dense ? 1 : 2,
      overflow: TextOverflow.ellipsis,
      style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
    );
    final button = action == null ? null : TextButton(onPressed: onAction, child: Text(action!));
    return Center(
      child: dense
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, color: cs.outline, size: 20),
                const SizedBox(width: Space.sm),
                Flexible(child: label),
                ?button,
              ],
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, color: cs.outline, size: 28),
                const SizedBox(height: Space.xs),
                label,
                ?button,
              ],
            ),
    );
  }
}

/// A small square tile with one figure: the module's mark in an organic
/// shape at the top (it turns under the pointer), the figure and its label
/// at the bottom. [corner] sits opposite the mark.
class _Glance extends StatefulWidget {
  const _Glance({
    required this.icon,
    required this.value,
    required this.label,
    this.onTap,
    this.markColor,
    this.onMark,
    this.shape = OrganicShape.cookie9,
    this.corner,
  });
  final IconData icon;
  final String value, label;
  final VoidCallback? onTap;
  final Color? markColor, onMark;
  final OrganicShape shape;
  final Widget? corner;

  @override
  State<_Glance> createState() => _GlanceState();
}

class _GlanceState extends State<_Glance> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final fg = cs.onSurface;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Material(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(Corners.xl),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: widget.onTap,
          child: Padding(
            padding: const EdgeInsets.all(Space.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AnimatedRotation(
                      turns: _hover ? 0.08 : 0,
                      duration: Motion.medium4,
                      curve: Motion.emphasized,
                      child: CustomPaint(
                        size: const Size.square(40),
                        painter: _ShapeFill(widget.shape, widget.markColor ?? cs.secondaryContainer, 0),
                        child: SizedBox.square(
                          dimension: 40,
                          child: AnimatedRotation(
                            turns: _hover ? -0.08 : 0,
                            duration: Motion.medium4,
                            curve: Motion.emphasized,
                            child: Icon(widget.icon, size: 20, color: widget.onMark ?? cs.onSecondaryContainer),
                          ),
                        ),
                      ),
                    ),
                    const Spacer(),
                    ?widget.corner,
                  ],
                ),
                const Spacer(),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    widget.value,
                    maxLines: 1,
                    style: tt.headlineMedium?.copyWith(
                      color: fg,
                      fontWeight: FontWeight.w500,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                Text(
                  widget.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: tt.labelMedium?.copyWith(color: fg.withValues(alpha: 0.72)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A short label on a rounded tonal pill.
class _Pill extends StatelessWidget {
  const _Pill({required this.text, required this.color, required this.onColor, this.icon});
  final String text;
  final Color color, onColor;
  final IconData? icon;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: Space.sm, vertical: 3),
    decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(Corners.full)),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[Icon(icon, size: 14, color: onColor), const SizedBox(width: 3)],
        Text(text, style: Theme.of(context).textTheme.labelMedium?.copyWith(color: onColor)),
      ],
    ),
  );
}

String _greeting() {
  final h = DateTime.now().hour;
  if (h < 5) return l10n.homeGreetingNight;
  if (h < 11) return l10n.homeGreetingMorning;
  if (h < 13) return l10n.homeGreetingNoon;
  if (h < 18) return l10n.homeGreetingAfternoon;
  return l10n.homeGreetingEvening;
}

/// The user's avatar, the date and a greeting, on a primary-tinted tile
/// with a slow organic shape behind it: compact on a small square, in a row
/// on a strip (with today's schedule on a banner), and as a large headline
/// on a big tile.
class GreetingTile extends StatelessWidget {
  const GreetingTile({super.key, required this.form, this.onCustomize});
  final TileForm form;
  final VoidCallback? onCustomize;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final now = DateTime.now();
    final name = userDisplayName(context);
    final date = Text(
      l10n.homeDate(now.month, now.day, weekdayNames[now.weekday - 1]),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: tt.labelLarge?.copyWith(color: cs.primary, letterSpacing: 0.4),
    );
    Widget greeting(TextStyle? style, {bool withName = true}) => Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: name.isEmpty || !withName ? _greeting() : l10n.homeGreeting(_greeting()),
            style: TextStyle(color: cs.onPrimaryContainer.withValues(alpha: withName ? 0.72 : 1)),
          ),
          if (withName) TextSpan(text: name),
        ],
      ),
      style: style?.copyWith(color: cs.onPrimaryContainer),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    );
    final buttons = [
      if (context.isCompact) const NotificationBell(),
      if (onCustomize != null)
        IconButton(
          tooltip: l10n.homeCustomize,
          color: cs.onPrimaryContainer,
          visualDensity: form == TileForm.small ? VisualDensity.compact : null,
          onPressed: onCustomize,
          icon: const Icon(Icons.dashboard_customize_outlined),
        ),
    ];
    return Material(
      color: cs.primaryContainer,
      borderRadius: BorderRadius.circular(Corners.xl),
      clipBehavior: Clip.antiAlias,
      child: LayoutBuilder(
        builder: (context, c) {
          final big = form == TileForm.large || form == TileForm.hero;
          final body = switch (form) {
            TileForm.small => Padding(
              padding: const EdgeInsets.fromLTRB(Space.md, Space.md, Space.xs, Space.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [const _AvatarButton(size: 40), const Spacer(), ...buttons],
                  ),
                  const Spacer(),
                  greeting(tt.titleMedium, withName: false),
                  date,
                ],
              ),
            ),
            _ when big => Padding(
              padding: const EdgeInsets.fromLTRB(Space.xl, Space.lg, Space.sm, Space.lg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [const _AvatarButton(size: 72), const Spacer(), ...buttons],
                  ),
                  const Spacer(),
                  date,
                  const SizedBox(height: Space.xxs),
                  greeting(c.maxWidth > 400 ? tt.displaySmall : tt.headlineMedium),
                  const SizedBox(height: Space.md),
                  const _TodayLine(),
                ],
              ),
            ),
            _ => Padding(
              padding: const EdgeInsets.fromLTRB(Space.lg, Space.md, Space.sm, Space.md),
              child: Row(
                children: [
                  _AvatarButton(size: c.maxWidth > 420 ? 64 : 52),
                  SizedBox(width: c.maxWidth > 420 ? Space.lg : Space.md),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        date,
                        const SizedBox(height: Space.xxs),
                        greeting(c.maxWidth > 420 ? tt.headlineMedium : tt.titleLarge),
                      ],
                    ),
                  ),
                  if (c.maxWidth > 640) ...[const _TodayLine(), const SizedBox(width: Space.sm)],
                  Column(mainAxisAlignment: MainAxisAlignment.center, children: buttons),
                ],
              ),
            ),
          };
          final shape = big ? c.maxWidth * 0.8 : c.maxHeight * 1.4;
          return Stack(
            children: [
              Positioned(
                right: big ? -shape * 0.3 : -c.maxHeight * 0.35,
                top: big ? null : -c.maxHeight * 0.3,
                bottom: big ? -shape * 0.35 : null,
                child: _Drift(size: shape, color: cs.primary.withValues(alpha: 0.1)),
              ),
              Positioned.fill(child: body),
            ],
          );
        },
      ),
    );
  }
}

/// What today's schedule holds, as a pill that opens it.
class _TodayLine extends StatelessWidget {
  const _TodayLine();

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final now = DateTime.now();
    final n = context
        .watch<ScheduleStore>()
        .upcoming()
        .where((it) => it.overdue || DateUtils.isSameDay(it.day, now))
        .length;
    return Material(
      color: cs.surface.withValues(alpha: 0.55),
      shape: const StadiumBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _go(Tabs.schedule),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Space.md, vertical: Space.xs + 2),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                n > 0 ? Icons.event_note_rounded : Icons.event_available_rounded,
                size: 16,
                color: cs.primary,
              ),
              const SizedBox(width: Space.xs + 2),
              Text(
                n > 0 ? l10n.homeTodayDue(n) : l10n.homeTodayClear,
                style: tt.labelLarge?.copyWith(color: cs.onPrimaryContainer),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A large soft shape turning once a minute; still when motion is reduced.
class _Drift extends StatefulWidget {
  const _Drift({required this.size, required this.color});
  final double size;
  final Color color;
  @override
  State<_Drift> createState() => _DriftState();
}

class _DriftState extends State<_Drift> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(seconds: 60));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    MediaQuery.disableAnimationsOf(context) ? _c.stop() : _c.repeat();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: AnimatedBuilder(
      animation: _c,
      builder: (_, _) => CustomPaint(
        size: Size.square(widget.size),
        painter: _ShapeFill(OrganicShape.cookie12, widget.color, _c.value),
      ),
    ),
  );
}

class _ShapeFill extends CustomPainter {
  _ShapeFill(this.shape, this.color, this.turn);
  final OrganicShape shape;
  final Color color;
  final double turn;
  @override
  void paint(Canvas canvas, Size size) => canvas.drawPath(
    shapePath(shapeRadii(shape), Offset.zero & size, rotation: turn * math.pi * 2),
    Paint()..color = color,
  );
  @override
  bool shouldRepaint(_ShapeFill o) => o.turn != turn || o.color != color;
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

/// A line of 一言 beside an organic quote mark (tap it for another line; it
/// morphs while loading).
class _QuoteTile extends StatefulWidget {
  const _QuoteTile({super.key, required this.form, required this.categories});
  final String categories;
  final TileForm form;
  @override
  State<_QuoteTile> createState() => _QuoteTileState();
}

class _QuoteTileState extends State<_QuoteTile> with SingleTickerProviderStateMixin {
  late Quote? _q = Hitokoto.current(widget.categories);
  bool _loading = false;
  bool _hover = false;
  late final _spin = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100));

  @override
  void initState() {
    super.initState();
    if (_q == null) {
      Hitokoto.cached(widget.categories).then((c) {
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
    final q = await Hitokoto.get(types: widget.categories.split(''), refresh: refresh);
    if (!mounted) return;
    // Let the mark finish its current cycle so it settles back to rest.
    _spin.animateTo(1, duration: _spin.duration! * (1 - _spin.value)).then((_) => _spin.value = 0);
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
    // On a tall or large tile the line is set large under the mark.
    final column = widget.form == TileForm.tall || widget.form == TileForm.large;
    final mark = column ? 56.0 : 48.0;
    final markButton = Tooltip(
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
                  size: Size.square(mark),
                  painter: _QuoteMarkPainter(
                    morph: math.max(h * 0.35, math.sin(_spin.value * math.pi)),
                    turn: _spin.value + h * 0.04,
                    fill: Color.lerp(cs.tertiaryContainer, cs.tertiary, _loading ? 1 : h)!,
                  ),
                  child: SizedBox.square(
                    dimension: mark,
                    child: Icon(
                      Icons.format_quote_rounded,
                      size: mark / 2,
                      color: Color.lerp(cs.onTertiaryContainer, cs.onTertiary, _loading ? 1 : h),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final style = column
        ? (widget.form == TileForm.large ? tt.headlineSmall : tt.titleLarge)
        : tt.titleMedium;
    final text = AnimatedSwitcher(
      duration: Motion.medium4,
      switchInCurve: Motion.emphasizedDecelerate,
      switchOutCurve: Motion.emphasizedAccelerate,
      transitionBuilder: (c, a) => FadeTransition(
        opacity: a,
        child: SlideTransition(
          position: Tween(begin: const Offset(0, 0.12), end: Offset.zero).animate(a),
          child: c,
        ),
      ),
      layoutBuilder: (cur, prev) => Stack(
        alignment: column ? Alignment.bottomLeft : Alignment.centerLeft,
        children: [...prev, ?cur],
      ),
      child: q == null
          ? const SizedBox(key: ValueKey(''))
          : Column(
              key: ValueKey(q.text),
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Flexible(
                  child: Text(
                    q.text,
                    maxLines: column ? 6 : 3,
                    overflow: TextOverflow.ellipsis,
                    style: style?.copyWith(
                      fontWeight: FontWeight.w400,
                      color: cs.onSurface,
                      height: column ? 1.35 : 1.45,
                    ),
                  ),
                ),
                if (q.source.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: Space.xs),
                    child: Text(
                      q.source,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                    ),
                  ),
              ],
            ),
    );
    return Material(
      color: cs.surfaceContainerLow,
      borderRadius: BorderRadius.circular(Corners.xl),
      clipBehavior: Clip.antiAlias,
      child: column
          ? Stack(
              children: [
                // A large faint quote shape behind the words.
                Positioned(
                  right: -48,
                  bottom: -56,
                  child: IgnorePointer(
                    child: CustomPaint(
                      size: const Size.square(180),
                      painter: _ShapeFill(OrganicShape.softBurst, cs.tertiary.withValues(alpha: 0.07), 0.05),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(Space.lg),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Align(alignment: Alignment.centerLeft, child: markButton),
                      const SizedBox(height: Space.md),
                      Expanded(child: text),
                    ],
                  ),
                ),
              ],
            )
          : Padding(
              padding: const EdgeInsets.fromLTRB(Space.lg, Space.md, Space.lg, Space.md),
              child: Row(
                children: [
                  markButton,
                  const SizedBox(width: Space.lg),
                  Expanded(child: text),
                ],
              ),
            ),
    );
  }
}

class _QuoteMarkPainter extends CustomPainter {
  _QuoteMarkPainter({required this.morph, required this.turn, required this.fill});
  final double morph, turn;
  final Color fill;
  @override
  void paint(Canvas canvas, Size size) {
    final radii = morphRadii(OrganicShape.cookie6, OrganicShape.softBurst, morph.clamp(0.0, 1.0));
    canvas.drawPath(
      shapePath(radii, Offset.zero & size, rotation: turn * math.pi * 2 / 3),
      Paint()..color = fill,
    );
  }

  @override
  bool shouldRepaint(_QuoteMarkPainter o) => o.morph != morph || o.turn != turn || o.fill != fill;
}

/// Recently played lectures: the last one filling a small square, a row of
/// them on a strip, frames on a large tile, and on a hero the last one large
/// beside the ones before it.
class _ContinueTile extends StatefulWidget {
  const _ContinueTile({required this.form});
  final TileForm form;
  @override
  State<_ContinueTile> createState() => _ContinueTileState();
}

class _ContinueTileState extends State<_ContinueTile> {
  List<Lecture>? _recent;
  StreamSubscription? _sub;

  @override
  void initState() {
    super.initState();
    _load();
    _sub = context.read<AppState>().events.listen((e) {
      if (e['type'] == 'lecture_changed' || e['type'] == 'notes_changed') _load();
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final r = jsonList(await context.read<AppState>().api.get('/api/recent'));
      if (!mounted) return;
      setState(() => _recent = [for (final e in r) Lecture((e as Map).cast<String, dynamic>())]);
    } catch (_) {
      if (mounted) setState(() => _recent ??= []);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final cs = Theme.of(context).colorScheme;
    final recent = _recent;
    final form = widget.form;
    final empty = _Empty(
      icon: Icons.play_circle_outline_rounded,
      text: l10n.homeContinueEmpty,
      action: form == TileForm.small ? null : l10n.canvasMaterials,
      onAction: () => _go(Tabs.materials),
      dense: form.strip,
    );
    if (form == TileForm.small) {
      if (recent == null || recent.isEmpty) {
        return Material(
          color: cs.surfaceContainerLow,
          borderRadius: BorderRadius.circular(Corners.xl),
          child: recent == null ? null : Padding(padding: const EdgeInsets.all(Space.sm), child: empty),
        );
      }
      return _ContinueGlance(lecture: recent.first, course: app.course(recent.first.courseId));
    }
    final hero = form == TileForm.hero;
    return HomeTileFrame(
      module: HomeModule.continueWatching,
      dense: form.strip,
      padding: form.strip
          ? const EdgeInsets.fromLTRB(Space.md, Space.sm, 0, Space.md)
          : EdgeInsets.fromLTRB(Space.lg, Space.md, hero ? Space.lg : 0, Space.lg),
      child: recent == null
          ? const SizedBox.shrink()
          : recent.isEmpty
              ? Padding(padding: const EdgeInsets.only(right: Space.lg), child: empty)
              : hero
                  ? LayoutBuilder(
                      builder: (context, c) {
                        const row = 68.0, gap = Space.sm;
                        final rest = recent.skip(1).take(((c.maxHeight + gap) / (row + gap)).floor()).toList();
                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(
                              flex: 3,
                              child: _ContinueCard(lecture: recent.first, course: app.course(recent.first.courseId), large: true),
                            ),
                            if (rest.isNotEmpty) ...[
                              const SizedBox(width: Space.md),
                              Expanded(
                                flex: 2,
                                child: Column(
                                  children: [
                                    for (final (i, l) in rest.indexed) ...[
                                      if (i > 0) const SizedBox(height: gap),
                                      SizedBox(height: row, child: _ContinueRow(lecture: l, course: app.course(l.courseId))),
                                    ],
                                  ],
                                ),
                              ),
                            ],
                          ],
                        );
                      },
                    )
                  : HorizontalScroller(
                      builder: (controller) => ListView.separated(
                        controller: controller,
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.only(right: Space.lg),
                        itemCount: recent.length,
                        separatorBuilder: (_, _) => SizedBox(width: form.strip ? Space.sm : Space.md),
                        itemBuilder: (context, i) => SizedBox(
                          width: form.strip ? 272 : 232,
                          child: form.strip
                              ? _ContinueRow(lecture: recent[i], course: app.course(recent[i].courseId))
                              : _ContinueCard(lecture: recent[i], course: app.course(recent[i].courseId)),
                        ),
                      ),
                    ),
    );
  }
}

void _play(BuildContext context, Lecture lecture) => Navigator.of(context, rootNavigator: true).push(
  MaterialPageRoute(builder: (_) => PlayerPage(lectureId: lecture.id)),
);

double _played(Lecture l) {
  final dur = l.durationS * 1000;
  return dur > 0 ? (l.positionMs / dur).clamp(0.0, 1.0) : 0.0;
}

/// A lecture's frame, or its course's art while it has none.
Widget _thumb(BuildContext context, Lecture lecture, Course? course) {
  final fallback = course == null
      ? ColoredBox(color: Theme.of(context).colorScheme.primaryContainer)
      : CourseArt(course: course, layout: 3);
  return lecture.thumb.isNotEmpty
      ? Image.network(lecture.thumb, fit: BoxFit.cover, errorBuilder: (_, _, _) => fallback)
      : fallback;
}

/// The play mark: a soft eight-pointed star in the course's colours.
class _PlayMark extends StatelessWidget {
  const _PlayMark({required this.scheme, this.size = 36});
  final ColorScheme scheme;
  final double size;
  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: ShapeDecoration(
      color: scheme.primaryContainer,
      shape: const StarBorder(points: 8, innerRadiusRatio: 0.86, pointRounding: 0.6, valleyRounding: 0.4),
    ),
    child: Icon(Icons.play_arrow_rounded, size: size * 0.6, color: scheme.onPrimaryContainer),
  );
}

/// The last lecture filling a small square, its progress along the foot.
class _ContinueGlance extends StatefulWidget {
  const _ContinueGlance({required this.lecture, required this.course});
  final Lecture lecture;
  final Course? course;
  @override
  State<_ContinueGlance> createState() => _ContinueGlanceState();
}

class _ContinueGlanceState extends State<_ContinueGlance> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final lecture = widget.lecture, course = widget.course;
    final scheme = course == null ? cs : courseScheme(context, course);
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Material(
        borderRadius: BorderRadius.circular(Corners.xl),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _play(context, lecture),
          child: Stack(
            fit: StackFit.expand,
            children: [
              AnimatedScale(
                scale: _hover ? 1.06 : 1,
                duration: Motion.medium4,
                curve: Motion.emphasized,
                child: _thumb(context, lecture, course),
              ),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.black12, Colors.black87],
                  ),
                ),
              ),
              Positioned(
                left: Space.md,
                top: Space.md,
                child: AnimatedScale(
                  scale: _hover ? 1.12 : 1,
                  duration: Motion.medium2,
                  curve: Motion.emphasized,
                  child: _PlayMark(scheme: scheme, size: 40),
                ),
              ),
              Positioned(
                left: Space.md,
                right: Space.md,
                bottom: Space.md,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      lecture.shortTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: tt.titleSmall?.copyWith(color: Colors.white, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: Space.xs),
                    LinearProgressIndicator(
                      value: _played(lecture),
                      minHeight: 4,
                      color: scheme.primaryContainer,
                      backgroundColor: Colors.white24,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A lecture in a row: its frame, then its title, course and progress.
class _ContinueRow extends StatelessWidget {
  const _ContinueRow({required this.lecture, required this.course});
  final Lecture lecture;
  final Course? course;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final scheme = course == null ? cs : courseScheme(context, course!);
    return Material(
      color: cs.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(Corners.lg),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _play(context, lecture),
        child: Padding(
          padding: const EdgeInsets.all(Space.xs + 2),
          child: Row(
            children: [
              AspectRatio(
                aspectRatio: 16 / 10,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(Corners.md),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      _thumb(context, lecture, course),
                      Center(child: _PlayMark(scheme: scheme, size: 26)),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: Space.sm),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(lecture.shortTitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: tt.titleSmall),
                    Text(
                      course?.title ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: tt.labelSmall?.copyWith(color: cs.onSurfaceVariant),
                    ),
                    const SizedBox(height: Space.xs),
                    LinearProgressIndicator(
                      value: _played(lecture),
                      minHeight: 3,
                      color: scheme.primary,
                      backgroundColor: scheme.primaryContainer,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: Space.xs),
            ],
          ),
        ),
      ),
    );
  }
}

class _ContinueCard extends StatefulWidget {
  const _ContinueCard({required this.lecture, required this.course, this.large = false});
  final Lecture lecture;
  final Course? course;

  /// The lead card on a hero tile: a larger play mark and title.
  final bool large;
  @override
  State<_ContinueCard> createState() => _ContinueCardState();
}

class _ContinueCardState extends State<_ContinueCard> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final lecture = widget.lecture, course = widget.course;
    final dur = lecture.durationS * 1000;
    final scheme = course == null ? cs : courseScheme(context, course);
    final large = widget.large;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Material(
        color: cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(large ? Corners.xl : Corners.lg),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _play(context, lecture),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    AnimatedScale(
                      scale: _hover ? 1.05 : 1,
                      duration: Motion.medium4,
                      curve: Motion.emphasized,
                      child: _thumb(context, lecture, course),
                    ),
                    const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.center,
                          end: Alignment.bottomCenter,
                          colors: [Colors.transparent, Colors.black54],
                        ),
                      ),
                    ),
                    Positioned(
                      left: large ? Space.md : Space.sm,
                      bottom: large ? Space.md : Space.sm,
                      child: AnimatedScale(
                        scale: _hover ? 1.12 : 1,
                        duration: Motion.medium2,
                        curve: Motion.emphasized,
                        child: Row(
                          children: [
                            _PlayMark(scheme: scheme, size: large ? 48 : 36),
                            if (large) ...[
                              const SizedBox(width: Space.sm),
                              Text(l10n.homeResume, style: tt.titleSmall?.copyWith(color: Colors.white)),
                            ],
                          ],
                        ),
                      ),
                    ),
                    Positioned(
                      right: Space.sm,
                      bottom: large ? Space.md : Space.sm,
                      child: Text(
                        '${fmtClock(lecture.positionMs)} / ${fmtClock(dur)}',
                        style: tt.labelSmall?.copyWith(
                          color: Colors.white,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              LinearProgressIndicator(
                value: _played(lecture),
                minHeight: 3,
                color: scheme.primary,
                backgroundColor: scheme.primaryContainer,
                borderRadius: BorderRadius.zero,
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(Space.md, Space.sm, Space.md, Space.sm),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      lecture.shortTitle,
                      style: large ? tt.titleMedium : tt.titleSmall,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      course?.title ?? '',
                      style: tt.labelMedium?.copyWith(color: cs.onSurfaceVariant),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// What is due next: the next item on a small square, a row of them on a
/// strip, a list on taller tiles.
class _UpNextTile extends StatelessWidget {
  const _UpNextTile({required this.form});
  final TileForm form;

  @override
  Widget build(BuildContext context) {
    final store = context.watch<ScheduleStore>();
    final app = context.read<AppState>();
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final items = store.upcoming();
    String detail(ScheduleItem it) => [
      fmtCountdown(it),
      if (it.courseTitle.isNotEmpty) it.courseTitle else app.course(it.courseId)?.title ?? '',
    ].where((s) => s.isNotEmpty).join(' · ');
    if (form == TileForm.small) {
      if (items.isEmpty) {
        return _Glance(
          icon: Icons.event_available_outlined,
          value: '0',
          label: l10n.homeUpNextEmpty,
          onTap: () => _go(Tabs.schedule),
        );
      }
      final it = items.first;
      final style = KindStyle.of(context, it.kind);
      return Material(
        color: Color.alphaBlend(style.container.withValues(alpha: 0.4), cs.surfaceContainerLow),
        borderRadius: BorderRadius.circular(Corners.xl),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _openDay(context, it.day),
          child: Padding(
            padding: const EdgeInsets.all(Space.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    DateLeaf(date: it.day, style: style, size: 44),
                    const Spacer(),
                    if (items.length > 1)
                      _Pill(text: '+${items.length - 1}', color: style.container, onColor: style.onContainer),
                  ],
                ),
                const Spacer(),
                Text(it.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: tt.titleSmall),
                Text(
                  fmtCountdown(it),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: tt.labelMedium?.copyWith(color: it.overdue ? cs.error : style.accent),
                ),
              ],
            ),
          ),
        ),
      );
    }
    return HomeTileFrame(
      module: HomeModule.upNext,
      dense: form.strip,
      action: _Link(label: l10n.commonSchedule, onTap: () => _go(Tabs.schedule)),
      child: items.isEmpty
          ? _Empty(icon: Icons.event_available_outlined, text: l10n.homeUpNextEmpty, dense: form.strip)
          : form.strip
              ? LayoutBuilder(
                  builder: (context, c) {
                    const gap = Space.sm;
                    final n = math.max(1, ((c.maxWidth + gap) / (176 + gap)).floor());
                    return Row(
                      children: [
                        for (final (i, it) in items.take(n).indexed) ...[
                          if (i > 0) const SizedBox(width: gap),
                          Expanded(
                            child: Material(
                              color: cs.surfaceContainerHigh,
                              borderRadius: BorderRadius.circular(Corners.lg),
                              clipBehavior: Clip.antiAlias,
                              child: InkWell(
                                onTap: () => _openDay(context, it.day),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: Space.sm),
                                  child: Row(
                                    children: [
                                      DateLeaf(date: it.day, style: KindStyle.of(context, it.kind), size: 40),
                                      const SizedBox(width: Space.sm),
                                      Expanded(
                                        child: Column(
                                          mainAxisAlignment: MainAxisAlignment.center,
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(it.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: tt.titleSmall),
                                            Text(
                                              detail(it),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: tt.bodySmall?.copyWith(color: it.overdue ? cs.error : cs.onSurfaceVariant),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                        // Fewer items than places: keep each at its width.
                        for (var i = items.length; i < n; i++) ...[const SizedBox(width: gap), const Spacer()],
                      ],
                    );
                  },
                )
              : LayoutBuilder(
              builder: (context, c) {
                const row = 56.0;
                final n = math.max(1, (c.maxHeight / row).floor());
                return Column(
                  children: [
                    for (final it in items.take(n))
                      SizedBox(
                        height: row,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(Corners.md),
                          onTap: () => _openDay(context, it.day),
                          child: Row(
                            children: [
                              DateLeaf(date: it.day, style: KindStyle.of(context, it.kind), size: 40),
                              const SizedBox(width: Space.md),
                              Expanded(
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(it.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: tt.titleSmall),
                                    Text(
                                      [
                                        fmtCountdown(it),
                                        if (it.courseTitle.isNotEmpty) it.courseTitle else app.course(it.courseId)?.title ?? '',
                                      ].where((s) => s.isNotEmpty).join(' · '),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: tt.bodySmall?.copyWith(color: it.overdue ? cs.error : cs.onSurfaceVariant),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
    );
  }
}

void _openDay(BuildContext context, DateTime? day) {
  context.read<ScheduleFocus>().value = day;
  _go(Tabs.schedule);
}

IconData _kindIcon(String k) => switch (k) {
  'video' => Icons.movie_outlined,
  'slides' => Icons.slideshow_outlined,
  'courseware' => Icons.attach_file_rounded,
  'transcript' => Icons.subject_rounded,
  'parse' => Icons.document_scanner_outlined,
  _ => Icons.download_outlined,
};

/// Downloads in progress: a count with a ring on the smallest tile, the
/// jobs themselves on larger ones.
class _DownloadsTile extends StatelessWidget {
  const _DownloadsTile({required this.form});
  final TileForm form;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final active = app.sortedJobs.where((j) => j.active).toList();
    final busy = active.isNotEmpty;
    final progress = busy
        ? active.fold(0.0, (s, j) => s + j.progress) / active.length
        : 0.0;
    final bg = busy ? cs.secondaryContainer : cs.surfaceContainerLow;
    final fg = busy ? cs.onSecondaryContainer : cs.onSurfaceVariant;
    if (form == TileForm.small) {
      return Material(
        color: bg,
        borderRadius: BorderRadius.circular(Corners.xl),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _go(Tabs.downloads),
          child: Padding(
            padding: const EdgeInsets.all(Space.lg),
            child: Row(
              children: [
                SizedBox.square(
                  dimension: 52,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      TweenAnimationBuilder<double>(
                        tween: Tween(end: progress),
                        duration: Motion.long2,
                        curve: Motion.emphasized,
                        builder: (_, v, _) => CircularProgressIndicator(
                          value: busy ? v : 0,
                          strokeWidth: 5,
                          strokeCap: StrokeCap.round,
                          color: cs.primary,
                          backgroundColor: busy ? cs.surface.withValues(alpha: 0.5) : cs.surfaceContainerHighest,
                        ),
                      ),
                      Icon(busy ? Icons.downloading_rounded : Icons.download_done_rounded, color: fg),
                    ],
                  ),
                ),
                const SizedBox(width: Space.md),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${active.length}',
                        style: tt.headlineMedium?.copyWith(
                          color: fg,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      Text(
                        busy ? l10n.homeDownloadsActive : l10n.homeDownloadsIdle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: tt.labelMedium?.copyWith(color: fg),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }
    return HomeTileFrame(
      module: HomeModule.downloads,
      dense: form.strip,
      color: bg,
      action: _Link(label: l10n.commonAll, onTap: () => _go(Tabs.downloads)),
      child: !busy
          ? _Empty(icon: Icons.download_done_rounded, text: l10n.homeDownloadsIdle, dense: form.strip)
          : LayoutBuilder(
              builder: (context, c) {
                const row = 52.0;
                final n = math.max(1, (c.maxHeight / row).floor());
                return Column(
                  children: [
                    for (final j in active.take(n))
                      SizedBox(
                        height: row,
                        child: Row(
                          children: [
                            Icon(_kindIcon(j.kind), color: fg, size: 20),
                            const SizedBox(width: Space.md),
                            Expanded(
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(j.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: tt.titleSmall?.copyWith(color: fg)),
                                  const SizedBox(height: Space.xs),
                                  JobProgressLine(job: j),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                );
              },
            ),
    );
  }
}

/// Shortcuts: a new canvas, files to start one from, the assistant and the
/// schedule — icons in a square on a small tile, labelled in a row on a
/// strip, side by side with their labels on a banner.
class _QuickTile extends StatelessWidget {
  const _QuickTile({required this.form});
  final TileForm form;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final actions = [
      (Icons.add_rounded, l10n.canvasStartNew, () => createDocument(context, '')),
      (Icons.upload_file_rounded, l10n.homeImportFiles, () => pickCanvasFiles(context)),
      (Icons.auto_awesome_rounded, l10n.commonAssistant, () => openAssistantPanel(context)),
      (Icons.event_note_rounded, l10n.commonSchedule, () => _go(Tabs.schedule)),
    ];
    final labelled = form != TileForm.small;
    final beside = form == TileForm.banner;
    Widget button(int i) {
      final a = actions[i];
      final colors = [
        (cs.primaryContainer, cs.onPrimaryContainer),
        (cs.secondaryContainer, cs.onSecondaryContainer),
        (cs.tertiaryContainer, cs.onTertiaryContainer),
        (cs.surfaceContainerHighest, cs.onSurfaceVariant),
      ][i];
      return _QuickButton(
        icon: a.$1,
        label: a.$2,
        showLabel: labelled,
        beside: beside,
        color: colors.$1,
        onColor: colors.$2,
        onTap: a.$3,
        labelStyle: beside ? tt.labelLarge : tt.labelMedium,
      );
    }

    final inRow = form == TileForm.wide || form == TileForm.banner;
    return Material(
      color: cs.surfaceContainerLow,
      borderRadius: BorderRadius.circular(Corners.xl),
      child: Padding(
        padding: const EdgeInsets.all(Space.md),
        child: inRow
            ? Row(children: [for (var i = 0; i < 4; i++) Expanded(child: button(i))])
            : Column(
                children: [
                  for (final r in [0, 2])
                    Expanded(
                      child: Row(
                        children: [for (final i in [r, r + 1]) Expanded(child: button(i))],
                      ),
                    ),
                ],
              ),
      ),
    );
  }
}

class _QuickButton extends StatefulWidget {
  const _QuickButton({
    required this.icon,
    required this.label,
    required this.showLabel,
    this.beside = false,
    required this.color,
    required this.onColor,
    required this.onTap,
    required this.labelStyle,
  });
  final IconData icon;
  final String label;
  final bool showLabel;

  /// The label beside the icon rather than under it.
  final bool beside;
  final Color color, onColor;
  final VoidCallback onTap;
  final TextStyle? labelStyle;
  @override
  State<_QuickButton> createState() => _QuickButtonState();
}

class _QuickButtonState extends State<_QuickButton> {
  bool _hover = false, _down = false;

  @override
  Widget build(BuildContext context) {
    // Pressed, the shape rounds into a circle (M3 expressive shape morph).
    final radius = _down ? 40.0 : _hover ? 20.0 : 14.0;
    return Padding(
      padding: const EdgeInsets.all(Space.xxs),
      child: Tooltip(
        // A shown label says it already.
        message: widget.showLabel ? '' : widget.label,
        excludeFromSemantics: widget.showLabel,
        child: MouseRegion(
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: GestureDetector(
            onTapDown: (_) => setState(() => _down = true),
            onTapCancel: () => setState(() => _down = false),
            onTapUp: (_) => setState(() => _down = false),
            child: TweenAnimationBuilder<double>(
              tween: Tween(end: radius),
              duration: Motion.medium2,
              curve: Motion.emphasized,
              builder: (context, r, child) => Material(
                color: widget.color,
                borderRadius: BorderRadius.circular(r),
                clipBehavior: Clip.antiAlias,
                child: child,
              ),
              child: InkWell(
                onTap: widget.onTap,
                child: Center(
                  child: Flex(
                    direction: widget.beside ? Axis.horizontal : Axis.vertical,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(widget.icon, color: widget.onColor),
                      if (widget.showLabel) ...[
                        SizedBox.square(dimension: widget.beside ? Space.sm : Space.xxs),
                        Flexible(
                          child: Text(
                            widget.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: widget.labelStyle?.copyWith(color: widget.onColor),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

void _openActivity(BuildContext context) => Navigator.of(context).push(
  MaterialPageRoute(builder: (_) => const ActivityPage()),
);

/// A figure over its label.
class _Stat extends StatelessWidget {
  const _Stat({required this.value, required this.label, this.large = false});
  final String value, label;
  final bool large;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: (large ? tt.headlineMedium : tt.titleLarge)?.copyWith(
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: tt.labelMedium?.copyWith(color: cs.onSurfaceVariant)),
      ],
    );
  }
}

/// Study activity: this week's time on a small square; on a strip the week
/// beside a heatmap as high as the row; on a large tile the figures over
/// the heatmap; on a hero the figures in a column beside a year of it.
class _ActivityTile extends StatelessWidget {
  const _ActivityTile({required this.form});
  final TileForm form;

  @override
  Widget build(BuildContext context) => ActivityCard(builder: (context, a) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    // The heatmap at the cell size its height allows, against the right edge.
    Widget heatmap({double max = 12}) => LayoutBuilder(
      builder: (context, c) => Align(
        alignment: Alignment.topRight,
        child: a.heatmap(context, width: c.maxWidth, cell: ActivitySnapshot.cellFor(c.maxHeight, max: max)),
      ),
    );
    final link = _Link(label: l10n.homeStatistics, onTap: () => _openActivity(context));
    switch (form) {
      case TileForm.small:
        return _Glance(
          icon: Icons.local_fire_department_rounded,
          shape: OrganicShape.sunny,
          markColor: cs.tertiaryContainer,
          onMark: cs.onTertiaryContainer,
          value: a.week,
          label: l10n.activityThisWeek,
          corner: a.data == null || a.data!.current == 0
              ? null
              : _Pill(
                  icon: Icons.bolt_rounded,
                  text: a.streak,
                  color: cs.tertiaryContainer,
                  onColor: cs.onTertiaryContainer,
                ),
          onTap: () => _openActivity(context),
        );
      case TileForm.wide || TileForm.banner:
        final banner = form == TileForm.banner;
        return Material(
          color: cs.surfaceContainerLow,
          borderRadius: BorderRadius.circular(Corners.xl),
          clipBehavior: Clip.antiAlias,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(Space.xs, Space.xs, Space.lg, Space.md),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: banner ? 196 : 124,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(Corners.lg),
                    onTap: () => _openActivity(context),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(Space.sm, Space.sm, Space.sm, 0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const _Mark(icon: Icons.insights_rounded, size: 24),
                              const SizedBox(width: Space.xs + 2),
                              Expanded(
                                child: Text(
                                  HomeModule.activity.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                                ),
                              ),
                            ],
                          ),
                          const Spacer(),
                          if (banner)
                            Row(
                              children: [
                                Expanded(child: _Stat(value: a.week, label: l10n.activityThisWeek)),
                                Expanded(child: _Stat(value: a.streak, label: l10n.activityStreak)),
                              ],
                            )
                          else
                            _Stat(value: a.week, label: l10n.activityThisWeek),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: Space.md),
                Expanded(child: Padding(padding: const EdgeInsets.only(top: Space.sm), child: heatmap())),
              ],
            ),
          ),
        );
      case TileForm.hero:
        return HomeTileFrame(
          module: HomeModule.activity,
          action: link,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: 188,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _Stat(value: a.week, label: l10n.activityThisWeek, large: true),
                    const SizedBox(height: Space.md),
                    Row(
                      children: [
                        Expanded(child: _Stat(value: a.streak, label: l10n.activityStreak)),
                        Expanded(child: _Stat(value: a.longest, label: l10n.activityLongestStreak)),
                      ],
                    ),
                    const Spacer(),
                    const HeatLegend(),
                  ],
                ),
              ),
              const SizedBox(width: Space.xl),
              Expanded(child: heatmap(max: 16)),
            ],
          ),
        );
      default:
        return HomeTileFrame(
          module: HomeModule.activity,
          action: link,
          child: LayoutBuilder(
            builder: (context, c) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(child: _Stat(value: a.week, label: l10n.activityThisWeek)),
                    Expanded(child: _Stat(value: a.streak, label: l10n.activityStreak)),
                    if (c.maxWidth >= 440) const HeatLegend(),
                  ],
                ),
                const SizedBox(height: Space.sm),
                Expanded(child: heatmap()),
              ],
            ),
          ),
        );
    }
  });
}

/// This term's courses, most recently studied first: how many on a small
/// square, a row of them on a strip, a grid on a large tile, and on a hero
/// banners of their art with the latest one wide.
class _CoursesTile extends StatelessWidget {
  const _CoursesTile({required this.form});
  final TileForm form;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final latest = app.courses.isEmpty
        ? ''
        : app.courses.map((c) => c.term).reduce((a, b) => a.compareTo(b) > 0 ? a : b);
    final courses = app.courses.where((c) => c.term == latest && !c.hidden).toList()
      ..sort((a, b) => b.lastLearnAt.compareTo(a.lastLearnAt));
    final title = latest.isEmpty ? l10n.commonCourses : l10n.homeModuleCourses;
    if (form == TileForm.small) {
      return Material(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(Corners.xl),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _go(Tabs.courses),
          child: Padding(
            padding: const EdgeInsets.all(Space.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  height: 40,
                  child: courses.isEmpty
                      ? const _Mark(icon: Icons.school_outlined, size: 40)
                      : Stack(
                          children: [
                            // The latest courses' glyphs, fanned out.
                            for (final (i, c) in courses.take(3).toList().reversed.indexed)
                              Positioned(
                                left: (math.min(courses.length, 3) - 1 - i) * 24.0,
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    border: Border.all(color: cs.surfaceContainerLow, width: 2),
                                  ),
                                  child: CourseGlyph(course: c, size: 36),
                                ),
                              ),
                          ],
                        ),
                ),
                const Spacer(),
                Text(
                  '${courses.length}',
                  style: tt.headlineMedium?.copyWith(
                    fontWeight: FontWeight.w500,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: tt.labelMedium?.copyWith(color: cs.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ),
      );
    }
    final scrolls = form.strip || form == TileForm.hero;
    return HomeTileFrame(
      module: HomeModule.courses,
      title: title,
      dense: form.strip,
      padding: !scrolls
          ? null
          : form.strip
              ? const EdgeInsets.fromLTRB(Space.md, Space.sm, 0, Space.md)
              : const EdgeInsets.fromLTRB(Space.lg, Space.md, 0, Space.lg),
      action: _Link(label: l10n.commonAll, onTap: () => _go(Tabs.courses)),
      child: courses.isEmpty
          ? _Empty(icon: Icons.school_outlined, text: l10n.homeCoursesEmpty, dense: form.strip)
          : scrolls
              ? LayoutBuilder(
                  builder: (context, c) => HorizontalScroller(
                    builder: (controller) => ListView.separated(
                      controller: controller,
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.only(right: Space.lg),
                      itemCount: courses.length,
                      separatorBuilder: (_, _) => SizedBox(width: form.strip ? Space.sm : Space.md),
                      itemBuilder: (context, i) => form.strip
                          ? SizedBox(width: 212, child: _CourseRow(course: courses[i]))
                          : SizedBox(
                              width: i == 0 ? math.min(520.0, c.maxWidth * 0.46) : 236,
                              child: _CourseBanner(course: courses[i], lead: i == 0),
                            ),
                    ),
                  ),
                )
              : LayoutBuilder(
                  builder: (context, c) {
                    final cols = math.max(1, (c.maxWidth / 220).floor());
                    const row = 56.0, gap = Space.sm;
                    final rows = math.max(1, ((c.maxHeight + gap) / (row + gap)).floor());
                    final w = (c.maxWidth - gap * (cols - 1)) / cols;
                    return Wrap(
                      spacing: gap,
                      runSpacing: gap,
                      children: [
                        for (final course in courses.take(cols * rows))
                          SizedBox(width: w, height: row, child: _CourseRow(course: course)),
                      ],
                    );
                  },
                ),
    );
  }
}

void _openCourse(BuildContext context, Course course) => Navigator.of(context).push(
  MaterialPageRoute(builder: (_) => CoursePage(courseId: course.id)),
);

/// A course in a row: its glyph, title and teacher.
class _CourseRow extends StatelessWidget {
  const _CourseRow({required this.course});
  final Course course;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Material(
      color: cs.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(Corners.lg),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _openCourse(context, course),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Space.sm),
          child: Row(
            children: [
              CourseGlyph(course: course, size: 32),
              const SizedBox(width: Space.sm),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(course.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: tt.titleSmall),
                    Text(
                      course.teacher.isNotEmpty ? course.teacher : course.termLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A course as a banner of its generative art, which stirs under the
/// pointer. The [lead] one is wide, its art beside a larger title.
class _CourseBanner extends StatefulWidget {
  const _CourseBanner({required this.course, this.lead = false});
  final Course course;
  final bool lead;
  @override
  State<_CourseBanner> createState() => _CourseBannerState();
}

class _CourseBannerState extends State<_CourseBanner> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final c = widget.course;
    final s = courseScheme(context, c);
    final lead = widget.lead;
    final art = ClipRRect(
      borderRadius: BorderRadius.circular(Corners.lg),
      child: TweenAnimationBuilder<double>(
        tween: Tween(end: _hover ? 1 : 0),
        duration: Motion.long4,
        curve: Motion.emphasized,
        builder: (_, t, _) => CourseArt(course: c, t: t),
      ),
    );
    final info = Column(
      mainAxisAlignment: lead ? MainAxisAlignment.end : MainAxisAlignment.start,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (lead) ...[CourseGlyph(course: c, size: 40, hover: _hover), const Spacer()],
        Text(
          c.title,
          maxLines: lead ? 2 : 1,
          overflow: TextOverflow.ellipsis,
          style: (lead ? tt.headlineSmall : tt.titleSmall)?.copyWith(fontWeight: lead ? null : FontWeight.w600),
        ),
        const SizedBox(height: 2),
        Text(
          [if (c.teacher.isNotEmpty) c.teacher, c.termLabel].join(' · '),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
        ),
        SizedBox(height: lead ? Space.md : Space.sm),
        Row(
          children: [
            Expanded(
              child: LinearProgressIndicator(
                value: c.progress.clamp(0.0, 1.0),
                color: s.primary,
                backgroundColor: s.primaryContainer.withValues(alpha: 0.5),
                minHeight: 4,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
            const SizedBox(width: Space.sm),
            Text(l10n.courseLectureCount(c.lectureTotal), style: tt.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
          ],
        ),
      ],
    );
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: AnimatedContainer(
        duration: Motion.medium2,
        curve: Motion.emphasized,
        decoration: BoxDecoration(
          color: _hover ? Color.alphaBlend(s.primary.withValues(alpha: 0.08), cs.surfaceContainerHigh) : cs.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(_hover ? Corners.xl : Corners.lgIncreased),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(Corners.lgIncreased),
            onTap: () => _openCourse(context, c),
            child: Padding(
              padding: const EdgeInsets.all(Space.xs + 2),
              child: lead
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(child: art),
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(Space.lg, Space.sm, Space.md, Space.sm),
                            child: info,
                          ),
                        ),
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(child: art),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(Space.sm, Space.sm, Space.sm, Space.xs),
                          child: info,
                        ),
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }
}
