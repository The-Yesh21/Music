import 'package:echotube_flutter/screens/favorite_artists_screen.dart';
import 'package:echotube_flutter/services/taste_engine.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('favorite choices seed taste even with an empty library', () {
    final profile = TasteEngine.instance.buildProfile(
      [],
      favoriteArtists: ['Max Richter', 'A.R. Rahman'],
      favoriteMoods: ['Lonely'],
    );
    expect(profile.topArtists, containsAll(['Max Richter', 'A.R. Rahman']));
    expect(profile.artistScores['max richter'], greaterThan(0));
    expect(profile.categoryScores['Lonely'], greaterThan(0));
  });

  testWidgets('can select an artist outside the existing collection', (
    tester,
  ) async {
    List<String>? saved;
    await tester.pumpWidget(
      MaterialApp(
        home: FavoriteArtistsScreen(
          library: const [],
          initial: const [],
          portraitLoader: (_) async => null,
          onSave: (artists, moods) async {
            saved = artists;
          },
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), 'New Artist');
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(GridView),
        matching: find.text('New Artist'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue · 1 selected'));
    await tester.pumpAndSettle();
    expect(saved, ['New Artist']);
  });
}
