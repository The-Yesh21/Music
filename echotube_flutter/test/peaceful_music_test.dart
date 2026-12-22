import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:echotube_flutter/services/taste_engine.dart';

import 'package:echotube_flutter/screens/peaceful_music_screen.dart';
import 'package:echotube_flutter/widgets/peaceful_music_card.dart';
import 'package:flutter/material.dart';

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test('scores active time against duration and discounts passive plays', () {
    double score(
      int seconds, {
      bool skip = true,
      bool auto = false,
      bool replay = false,
      int duration = 200,
    }) => TasteEngine.listenScore(
      listenedMs: seconds * 1000,
      durationMs: duration * 1000,
      skipped: skip,
      automatic: auto,
      replay: replay,
    );
    expect(score(6), -5);
    expect(score(6, skip: false), 0);
    expect(score(30), -2);
    expect(score(50), 1);
    expect(score(100), 3);
    expect(score(160), 5);
    expect(score(160, replay: true), 11);
    expect(score(160, auto: true), lessThan(5));
    expect(score(600, duration: 7200), 5);
    expect(score(6, duration: 6), 5);
  });
  testWidgets('pages through uploads and keeps each video once', (
    tester,
  ) async {
    final cursors = <String?>[];
    final client = MockClient((request) async {
      if (request.url.host == 'www.youtube.com') return http.Response('', 503);
      final cursor = request.url.queryParameters['cursor'];
      cursors.add(cursor);
      return http.Response(
        jsonEncode({
          'items': [
            {'id': 'track-one', 'title': 'Piano Nocturne'},
            if (cursor != null) {'id': 'track-two', 'title': 'Winter Concerto'},
          ],
          'nextCursor': cursor == null ? 'next page' : null,
        }),
        200,
      );
    });
    await http.runWithClient(() async {
      await tester.pumpWidget(
        MaterialApp(home: PeacefulMusicScreen(onPlaybackOpened: () {})),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'concerto');
      await tester.pumpAndSettle();
      expect(cursors, [null, 'next page']);
      expect(find.text('Piano Nocturne'), findsNothing);
      expect(find.text('Winter Concerto'), findsOneWidget);
      expect(find.text('Load more uploads'), findsNothing);
    }, () => client);
  });

  testWidgets('shows saved uploads when the live channel is unavailable', (
    tester,
  ) async {
    final data = jsonDecode(
      File('assets/peaceful_music.json').readAsStringSync(),
    );
    final firstTitle = data['items'].first['title'] as String;
    await http.runWithClient(() async {
      await tester.pumpWidget(
        MaterialApp(home: PeacefulMusicScreen(onPlaybackOpened: () {})),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Showing the saved catalog'), findsOneWidget);
      expect(find.text(firstTitle), findsOneWidget);
    }, () => MockClient((_) async => http.Response('', 503)));
  });

  testWidgets('record artwork settles and respects reduced motion', (
    tester,
  ) async {
    for (final reduce in [false, true]) {
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(disableAnimations: reduce),
            child: Material(
              child: PeacefulMusicCard(
                key: ValueKey(reduce),
                animate: true,
                onTap: () {},
              ),
            ),
          ),
        ),
      );
      final tween = tester.widget<TweenAnimationBuilder<double>>(
        find.descendant(
          of: find.byType(PeacefulMusicCard),
          matching: find.byType(TweenAnimationBuilder<double>),
        ),
      );
      expect(tween.duration == Duration.zero, reduce);
      await tester.pumpAndSettle();
      expect(tester.binding.hasScheduledFrame, isFalse);
    }
  });
}
