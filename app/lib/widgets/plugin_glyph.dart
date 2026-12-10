import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// Material icons a manifest may name; anything else shows the puzzle piece.
const _pluginIcons = <String, IconData>{
  'extension': Icons.extension_outlined,
  'psychology_alt': Icons.psychology_alt_outlined,
  'account_tree': Icons.account_tree_outlined,
  'hub': Icons.hub_outlined,
  'schema': Icons.schema_outlined,
  'insights': Icons.insights_outlined,
  'show_chart': Icons.show_chart_rounded,
  'functions': Icons.functions_rounded,
  'calculate': Icons.calculate_outlined,
  'style': Icons.style_outlined,
  'layers': Icons.layers_outlined,
  'quiz': Icons.quiz_outlined,
  'school': Icons.school_outlined,
  'menu_book': Icons.menu_book_outlined,
  'auto_stories': Icons.auto_stories_outlined,
  'edit_note': Icons.edit_note_rounded,
  'sticky_note_2': Icons.sticky_note_2_outlined,
  'checklist': Icons.checklist_rounded,
  'task_alt': Icons.task_alt_rounded,
  'assignment': Icons.assignment_outlined,
  'code': Icons.code_rounded,
  'terminal': Icons.terminal_rounded,
  'data_object': Icons.data_object_rounded,
  'bug_report': Icons.bug_report_outlined,
  'smart_toy': Icons.smart_toy_outlined,
  'event': Icons.event_outlined,
  'calendar_month': Icons.calendar_month_outlined,
  'sync': Icons.sync_rounded,
  'cloud_sync': Icons.cloud_sync_outlined,
  'link': Icons.link_rounded,
  'output': Icons.output_rounded,
  'download': Icons.download_outlined,
  'image': Icons.image_outlined,
  'palette': Icons.palette_outlined,
  'lightbulb': Icons.lightbulb_outline_rounded,
  'translate': Icons.translate_rounded,
  'record_voice_over': Icons.record_voice_over_outlined,
  'timeline': Icons.timeline_rounded,
  'bubble_chart': Icons.bubble_chart_outlined,
  'science': Icons.science_outlined,
};

IconData pluginIcon(Object? name) =>
    _pluginIcons['$name'] ?? Icons.extension_outlined;

/// A plugin icon given as an image: the bytes of a `data:image/…;base64,`
/// URL, which the daemon makes from the image in a plugin's package.
typedef _PluginIconImage = ({Uint8List bytes, bool svg});

final _iconImages = <String, _PluginIconImage>{};

/// Decodes [icon] when it is an image data: URL; null for a symbol name.
/// Decoded images are kept, so rebuilding a card does not decode again.
_PluginIconImage? _pluginIconImage(Object? icon) {
  if (icon is! String || !icon.startsWith('data:image/')) return null;
  final hit = _iconImages[icon];
  if (hit != null) return hit;
  final comma = icon.indexOf(',');
  if (comma < 0 || !icon.substring(0, comma).endsWith(';base64')) return null;
  try {
    final img = (
      bytes: base64Decode(icon.substring(comma + 1)),
      svg: icon.startsWith('data:image/svg+xml'),
    );
    if (_iconImages.length >= 64) _iconImages.remove(_iconImages.keys.first);
    return _iconImages[icon] = img;
  } on FormatException {
    return null;
  }
}

/// The plugin's icon on a tonal, softly scalloped shape. With [id] the tone
/// rotates among primary, secondary and tertiary so neighbours differ.
class PluginGlyph extends StatelessWidget {
  const PluginGlyph({
    super.key,
    required this.icon,
    this.id,
    this.size = 48,
    this.muted = false,
    this.color,
    this.onColor,
  });
  final Object? icon, id;
  final double size;
  final bool muted;
  final Color? color, onColor;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final shape = size >= 64
        ? const StarBorder(
            points: 9,
            innerRadiusRatio: 0.86,
            pointRounding: 0.55,
            valleyRounding: 0.45,
          )
        : RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(size * 0.32),
          ) as ShapeBorder;
    final image = _pluginIconImage(icon);
    if (image != null) {
      // A logo keeps its own colors on white, in light and dark themes.
      final mark = image.svg
          ? SvgPicture.memory(image.bytes, fit: BoxFit.contain)
          : Image.memory(
              image.bytes,
              fit: BoxFit.contain,
              gaplessPlayback: true,
              filterQuality: FilterQuality.medium,
            );
      return Container(
        width: size,
        height: size,
        padding: EdgeInsets.all(size * (size >= 64 ? 0.2 : 0.12)),
        decoration: ShapeDecoration(color: Colors.white, shape: shape),
        child: Opacity(opacity: muted ? 0.5 : 1, child: mark),
      );
    }
    final (bg, fg) = muted
        ? (cs.surfaceContainerHighest, cs.outline)
        : color != null
        ? (color!, onColor ?? cs.onPrimaryContainer)
        : switch (id == null
              ? 0
              : '$id'.codeUnits.fold(0, (a, b) => a + b) % 3) {
            0 => (cs.primaryContainer, cs.onPrimaryContainer),
            1 => (cs.secondaryContainer, cs.onSecondaryContainer),
            _ => (cs.tertiaryContainer, cs.onTertiaryContainer),
          };
    return Container(
      width: size,
      height: size,
      decoration: ShapeDecoration(color: bg, shape: shape),
      child: Icon(pluginIcon(icon), size: size * 0.5, color: fg),
    );
  }
}
