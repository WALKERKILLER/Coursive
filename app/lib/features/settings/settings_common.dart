import 'package:flutter/material.dart';

import '../../core/api.dart';
import '../../l10n/l10n.dart';
import '../../theme/tokens.dart';
import '../../widgets/states.dart';

/// daemon's settings (`/api/settings`), shared by the settings panes and the
/// pages they open so both stay in step.
class ServerSettings extends ChangeNotifier {
  ServerSettings(this._api);
  final Api _api;
  Map<String, dynamic> values = {};

  Future<void> load() async {
    final r = (await _api.get('/api/settings') as Map?) ?? {};
    values = r.cast<String, dynamic>();
    notifyListeners();
  }

  /// Shows [value] at once, then takes what daemon saved.
  Future<void> put(String key, Object? value) async {
    set(key, value);
    final r = await _api.put('/api/settings', {key: value}) as Map?;
    if (r != null) {
      values = r.cast<String, dynamic>();
      notifyListeners();
    }
  }

  /// Changes a value locally, e.g. while a slider is dragged.
  void set(String key, Object? value) {
    values[key] = value;
    notifyListeners();
  }
}

/// A titled group of settings on a tonal container.
class SettingsGroup extends StatelessWidget {
  const SettingsGroup({super.key, required this.title, required this.children, this.icon, this.leading, this.padding});
  final String title;
  final IconData? icon;

  /// Replaces [icon], e.g. with a brand mark.
  final Widget? leading;
  final List<Widget> children;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final mark = leading ?? (icon == null ? null : Icon(icon, size: 18, color: cs.primary));
    return Padding(
      padding: const EdgeInsets.only(top: Space.xl),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.only(left: Space.xs, bottom: Space.sm),
          child: Row(children: [
            if (mark != null) ...[mark, const SizedBox(width: Space.sm)],
            Text(title, style: tt.titleSmall?.copyWith(color: cs.primary)),
          ]),
        ),
        // Material, not a decorated box, so list tiles' ink shows on it.
        Material(
          color: cs.surfaceContainer,
          borderRadius: BorderRadius.circular(Corners.xl),
          clipBehavior: Clip.antiAlias,
          child: Padding(
            padding: padding ?? const EdgeInsets.fromLTRB(Space.xl, Space.md, Space.xl, Space.lg),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
          ),
        ),
      ]),
    );
  }
}

/// Both sync modes show their saved connection above the editable settings.
class SyncSettingsPage extends StatelessWidget {
  const SyncSettingsPage({
    super.key, required this.icon, required this.title, required this.status,
    required this.body, required this.on, required this.children,
  });
  final IconData icon;
  final String title, status, body;
  final bool on;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return SettingsSubpage(title: title, children: [
      Row(children: [
        Container(
          width: 56,
          height: 56,
          decoration: BoxDecoration(color: cs.primaryContainer, borderRadius: BorderRadius.circular(Corners.lg)),
          child: Icon(icon, size: 30, color: cs.onPrimaryContainer),
        ),
        const SizedBox(width: Space.lg),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: tt.headlineSmall),
            const SizedBox(height: Space.xxs),
            Row(children: [
              Container(width: 8, height: 8, decoration: BoxDecoration(color: on ? cs.primary : cs.outline, shape: BoxShape.circle)),
              const SizedBox(width: Space.sm),
              Flexible(child: Text(status, style: tt.bodyMedium?.copyWith(color: on ? cs.primary : cs.onSurfaceVariant), overflow: TextOverflow.ellipsis)),
            ]),
          ]),
        ),
      ]),
      const SizedBox(height: Space.lg),
      Text(body, style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant, height: 1.6)),
      ...children,
      Padding(
        padding: const EdgeInsets.fromLTRB(Space.xs, Space.lg, Space.xs, 0),
        child: Text(l10n.webdavPrivacy, style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
      ),
    ]);
  }
}

FilledButton syncConnectButton(String label, {required bool busy, required VoidCallback? onPressed}) =>
    FilledButton.icon(
      onPressed: busy ? null : onPressed,
      icon: busy
          ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2.5))
          : const Icon(Icons.cloud_done_outlined),
      label: Text(label),
    );

/// A full page opened from settings, with a readable column.
class SettingsSubpage extends StatelessWidget {
  const SettingsSubpage({super.key, required this.title, required this.children});
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final pad = context.isCompact ? Space.lg : Space.xl;
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: ListView(padding: EdgeInsets.fromLTRB(pad, Space.sm, pad, Space.huge), children: [
        ContentWidth(max: 760, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children)),
      ]),
    );
  }
}
