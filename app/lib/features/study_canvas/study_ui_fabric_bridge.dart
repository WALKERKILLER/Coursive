import 'dart:convert';

import 'package:flutter/material.dart';

import '../../widgets/ui_fabric/fabric_context.dart';
import '../../widgets/ui_fabric/fabric_parser.dart';
import '../../widgets/ui_fabric/fabric_state.dart';
import 'canvas_config.dart';
import 'canvas_ports.dart';
import 'study_document.dart';

class CanvasCardFabricStateStore extends UiFabricStateStore {
  CanvasCardFabricStateStore(this.card, this.changed, {this.editable});
  final StudyCard card;
  final VoidCallback changed;
  final bool Function()? editable;

  @override
  Map<String, String> snapshot(String scope, String hash) {
    final prefix = '_ui.$hash.';
    return {
      for (final e in card.responses.entries)
        if (e.key.startsWith(prefix)) e.key.substring(prefix.length): e.value,
    };
  }

  @override
  void write(String scope, String hash, String key, String value) {
    final id = '_ui.$hash.$key';
    final responses = card.responses;
    if (editable?.call() == false ||
        responses[id] == value ||
        !fabricStateKey.hasMatch(id) ||
        utf8.encode(value).length > 512) {
      return;
    }
    if (!responses.containsKey(id) &&
        responses.keys.where((k) => k.startsWith('_ui.')).length >= 64) {
      return;
    }
    responses[id] = value;
    changed();
  }
}

void migrateFabricState(
  StudyCard card,
  UiFabricStateStore? source,
  String scope, {
  Map<String, String>? local,
}) {
  final target = CanvasCardFabricStateStore(card, () {});
  for (final b in fabricBlocks(card.text, tier0: true)) {
    final state = local ?? source?.snapshot(scope, b.hash);
    if (state == null) continue;
    for (final e in state.entries) {
      target.write(card.id, b.hash, e.key, e.value);
    }
  }
}

bool canvasFabricInteractive(
  StudyTool tool, {
  required bool pinching,
  required bool snapshotting,
}) => tool == StudyTool.select && !pinching && !snapshotting;

double canvasFabricScale(CanvasScope owner, StudyCard card) =>
    (owner.document?.zoom ?? 1) * card.contentScale;

bool canvasFabricEnabled(CanvasScope owner) => canvasFabricInteractive(
  owner.tools.activeTool,
  pinching: owner.input.pinching.value,
  snapshotting: owner.transfer.snapshotting,
);

final _keys = Expando<Map<int, GlobalKey>>();

UiFabricContext cardFabric(
  CanvasScope owner,
  StudyCard card, {
  bool reader = false,
  int blockIndex = -1,
  int offset = 0,
}) {
  return UiFabricContext(
    reader ? UiFabricSurface.reader : UiFabricSurface.canvas,
    scopeId: card.id,
    store: CanvasCardFabricStateStore(
      card,
      () => owner.document?.changed(),
      editable: () => owner.document?.editable(card.layer) == true,
    ),
    canInteract: reader ? null : () => canvasFabricEnabled(owner),
    viewport: reader
        ? null
        : Listenable.merge([
            owner.viewport.cameraRevision,
            owner.input.pinching,
          ]),
    scale: reader ? null : () => canvasFabricScale(owner, card),
    blockKey: reader || blockIndex >= 0
        ? null
        : (b) => b.tier0
              ? null
              : (_keys[card] ??= {}).putIfAbsent(b.index, GlobalKey.new),
    onAskStep: (b, step) {
      final text = card.contentText;
      final start = blockIndex >= 0 ? text.indexOf(b.source) : offset + b.start;
      final relative = b.source.indexOf(step);
      if (start < 0 || relative < 0) return;
      final from = start + relative;
      if (!text.startsWith(step, from)) return;
      owner.drawer.startConversation(
        beside: card,
        sourceQuery: {
          'objects': [card.id],
          'selection': {
            'object_id': card.id,
            'start': from,
            'end': from + step.length,
          },
        },
      );
    },
  );
}

/// Convert mounted block bounds back through the actual (possibly rotated)
/// card and scroll transforms. Never guess a range in a stale document.
StudyAnchor? selectedFabricAnchor(CanvasScope owner, StudyCard card) {
  final selection = owner.edits.regionSelection;
  final keys = _keys[card];
  final surface = owner.input.inputSurface.currentContext?.findRenderObject();
  if (selection == null || keys == null || surface is! RenderBox) return null;
  final rect = Rect.fromPoints(
    owner.viewport.toScreen(selection.topLeft),
    owner.viewport.toScreen(selection.bottomRight),
  );
  FabricBlock? selected;
  for (final block in fabricBlocks(card.text)) {
    final box = keys[block.index]?.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) continue;
    final bounds = MatrixUtils.transformRect(
      box.getTransformTo(surface),
      Offset.zero & box.size,
    );
    if (!bounds.overlaps(rect)) continue;
    if (selected != null) return null;
    selected = block;
  }
  if (selected == null) return null;
  final quote = selected.source.characters.take(1800).toString();
  return StudyAnchor(
    id: 'object-${card.id}',
    objectId: card.id,
    kind: 'text',
    start: selected.start,
    end: selected.start + quote.length,
    quote: quote,
  );
}
