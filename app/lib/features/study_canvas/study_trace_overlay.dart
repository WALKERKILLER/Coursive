import 'dart:async';

import 'package:flutter/material.dart';

import 'reading_glow.dart';
import 'study_document.dart';

/// A run may disappear on disconnect. Expiring its transient trace also stops the animation.
class CanvasReadingTraces extends ChangeNotifier {
  final _active = <String, ({String card, String label, Timer expiry})>{};

  void update(Map event) {
    final run = event['run_id'] ?? event['author'];
    final key = '$run/${event['tool']}';
    final old = _active.remove(key);
    old?.expiry.cancel();
    final card = event['object_id'];
    if (event['state'] == 'reading' && card is String && card.isNotEmpty) {
      _active[key] = (
        card: card,
        label: [
          event['author'],
          event['label'],
        ].whereType<String>().where((s) => s.isNotEmpty).join(' · '),
        expiry: Timer(const Duration(seconds: 30), () {
          _active.remove(key);
          notifyListeners();
        }),
      );
    }
    if (old != null || _active.containsKey(key)) notifyListeners();
  }

  @override
  void dispose() {
    for (final entry in _active.values) {
      entry.expiry.cancel();
    }
    super.dispose();
  }
}

class CanvasTraceOverlay extends StatelessWidget {
  const CanvasTraceOverlay({
    super.key,
    required this.traces,
    required this.document,
    required this.camera,
  });
  final CanvasReadingTraces traces;
  final StudyDocument document;
  final Listenable camera;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: ListenableBuilder(
      listenable: traces,
      builder: (context, _) {
        if (traces._active.isEmpty) return const SizedBox.shrink();
        return RepaintBoundary(
          child: ListenableBuilder(
            listenable: camera,
            builder: (context, _) {
              final overlays = <Widget>[];
              for (final entry in traces._active.values) {
                final c = document.cards
                    .where((c) => c.id == entry.card)
                    .firstOrNull;
                if (c == null || !c.onCanvas || !document.visible(c.layer)) {
                  continue;
                }
                final world = c.rect, z = document.zoom;
                overlays.add(
                  Positioned(
                    left: document.camera.dx + world.left * z,
                    top: document.camera.dy + world.top * z,
                    width: world.width * z,
                    height: world.height * z,
                    child: Transform.rotate(
                      angle: c.rotation,
                      child: ReadingGlow(
                        active: true,
                        radius: 10,
                        child: Align(
                          alignment: Alignment.topRight,
                          child: Material(
                            color: Theme.of(context)
                                .colorScheme
                                .secondaryContainer,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                              ),
                              child: Text(
                                entry.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              }
              return Stack(children: overlays);
            },
          ),
        );
      },
    ),
  );
}
