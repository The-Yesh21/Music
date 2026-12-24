import 'dart:convert';

import 'package:echotube_flutter/data/database_helper.dart';
import 'package:echotube_flutter/models/song.dart';
import 'package:echotube_flutter/services/audio_dsp_service.dart';
import 'package:echotube_flutter/services/audio_player_service.dart';
import 'package:echotube_flutter/services/audio_recognition_service.dart';
import 'package:echotube_flutter/services/jiosaavn_service.dart';
import 'package:echotube_flutter/services/lyric_search_service.dart';
import 'package:echotube_flutter/services/taste_engine.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  group('AudioDspService & 320kbps priority', () {
    test('Vocal Boost / Studio boosts 1kHz-4kHz and flattens when off', () {
      expect(
        AudioDspService.gainForCenterFrequency(EqPreset.vocalStudio, 2500),
        greaterThanOrEqualTo(3.0),
      );
      expect(
        AudioDspService.gainForCenterFrequency(EqPreset.vocalStudio, 230),
        lessThan(0),
      );
      expect(
        AudioDspService.gainForCenterFrequency(EqPreset.flat, 2500),
        0.0,
      );
      expect(EqPreset.vocalStudio.loudnessBoostDb, greaterThan(0));
    });

    test('JioSaavnTrack exposes maxBitrate and detects lower bitrate URLs', () {
      const track = JioSaavnTrack(
        id: 'abc',
        title: 'Test Song',
        artist: 'Artist',
        imageUrl: null,
        language: 'English',
        downloadUrls: [
          (bitrate: 96, url: 'https://aac.saavncdn.com/x/song_96.mp4'),
          (bitrate: 320, url: 'https://aac.saavncdn.com/x/song_320.mp4'),
          (bitrate: 160, url: 'https://aac.saavncdn.com/x/song_160.mp4'),
        ],
      );

      expect(track.maxBitrate, 320);
      expect(track.has320Kbps, isTrue);
      expect(
        track.bestUrlForQuality(AudioQuality.high),
        'https://aac.saavncdn.com/x/song_320.mp4',
      );
      expect(
        JioSaavnService.isLowerBitrateStreamUrl(
          'https://aac.saavncdn.com/x/song_160.mp4',
        ),
        isTrue,
      );
      expect(
        JioSaavnService.isLowerBitrateStreamUrl(
          'https://aac.saavncdn.com/x/song_320.mp4',
        ),
        isFalse,
      );
      expect(
        JioSaavnService.isLowerBitrateStreamUrl(
          'https://www.googleapis.com/drive/v3/files/123?alt=media&key=abc',
        ),
        isFalse,
      );
    });
  });

  group('SQLite context tracker & hybrid TasteEngine', () {
    late Database db;
    late DatabaseHelper helper;

    setUp(() async {
      db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
      await DatabaseHelper.createSchema(db);
      helper = DatabaseHelper.forTesting(db);
    });

    tearDown(() async {
      await db.close();
    });

    test('measured outcomes survive storage and decay with age', () async {
      const song = Song(
        songKey: 'nocturne::piano', title: 'Nocturne', artist: 'Piano',
        mood: 'Calm', genre: 'Classical', category: 'Happy', createdAt: 1,
      );
      await helper.insertSongIfMissing(song);
      final now = DateTime(2026, 12, 7, 23);
      final event = ListeningContextEvent(
        songKey: song.songKey, dayPhase: 'night', hourOfDay: 23,
        listenedMs: 180000, durationMs: 200000, preference: 3.25,
        automatic: true, wasEarlySkip: false, wasRepeat: false,
        playedAt: now.millisecondsSinceEpoch,
      );
      await helper.recordListenOutcome(song.songKey, listenedMs: event.listenedMs,
          isEarlySkip: false, isFullPlay: true, event: event);
      final events = await helper.getRecentContextEvents();
      expect(events.single.durationMs, 200000);
      expect(events.single.automatic, isTrue);
      expect((await helper.getAllSongs()).single.fullPlayCount, 1);
      double affinity(int days) => TasteEngine.instance.buildProfile(
        [song], contextEvents: events, now: now.add(Duration(days: days)),
      ).artistScores['piano']!;
      expect(affinity(0), 3.25);
      expect(affinity(14), 1.625);
    });

    test('stores playback source and end reason with listening history', () async {
      final event = ListeningContextEvent(
        songKey: 'essential_classics::abc',
        dayPhase: 'night',
        hourOfDay: 23,
        listenedMs: 65000,
        durationMs: 300000,
        source: PlaybackSource.peaceful,
        endReason: PlaybackEndReason.sleepTimer,
        wasEarlySkip: false,
        wasRepeat: false,
        playedAt: DateTime.now().millisecondsSinceEpoch,
      );
      await helper.recordContextEvent(event);
      final stored = (await helper.getRecentContextEvents()).single;
      expect(stored.source, PlaybackSource.peaceful);
      expect(stored.endReason, PlaybackEndReason.sleepTimer);
      expect(stored.isPeaceful, isTrue);
      expect(stored.listenedMs, 65000);
      expect(TasteEngine.playbackPreference(stored), 0);
      final legacy = ListeningContextEvent.fromDbMap({
        'song_key': 'gdrive::old',
      });
      expect(legacy.isPeaceful, isTrue);
      expect(legacy.source, PlaybackSource.legacy);
      expect(legacy.endReason, PlaybackEndReason.legacy);
    });

    test('source and outcomes influence profile and Up Next independently', () {
      const seed = Song(
        songKey: 'first::artist', title: 'First', artist: 'Artist',
        mood: 'Happy', genre: 'Pop', category: 'Happy', createdAt: 1,
      );
      const similar = Song(
        songKey: 'second::artist', title: 'Second', artist: 'Artist',
        mood: 'Happy', genre: 'Pop', category: 'Happy', createdAt: 1,
      );
      const different = Song(
        songKey: 'third::other', title: 'Third', artist: 'Other',
        mood: 'Calm', genre: 'Ambient', category: 'Lonely', createdAt: 1,
      );
      final now = DateTime(2026, 12, 7, 23);
      ListeningContextEvent outcome(
        PlaybackEndReason reason, {
        PlaybackSource source = PlaybackSource.search,
        bool automatic = false,
        int listenedMs = 90000,
        int ageMinutes = 0,
      }) => ListeningContextEvent(
        songKey: seed.songKey,
        dayPhase: 'night',
        hourOfDay: 23,
        listenedMs: listenedMs,
        durationMs: 100000,
        source: source,
        endReason: reason,
        automatic: automatic,
        wasEarlySkip: reason == PlaybackEndReason.skipped,
        wasRepeat: false,
        playedAt: now.subtract(Duration(minutes: ageMinutes)).millisecondsSinceEpoch,
      );
      final engine = TasteEngine.instance;
      final selected = outcome(PlaybackEndReason.completed);
      final automatic = outcome(
        PlaybackEndReason.completed,
        source: PlaybackSource.recommendation,
        automatic: true,
      );
      final skip = outcome(PlaybackEndReason.skipped, listenedMs: 6000);
      final failure = outcome(PlaybackEndReason.error, listenedMs: 6000);
      final old = outcome(PlaybackEndReason.completed, ageMinutes: 46);
      double affinity(ListeningContextEvent event) => engine.buildProfile(
        [seed], contextEvents: [event], now: now,
      ).artistScores['artist']!;
      Song first(ListeningContextEvent event) => engine.rankUpNext(
        [different, similar], library: [seed], events: [event], now: now,
      ).first;
      expect(affinity(selected), greaterThan(affinity(automatic)));
      expect(affinity(skip), lessThan(0));
      expect(affinity(failure), 0);
      expect(first(selected), similar);
      expect(first(skip), different);
      expect(first(failure), different);
      expect(first(old), different);
    });

    test('records play_events and ranks repeats above <30s skips', () async {
      const repeatSong = Song(
        songKey: 'late night::chill artist',
        title: 'Late Night Rain',
        artist: 'Chill Artist',
        mood: 'Chill / Lofi',
        genre: 'Lofi',
        category: 'Lonely',
        createdAt: 1,
      );
      const skippedSong = Song(
        songKey: 'loud hype::hype artist',
        title: 'Loud Hype Track',
        artist: 'Hype Artist',
        mood: 'Party',
        genre: 'EDM',
        category: 'Enjoyment',
        createdAt: 2,
      );

      final nightNow = DateTime(2026, 12, 7, 23, 0);
      final nowMs = nightNow.millisecondsSinceEpoch;

      await helper.recordContextEvent(
        ListeningContextEvent(
          songKey: repeatSong.songKey,
          dayPhase: DayPhase.night.name,
          hourOfDay: 23,
          listenedMs: 140000,
          wasEarlySkip: false,
          wasRepeat: true,
          playedAt: nowMs - 1000,
        ),
      );
      await helper.recordContextEvent(
        ListeningContextEvent(
          songKey: skippedSong.songKey,
          dayPhase: DayPhase.night.name,
          hourOfDay: 23,
          listenedMs: 12000, // < 30s early skip
          wasEarlySkip: true,
          wasRepeat: false,
          playedAt: nowMs - 500,
        ),
      );

      final events = await helper.getRecentContextEvents();
      expect(events.length, 2);
      expect(events.first.songKey, skippedSong.songKey);
      expect(events.first.wasEarlySkip, isTrue);

      final recs = TasteEngine.instance.recommendFromLibrary(
        [repeatSong, skippedSong],
        contextEvents: events,
        now: nightNow,
        limit: 5,
      );

      expect(recs, isNotEmpty);
      expect(recs.first.song.songKey, repeatSong.songKey);
      expect(
        recs.where((r) => r.song.songKey == skippedSong.songKey),
        isEmpty,
      );
    });
  });

  group('Lyric & Audio recognition parsers', () {
    test('LyricSearchService ranks matching lyric line highest', () {
      final body = jsonEncode([
        {
          'trackName': 'Unrelated Song',
          'artistName': 'Other Artist',
          'plainLyrics': 'Just some random words here',
        },
        {
          'trackName': 'As It Was',
          'artistName': 'Harry Styles',
          'plainLyrics': 'Holdin me back\nGravity is holdin me back',
        },
      ]);

      final hits = LyricSearchService.parseLrcLibResponse(
        body,
        query: 'gravity is holdin me back',
      );
      expect(hits.length, 2);
      expect(hits.first.title, 'As It Was');
      expect(hits.first.artist, 'Harry Styles');
      expect(hits.first.source, 'LRCLIB');
    });

    test('AudioRecognitionService parses AudD & ACRCloud payloads and signs HMAC', () {
      final auddBody = jsonEncode({
        'status': 'success',
        'result': {
          'artist': 'Eminem',
          'title': 'Without Me',
          'album': 'The Eminem Show',
        },
      });
      final audd = AudioRecognitionService.parseAudDResponse(auddBody);
      expect(audd?.title, 'Without Me');
      expect(audd?.artist, 'Eminem');
      expect(audd?.provider, 'AudD');

      final acrBody = jsonEncode({
        'status': {'code': 0, 'msg': 'Success'},
        'metadata': {
          'music': [
            {
              'title': 'Where Have You Been',
              'artists': [
                {'name': 'Rihanna'},
              ],
              'album': {'name': 'Talk That Talk'},
            },
          ],
        },
      });
      final acr = AudioRecognitionService.parseAcrCloudResponse(acrBody);
      expect(acr?.title, 'Where Have You Been');
      expect(acr?.artist, 'Rihanna');
      expect(acr?.provider, 'ACRCloud');

      final sig = AudioRecognitionService.signAcrCloudRequest(
        httpMethod: 'POST',
        uri: '/v1/identify',
        accessKey: 'key123',
        accessSecret: 'secret456',
        dataType: 'audio',
        signatureVersion: '1',
        timestamp: '1700000000',
      );
      expect(sig, isNotEmpty);
    });
  });

  group('Max-2 repeat cap & low frequency psychology', () {
    test('caps tracks played >= 2 times in 24h and cools down overplayed songs', () {
      final now = DateTime(2026, 12, 8, 21, 0);
      final nowMs = now.millisecondsSinceEpoch;

      const freshSong = Song(
        songKey: 'fresh::artist a',
        title: 'Fresh Track',
        artist: 'Artist A',
        mood: 'Chill',
        genre: 'Lofi',
        category: 'Lonely',
        playCount: 0,
        createdAt: 1,
      );
      const overplayedSong = Song(
        songKey: 'overplayed::artist a',
        title: 'Overplayed Track',
        artist: 'Artist A',
        mood: 'Chill',
        genre: 'Lofi',
        category: 'Lonely',
        playCount: 10,
        createdAt: 2,
      );
      const cappedTodaySong = Song(
        songKey: 'capped::artist a',
        title: 'Repeated Twice Today',
        artist: 'Artist A',
        mood: 'Chill',
        genre: 'Lofi',
        category: 'Lonely',
        playCount: 2,
        createdAt: 3,
      );

      final events = [
        ListeningContextEvent(
          songKey: cappedTodaySong.songKey,
          dayPhase: DayPhase.night.name,
          hourOfDay: 20,
          listenedMs: 120000,
          wasEarlySkip: false,
          wasRepeat: false,
          playedAt: nowMs - 3600000,
        ),
        ListeningContextEvent(
          songKey: cappedTodaySong.songKey,
          dayPhase: DayPhase.night.name,
          hourOfDay: 21,
          listenedMs: 120000,
          wasEarlySkip: false,
          wasRepeat: true,
          playedAt: nowMs - 1800000,
        ),
      ];

      final statusCapped = TasteEngine.instance.frequencyStatusFor(
        cappedTodaySong,
        contextEvents: events,
        now: now,
      );
      expect(statusCapped.recent24hPlays, 2);
      expect(statusCapped.isCapped, isTrue);

      final recs = TasteEngine.instance.recommendFromLibrary(
        [overplayedSong, cappedTodaySong, freshSong],
        contextEvents: events,
        now: now,
        limit: 5,
      );

      // Capped song (2 plays today) is excluded; fresh song outranks 10-play song.
      expect(
        recs.where((r) => r.song.songKey == cappedTodaySong.songKey),
        isEmpty,
      );
      expect(recs.first.song.songKey, freshSong.songKey);
    });

    test('pickNextUncappedIndex skips songs repeated twice and stops when exhausted', () {
      const s1 = Song(
        songKey: 's1',
        title: 'One',
        artist: 'A',
        mood: '',
        genre: '',
        category: 'Happy',
        createdAt: 1,
      );
      const s2 = Song(
        songKey: 's2',
        title: 'Two',
        artist: 'B',
        mood: '',
        genre: '',
        category: 'Happy',
        createdAt: 2,
      );
      const s3 = Song(
        songKey: 's3',
        title: 'Three',
        artist: 'C',
        mood: '',
        genre: '',
        category: 'Happy',
        createdAt: 3,
      );

      final nextIdx = EchoTubeAudioHandler.pickNextUncappedIndex(
        queue: const [s1, s2, s3],
        currentIndex: 0,
        sessionPlayCounts: const {'s1': 2, 's2': 2, 's3': 1},
      );
      expect(nextIdx, 2);

      final exhaustedIdx = EchoTubeAudioHandler.pickNextUncappedIndex(
        queue: const [s1, s2, s3],
        currentIndex: 0,
        sessionPlayCounts: const {'s1': 2, 's2': 2, 's3': 2},
      );
      expect(exhaustedIdx, isNull);
    });
  });

  group('Search add-to-playlist & similar library queue', () {
    test('new searched seed queues matching mood/category songs from library', () {
      const searchedSeed = Song(
        songKey: 'new song::unknown',
        title: 'Midnight Rain Remix',
        artist: 'New Artist',
        mood: 'Chill / Lofi',
        genre: 'Lofi',
        category: 'Lonely',
        createdAt: 1,
      );
      const matchingLibSong = Song(
        songKey: 'existing lofi::chill beat',
        title: 'Rainy Coffee',
        artist: 'Chill Beat',
        mood: 'Chill / Smooth',
        genre: 'Lofi',
        category: 'Lonely',
        createdAt: 2,
      );
      const mismatchLibSong = Song(
        songKey: 'hype banger::dj',
        title: 'Club Banger',
        artist: 'DJ',
        mood: 'Party / EDM',
        genre: 'Dance',
        category: 'Enjoyment',
        createdAt: 3,
      );

      final recs = TasteEngine.instance.recommendFromLibrary(
        const [mismatchLibSong, matchingLibSong],
        currentSong: searchedSeed,
        limit: 5,
      );
      expect(recs, isNotEmpty);
      expect(recs.first.song.songKey, matchingLibSong.songKey);
    });

    test('saveCustomSong restores removed song and persists category, mood & genre', () async {
      final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
      await DatabaseHelper.createSchema(db);
      final helper = DatabaseHelper.forTesting(db);

      const initial = Song(
        songKey: 'as it was::harry styles',
        title: 'As It Was',
        artist: 'Harry Styles',
        mood: '',
        genre: '',
        category: 'Happy',
        isRemoved: true,
        createdAt: 100,
      );
      await helper.insertSongIfMissing(initial);

      final updated = initial.copyWith(
        category: 'Enjoyment',
        mood: 'Upbeat',
        genre: 'English',
        isRemoved: false,
        isCustom: true,
        pendingSync: true,
        createdAt: 200,
      );
      await helper.saveCustomSong(updated);

      final all = await helper.getAllSongs();
      expect(all.length, 1);
      expect(all.first.category, 'Enjoyment');
      expect(all.first.mood, 'Upbeat');
      expect(all.first.genre, 'English');
      expect(all.first.isCustom, isTrue);
      expect(all.first.pendingSync, isTrue);

      // Removing hides it from getAllSongs(); un-marking restores it intact.
      await helper.markRemoved(updated.songKey, true);
      expect(await helper.getAllSongs(), isEmpty);
      await helper.markRemoved(updated.songKey, false);
      final restored = await helper.getAllSongs();
      expect(restored.length, 1);
      expect(restored.first.songKey, updated.songKey);
      await db.close();
    });
  });
}
