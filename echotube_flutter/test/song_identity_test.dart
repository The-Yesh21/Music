import 'package:echotube_flutter/data/database_helper.dart';
import 'package:echotube_flutter/models/song.dart';
import 'package:echotube_flutter/models/song_identity.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Song song(String title, String artist) =>
    Song.fromCatalogJson({'Title': title, 'Artist': artist});

void main() {
  sqfliteFfiInit();
  final original = song('Choo Lo', 'The Local Train, Ramit Mehra');
  final shortCredit = song('Choo Lo', 'The Local Train');
  final titleCredit = song('Choo Lo – The Local Train', 'The Local Train');
  final cover = song('Choo Lo', 'Another Performer');
  final live = song('Choo Lo (Live)', 'The Local Train');

  test(
    'collapses artist aliases and preserves covers and alternate versions',
    () {
      final downloaded = original.copyWith(localAudioPath: '/offline/song.m4a');
      expect(
        SongIdentity.visibleLibrary([
          shortCredit,
          titleCredit,
          downloaded,
          cover,
          live,
        ]),
        [downloaded, cover, live],
      );
      expect(
        SongIdentity(song('तुम ही हो', 'अरिजीत सिंह, मिथुन'))
            .matches(SongIdentity(song('तुम ही हो', 'अरिजीत सिंह'))),
        isTrue,
      );
    },
  );

  test('remove and undo across aliases preserve saved song data', () async {
    final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    addTearDown(db.close);
    await DatabaseHelper.createSchema(db);
    final helper = DatabaseHelper.forTesting(db);
    await helper.upsertSongs([
      original.copyWith(isLiked: true, playCount: 3),
      shortCredit,
      cover,
      live,
    ]);
    expect(await helper.getAllSongs(), hasLength(3));

    // Remove from a Now Playing result that is not already saved in SQLite.
    await helper.setRecordingRemoved(titleCredit, true);
    expect(
      (await helper.getAllSongs()).map((song) => song.songKey),
      unorderedEquals([cover.songKey, live.songKey]),
    );

    final cloudAlias = song('CHOO LO!', 'The Local Train');
    await helper.mergeCloudSongs([cloudAlias]);
    expect(await helper.getAllSongs(), hasLength(2));

    await helper.setRecordingRemoved(titleCredit, false);
    final restored = await helper.getAllSongs();
    expect(restored, hasLength(3));
    final saved = restored.singleWhere(
      (song) => song.songKey == original.songKey,
    );
    expect(saved.isLiked, isTrue);
    expect(saved.playCount, 3);
  });
}
