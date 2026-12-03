import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/format.dart';
import '../../l10n/l10n.dart';
import '../../theme/tokens.dart';
import '../schedule/schedule_store.dart';
import '../schedule/schedule_widgets.dart';
import 'lecture_player.dart';

/// Jump within the current recording without replacing its canvas or decoder.
Future<void> navigateRecording(
  BuildContext context,
  LecturePlayer player,
) async {
  final transcripts = player.segments;
  final chapters = player.chapters;
  if (transcripts.isEmpty && chapters.isEmpty) return;
  final sections = [
    if (chapters.isNotEmpty)
      (
        label: l10n.commonOutline,
        count: chapters.length,
        item: (int i) => (chapters[i].startMs, chapters[i].title),
      ),
    if (transcripts.isNotEmpty)
      (
        label: l10n.studyShelfTranscript,
        count: transcripts.length,
        item: (int i) => (transcripts[i].startMs, transcripts[i].text),
      ),
  ];
  final position = await showModalBottomSheet<int>(
    context: context,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: DefaultTabController(
        length: sections.length,
        child: Column(
          children: [
            TabBar(
              tabs: [for (final section in sections) Tab(text: section.label)],
            ),
            Expanded(
              child: TabBarView(
                children: [
                  for (final section in sections)
                    ListView.builder(
                      itemCount: section.count,
                      itemBuilder: (context, i) {
                        final (at, text) = section.item(i);
                        return ListTile(
                          leading: Text(fmtClock(at)),
                          title: Text(text),
                          onTap: () => Navigator.pop(context, at),
                        );
                      },
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
  if (position != null && context.mounted) await player.seek(position);
}

/// One seek gesture for the poster and active player. Only the active track
/// subscribes to playback and displays lecture annotations.
class RecordingSeekBar extends StatefulWidget {
  const RecordingSeekBar({
    super.key,
    required this.positionMs,
    required this.durationMs,
    required ValueChanged<int> this.onSeek,
  }) : player = null,
       onInteract = null;
  const RecordingSeekBar.active(LecturePlayer this.player, {super.key, this.onInteract})
    : positionMs = 0,
      durationMs = 0,
      onSeek = null;

  final int positionMs, durationMs;
  final ValueChanged<int>? onSeek;
  final LecturePlayer? player;
  final VoidCallback? onInteract;

  @override
  State<RecordingSeekBar> createState() => _RecordingSeekBarState();
}

class _RecordingSeekBarState extends State<RecordingSeekBar> {
  double? _drag, _hoverX;

  @override
  void didUpdateWidget(RecordingSeekBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.player != oldWidget.player) _drag = _hoverX = null;
  }

  void _cancelDrag() {
    if (_drag != null) setState(() => _drag = null);
  }

  @override
  Widget build(BuildContext context) {
    final player = widget.player;
    if (player == null) return _track(widget.durationMs, widget.positionMs, widget.onSeek!);
    final items = context.watch<ScheduleStore>().forLecture(player.lectureId);
    return ListenableBuilder(
      listenable: player,
      builder: (context, _) {
        final duration = player.duration.inMilliseconds;
        final slides = [
          if (duration > 0)
            for (final s in player.slides)
              if (s.isKey) s.tSec * 1000 / duration,
        ];
        final bookmarks = [
          if (duration > 0)
            for (final b in player.bookmarks) b.tMs / duration,
        ];
        final chapters = [
          if (duration > 0)
            for (final c in player.chapters.skip(1)) c.startMs / duration,
        ];
        final marks = [
          if (duration > 0)
            for (final it in items)
              if (it.tMs >= 0) (it.tMs / duration, KindStyle.of(context, it.kind).accent),
        ];
        return ListenableBuilder(
          listenable: Listenable.merge([player.position, player.buffer]),
          builder: (context, _) => _track(
            duration,
            player.positionMs,
            player.seekTo,
            buffered: duration > 0 ? player.buffer.value.inMilliseconds / duration : 0,
            slides: slides,
            bookmarks: bookmarks,
            chapters: chapters,
            marks: marks,
          ),
        );
      },
    );
  }

  Widget _track(
    int duration,
    int position,
    ValueChanged<int> seek, {
    double buffered = 0,
    List<double> slides = const [],
    List<double> bookmarks = const [],
    List<double> chapters = const [],
    List<(double, Color)> marks = const [],
  }) => LayoutBuilder(
    builder: (context, bounds) {
      final width = bounds.maxWidth;
      double fraction(double x) => width > 0 ? (x / width).clamp(0.0, 1.0) : 0;
      void dragTo(Offset point) {
        widget.onInteract?.call();
        setState(() => _drag = fraction(point.dx));
      }

      final hover = _hoverX == null ? null : fraction(_hoverX!);
      final preview = _drag ?? hover;
      return MouseRegion(
        cursor: duration > 0 ? SystemMouseCursors.click : MouseCursor.defer,
        onHover: widget.player == null ? null : (e) => setState(() => _hoverX = e.localPosition.dx),
        onExit: (_) {
          if (_hoverX != null) setState(() => _hoverX = null);
        },
        child: Listener(
          // Flutter ends an accepted drag on pointer cancellation as well as on lift.
          onPointerCancel: (_) => _cancelDrag(),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (e) {
              widget.onInteract?.call();
              if (duration > 0) seek((duration * fraction(e.localPosition.dx)).round());
            },
            onHorizontalDragStart: (e) => dragTo(e.localPosition),
            onHorizontalDragUpdate: (e) => dragTo(e.localPosition),
            onHorizontalDragCancel: _cancelDrag,
            onHorizontalDragEnd: (_) {
              if (_drag case final value? when duration > 0) seek((duration * value).round());
              _cancelDrag();
            },
            child: SizedBox(
              height: 32,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned.fill(
                    child: CustomPaint(
                      painter: _BarPainter(
                        played: _drag ?? (duration > 0 ? position / duration : 0),
                        buffered: buffered,
                        slides: slides,
                        bookmarks: bookmarks,
                        chapters: chapters,
                        marks: marks,
                        hover: hover,
                        thick: preview != null,
                        cs: Theme.of(context).colorScheme,
                      ),
                    ),
                  ),
                  if (widget.player != null && preview != null && duration > 0)
                    _preview(context, widget.player!, preview, width),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );

  Widget _preview(BuildContext context, LecturePlayer ctl, double f, double width) {
    final ms = (f * ctl.duration.inMilliseconds).round();
    final si = ctl.slideAt(ms);
    final slide = si >= 0 ? ctl.slides[si] : null;
    final ci = ctl.chapterAt(ms);
    final chapter = ci >= 0 ? ctl.chapters[ci].title : null;
    const w = 176.0;
    final left = (f * width - w / 2).clamp(0.0, (width - w).clamp(0.0, double.infinity));
    final tt = Theme.of(context).textTheme;
    return Positioned(
      left: left,
      bottom: 34,
      width: w,
      child: IgnorePointer(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (slide != null)
            ClipRRect(
              borderRadius: BorderRadius.circular(Corners.md),
              child: AspectRatio(
                aspectRatio: 16 / 9,
                child: Image.network(ctl.slideUrl(slide), fit: BoxFit.cover, gaplessPlayback: true,
                    headers: ctl.media?.headers, errorBuilder: (_, _, _) => const ColoredBox(color: Colors.black54)),
              ),
            ),
          const SizedBox(height: Space.xs),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.78), borderRadius: BorderRadius.circular(chapter == null ? Corners.full : Corners.md)),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              if (chapter != null)
                Text(chapter, maxLines: 2, textAlign: TextAlign.center, overflow: TextOverflow.ellipsis, style: tt.labelMedium?.copyWith(color: Colors.white, height: 1.3)),
              Text(fmtClock(ms),
                  style: (chapter == null ? tt.labelMedium : tt.labelSmall)
                      ?.copyWith(color: chapter == null ? Colors.white : Colors.white70, fontFeatures: const [FontFeature.tabularFigures()])),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _BarPainter extends CustomPainter {
  _BarPainter({
    required this.played,
    required this.buffered,
    required this.slides,
    required this.bookmarks,
    required this.chapters,
    required this.marks,
    required this.hover,
    required this.thick,
    required this.cs,
  });
  final double played, buffered;
  final List<double> slides, bookmarks;

  /// Chapter boundaries (fractions), first chapter excluded.
  final List<double> chapters;
  final List<(double, Color)> marks;
  final double? hover;
  final bool thick;
  final ColorScheme cs;

  static const _gap = 3.0;

  @override
  void paint(Canvas canvas, Size size) {
    final h = thick ? 6.0 : 4.0;
    final y = size.height / 2;
    final w = size.width;
    final edges = [0.0, ...chapters.where((c) => c > 0 && c < 1), 1.0];
    final px = w * played.clamp(0, 1);
    final base = Paint()..color = Colors.white.withValues(alpha: 0.22);
    final buf = Paint()..color = Colors.white.withValues(alpha: 0.38);
    final hov = Paint()..color = Colors.white.withValues(alpha: 0.18);
    final fill = Paint()..color = cs.primary;
    for (var i = 0; i < edges.length - 1; i++) {
      final x0 = w * edges[i] + (i > 0 ? _gap / 2 : 0);
      final x1 = w * edges[i + 1] - (i < edges.length - 2 ? _gap / 2 : 0);
      if (x1 <= x0) continue;
      // The chapter under the pointer grows, so its extent reads at a glance.
      final under = hover != null && edges.length > 2 && hover! >= edges[i] && hover! < edges[i + 1];
      final sh = under ? h + 3 : h;
      final seg = RRect.fromLTRBR(x0, y - sh / 2, x1, y + sh / 2, Radius.circular(sh / 2));
      canvas.save();
      canvas.clipRRect(seg);
      canvas.drawRect(seg.outerRect, base);
      canvas.drawRect(Rect.fromLTRB(x0, y - sh / 2, w * buffered.clamp(0, 1), y + sh / 2), buf);
      if (hover != null) canvas.drawRect(Rect.fromLTRB(x0, y - sh / 2, w * hover!, y + sh / 2), hov);
      canvas.drawRect(Rect.fromLTRB(x0, y - sh / 2, px, y + sh / 2), fill);
      canvas.restore();
    }
    final tick = Paint()..color = Colors.black.withValues(alpha: 0.45);
    for (final s in slides) {
      canvas.drawRect(Rect.fromLTWH(w * s - 0.75, y - h / 2, 1.5, h), tick);
    }
    final bm = Paint()..color = cs.tertiary;
    for (final b in bookmarks) {
      canvas.drawCircle(Offset(w * b, y - h / 2 - 5), 3, bm);
    }
    // Schedule mentions: small rounded squares in the kind's color.
    for (final (f, c) in marks) {
      final r = RRect.fromRectAndRadius(Rect.fromCenter(center: Offset(w * f, y - h / 2 - 6), width: 7, height: 7), const Radius.circular(2));
      canvas.drawRRect(r, Paint()..color = Colors.black.withValues(alpha: 0.5));
      canvas.drawRRect(r.deflate(1), Paint()..color = c);
    }
    // Keep the playhead visible against both parts of the track.
    final radius = thick ? 7.0 : 5.0;
    final center = Offset(px.clamp(radius, (w - radius).clamp(radius, double.infinity)), y);
    canvas.drawCircle(center, radius, Paint()..color = Colors.white);

  }

  @override
  bool shouldRepaint(_BarPainter o) =>
      o.played != played ||
      o.buffered != buffered ||
      o.hover != hover ||
      o.thick != thick ||
      !listEquals(o.slides, slides) ||
      !listEquals(o.bookmarks, bookmarks) ||
      !listEquals(o.chapters, chapters) ||
      !listEquals(o.marks, marks) ||
      o.cs != cs;
}
