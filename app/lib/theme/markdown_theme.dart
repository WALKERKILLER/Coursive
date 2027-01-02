import 'package:flutter/material.dart';
// Use the version gpt_markdown brings. As a direct dependency, Flutter 3.50 and
// later would generate this app's localizations for material_ui widgets, and
// Flutter's own widgets would have no Chinese strings.
// ignore: depend_on_referenced_packages
import 'package:material_ui/material_ui.dart' as ui;

/// The Markdown package draws with `material_ui`, whose [ui.Theme] is a
/// different type from the app's [Theme]. Without this it falls back to a light
/// theme, so headings and code are unreadable in dark mode. Every
/// `GptMarkdown` sits below one of these.
class MarkdownTheme extends StatelessWidget {
  const MarkdownTheme({super.key, this.headings, required this.child});

  /// Replaces heading styles, given the app's text theme.
  final TextTheme Function(TextTheme)? headings;
  final Widget child;

  static final _themes = Expando<ui.ThemeData>();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final data = _themes[theme] ??= ui.ThemeData(
      colorScheme: _colors(theme.colorScheme),
      textTheme: _text(theme.textTheme),
      iconTheme: theme.iconTheme,
      visualDensity: ui.VisualDensity(
        horizontal: theme.visualDensity.horizontal,
        vertical: theme.visualDensity.vertical,
      ),
      platform: theme.platform,
    );
    final heading = headings;
    return ui.Theme(
      data: heading == null ? data : data.copyWith(textTheme: _text(heading(theme.textTheme))),
      child: child,
    );
  }
}

ui.ColorScheme _colors(ColorScheme cs) => ui.ColorScheme(
  brightness: cs.brightness,
  primary: cs.primary,
  onPrimary: cs.onPrimary,
  secondary: cs.secondary,
  onSecondary: cs.onSecondary,
  error: cs.error,
  onError: cs.onError,
  surface: cs.surface,
  onSurface: cs.onSurface,
  primaryContainer: cs.primaryContainer,
  onPrimaryContainer: cs.onPrimaryContainer,
  primaryFixed: cs.primaryFixed,
  primaryFixedDim: cs.primaryFixedDim,
  onPrimaryFixed: cs.onPrimaryFixed,
  onPrimaryFixedVariant: cs.onPrimaryFixedVariant,
  secondaryContainer: cs.secondaryContainer,
  onSecondaryContainer: cs.onSecondaryContainer,
  secondaryFixed: cs.secondaryFixed,
  secondaryFixedDim: cs.secondaryFixedDim,
  onSecondaryFixed: cs.onSecondaryFixed,
  onSecondaryFixedVariant: cs.onSecondaryFixedVariant,
  tertiary: cs.tertiary,
  onTertiary: cs.onTertiary,
  tertiaryContainer: cs.tertiaryContainer,
  onTertiaryContainer: cs.onTertiaryContainer,
  tertiaryFixed: cs.tertiaryFixed,
  tertiaryFixedDim: cs.tertiaryFixedDim,
  onTertiaryFixed: cs.onTertiaryFixed,
  onTertiaryFixedVariant: cs.onTertiaryFixedVariant,
  errorContainer: cs.errorContainer,
  onErrorContainer: cs.onErrorContainer,
  surfaceDim: cs.surfaceDim,
  surfaceBright: cs.surfaceBright,
  surfaceContainerLowest: cs.surfaceContainerLowest,
  surfaceContainerLow: cs.surfaceContainerLow,
  surfaceContainer: cs.surfaceContainer,
  surfaceContainerHigh: cs.surfaceContainerHigh,
  surfaceContainerHighest: cs.surfaceContainerHighest,
  onSurfaceVariant: cs.onSurfaceVariant,
  outline: cs.outline,
  outlineVariant: cs.outlineVariant,
  shadow: cs.shadow,
  scrim: cs.scrim,
  inverseSurface: cs.inverseSurface,
  onInverseSurface: cs.onInverseSurface,
  inversePrimary: cs.inversePrimary,
  surfaceTint: cs.surfaceTint,
);

ui.TextTheme _text(TextTheme tt) => ui.TextTheme(
  displayLarge: tt.displayLarge,
  displayMedium: tt.displayMedium,
  displaySmall: tt.displaySmall,
  headlineLarge: tt.headlineLarge,
  headlineMedium: tt.headlineMedium,
  headlineSmall: tt.headlineSmall,
  titleLarge: tt.titleLarge,
  titleMedium: tt.titleMedium,
  titleSmall: tt.titleSmall,
  bodyLarge: tt.bodyLarge,
  bodyMedium: tt.bodyMedium,
  bodySmall: tt.bodySmall,
  labelLarge: tt.labelLarge,
  labelMedium: tt.labelMedium,
  labelSmall: tt.labelSmall,
);

final _mathColor = RegExp(r'\\(textcolor|color)\s*\{\s*(#?[0-9a-fA-F]{6}|#?[0-9a-fA-F]{3}|[A-Za-z]+)\s*\}');
final _mathBox = RegExp(r'\\colorbox\s*\{\s*(#?[0-9a-fA-F]{6}|#?[0-9a-fA-F]{3}|[A-Za-z]+)\s*\}\s*\{');

/// LaTeX colour names too dark to read on a dark surface.
const _darkNames = {
  'black': 0xff000000,
  'blue': 0xff0000ff,
  'navy': 0xff000080,
  'darkblue': 0xff00008b,
  'mediumblue': 0xff0000cd,
  'midnightblue': 0xff191970,
  'indigo': 0xff4b0082,
  'purple': 0xff800080,
  'violet': 0xff800080,
  'maroon': 0xff800000,
  'darkred': 0xff8b0000,
  'brown': 0xffa52a2a,
  'green': 0xff008000,
  'darkgreen': 0xff006400,
  'darkslategray': 0xff2f4f4f,
  'darkgray': 0xff404040,
};

/// Colours that a formula sets itself, made readable on a dark surface: a dark
/// one is lightened towards the text colour, and text in a light box stays dark.
String mathOnSurface(String tex, ColorScheme cs) {
  if (cs.brightness == Brightness.light || !tex.contains('color')) return tex;
  return tex
      .replaceAllMapped(_mathColor, (m) {
        final color = _parseMathColor(m[2]!);
        if (color == null || _contrast(color, cs.surfaceContainerHigh) >= 4.5) return m[0]!;
        var lifted = color;
        for (var t = .1; _contrast(lifted, cs.surfaceContainerHigh) < 4.5 && t <= 1; t += .1) {
          lifted = Color.lerp(color, cs.onSurface, t)!;
        }
        return '\\${m[1]}{#${(lifted.toARGB32() & 0xffffff).toRadixString(16).padLeft(6, '0')}}';
      })
      .replaceAllMapped(_mathBox, (m) {
        final dark = _parseMathColor(m[1]!);
        return dark != null && dark.computeLuminance() < .18 ? m[0]! : '${m[0]}\\color{black}';
      });
}

Color? _parseMathColor(String value) {
  final named = _darkNames[value.toLowerCase()];
  if (named != null) return Color(named);
  var hex = value.startsWith('#') ? value.substring(1) : value;
  if (hex.length == 3) hex = hex.split('').map((c) => '$c$c').join();
  final rgb = hex.length == 6 ? int.tryParse(hex, radix: 16) : null;
  return rgb == null ? null : Color(0xff000000 | rgb);
}

double _contrast(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return x > y ? (x + .05) / (y + .05) : (y + .05) / (x + .05);
}
