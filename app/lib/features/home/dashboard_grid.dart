import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';

import '../../l10n/l10n.dart';
import '../../theme/tokens.dart';
import '../../widgets/organic_shapes.dart';
import 'home_layout.dart';

/// The home dashboard: [tiles] on a grid of four columns (two on narrow
/// windows) whose rows are [cellHeight] tall. While [editing], tiles jiggle
/// and can be dragged into a new order — the others reflow around the
/// dragged one as it moves — removed, and given another of their sizes;
/// every change goes to [onChanged]. [builder] gets each tile at the size it
/// is drawn, which on two columns is at most two wide. Outside editing, holding or
/// right-clicking a tile asks for it through [onEdit].
class DashboardGrid extends StatefulWidget {
  const DashboardGrid({
    super.key,
    required this.tiles,
    required this.editing,
    required this.builder,
    required this.onChanged,
    required this.onEdit,
    this.cellHeight = 120,
    this.gap = Space.md,
  });

  final List<HomeTile> tiles;
  final bool editing;
  final Widget Function(BuildContext context, HomeTile tile) builder;
  final ValueChanged<List<HomeTile>> onChanged;
  final VoidCallback onEdit;
  final double cellHeight, gap;

  /// Content widths from which the grid has four columns.
  static const double wide = 720;

  static int columnsFor(double width) => width >= wide ? 4 : 2;

  @override
  State<DashboardGrid> createState() => _DashboardGridState();
}

class _DashboardGridState extends State<DashboardGrid>
    with SingleTickerProviderStateMixin {
  final _box = GlobalKey();

  /// The order shown while a tile is dragged, before it is dropped.
  List<HomeTile>? _preview;
  HomeModule? _dragging, _lastHover;
  Timer? _scroll;

  /// Set for a moment after each move; a hover meanwhile waits for it.
  Timer? _settling;
  VoidCallback? _pending;

  late final _jiggle = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  bool get _reduce => MediaQuery.disableAnimationsOf(context);
  List<HomeTile> get _order => _preview ?? widget.tiles;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncJiggle();
  }

  @override
  void didUpdateWidget(DashboardGrid old) {
    super.didUpdateWidget(old);
    _syncJiggle();
  }

  void _syncJiggle() {
    if (widget.editing && !_reduce) {
      if (!_jiggle.isAnimating) _jiggle.repeat();
    } else {
      _jiggle.stop();
      _jiggle.value = 0;
    }
  }

  @override
  void dispose() {
    _scroll?.cancel();
    _settling?.cancel();
    _jiggle.dispose();
    super.dispose();
  }

  void _change(List<HomeTile> next) {
    HapticFeedback.selectionClick();
    widget.onChanged(next);
  }

  void _move(HomeModule m, int to) {
    final next = [..._order];
    final from = next.indexWhere((t) => t.module == m);
    if (from < 0 || from == to) return;
    next.insert(to.clamp(0, next.length - 1), next.removeAt(from));
    setState(() => _preview = next);
    HapticFeedback.selectionClick();
  }

  /// The dragged tile's centre is at [global]: the tile it is over gives up
  /// its place, and over a free cell it goes to the end.
  void _hover(Offset global, int cols, double colW) {
    final box = _box.currentContext?.findRenderObject() as RenderBox?;
    final dragging = _dragging;
    if (box == null || dragging == null) return;
    _autoScroll(global);
    final p = box.globalToLocal(global);
    final col = (p.dx / (colW + widget.gap)).floor().clamp(0, cols - 1);
    final row = math.max(0, (p.dy / (widget.cellHeight + widget.gap)).floor());
    final order = _order;
    final slots = placeTiles([for (final t in order) t.size], cols);
    var over = -1;
    for (var i = 0; i < slots.length; i++) {
      if (slots[i].contains(col, row)) over = i;
    }
    // Dense packing leaves free cells only where nothing fits: over one,
    // the tile goes to the end.
    if (over < 0) over = order.length - 1;
    if (over < 0) return;
    final hovered = order[over].module;
    // Once a tile moved, the one under the pointer must change before the
    // next move: reflowed sizes would otherwise trade places back and forth.
    if (hovered == _lastHover) return;
    if (_settling?.isActive ?? false) {
      // Held over a tile right after a move: take its place once settled.
      _pending = () => _hover(global, cols, colW);
      return;
    }
    _lastHover = hovered;
    if (hovered == dragging) return;
    _move(dragging, over);
    _lastHover = dragging;
    _settling = Timer(Motion.short3, () {
      final next = _pending;
      _pending = null;
      if (mounted && _dragging == dragging) next?.call();
    });
  }

  /// Scrolls the page while a dragged tile is held near its top or bottom.
  void _autoScroll(Offset global) {
    final scrollable = Scrollable.maybeOf(context);
    final view = scrollable?.context.findRenderObject() as RenderBox?;
    if (scrollable == null || view == null) return;
    final top = view.localToGlobal(Offset.zero).dy;
    final bottom = top + view.size.height;
    const edge = 72.0;
    final speed = global.dy < top + edge
        ? -(top + edge - global.dy)
        : global.dy > bottom - edge
            ? global.dy - (bottom - edge)
            : 0.0;
    _scroll?.cancel();
    if (speed == 0) return;
    _scroll = Timer.periodic(const Duration(milliseconds: 16), (_) {
      final pos = scrollable.position;
      final to = (pos.pixels + speed / 4).clamp(pos.minScrollExtent, pos.maxScrollExtent);
      if (to == pos.pixels) return;
      pos.jumpTo(to);
    });
  }

  void _endDrag() {
    _scroll?.cancel();
    _settling?.cancel();
    _pending = null;
    _dragging = _lastHover = null;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) {
      final cols = DashboardGrid.columnsFor(c.maxWidth);
      final gap = widget.gap;
      final colW = (c.maxWidth - gap * (cols - 1)) / cols;
      final order = _order;
      final slots = placeTiles([for (final t in order) t.size], cols);
      final rows = slots.fold(0, (n, s) => math.max(n, s.row + s.h));
      final height = rows == 0 ? 0.0 : rows * (widget.cellHeight + gap) - gap;
      Rect rect(TileSlot s) => Rect.fromLTWH(
        s.col * (colW + gap),
        s.row * (widget.cellHeight + gap),
        s.w * colW + (s.w - 1) * gap,
        s.h * widget.cellHeight + (s.h - 1) * gap,
      );
      final duration = _reduce ? Duration.zero : Motion.medium4;
      return DragTarget<HomeModule>(
        onWillAcceptWithDetails: (d) => widget.editing,
        onMove: (d) {
          final i = order.indexWhere((t) => t.module == d.data);
          if (i < 0) return;
          final r = rect(slots[i]);
          _hover(d.offset + r.size.center(Offset.zero), cols, colW);
        },
        onAcceptWithDetails: (_) {
          final next = _preview;
          _endDrag();
          setState(() => _preview = null);
          if (next != null) _change(next);
        },
        builder: (context, _, _) => AnimatedContainer(
          key: _box,
          duration: duration,
          curve: Motion.emphasized,
          height: height,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              for (final (i, t) in order.indexed)
                _SpringPositioned(
                  key: ValueKey(t.module),
                  // Under a drag the others make way quickly.
                  spring: _dragging == null
                      ? Motion.springDefault
                      : Motion.springFast,
                  rect: rect(slots[i]),
                  child: _Tile(
                    tile: t,
                    index: i,
                    count: order.length,
                    editing: widget.editing,
                    jiggle: _jiggle,
                    dragging: _dragging == t.module,
                    onEdit: widget.onEdit,
                    onRemove: () => _change([...order]..removeAt(i)),
                    cols: cols,
                    onResize: (s) => _change([...order]..[i] = t.resized(s)),
                    onShift: (by) {
                      final next = [...order];
                      next.insert((i + by).clamp(0, next.length - 1), next.removeAt(i));
                      _change(next);
                    },
                    onDragStart: () {
                      setState(() => _dragging = t.module);
                      _lastHover = t.module;
                      HapticFeedback.mediumImpact();
                    },
                    onDragEnd: (accepted) {
                      if (accepted) return;
                      _endDrag();
                      setState(() => _preview = null);
                    },
                    child: _Morph(
                      grid: t.fit(cols).size,
                      size: rect(slots[i]).size,
                      child: widget.builder(context, t.fit(cols)),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );
}

/// Places [child] at [rect] in a stack and moves and resizes it on an M3
/// spatial spring. A new target mid-flight keeps the current velocity, so
/// tiles reflowing under a drag or a quick series of resizes glide on
/// instead of restarting. Reduced motion places it at once.
class _SpringPositioned extends StatefulWidget {
  const _SpringPositioned({
    super.key,
    required this.rect,
    required this.spring,
    required this.child,
  });

  final Rect rect;
  final SpringDescription spring;
  final Widget child;

  @override
  State<_SpringPositioned> createState() => _SpringPositionedState();
}

class _SpringPositionedState extends State<_SpringPositioned>
    with SingleTickerProviderStateMixin {
  static const _tolerance = Tolerance(distance: 0.05, velocity: 0.5);
  late final _ticker = createTicker(_tick);
  late var _x = _parts(widget.rect);
  var _v = List.filled(4, 0.0);
  List<SpringSimulation>? _sims;

  static List<double> _parts(Rect r) => [r.left, r.top, r.width, r.height];

  @override
  void didUpdateWidget(_SpringPositioned old) {
    super.didUpdateWidget(old);
    if (old.rect == widget.rect) return;
    final to = _parts(widget.rect);
    _ticker.stop();
    if (MediaQuery.disableAnimationsOf(context)) {
      _settle();
      return;
    }
    _sims = [
      for (var i = 0; i < 4; i++)
        SpringSimulation(
          widget.spring,
          _x[i],
          to[i],
          _v[i],
          tolerance: _tolerance,
        ),
    ];
    _ticker.start();
  }

  void _settle() {
    _x = _parts(widget.rect);
    _v = List.filled(4, 0.0);
    _sims = null;
  }

  void _tick(Duration elapsed) {
    final sims = _sims;
    if (sims == null) return;
    final t = elapsed.inMicroseconds / Duration.microsecondsPerSecond;
    if (sims.every((s) => s.isDone(t))) {
      _ticker.stop();
      setState(_settle);
      return;
    }
    setState(() {
      for (var i = 0; i < 4; i++) {
        _x[i] = sims[i].x(t);
        _v[i] = sims[i].dx(t);
      }
    });
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Positioned(
    left: _x[0],
    top: _x[1],
    // A spring may overshoot a little; a size never goes below zero.
    width: math.max(0, _x[2]),
    height: math.max(0, _x[3]),
    child: widget.child,
  );
}

/// A tile's module laid out once at its final [size] and revealed through
/// the tile's rounded outline as that springs to it, so the module is never
/// squeezed. When the tile takes another [grid] size, the old layout fades
/// out under the new one (M3 fade through) instead of jumping.
class _Morph extends StatelessWidget {
  const _Morph({required this.grid, required this.size, required this.child});

  final TileSize grid;
  final Size size;
  final Widget child;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(Corners.xl),
    child: AnimatedSwitcher(
      duration: Motion.durationOf(context, Motion.medium2),
      switchInCurve: Motion.emphasizedDecelerate,
      switchOutCurve: Motion.emphasizedAccelerate,
      layoutBuilder: (current, previous) =>
          Stack(clipBehavior: Clip.none, children: [...previous, ?current]),
      child: OverflowBox(
        key: ValueKey(grid),
        alignment: Alignment.topLeft,
        minWidth: size.width,
        maxWidth: size.width,
        minHeight: size.height,
        maxHeight: size.height,
        // Moving and resizing composite the module rather than repaint it.
        child: RepaintBoundary(child: child),
      ),
    ),
  );
}

bool get _mouseFirst => switch (defaultTargetPlatform) {
  TargetPlatform.linux || TargetPlatform.macOS || TargetPlatform.windows => true,
  _ => false,
};

class _Tile extends StatelessWidget {
  const _Tile({
    required this.tile,
    required this.index,
    required this.count,
    required this.editing,
    required this.jiggle,
    required this.dragging,
    required this.child,
    required this.cols,
    required this.onEdit,
    required this.onRemove,
    required this.onResize,
    required this.onShift,
    required this.onDragStart,
    required this.onDragEnd,
  });

  final HomeTile tile;
  final int index, count, cols;
  final bool editing, dragging;
  final Animation<double> jiggle;
  final Widget child;
  final VoidCallback onEdit, onRemove, onDragStart;
  final ValueChanged<TileSize> onResize;
  final ValueChanged<int> onShift;
  final ValueChanged<bool> onDragEnd;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final m = tile.module;
    final content = AnimatedScale(
      scale: editing ? 0.97 : 1,
      duration: Motion.medium2,
      curve: Motion.emphasized,
      child: IgnorePointer(ignoring: editing, child: child),
    );
    // Neighbouring tiles swing out of step, as on a phone's home screen.
    final phase = (index * 0.37) % 1;
    final swing = AnimatedBuilder(
      animation: jiggle,
      builder: (context, child) => Transform.rotate(
        angle: editing ? math.sin((jiggle.value + phase) * math.pi * 2) * 0.0045 : 0,
        child: child,
      ),
      child: content,
    );
    final body = Stack(
      clipBehavior: Clip.none,
      fit: StackFit.expand,
      children: [
        swing,
        // The outline that marks an editable tile.
        IgnorePointer(
          child: AnimatedContainer(
            duration: Motion.medium2,
            curve: Motion.emphasized,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(Corners.xl),
              border: Border.all(
                color: editing ? cs.primary.withValues(alpha: 0.35) : Colors.transparent,
                width: 1.5,
              ),
            ),
          ),
        ),
        Positioned(
          left: -6,
          top: -6,
          child: _Badge(
            visible: editing,
            tooltip: l10n.homeTileRemove(m.title),
            color: cs.errorContainer,
            onColor: cs.onErrorContainer,
            icon: Icons.remove_rounded,
            onTap: onRemove,
          ),
        ),
        if (m.sizes.length > 1)
          Positioned(
            right: Space.sm,
            bottom: Space.sm,
            child: _SizeChip(
              visible: editing,
              tile: tile,
              cols: cols,
              onPick: onResize,
            ),
          ),
      ],
    );
    if (!editing) {
      return GestureDetector(
        onLongPress: onEdit,
        onSecondaryTap: onEdit,
        child: body,
      );
    }
    final ghost = _Ghost(tile: tile);
    final placeholder = _Placeholder(color: cs.primary);
    final semantic = Semantics(
      label: m.title,
      customSemanticsActions: {
        if (index > 0) CustomSemanticsAction(label: l10n.homeTileEarlier): () => onShift(-1),
        if (index < count - 1) CustomSemanticsAction(label: l10n.homeTileLater): () => onShift(1),
      },
      child: MouseRegion(
        cursor: dragging ? SystemMouseCursors.grabbing : SystemMouseCursors.grab,
        child: body,
      ),
    );
    return LayoutBuilder(
      builder: (context, c) {
        final feedback = SizedBox(width: c.maxWidth, height: c.maxHeight, child: ghost);
        return _mouseFirst
            ? Draggable<HomeModule>(
                data: m,
                feedback: feedback,
                childWhenDragging: placeholder,
                onDragStarted: onDragStart,
                onDragEnd: (d) => onDragEnd(d.wasAccepted),
                child: semantic,
              )
            : LongPressDraggable<HomeModule>(
                data: m,
                delay: const Duration(milliseconds: 150),
                feedback: feedback,
                childWhenDragging: placeholder,
                onDragStarted: onDragStart,
                onDragEnd: (d) => onDragEnd(d.wasAccepted),
                child: semantic,
              );
      },
    );
  }
}

/// The tile under the pointer while it is dragged: lifted, slightly larger,
/// its module's mark in a soft shape.
class _Ghost extends StatelessWidget {
  const _Ghost({required this.tile});
  final HomeTile tile;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 1, end: 1.04),
      duration: Motion.short4,
      curve: Motion.emphasizedDecelerate,
      builder: (context, s, child) => Transform.scale(scale: s, child: child),
      child: Material(
        elevation: 8,
        shadowColor: cs.shadow.withValues(alpha: 0.4),
        color: cs.primaryContainer,
        borderRadius: BorderRadius.circular(Corners.xl),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CustomPaint(
                size: const Size.square(48),
                painter: _ShapePainter(cs.primary),
                child: SizedBox.square(
                  dimension: 48,
                  child: Icon(tile.module.icon, color: cs.onPrimary),
                ),
              ),
              const SizedBox(height: Space.sm),
              Text(
                tile.module.title,
                style: tt.titleSmall?.copyWith(color: cs.onPrimaryContainer),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              Text(
                '${tile.size.form.label} · ${tile.size.w} × ${tile.size.h}',
                style: tt.labelSmall?.copyWith(color: cs.onPrimaryContainer.withValues(alpha: 0.7)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ShapePainter extends CustomPainter {
  _ShapePainter(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Size size) => canvas.drawPath(
    shapePath(shapeRadii(OrganicShape.cookie9), Offset.zero & size),
    Paint()..color = color,
  );
  @override
  bool shouldRepaint(_ShapePainter o) => o.color != color;
}

/// Where the dragged tile will land.
class _Placeholder extends StatelessWidget {
  const _Placeholder({required this.color});
  final Color color;
  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.06),
      borderRadius: BorderRadius.circular(Corners.xl),
      border: Border.all(color: color.withValues(alpha: 0.45), width: 1.5),
    ),
  );
}

class _Badge extends StatelessWidget {
  const _Badge({
    required this.visible,
    required this.tooltip,
    required this.color,
    required this.onColor,
    required this.icon,
    required this.onTap,
  });
  final bool visible;
  final String tooltip;
  final Color color, onColor;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => AnimatedScale(
    scale: visible ? 1 : 0,
    duration: Motion.medium2,
    curve: visible ? Motion.emphasizedDecelerate : Motion.emphasizedAccelerate,
    child: Tooltip(
      message: tooltip,
      child: Material(
        color: color,
        shape: const CircleBorder(),
        elevation: 2,
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: visible ? onTap : null,
          child: SizedBox.square(dimension: 28, child: Icon(icon, size: 18, color: onColor)),
        ),
      ),
    ),
  );
}

/// The tile's size; tapped, a menu of the sizes its module is drawn for,
/// each shown as the block it takes on the grid.
class _SizeChip extends StatelessWidget {
  const _SizeChip({
    required this.visible,
    required this.tile,
    required this.cols,
    required this.onPick,
  });
  final bool visible;
  final HomeTile tile;
  final int cols;
  final ValueChanged<TileSize> onPick;

  Future<void> _open(BuildContext context) async {
    final box = context.findRenderObject() as RenderBox;
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final at = box.localToGlobal(Offset.zero, ancestor: overlay) & box.size;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    // On two columns the four-wide sizes look like the two-wide ones.
    final sizes = [
      for (final s in tile.module.sizes)
        if (s.w <= cols || s == tile.size) s,
    ];
    final picked = await showMenu<TileSize>(
      context: context,
      position: RelativeRect.fromRect(at, Offset.zero & overlay.size),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Corners.lg)),
      items: [
        for (final s in sizes)
          PopupMenuItem(
            value: s,
            child: Row(
              children: [
                SizeGlyph(size: s, cols: cols, selected: s == tile.size),
                const SizedBox(width: Space.md),
                Expanded(
                  child: Text(
                    s.form.label,
                    style: tt.bodyLarge?.copyWith(
                      color: s == tile.size ? cs.primary : null,
                      fontWeight: s == tile.size ? FontWeight.w600 : null,
                    ),
                  ),
                ),
                const SizedBox(width: Space.md),
                Text('${s.w} × ${s.h}', style: tt.labelMedium?.copyWith(color: cs.onSurfaceVariant)),
              ],
            ),
          ),
      ],
    );
    if (picked != null && picked != tile.size) onPick(picked);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final size = tile.size;
    return AnimatedScale(
      scale: visible ? 1 : 0,
      duration: Motion.medium2,
      curve: visible ? Motion.emphasizedDecelerate : Motion.emphasizedAccelerate,
      alignment: Alignment.bottomRight,
      child: Tooltip(
        message: l10n.homeTileResize,
        child: Material(
          color: cs.secondaryContainer,
          shape: const StadiumBorder(),
          elevation: 2,
          child: InkWell(
            customBorder: const StadiumBorder(),
            onTap: visible ? () => _open(context) : null,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(Space.sm, Space.xs, Space.md, Space.xs),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.aspect_ratio_rounded, size: 16, color: cs.onSecondaryContainer),
                  const SizedBox(width: Space.xs),
                  AnimatedSwitcher(
                    duration: Motion.short4,
                    transitionBuilder: (c, a) => ScaleTransition(scale: a, child: c),
                    child: Text(
                      '${size.w} × ${size.h}',
                      key: ValueKey(size),
                      style: tt.labelMedium?.copyWith(color: cs.onSecondaryContainer),
                    ),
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

/// A size as the block it covers on a grid of [cols] columns and two rows.
class SizeGlyph extends StatelessWidget {
  const SizeGlyph({super.key, required this.size, this.cols = 4, this.selected = false});
  final TileSize size;
  final int cols;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return CustomPaint(
      size: Size(cols * 9.0 + (cols - 1) * 2, 20),
      painter: _GlyphPainter(
        size.fit(cols),
        cols,
        selected ? cs.primary : cs.secondary,
        cs.outlineVariant,
      ),
    );
  }
}

class _GlyphPainter extends CustomPainter {
  _GlyphPainter(this.tile, this.cols, this.fill, this.empty);
  final TileSize tile;
  final int cols;
  final Color fill, empty;

  @override
  void paint(Canvas canvas, Size size) {
    const gap = 2.0;
    final w = (size.width - gap * (cols - 1)) / cols;
    final h = (size.height - gap) / 2;
    for (var r = 0; r < 2; r++) {
      for (var c = 0; c < cols; c++) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(Rect.fromLTWH(c * (w + gap), r * (h + gap), w, h), const Radius.circular(2)),
          Paint()..color = empty.withValues(alpha: 0.5),
        );
      }
    }
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(0, 0, tile.w * w + (tile.w - 1) * gap, tile.h * h + (tile.h - 1) * gap),
        const Radius.circular(3),
      ),
      Paint()..color = fill,
    );
  }

  @override
  bool shouldRepaint(_GlyphPainter o) =>
      o.tile != tile || o.cols != cols || o.fill != fill || o.empty != empty;
}
