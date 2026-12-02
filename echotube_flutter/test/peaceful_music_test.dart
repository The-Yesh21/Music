import 'dart:convert';

import 'package:echotube_flutter/screens/peaceful_music_screen.dart';
import 'package:echotube_flutter/widgets/peaceful_music_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  testWidgets('pages through uploads and keeps each video once', (
    tester,
  ) async {
    final cursors = <String?>[];
    final client = MockClient((request) async {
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
      await tester.tap(find.text('Load more uploads'));
      await tester.pumpAndSettle();
      expect(cursors, [null, 'next page']);
      expect(find.text('Piano Nocturne'), findsOneWidget);
      expect(find.text('Winter Concerto'), findsOneWidget);
      expect(find.text('Load more uploads'), findsNothing);
    }, () => client);
  });

  testWidgets('shows saved uploads when the live channel is unavailable', (
    tester,
  ) async {
    final data = jsonDecode(
      await rootBundle.loadString('assets/peaceful_music.json'),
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
