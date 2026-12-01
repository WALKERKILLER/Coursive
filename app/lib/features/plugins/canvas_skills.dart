import 'package:flutter/material.dart';

import '../../core/api.dart';
import '../../core/ui_slots.dart';
import '../../l10n/l10n.dart';

Future<Map<String, dynamic>?> pickCanvasSkill(
  BuildContext context,
  Api api, {
  String? canvas,
}) async {
  final skills = await api.canvasSkills() as List;
  if (!context.mounted) return null;
  final choice = await showModalBottomSheet<Map>(
    context: context,
    builder: (ctx) => SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: [
          ListTile(title: Text(l10n.canvasSkills)),
          UiSlotOutlet(
            target: canvas == null ? 'schedule.playbooks' : 'agent.skills',
            context_: {'canvas_id': ?canvas},
          ),
          if (skills.isEmpty) ListTile(title: Text(l10n.canvasSkillsEmpty)),
          for (final skill in skills.whereType<Map>())
            ListTile(
              leading: const Icon(Icons.extension_outlined),
              title: Text('${skill['description']}'),
              subtitle: Text('${skill['title']}'),
              onTap: () => Navigator.pop(ctx, skill),
            ),
        ],
      ),
    ),
  );
  if (choice == null || !context.mounted) return null;
  if (canvas == null) {
    final canvases = await api.listCanvases() as List;
    if (!context.mounted) return null;
    canvas = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(title: Text(l10n.canvasPickTarget)),
            for (final c in canvases.whereType<Map>())
              ListTile(
                title: Text('${c['title']}'),
                onTap: () => Navigator.pop(ctx, c['id'] as String),
              ),
          ],
        ),
      ),
    );
  }
  if (canvas == null) return null;
  return {
    'plugin_id': choice['plugin_id'],
    'skill': choice['skill'],
    'canvas_id': canvas,
    'description': choice['description'],
  };
}
