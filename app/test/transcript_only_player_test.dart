import 'dart:async';

import 'package:coursive/core/models.dart' show recordingLink;
import 'package:coursive/features/player/player_page.dart';
import 'package:coursive/features/player/player_view.dart';
import 'package:coursive/features/player/seek_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/shell_fixture.dart' as shell;

void main() {
  test('source times preserve query bytes and reject unsafe addresses', () {
    for (final address in [
      'javascript:alert(1)',
      'file:///tmp/file',
      'https:///watch',
      'https://user:pass@example.org/watch',
      'https://@example.org/watch',
    ]) {
      expect(recordingLink(address, 8317), isNull, reason: address);
    }
    for (final entry in {
      'watch?id=a&t=1#video': 'watch?id=a&t=8#video',
      'watch?t=1&q=a%2Bb+%2F&q=b&t=2#t=30': 'watch?t=8&q=a%2Bb+%2F&q=b',
      'watch?id=x#t=30&track=main': 'watch?id=x#track=main&t=8',
      'watch?signature=A%2FB+Z&tag=x&tag=y':
          'watch?signature=A%2FB+Z&tag=x&tag=y#t=8',
    }.entries) {
      expect(
        recordingLink('https://example.org/${entry.key}', 8317).toString(),
        'https://example.org/${entry.value}',
      );
    }
  });
  testWidgets(
    'transcript taps open one cited source while seeking stays inert',
    (t) async {
      const id = 'transcript-only';
      final (api, _) = await shell.pump(
        t,
        Builder(
          builder: (context) => TextButton(
            child: const Text('Open transcript'),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) =>
                    const PlayerPage(lectureId: id, openTranscript: true),
              ),
            ),
          ),
        ),
      );
      api.responses['/api/lectures/$id'] = {
        'lecture': {'id': id, 'title': 'Transcript lesson'},
      };
      api.responses['/api/lectures/$id/media'] = {
        'transcript_only': true,
        'streams': <dynamic>[],
        'duration': 600,
        'source_url': 'https://lectures.example/watch?lesson=1',
      };
      api.responses['/api/lectures/$id/transcript'] = [
        {
          'idx': 0,
          'start_ms': 8317,
          'end_ms': 11000,
          'text': 'An explicit citation',
        },
      ];
      await t.tap(find.text('Open transcript'));
      await t.pumpAndSettle();
      final player = t.widget<PlayerView>(find.byType(PlayerView)).ctl;
      expect(player.media?.transcriptOnly, isTrue);
      expect(player.source, isNull);
      expect(find.textContaining('lectures.example'), findsOneWidget);
      final initial = player.positionMs;
      await player.seek(32000);
      player.seekTo(42000);
      await t.drag(find.byType(SeekBar), const Offset(100, 0));
      await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await t.pumpAndSettle();
      expect(player.positionMs, initial);
      expect(find.byType(AlertDialog), findsNothing);
      final citation = find.text('An explicit citation');
      await t.tap(citation);
      await t.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('lectures.example'),
        ),
        findsOneWidget,
      );
      await t.tap(find.text('取消'));
      await t.pumpAndSettle();
      final links = <Uri>[];
      final inFlight = Completer<void>();
      player.onOpenSource = (url) {
        links.add(url);
        return inFlight.future;
      };
      await t.tap(citation);
      await t.tap(citation);
      player.seekBy(10);
      expect(links.map((u) => u.toString()), [
        'https://lectures.example/watch?lesson=1#t=8',
      ]);
      inFlight.complete();
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
    },
  );
}
