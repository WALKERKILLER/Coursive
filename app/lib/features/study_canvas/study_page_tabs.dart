import 'package:flutter/material.dart';

import '../../core/api.dart';
import '../../l10n/l10n.dart';
import 'study_canvas.dart';

/// Each mounted editor has its own save queue and device viewport. Hand off
/// only after the previous page has been saved or explicitly discarded.
class CanvasPageSession {
  GlobalKey<StudyCanvasState> editor = GlobalKey<StudyCanvasState>();
  Map? active;
  bool switching = false;
  bool switched = false;

  Future<void> select(
    Map target, {
    required bool Function() attached,
    required void Function(VoidCallback) update,
  }) async {
    if (switching) return;
    switching = true;
    try {
      final previous = editor.currentState;
      if (previous != null &&
          await previous.prepareToLeave() == CanvasExit.stay) {
        return;
      }
      if (!attached()) return;
      update(() {
        active = target;
        switched = true;
        editor = GlobalKey<StudyCanvasState>();
      });
    } finally {
      switching = false;
    }
  }
}

class CanvasPageTabs extends StatefulWidget {
  const CanvasPageTabs({
    super.key,
    required this.api,
    required this.id,
    required this.select,
    this.expanded = false,
  });
  final bool expanded;
  final Api api;
  final String id;
  final ValueChanged<Map> select;
  @override
  State<CanvasPageTabs> createState() => _CanvasPageTabsState();
}

class _CanvasPageTabsState extends State<CanvasPageTabs> {
  List<Map> tabs = [];
  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<List<Map>> _refresh() async {
    final id = widget.id;
    try {
      final result = await widget.api.canvasTabs(id);
      final rows = (result['tabs'] as List).cast<Map>();
      if (mounted && id == widget.id) setState(() => tabs = rows);
      return rows;
    } catch (_) {
      return [];
    }
  }

  Future<void> _add() async {
    var title = '';
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.canvasNewTab),
        content: TextField(
          autofocus: true,
          onChanged: (text) => title = text,
          onSubmitted: (text) => Navigator.pop(ctx, text),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(l10n.commonCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, title),
            child: Text(l10n.commonSave),
          ),
        ],
      ),
    );
    if (name == null || name.trim().isEmpty || !mounted) return;
    try {
      final tab = await widget.api.createCanvasTab(widget.id, name.trim());
      if (!mounted) return;
      await _refresh();
      if (mounted) widget.select(tab);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }

  Future<void> _choose() async {
    final rows = await _refresh();
    if (!mounted) return;
    final target = await showModalBottomSheet<Map>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final tab in rows)
              ListTile(
                leading: Icon(tab['id'] == widget.id ? Icons.check : Icons.tab),
                title: Text(tab['title'] as String),
                onTap: () => Navigator.pop(ctx, tab),
              ),
            ListTile(
              leading: const Icon(Icons.add),
              title: Text(l10n.canvasNewTab),
              onTap: () => Navigator.pop(ctx, {}),
            ),
          ],
        ),
      ),
    );
    if (target == null || !mounted) return;
    if (target.isEmpty) {
      await _add();
    } else if (target['id'] != widget.id) {
      widget.select(target);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.expanded && tabs.length > 1) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 220),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final tab in tabs)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      child: ChoiceChip(
                        label: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 112),
                          child: Text(
                            tab['title'] as String,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        visualDensity: VisualDensity.compact,
                        showCheckmark: false,
                        selected: tab['id'] == widget.id,
                        onSelected: (selected) {
                          if (selected) widget.select(tab);
                        },
                      ),
                    ),
                ],
              ),
            ),
          ),
          IconButton(
            key: const ValueKey('canvas-page-tabs'),
            tooltip: l10n.canvasNewTab,
            onPressed: _add,
            icon: const Icon(Icons.add),
          ),
        ],
      );
    }
    return IconButton(
      key: const ValueKey('canvas-page-tabs'),
      tooltip: tabs.length == 1 ? l10n.canvasNewTab : l10n.canvasTabs,
      onPressed: tabs.length == 1 ? _add : _choose,
      icon: Icon(tabs.length == 1 ? Icons.add : Icons.tab_outlined),
    );
  }
}
