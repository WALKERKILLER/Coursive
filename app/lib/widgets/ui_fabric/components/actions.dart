import 'package:flutter/material.dart';

import '../../../theme/tokens.dart';
import '../fabric_context.dart';

Widget fabricActions(FabricBinding view) {
  final host = view.host;
  final chips = <Widget>[];
  for (final (kind, text) in view.block.fields) {
    if (text.isEmpty) continue;
    VoidCallback? action;
    switch (kind) {
      case 'ask':
        if (host.onAskFollowup != null) {
          action = () => host.onAskFollowup!(text);
        }
      case 'seek':
        final clock = RegExp(r'^\[?(\d{1,2}:[0-5]\d(?::[0-5]\d)?)\]?(?:\s|$)')
            .firstMatch(text);
        if (clock != null && host.onSeek != null) {
          final seconds = clock[1]!
              .split(':')
              .fold(0, (a, b) => a * 60 + int.parse(b));
          action = () => host.onSeek!(seconds);
        }
      case 'open_source':
        final id = text
            .split(' ')
            .first
            .replaceAll(RegExp(r'^\[\[e:|\]\]$'), '');
        if (RegExp(r'^[\w-]{1,12}$').hasMatch(id) &&
            host.onFollowEvidence != null) {
          action = () => host.onFollowEvidence!(id);
        }
    }
    if (action != null) {
      chips.add(
        ActionChip(
          label: Text(text, overflow: TextOverflow.ellipsis),
          onPressed: action,
        ),
      );
    }
  }
  return Wrap(spacing: Space.xs, runSpacing: Space.xs, children: chips);
}
