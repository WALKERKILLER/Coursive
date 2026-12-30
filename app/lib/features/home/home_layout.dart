import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../../theme/prefs.dart';

/// A tile's size in grid units: [w] of the dashboard's four columns (two on
/// narrow windows) and [h] rows.
@immutable
class TileSize {
  const TileSize(this.w, this.h);
  final int w, h;

  @override
  bool operator ==(Object other) => other is TileSize && other.w == w && other.h == h;
  @override
  int get hashCode => Object.hash(w, h);
  @override
  String toString() => '${w}x$h';

  static TileSize? parse(String s) {
    final m = RegExp(r'^(\d)x(\d)$').firstMatch(s);
    return m == null ? null : TileSize(int.parse(m[1]!), int.parse(m[2]!));
  }

  /// The size on a grid of [cols] columns: wider tiles shrink to it.
  TileSize fit(int cols) => w > cols ? TileSize(cols, h) : this;

  TileForm get form => h == 1
      ? (w == 1
            ? TileForm.small
            : w >= 4
            ? TileForm.banner
            : TileForm.wide)
      : (w == 1
            ? TileForm.tall
            : w >= 4
            ? TileForm.hero
            : TileForm.large);
}

/// The kinds of tile shape, each with its own way of laying a module out:
/// a small square holds one figure, a wide or banner strip a row of items,
/// large tiles and heroes the full module under a header.
enum TileForm {
  small,
  tall,
  wide,
  large,
  banner,
  hero;

  String get label => switch (this) {
    small => l10n.homeSizeSmall,
    tall => l10n.homeSizeTall,
    wide => l10n.homeSizeWide,
    large => l10n.homeSizeLarge,
    banner => l10n.homeSizeBanner,
    hero => l10n.homeSizeHero,
  };

  /// One row high: no room for a full header.
  bool get strip => this == small || this == wide || this == banner;
}

const _small = TileSize(1, 1),
    _tall = TileSize(1, 2),
    _wide = TileSize(2, 1),
    _large = TileSize(2, 2),
    _banner = TileSize(4, 1),
    _hero = TileSize(4, 2);

/// What the home page can show, each with the sizes it is drawn for; the
/// first size is the one a newly added tile takes.
enum HomeModule {
  greeting([_wide, _small, _banner, _large], Icons.waving_hand_outlined),
  quote([_wide, _tall, _large, _banner], Icons.format_quote_rounded),
  canvases([_hero, _large, _wide, _banner], Icons.grid_view_rounded),
  continueWatching([_large, _small, _wide, _banner, _hero], Icons.play_circle_outline_rounded),
  upNext([_tall, _small, _wide, _large, _banner], Icons.event_note_outlined),
  downloads([_small, _wide, _tall, _large], Icons.download_outlined),
  quickActions([_small, _wide, _tall, _banner], Icons.bolt_rounded),
  activity([_large, _small, _wide, _banner, _hero], Icons.insights_rounded),
  courses([_large, _small, _wide, _banner, _hero], Icons.school_outlined);

  const HomeModule(this.sizes, this.icon);
  final List<TileSize> sizes;
  final IconData icon;

  String get title => switch (this) {
    greeting => l10n.homeModuleGreeting,
    quote => l10n.homeModuleQuote,
    canvases => l10n.canvasDesk,
    continueWatching => l10n.homeModuleContinue,
    upNext => l10n.homeUpNext,
    downloads => l10n.homeModuleDownloads,
    quickActions => l10n.homeModuleQuick,
    activity => l10n.commonActivity,
    courses => l10n.homeModuleCourses,
  };

  String get description => switch (this) {
    greeting => l10n.homeModuleGreetingBody,
    quote => l10n.homeModuleQuoteBody,
    canvases => l10n.homeModuleCanvasesBody,
    continueWatching => l10n.homeModuleContinueBody,
    upNext => l10n.homeModuleUpNextBody,
    downloads => l10n.homeModuleDownloadsBody,
    quickActions => l10n.homeModuleQuickBody,
    activity => l10n.homeModuleActivityBody,
    courses => l10n.homeModuleCoursesBody,
  };
}

/// One tile of the dashboard.
@immutable
class HomeTile {
  const HomeTile(this.module, this.size);
  final HomeModule module;
  final TileSize size;

  HomeTile resized(TileSize s) => HomeTile(module, s);

  /// The tile as drawn on a grid of [cols] columns.
  HomeTile fit(int cols) => resized(size.fit(cols));

  String get stored => '${module.name}:$size';

  @override
  bool operator ==(Object other) => other is HomeTile && other.module == module && other.size == size;
  @override
  int get hashCode => Object.hash(module, size);
}

/// The dashboard the home page opens with: what a first screen should hold
/// on a desktop window, packed without gaps on four columns and on two.
const defaultHomeTiles = [
  HomeTile(HomeModule.greeting, TileSize(2, 1)),
  HomeTile(HomeModule.quote, TileSize(2, 1)),
  HomeTile(HomeModule.canvases, TileSize(4, 2)),
  HomeTile(HomeModule.continueWatching, TileSize(2, 2)),
  HomeTile(HomeModule.upNext, TileSize(1, 2)),
  HomeTile(HomeModule.downloads, TileSize(1, 1)),
  HomeTile(HomeModule.quickActions, TileSize(1, 1)),
  HomeTile(HomeModule.activity, TileSize(2, 2)),
  HomeTile(HomeModule.courses, TileSize(2, 2)),
];

/// The user's tiles: unknown modules, repeats and sizes a module is not
/// drawn for are dropped (a dropped size falls back to the module's first).
List<HomeTile> homeTiles(UiPrefs p) {
  final stored = p.homeTiles;
  if (stored == null) return defaultHomeTiles;
  final seen = <HomeModule>{};
  return [
    for (final s in stored)
      if (_parse(s) case final t? when seen.add(t.module)) t,
  ];
}

HomeTile? _parse(String s) {
  final i = s.indexOf(':');
  final name = i < 0 ? s : s.substring(0, i);
  final size = i < 0 ? '' : s.substring(i + 1);
  final m = HomeModule.values.asNameMap()[name];
  if (m == null) return null;
  final t = TileSize.parse(size);
  return HomeTile(m, t != null && m.sizes.contains(t) ? t : m.sizes.first);
}

void saveHomeTiles(UiPrefs p, List<HomeTile> tiles) => p.update((x) => x.homeTiles = [for (final t in tiles) t.stored]);

/// A tile's cell on the grid.
@immutable
class TileSlot {
  const TileSlot(this.col, this.row, this.w, this.h);
  final int col, row, w, h;
  bool contains(int c, int r) => c >= col && c < col + w && r >= row && r < row + h;
  @override
  bool operator ==(Object other) =>
      other is TileSlot && other.col == col && other.row == row && other.w == w && other.h == h;
  @override
  int get hashCode => Object.hash(col, row, w, h);
  @override
  String toString() => 'TileSlot($col, $row, $w×$h)';
}

/// Places [sizes] in order on [cols] columns the way CSS grid's dense auto
/// flow does: each at the first free cell, scanning row by row from the
/// top, where it fits — so a small tile fills a hole a wider one left
/// before it. Wider tiles than the grid shrink to it.
List<TileSlot> placeTiles(List<TileSize> sizes, int cols) {
  final taken = <(int, int)>{};
  bool free(int c, int r, int w, int h) {
    if (c + w > cols) return false;
    for (var y = r; y < r + h; y++) {
      for (var x = c; x < c + w; x++) {
        if (taken.contains((x, y))) return false;
      }
    }
    return true;
  }

  final slots = <TileSlot>[];
  for (final s in sizes) {
    final w = s.w > cols ? cols : s.w, h = s.h;
    var (col, row) = (0, 0);
    while (!free(col, row, w, h)) {
      col++;
      if (col + w > cols) {
        col = 0;
        row++;
      }
    }
    for (var y = row; y < row + h; y++) {
      for (var x = col; x < col + w; x++) {
        taken.add((x, y));
      }
    }
    slots.add(TileSlot(col, row, w, h));
  }
  return slots;
}
