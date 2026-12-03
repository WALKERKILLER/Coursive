part of 'study_canvas.dart';

// The lecture's material, out of the player's tabs: subtitles, files,
// notes and conversations sit on a shelf beside the canvas and
// drag onto it as ordinary cards. Files fan out like a small stack of paper.
// Contract: docs/study-canvas.md (课次素材).

/// Something on the shelf that becomes a card where it is dropped.
class StudyAsset {
  const StudyAsset(
    this.kind,
    this.title, {
    this.data,
    this.size = const Size(420, 320),
  });

  /// Subtitle segments, a course or folder file, or a note.
  final String kind;
  final String title;
  final Object? data;

  /// The card's world size, for the drop outline.
  final Size size;
}

enum _ShelfTab { transcript, files, notes, threads }

class _StudyMaterialDrawer {
  final key = GlobalKey();
  final dropHint = ValueNotifier<Rect?>(null);
  _ShelfTab? selected;
  bool _open = false;

  _ShelfTab? get tab => _open ? selected : null;
  set tab(_ShelfTab? value) {
    _open = value != null;
    if (value != null) selected = value;
  }

  void toggle() => tab = _open ? null : selected ?? _ShelfTab.files;
}

class _DropOutline extends CustomPainter {
  _DropOutline(this.rect, this.color);
  final Rect? rect;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final r = rect;
    if (r == null) return;
    final shape = RRect.fromRectAndRadius(r, const Radius.circular(Corners.lg));
    canvas.drawRRect(shape, Paint()..color = color.withValues(alpha: .07));
    final path = Path()..addRRect(shape);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..color = color.withValues(alpha: .7);
    for (final m in path.computeMetrics()) {
      for (var d = 0.0; d < m.length; d += 12) {
        canvas.drawPath(m.extractPath(d, math.min(m.length, d + 7)), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_DropOutline o) => o.rect != rect || o.color != color;
}

/// What a dragged shelf item looks like under the pointer.
class _AssetChip extends StatelessWidget {
  const _AssetChip({required this.icon, required this.label});
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      type: MaterialType.transparency,
      child: FractionalTranslation(
        translation: const Offset(-.5, -.5),
        child: GlassSurface(
          depth: GlassDepth.float,
          radius: Corners.full,
          padding: const EdgeInsets.fromLTRB(
            Space.md,
            Space.sm,
            Space.lg,
            Space.sm,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 18, color: cs.primary),
              const SizedBox(width: Space.sm),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 240),
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelLarge,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Shelf extends StatefulWidget {
  const _Shelf({super.key, required this.owner, required this.tab});
  final StudyCanvasState owner;
  final _ShelfTab tab;

  @override
  State<_Shelf> createState() => _ShelfState();
}

class _ShelfState extends State<_Shelf> {
  StudyCanvasState get owner => widget.owner;
  LecturePlayer get ctl => owner.widget.ctl;
  final _transcript = ScrollController();
  final _nowKey = GlobalKey();

  @override
  void dispose() {
    _transcript.dispose();
    super.dispose();
  }

  /// Wide windows drag sideways out of the list (vertical moves scroll);
  /// phones lift an item with a long press.
  Widget _drag(StudyAsset asset, IconData icon, Widget child) {
    final feedback = _AssetChip(icon: icon, label: asset.title);
    final placeholder = Opacity(opacity: .35, child: child);
    return owner._shelfSide
        ? Draggable<StudyAsset>(
            data: asset,
            affinity: Axis.horizontal,
            dragAnchorStrategy: pointerDragAnchorStrategy,
            feedback: feedback,
            childWhenDragging: placeholder,
            child: child,
          )
        : LongPressDraggable<StudyAsset>(
            data: asset,
            delay: const Duration(milliseconds: 280),
            hapticFeedbackOnStart: true,
            dragAnchorStrategy: pointerDragAnchorStrategy,
            feedback: feedback,
            childWhenDragging: placeholder,
            child: child,
          );
  }

  Widget _place(StudyAsset asset) => IconButton(
    tooltip: l10n.studyShelfPlace,
    visualDensity: VisualDensity.compact,
    onPressed: () => owner._placeAsset(asset),
    icon: const Icon(Icons.add_rounded, size: 20),
  );

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final tabs = [
      if (!owner.widget.standalone)
        (
          _ShelfTab.transcript,
          l10n.studyShelfTranscript,
          Icons.subtitles_outlined,
        ),
      (_ShelfTab.files, l10n.studyShelfFiles, Icons.folder_copy_outlined),
      if (!owner.widget.standalone)
        (_ShelfTab.notes, l10n.studyShelfNotes, Icons.sticky_note_2_outlined),
      (_ShelfTab.threads, l10n.studyShelfThreads, Icons.forum_outlined),
    ];
    return GlassSurface(
      depth: GlassDepth.panel,
      radius: Corners.xl,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.lg, Space.md, Space.xs, 0),
            child: Row(
              children: [
                Expanded(child: Text(l10n.studyShelf, style: tt.titleMedium)),
                if (!owner.widget.standalone)
                  IconButton(
                    tooltip: l10n.studyShelfPanel,
                    onPressed: owner.openLectureReader,
                    icon: const Icon(Icons.view_sidebar_outlined, size: 20),
                  ),
                IconButton(
                  tooltip: l10n.commonClose,
                  onPressed: () =>
                      owner._update(() => owner._drawer.tab = null),
                  icon: const Icon(Icons.close_rounded, size: 20),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Space.lg),
            child: Text(
              owner._shelfSide ? l10n.studyShelfHint : l10n.studyShelfHintTouch,
              style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
            ),
          ),
          NavigationBar(
            backgroundColor: Colors.transparent,
            height: 64,
            selectedIndex: tabs.indexWhere((entry) => entry.$1 == widget.tab),
            onDestinationSelected: (i) =>
                owner._update(() => owner._drawer.tab = tabs[i].$1),
            destinations: [
              for (final (tab, label, icon) in tabs)
                NavigationDestination(
                  key: ValueKey('study-shelf-${tab.name}'),
                  icon: Icon(icon, size: 20),
                  label: label,
                ),
            ],
          ),
          Expanded(
            child: AnimatedSwitcher(
              duration: Motion.short4,
              child: KeyedSubtree(
                key: ValueKey(widget.tab),
                child: switch (widget.tab) {
                  _ShelfTab.transcript => _transcriptList(context),
                  _ShelfTab.files => CanvasFolderBrowser(
                    api: owner.widget.api,
                    canvas: owner.widget.host.id,
                    libraryRoot: owner.widget.pdfLibraryRoot,
                    active: owner._drawer.tab == _ShelfTab.files,
                    onPlace: (rel) => owner._placeAsset(
                      StudyAsset(
                        'folder-file',
                        file_path.posix.basename(rel),
                        data: rel,
                      ),
                    ),
                    dragFile: (rel, tile) => _drag(
                      StudyAsset(
                        'folder-file',
                        file_path.posix.basename(rel),
                        data: rel,
                      ),
                      Icons.insert_drive_file_outlined,
                      tile,
                    ),
                    courseFiles: CourseFiles.forCanvas(
                      api: owner.widget.api,
                      canvasId: owner.widget.host.id,
                      currentLecture: owner.widget.host.player?.lectureId,
                      onOpen: (path) => owner._placeAsset(
                        StudyAsset(
                          'file',
                          file_path.posix.basename(path),
                          data: path,
                        ),
                      ),
                      dragFile: (path, tile) => _drag(
                        StudyAsset(
                          'file',
                          file_path.posix.basename(path),
                          data: path,
                        ),
                        Icons.description_outlined,
                        tile,
                      ),
                    ),
                  ),
                  _ShelfTab.notes => _noteList(context),
                  _ShelfTab.threads => _threadList(context),
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _empty(String text) => Center(
    child: Padding(
      padding: const EdgeInsets.all(Space.xl),
      child: Text(text, textAlign: TextAlign.center),
    ),
  );

  Widget _transcriptList(BuildContext context) {
    final segments = ctl.segments;
    if (segments.isEmpty) return _empty(l10n.studyShelfNoTranscript);
    final chapters = ctl.chapters;
    // Chapter headers interleave with their lines.
    final rows = <Object>[];
    var c = 0;
    for (final (index, segment) in segments.indexed) {
      while (c < chapters.length && chapters[c].startMs <= segment.startMs) {
        final chapter = chapters[c++];
        final end = chapter.endMs > 0
            ? ctl.segmentAt(chapter.endMs - 1) + 1
            : segments.length;
        rows.add((
          chapter,
          segments.skip(index).take(math.max(0, end - index)),
        ));
      }
      rows.add(index);
    }
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Stack(
      children: [
        ValueListenableBuilder<Duration>(
          valueListenable: ctl.position,
          builder: (context, position, _) {
            final now = ctl.segmentAt(position.inMilliseconds);
            return ListView.builder(
              controller: _transcript,
              padding: const EdgeInsets.fromLTRB(
                Space.sm,
                0,
                Space.sm,
                Space.huge,
              ),
              itemCount: rows.length,
              itemBuilder: (context, i) {
                final row = rows[i];
                if (row case (
                  final Chapter chapter,
                  final Iterable<Segment> inside,
                )) {
                  final asset = StudyAsset(
                    'segments',
                    chapter.title,
                    data: inside,
                  );
                  final tile = ListTile(
                    dense: true,
                    title: Text(
                      chapter.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(l10n.studyShelfChapterLines(inside.length)),
                    trailing: inside.isEmpty ? null : _place(asset),
                  );
                  return inside.isEmpty
                      ? tile
                      : _drag(asset, Icons.segment_rounded, tile);
                }
                final index = row as int;
                final s = segments[index];
                final playing = index == now;
                final asset = StudyAsset(
                  'segments',
                  s.text,
                  data: [s],
                  size: const Size(420, 220),
                );
                return _drag(
                  asset,
                  Icons.subtitles_outlined,
                  ListTile(
                    key: playing ? _nowKey : null,
                    contentPadding: const EdgeInsets.only(
                      left: Space.sm,
                      right: Space.xxs,
                    ),
                    shape: RoundedSuperellipseBorder(
                      borderRadius: BorderRadius.circular(Corners.md),
                    ),
                    selected: playing,
                    selectedColor: cs.onSecondaryContainer,
                    selectedTileColor: cs.secondaryContainer,
                    leading: Text(
                      fmtClock(s.startMs),
                      style: tt.labelMedium?.copyWith(
                        color: cs.primary,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    title: Text(
                      s.text,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: _place(asset),
                    onTap: () => ctl.seekTo(s.startMs),
                  ),
                );
              },
            );
          },
        ),
        Positioned(
          right: Space.md,
          bottom: Space.md,
          child: FloatingActionButton.small(
            heroTag: null,
            tooltip: l10n.studyShelfNow,
            onPressed: () {
              final row = _nowKey.currentContext;
              if (row != null) {
                Scrollable.ensureVisible(
                  row,
                  alignment: .3,
                  duration: Motion.medium2,
                  curve: Motion.emphasized,
                );
                return;
              }
              final i = rows.indexOf(
                math.max(0, ctl.segmentAt(ctl.position.value.inMilliseconds)),
              );
              _transcript.jumpTo(
                (i * 64.0).clamp(0, _transcript.position.maxScrollExtent),
              );
            },
            child: const Icon(Icons.my_location_rounded),
          ),
        ),
      ],
    );
  }

  Widget _noteList(BuildContext context) {
    final notes = ctl.notes;
    if (notes.isEmpty) return _empty(l10n.studyShelfNoNotes);
    return ListView(
      padding: const EdgeInsets.fromLTRB(Space.sm, 0, Space.sm, Space.lg),
      children: [
        for (final n in notes)
          _drag(
            StudyAsset(
              'note',
              n.title.isEmpty ? l10n.studyShelfNotes : n.title,
              data: n.id,
              size: const Size(480, 420),
            ),
            Icons.sticky_note_2_outlined,
            ListTile(
              leading: const Icon(Icons.sticky_note_2_outlined),
              title: Text(
                n.title.isEmpty ? l10n.studyShelfNotes : n.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                n.body.replaceAll(RegExp(r'\s+'), ' '),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: _place(StudyAsset('note', n.title, data: n.id)),
            ),
          ),
      ],
    );
  }

  Widget _threadList(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(Space.sm, 0, Space.sm, Space.lg),
      children: [
        for (final t in owner._archive.threads.values)
          ListTile(
            leading: const Icon(Icons.forum_outlined),
            key: ValueKey('study-history/${t.id}'),
            selected: t.id == owner._archive.current,
            title: Text(t.title),
            onTap: () => owner._openArchive(t),
          ),
      ],
    );
  }
}
