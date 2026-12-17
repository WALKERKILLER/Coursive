import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import 'export_destination.dart';

typedef ExportChoice = ({
  CanvasFormat format,
  bool selected,
  bool media,
  int dpi,
});

class ExportMenu extends StatefulWidget {
  const ExportMenu({super.key, required this.hasSelection});
  final bool hasSelection;
  @override
  State<ExportMenu> createState() => _ExportMenuState();
}

class _ExportMenuState extends State<ExportMenu> {
  bool selected = false, media = false;
  int dpi = 192;
  @override
  Widget build(BuildContext context) {
    Widget option(CanvasFormat format, IconData icon, String name) => ListTile(
      key: ValueKey('export-${format.name}'),
      leading: Icon(icon),
      title: Text(name),
      onTap: () => Navigator.pop(context, (
        format: format,
        selected: selected,
        media: media,
        dpi: dpi,
      )),
    );
    return AlertDialog(
      title: Text(l10n.cleanExport),
      scrollable: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.hasSelection)
              CheckboxListTile(
                value: selected,
                title: Text(l10n.exportSelection),
                onChanged: (v) => setState(() => selected = v!),
              ),
            option(
              CanvasFormat.markdown,
              Icons.article_outlined,
              l10n.exportMdAssets,
            ),
            option(
              CanvasFormat.pdf,
              Icons.picture_as_pdf_outlined,
              l10n.exportAsPdf,
            ),
            option(CanvasFormat.png, Icons.image_outlined, l10n.exportPngDpi),
            SegmentedButton<int>(
              selected: {dpi},
              showSelectedIcon: false,
              segments: [
                for (final v in [96, 192, 300])
                  ButtonSegment(value: v, label: Text('$v DPI')),
              ],
              onSelectionChanged: (v) => setState(() => dpi = v.single),
            ),
            if (!selected) ...[
              const Divider(height: 24),
              option(
                CanvasFormat.bundle,
                Icons.inventory_2_outlined,
                l10n.canvasBundleType,
              ),
              CheckboxListTile(
                value: media,
                title: Text(l10n.exportIncludeMedia),
                onChanged: (v) => setState(() => media = v!),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.commonCancel),
        ),
      ],
    );
  }
}
