import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/l10n.dart';

Map<String, String> get galleryCategories => {
  'skill': l10n.gallerySkill,
  'card': l10n.galleryCard,
  'view': l10n.galleryView,
  'selection': l10n.gallerySelection,
  'source': l10n.gallerySource,
  'compute': l10n.galleryCompute,
  'automation': l10n.galleryAutomation,
  'connector': l10n.galleryConnector,
};

Map<String, List<String>> get _copy => {
  'exampleA': [
    l10n.exampleAName,
    l10n.exampleAAt,
    l10n.exampleABefore,
    l10n.exampleAAfter,
    l10n.exampleAAccess,
  ],
  'exampleB': [
    l10n.exampleBName,
    l10n.exampleBAt,
    l10n.exampleBBefore,
    l10n.exampleBAfter,
    l10n.exampleBAccess,
  ],
  'exampleC': [
    l10n.exampleCName,
    l10n.exampleCAt,
    l10n.exampleCBefore,
    l10n.exampleCAfter,
    l10n.exampleCAccess,
  ],
  'exampleD': [
    l10n.exampleDName,
    l10n.exampleDAt,
    l10n.exampleDBefore,
    l10n.exampleDAfter,
    l10n.exampleDAccess,
  ],
  'exampleE': [
    l10n.exampleEName,
    l10n.exampleEAt,
    l10n.exampleEBefore,
    l10n.exampleEAfter,
    l10n.exampleEAccess,
  ],
  'exampleF': [
    l10n.exampleFName,
    l10n.exampleFAt,
    l10n.exampleFBefore,
    l10n.exampleFAfter,
    l10n.exampleFAccess,
  ],
  'exampleG': [
    l10n.exampleGName,
    l10n.exampleGAt,
    l10n.exampleGBefore,
    l10n.exampleGAfter,
    l10n.exampleGAccess,
  ],
  'exampleH': [
    l10n.exampleHName,
    l10n.exampleHAt,
    l10n.exampleHBefore,
    l10n.exampleHAfter,
    l10n.exampleHAccess,
  ],
  'exampleI': [
    l10n.exampleIName,
    l10n.exampleIAt,
    l10n.exampleIBefore,
    l10n.exampleIAfter,
    l10n.exampleIAccess,
  ],
  'exampleJ': [
    l10n.exampleJName,
    l10n.exampleJAt,
    l10n.exampleJBefore,
    l10n.exampleJAfter,
    l10n.exampleJAccess,
  ],
};

Future<List<Map>> loadPluginExamples() async {
  final raw = await rootBundle.loadString(
    'assets/plugin_previews/index.json',
    cache: false,
  );
  return List<Map>.from(jsonDecode(raw));
}

class PluginGallery extends StatefulWidget {
  const PluginGallery({
    super.key,
    required this.query,
    this.loadExamples = loadPluginExamples,
    required this.installed,
    required this.verified,
    required this.refresh,
    required this.includeIndex,
    required this.onIndex,
    required this.install,
  });
  final Future<List<Map>> Function() loadExamples;
  final String query;
  final Set<String> installed;
  final Map<String, Map> verified;
  final Future<void> Function() refresh;
  final bool includeIndex;
  final ValueChanged<bool> onIndex;
  final Future<void> Function(String id, bool source) install;
  @override
  State<PluginGallery> createState() => _Gallery();
}

class _Gallery extends State<PluginGallery> {
  late final examples = widget.loadExamples();
  String category = '';
  bool loading = false;
  Future<void> refresh() async {
    setState(() => loading = true);
    widget.onIndex(true);
    try {
      await widget.refresh();
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Widget tile(Map item, List<String> copy) {
    final id = item['id'] as String;
    final source = item['kind'] == 'source';
    final key = source ? 'source/$id' : 'host/$id';
    final listing = widget.includeIndex ? widget.verified[key] : null;
    final installed = widget.installed.contains(key);
    final blocked =
        (source && listing != null && listing['available'] != true) ||
        listing?['available'] == false ||
        listing == null &&
            item['native'] == true &&
            Theme.of(context).platform == TargetPlatform.iOS;
    final available =
        listing != null && !blocked && listing["installedOnly"] != true;
    final status = installed
        ? l10n.commonInstalled
        : blocked
        ? l10n.galleryUnsupported
        : available
        ? l10n.galleryAvailable
        : l10n.galleryOnly;
    final origin = listing == null
        ? (installed ? l10n.commonInstalled : l10n.galleryOnly)
        : listing['installedOnly'] == true
        ? l10n.galleryAdded
        : ('${listing['source']}'.startsWith('bundled:')
              ? l10n.galleryBundle
              : l10n.galleryVerified);
    final platform = blocked
        ? l10n.galleryUnsupported
        : available || installed
        ? l10n.galleryCompatible
        : item['native'] == true
        ? l10n.galleryDesktop
        : l10n.galleryUnknown;
    void open() => showDialog<void>(
      context: context,
      builder: (c) {
        final tt = Theme.of(c).textTheme;
        Widget field(String title, String value) => Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: tt.labelLarge?.copyWith(
                  color: Theme.of(c).colorScheme.primary,
                ),
              ),
              SelectableText(value),
            ],
          ),
        );
        return AlertDialog(
          title: Text(copy.first),
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SelectableText('$id · $origin · $status'),
                  const Divider(),
                  field(l10n.galleryPlatforms, platform),
                  field(l10n.galleryEntry, copy[1]),
                  field(l10n.galleryBefore, copy[2]),
                  field(l10n.galleryAfter, copy[3]),
                  field(l10n.pluginsPermissions, copy[4]),
                  field(
                    l10n.galleryTree,
                    [
                      id,
                      ...(item['files'] as List).map((v) => '  └ $v'),
                    ].join('\n'),
                  ),
                  field(
                    l10n.galleryConfig,
                    const JsonEncoder.withIndent('  ').convert(item['config']),
                  ),
                  Text(l10n.galleryLocal, style: tt.bodySmall),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: Text(MaterialLocalizations.of(c).closeButtonLabel),
            ),
            if (available && !installed)
              FilledButton(
                onPressed: () {
                  Navigator.pop(c);
                  widget.install(id, source);
                },
                child: Text(l10n.commonInstall),
              ),
          ],
        );
      },
    );
    return Card.outlined(
      child: ListTile(
        key: ValueKey('example/$id'),
        onTap: open,
        title: Text(copy.first),
        subtitle: Text(
          '$id · $status',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: const Icon(Icons.chevron_right),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<Map>>(
    future: examples,
    builder: (context, snapshot) {
      if (snapshot.hasError) return Text(l10n.galleryUnknown);
      if (!snapshot.hasData) return const LinearProgressIndicator();
      final entries = snapshot.requireData;
      final titles = galleryCategories;
      final labels = _copy;
      final copy = [
        for (final item in entries)
          labels[item['copyKey']] ??
              ['${item['id']}', ...List.filled(4, l10n.galleryUnknown)],
      ];
      final query = widget.query.trim().toLowerCase();
      final groups = <String, List<int>>{};
      for (final kind in titles.keys) {
        if (category.isNotEmpty && category != kind) continue;
        for (final (i, item) in entries.indexed) {
          if (item['kind'] != kind) continue;
          if (![
            item['id'],
            titles[kind],
            ...copy[i],
          ].join(' ').toLowerCase().contains(query)) {
            continue;
          }
          (groups[kind] ??= []).add(i);
        }
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l10n.galleryTitle,
            style: Theme.of(context).textTheme.titleLarge,
          ),
          Text(l10n.galleryLocal, style: Theme.of(context).textTheme.bodySmall),
          Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FilterChip(
                selected: widget.includeIndex,
                label: Text(l10n.galleryBoth),
                onSelected: widget.onIndex,
              ),
              TextButton.icon(
                onPressed: loading ? null : refresh,
                icon: const Icon(Icons.refresh),
                label: Text(l10n.galleryRefresh),
              ),
            ],
          ),
          if (loading) const LinearProgressIndicator(),
          Wrap(
            spacing: 6,
            children: [
              for (final e in titles.entries)
                ChoiceChip(
                  key: ValueKey('type/${e.key}'),
                  label: Text(e.value),
                  selected: e.key == category,
                  onSelected: (v) => setState(() => category = v ? e.key : ''),
                ),
            ],
          ),
          const SizedBox(height: 8),
          LayoutBuilder(
            builder: (context, box) {
              if (widget.includeIndex &&
                  widget.verified.isNotEmpty &&
                  category.isEmpty &&
                  query.isEmpty) {
                return SizedBox(
                  height: 88,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: [
                      for (final i in [
                        ...?groups['source'],
                        for (final g in groups.entries)
                          if (g.key != 'source') ...g.value,
                      ])
                        SizedBox(
                          width: box.maxWidth.clamp(240, 340),
                          child: tile(entries[i], copy[i]),
                        ),
                    ],
                  ),
                );
              }
              final columns = (box.maxWidth / 310).floor().clamp(1, 3);
              return Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final group in groups.entries)
                    for (final i in group.value)
                      SizedBox(
                        width: (box.maxWidth - (columns - 1) * 8) / columns,
                        child: tile(entries[i], copy[i]),
                      ),
                ],
              );
            },
          ),
          if (groups.isEmpty) Text(l10n.pluginsNoMatch),
          const SizedBox(height: 12),
        ],
      );
    },
  );
}
