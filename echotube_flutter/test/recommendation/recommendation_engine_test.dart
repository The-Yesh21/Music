import 'dart:math' as math;

import 'package:echotube_flutter/data/database_helper.dart';
import 'package:echotube_flutter/models/song.dart';
import 'package:echotube_flutter/recommendation/recommendation_config.dart';
import 'package:echotube_flutter/recommendation/recommendation_engine.dart';
import 'package:echotube_flutter/recommendation/signal_scorer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Song _makeSong({
  required String id,
  String? artist,
  String mood = 'Calm',
  String genre = 'Indie',
  String category = 'Happy',
  bool isLiked = false,
  bool isNew = false,
  bool isRemoved = false,
  int playCount = 0,
  int? lastPlayedAt,
}) {
  return Song(
    songKey: 'song_$id::${(artist ?? 'artist_$id').toLowerCase()}',
    title: 'Song $id',
    artist: artist ?? 'Artist $id',
    mood: mood,
    genre: genre,
    category: category,
    isLiked: isLiked,
    isNew: isNew,
    isRemoved: isRemoved,
    playCount: playCount,
    lastPlayedAt: lastPlayedAt,
    createdAt: 1000,
  );
}

void main() {
  sqfliteFfiInit();

  group('DatabaseHelper v5 -> v6 migration', () {
    test('preserves songs and legacy play_events and adds session_id & song_transitions',
        () async {
      final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
      try {
        // Recreate exact v5 schema without session_id or song_transitions.
        await db.execute('''
          CREATE TABLE songs (
            song_key TEXT PRIMARY KEY,
            title TEXT NOT NULL,
            artist TEXT NOT NULL,
            mood TEXT,
            genre TEXT,
            category TEXT NOT NULL,
            image_url TEXT,
            stream_url TEXT,
            local_audio_path TEXT,
            api_id TEXT,
            is_new INTEGER NOT NULL DEFAULT 0,
            is_custom INTEGER NOT NULL DEFAULT 0,
            is_removed INTEGER NOT NULL DEFAULT 0,
            is_liked INTEGER NOT NULL DEFAULT 0,
            play_count INTEGER NOT NULL DEFAULT 0,
            total_listen_ms INTEGER NOT NULL DEFAULT 0,
            early_skip_count INTEGER NOT NULL DEFAULT 0,
            full_play_count INTEGER NOT NULL DEFAULT 0,
            last_played_at INTEGER,
            created_at INTEGER NOT NULL,
            pending_sync INTEGER NOT NULL DEFAULT 0
          )
        ''');
        await db.execute('''
          CREATE TABLE play_events (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            song_key TEXT NOT NULL,
            day_phase TEXT NOT NULL,
            hour_of_day INTEGER NOT NULL,
            listened_ms INTEGER NOT NULL DEFAULT 0,
            duration_ms INTEGER NOT NULL DEFAULT 0,
            preference REAL,
            automatic INTEGER NOT NULL DEFAULT 0,
            playback_source TEXT NOT NULL DEFAULT 'legacy',
            end_reason TEXT NOT NULL DEFAULT 'legacy',
            was_early_skip INTEGER NOT NULL DEFAULT 0,
            was_repeat INTEGER NOT NULL DEFAULT 0,
            played_at INTEGER NOT NULL
          )
        ''');
        await db.insert('songs', {
          'song_key': 'classic::artist',
          'title': 'Classic',
          'artist': 'Artist',
          'mood': 'Calm',
          'genre': 'Classical',
          'category': 'Happy',
          'created_at': 100,
        });
        await db.insert('play_events', {
          'song_key': 'classic::artist',
          'day_phase': 'night',
          'hour_of_day': 22,
          'listened_ms': 180000,
          'duration_ms': 200000,
          'automatic': 0,
          'playback_source': 'legacy',
          'end_reason': 'legacy',
          'was_early_skip': 0,
          'was_repeat': 0,
          'played_at': 5000,
        });

        await DatabaseHelper.upgradeSchema(db, 5, 6);

        final helper = DatabaseHelper.forTesting(db);
        final active = await helper.getActiveSongs();
        expect(active.map((s) => s.songKey), ['classic::artist']);

        final events = await helper.getRecentPlayEvents();
        expect(events, hasLength(1));
        expect(events.first.songKey, 'classic::artist');
        expect(events.first.sessionId, isNull);

        await helper.upsertSongTransition(
          fromSongKey: 'classic::artist',
          toSongKey: 'next::artist',
          deltaWeight: 1.3,
          nowMs: 10000,
        );
        final transitions =
            await helper.getOutgoingTransitions('classic::artist');
        expect(transitions['next::artist'], closeTo(1.3, 1e-6));

        final cols = await db.rawQuery('PRAGMA table_info(play_events)');
        expect(cols.any((c) => c['name'] == 'session_id'), isTrue);

        final tables = await db.rawQuery(
          "SELECT name FROM sqlite_master WHERE type='table' AND name='song_transitions'",
        );
        expect(tables, hasLength(1));
      } finally {
        await db.close();
      }
    });
  });

  group('SignalScorer', () {
    final scorer = SignalScorer();

    test('outro skip at 90% scores +1.0 while hard skip at 8s scores -1.0', () {
      const outroSkip = ListeningContextEvent(
        songKey: 'a::b',
        dayPhase: 'evening',
        hourOfDay: 19,
        listenedMs: 180000,
        durationMs: 200000,
        automatic: true,
        endReason: PlaybackEndReason.skipped,
        wasEarlySkip: false,
        wasRepeat: false,
        playedAt: 1000,
      );
      const hardSkip = ListeningContextEvent(
        songKey: 'a::b',
        dayPhase: 'evening',
        hourOfDay: 19,
        listenedMs: 8000,
        durationMs: 200000,
        automatic: true,
        endReason: PlaybackEndReason.skipped,
        wasEarlySkip: false,
        wasRepeat: false,
        playedAt: 2000,
      );

      expect(scorer.scoreBaseEvent(outroSkip), closeTo(1.0, 1e-9));
      expect(scorer.scoreBaseEvent(hardSkip), closeTo(-1.0, 1e-9));
    });

    test('manual intent multiplier boosts positive plays by 1.15x', () {
      const manualPlay = ListeningContextEvent(
        songKey: 'a::b',
        dayPhase: 'morning',
        hourOfDay: 8,
        listenedMs: 190000,
        durationMs: 200000,
        automatic: false,
        endReason: PlaybackEndReason.completed,
        wasEarlySkip: false,
        wasRepeat: false,
        playedAt: 1000,
      );
      expect(scorer.scoreBaseEvent(manualPlay), closeTo(1.15, 1e-9));
    });

    test('exponential time decay ranks today full play above 60-day-old play',
        () {
      final now = DateTime(2026, 12, 25, 12).millisecondsSinceEpoch;
      final sixtyDaysAgo = now - const Duration(days: 60).inMilliseconds;

      final todayEvent = ListeningContextEvent(
        songKey: 'today::a',
        dayPhase: 'afternoon',
        hourOfDay: 12,
        listenedMs: 200000,
        durationMs: 200000,
        automatic: true,
        endReason: PlaybackEndReason.completed,
        wasEarlySkip: false,
        wasRepeat: false,
        playedAt: now,
      );
      final oldEvent = ListeningContextEvent(
        songKey: 'old::a',
        dayPhase: 'afternoon',
        hourOfDay: 12,
        listenedMs: 200000,
        durationMs: 200000,
        automatic: true,
        endReason: PlaybackEndReason.completed,
        wasEarlySkip: false,
        wasRepeat: false,
        playedAt: sixtyDaysAgo,
      );

      final todayScore = scorer.scoreDecayedEvent(todayEvent, nowMs: now);
      final oldScore = scorer.scoreDecayedEvent(oldEvent, nowMs: now);
      expect(todayScore, greaterThan(oldScore * 10));
    });
  });

  group('RecommendationEngine integration & ranking', () {
    late Database db;
    late DatabaseHelper helper;
    late int nowMs;
    late RecommendationEngine engine;

    setUp(() async {
      db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
      await DatabaseHelper.createSchema(db);
      helper = DatabaseHelper.forTesting(db);
      nowMs = DateTime(2026, 12, 25, 22).millisecondsSinceEpoch;
      engine = RecommendationEngine(
        db: helper,
        config: const RecommendationConfig(
          tieBreakJitter: 0.0,
          coldStartJitter: 0.0,
        ),
        clockMs: () => nowMs,
        random: math.Random(42),
      );
    });

    tearDown(() async {
      await db.close();
    });

    test('live hard-skipping 2 rock tracks pivots next queue to calm moods',
        () async {
      final rock1 = _makeSong(id: 'r1', artist: 'RockA', mood: 'Energetic', genre: 'Rock');
      final rock2 = _makeSong(id: 'r2', artist: 'RockB', mood: 'Energetic', genre: 'Rock');
      final rock3 = _makeSong(id: 'r3', artist: 'RockC', mood: 'Energetic', genre: 'Rock');
      final calm1 = _makeSong(id: 'c1', artist: 'CalmA', mood: 'Peaceful', genre: 'Ambient');
      final calm2 = _makeSong(id: 'c2', artist: 'CalmB', mood: 'Peaceful', genre: 'LoFi');
      final calm3 = _makeSong(id: 'c3', artist: 'CalmC', mood: 'Peaceful', genre: 'Piano');

      await helper.upsertSongs([rock1, rock2, rock3, calm1, calm2, calm3]);

      // Build long-term history where rock slightly leads calm before the skips.
      for (var i = 0; i < 4; i++) {
        await helper.recordContextEvent(
          ListeningContextEvent(
            songKey: rock3.songKey,
            dayPhase: 'night',
            hourOfDay: 22,
            listenedMs: 200000,
            durationMs: 200000,
            automatic: false,
            endReason: PlaybackEndReason.completed,
            wasEarlySkip: false,
            wasRepeat: false,
            playedAt: nowMs - const Duration(days: 5).inMilliseconds - i * 1000,
          ),
        );
      }
      for (var i = 0; i < 3; i++) {
        await helper.recordContextEvent(
          ListeningContextEvent(
            songKey: calm1.songKey,
            dayPhase: 'night',
            hourOfDay: 22,
            listenedMs: 200000,
            durationMs: 200000,
            automatic: false,
            endReason: PlaybackEndReason.completed,
            wasEarlySkip: false,
            wasRepeat: false,
            playedAt: nowMs - const Duration(days: 5).inMilliseconds - i * 1000,
          ),
        );
      }

      // Before skipping, Energetic/Rock leads.
      final beforeQueue = await engine.getRecommendedQueue(
        dayPhase: 'night',
        limit: 4,
      );
      expect(beforeQueue.first.song.genre, 'Rock');

      // Hard-skip two rock tracks in the active live session.
      await engine.recordPlaybackEvent(
        ListeningContextEvent(
          songKey: rock1.songKey,
          dayPhase: 'night',
          hourOfDay: 22,
          listenedMs: 5000,
          durationMs: 200000,
          automatic: true,
          endReason: PlaybackEndReason.skipped,
          wasEarlySkip: true,
          wasRepeat: false,
          playedAt: nowMs - 20000,
        ),
      );
      await engine.recordPlaybackEvent(
        ListeningContextEvent(
          songKey: rock2.songKey,
          dayPhase: 'night',
          hourOfDay: 22,
          listenedMs: 6000,
          durationMs: 200000,
          automatic: true,
          endReason: PlaybackEndReason.skipped,
          wasEarlySkip: true,
          wasRepeat: false,
          playedAt: nowMs - 10000,
        ),
      );

      final queue = await engine.getRecommendedQueue(
        dayPhase: 'night',
        limit: 4,
      );
      final keys = queue.map((c) => c.song.songKey).toList();
      expect(keys, isNot(contains(rock1.songKey)));
      expect(keys, isNot(contains(rock2.songKey)));
      final rock3Before = beforeQueue
          .firstWhere((c) => c.song.songKey == rock3.songKey)
          .finalScore;
      expect(queue.first.song.mood, 'Peaceful');
      final rock3After = queue
          .firstWhere((c) => c.song.songKey == rock3.songKey)
          .finalScore;
      expect(rock3After, lessThan(rock3Before));
    });

    test('day phase context boosts night songs at night over morning',
        () async {
      final nightSong = _makeSong(
        id: 'night',
        artist: 'Nocturne',
        mood: 'Dreamy',
        genre: 'Ambient',
      );
      final morningSong = _makeSong(
        id: 'morning',
        artist: 'Sunrise',
        mood: 'Bright',
        genre: 'Pop',
      );
      final filler = [
        for (var i = 0; i < 4; i++)
          _makeSong(id: 'f$i', artist: 'Fill$i', mood: 'Neutral', genre: 'Misc'),
      ];
      await helper.upsertSongs([nightSong, morningSong, ...filler]);

      for (var i = 0; i < 4; i++) {
        await helper.recordContextEvent(
          ListeningContextEvent(
            songKey: nightSong.songKey,
            dayPhase: 'night',
            hourOfDay: 23,
            listenedMs: 200000,
            durationMs: 200000,
            automatic: false,
            endReason: PlaybackEndReason.completed,
            wasEarlySkip: false,
            wasRepeat: false,
            playedAt: nowMs - const Duration(days: 1).inMilliseconds - i * 1000,
          ),
        );
        await helper.recordContextEvent(
          ListeningContextEvent(
            songKey: morningSong.songKey,
            dayPhase: 'morning',
            hourOfDay: 8,
            listenedMs: 200000,
            durationMs: 200000,
            automatic: false,
            endReason: PlaybackEndReason.completed,
            wasEarlySkip: false,
            wasRepeat: false,
            playedAt: nowMs - const Duration(days: 1).inMilliseconds - i * 1000,
          ),
        );
      }

      final nightQueue = await engine.getRecommendedQueue(
        dayPhase: 'night',
        limit: 6,
      );
      final morningQueue = await engine.getRecommendedQueue(
        dayPhase: 'morning',
        limit: 6,
      );

      final nightScoreAtNight = nightQueue
          .firstWhere((c) => c.song.songKey == nightSong.songKey)
          .scoreBreakdown['dayPhaseScore']!;
      final nightScoreAtMorning = morningQueue
          .firstWhere((c) => c.song.songKey == nightSong.songKey)
          .scoreBreakdown['dayPhaseScore']!;
      expect(nightScoreAtNight, greaterThan(nightScoreAtMorning));
      expect(nightQueue.first.song.songKey, nightSong.songKey);
      expect(morningQueue.first.song.songKey, morningSong.songKey);
    });

    test('repeatedly playing A -> B boosts B when currentSongKey is A',
        () async {
      final songA = _makeSong(id: 'A', artist: 'ArtistA', mood: 'Warm', genre: 'Pop');
      final songB = _makeSong(id: 'B', artist: 'ArtistB', mood: 'Warm', genre: 'Pop');
      final songC = _makeSong(id: 'C', artist: 'ArtistC', mood: 'Warm', genre: 'Pop');
      final songD = _makeSong(id: 'D', artist: 'ArtistD', mood: 'Warm', genre: 'Pop');
      await helper.upsertSongs([songA, songB, songC, songD]);

      for (var i = 0; i < 6; i++) {
        await helper.recordContextEvent(
          ListeningContextEvent(
            songKey: songD.songKey,
            dayPhase: 'evening',
            hourOfDay: 19,
            listenedMs: 180000,
            durationMs: 200000,
            automatic: true,
            endReason: PlaybackEndReason.completed,
            wasEarlySkip: false,
            wasRepeat: false,
            playedAt: nowMs - const Duration(days: 2).inMilliseconds - i * 1000,
          ),
        );
      }

      // Play A -> B three times inside active sessions.
      for (var i = 0; i < 3; i++) {
        await engine.recordPlaybackEvent(
          ListeningContextEvent(
            songKey: songA.songKey,
            dayPhase: 'evening',
            hourOfDay: 19,
            listenedMs: 200000,
            durationMs: 200000,
            automatic: false,
            endReason: PlaybackEndReason.completed,
            wasEarlySkip: false,
            wasRepeat: false,
            playedAt: nowMs - (3 - i) * 300000,
          ),
        );
        await engine.recordPlaybackEvent(
          ListeningContextEvent(
            songKey: songB.songKey,
            dayPhase: 'evening',
            hourOfDay: 19,
            listenedMs: 190000,
            durationMs: 200000,
            automatic: false,
            endReason: PlaybackEndReason.completed,
            wasEarlySkip: false,
            wasRepeat: false,
            playedAt: nowMs - (3 - i) * 300000 + 200000,
          ),
        );
      }

      final queue = await engine.getRecommendedQueue(
        currentSongKey: songA.songKey,
        dayPhase: 'evening',
        limit: 3,
      );
      final bEntry = queue.firstWhere((c) => c.song.songKey == songB.songKey);
      expect(bEntry.scoreBreakdown['transitionScore'], greaterThan(0.5));
      expect(queue.first.song.songKey, songB.songKey);
    });

    test('MMR prevents Artist X from appearing back-to-back in top 10',
        () async {
      final songs = <Song>[
        for (var i = 0; i < 10; i++)
          _makeSong(
            id: 'x$i',
            artist: 'Artist X',
            mood: 'Chill',
            genre: 'Indie',
            isLiked: true,
            playCount: 1,
          ),
        for (var i = 0; i < 10; i++)
          _makeSong(
            id: 'o$i',
            artist: 'Other $i',
            mood: 'Chill',
            genre: 'Indie',
            isLiked: true,
            playCount: 1,
          ),
      ];
      await helper.upsertSongs(songs);

      // Give Artist X higher history affinity.
      for (var i = 0; i < 10; i++) {
        await helper.recordContextEvent(
          ListeningContextEvent(
            songKey: songs[i].songKey,
            dayPhase: 'afternoon',
            hourOfDay: 14,
            listenedMs: 200000,
            durationMs: 200000,
            automatic: false,
            endReason: PlaybackEndReason.completed,
            wasEarlySkip: false,
            wasRepeat: false,
            playedAt: nowMs - 1000 * (i + 1),
          ),
        );
      }

      final queue = await engine.getRecommendedQueue(
        dayPhase: 'afternoon',
        limit: 10,
      );
      expect(queue, hasLength(10));
      for (var i = 1; i < queue.length; i++) {
        final prev = queue[i - 1].song.artist;
        final curr = queue[i].song.artist;
        if (curr == 'Artist X') {
          expect(prev, isNot('Artist X'));
        }
      }
    });

    test('handles cold start, duration 0, empty tags, removed songs & 3-song fallback',
        () async {
      final s1 = _makeSong(id: '1', mood: '', genre: '', isLiked: true);
      final s2 = _makeSong(id: '2', mood: '', genre: '', isNew: true);
      final s3 = _makeSong(
        id: '3',
        mood: 'Calm',
        genre: 'Ambient',
        lastPlayedAt: nowMs - 1000,
      );
      final removed = _makeSong(id: 'rem', isRemoved: true);

      await helper.upsertSongs([s1, s2, s3, removed]);

      // 0 play events (cold start) + removed exclusion + tiny 3-song library.
      final queue = await engine.getRecommendedQueue(
        currentSongKey: s1.songKey,
        dayPhase: 'morning',
        limit: 15,
      );
      expect(queue, isNotEmpty);
      expect(queue.any((c) => c.song.songKey == removed.songKey), isFalse);
      expect(queue.any((c) => c.song.songKey == s1.songKey), isFalse);

      // Legacy duration_ms = 0 event should score cleanly without NaN.
      await engine.recordPlaybackEvent(
        ListeningContextEvent(
          songKey: s2.songKey,
          dayPhase: 'morning',
          hourOfDay: 9,
          listenedMs: 0,
          durationMs: 0,
          preference: 0.9,
          automatic: false,
          endReason: PlaybackEndReason.legacy,
          wasEarlySkip: false,
          wasRepeat: false,
          playedAt: nowMs,
        ),
      );
      final afterLegacy = await engine.getRecommendedQueue(
        dayPhase: 'morning',
        limit: 3,
      );
      expect(afterLegacy, isNotEmpty);
      for (final item in afterLegacy) {
        expect(item.finalScore.isFinite, isTrue);
      }
    });

    test('ranks 2,000 synthetic songs in under 50ms', () async {
      final rng = math.Random(123);
      const moods = ['Calm', 'Energetic', 'Happy', 'Lonely', 'Focus', 'Warm'];
      const genres = ['Pop', 'Rock', 'Jazz', 'Classical', 'LoFi', 'Indie', 'Synth'];
      const cats = ['Happy', 'Lonely', 'Enjoyment'];

      final catalog = List<Song>.generate(2000, (i) {
        return Song(
          songKey: 'bench_$i::artist_${i % 250}',
          title: 'Track $i',
          artist: 'Artist ${i % 250}',
          mood: moods[rng.nextInt(moods.length)],
          genre: genres[rng.nextInt(genres.length)],
          category: cats[rng.nextInt(cats.length)],
          isLiked: i % 11 == 0,
          isNew: i % 19 == 0,
          playCount: rng.nextInt(15),
          createdAt: 1000 + i,
        );
      });

      final events = List<ListeningContextEvent>.generate(400, (i) {
        final song = catalog[i % 200];
        return ListeningContextEvent(
          songKey: song.songKey,
          dayPhase: i.isEven ? 'night' : 'morning',
          hourOfDay: i.isEven ? 22 : 9,
          listenedMs: i % 5 == 0 ? 7000 : 190000,
          durationMs: 200000,
          automatic: i.isOdd,
          endReason:
              i % 5 == 0 ? PlaybackEndReason.skipped : PlaybackEndReason.completed,
          wasEarlySkip: i % 5 == 0,
          wasRepeat: i % 13 == 0,
          playedAt: nowMs - i * 3600000,
        );
      });

      // Warm catalog/profile caches (mirrors real app runtime caching).
      final warm = await engine.getRecommendedQueue(
        currentSongKey: catalog.first.songKey,
        dayPhase: 'night',
        limit: 15,
        songsOverride: catalog,
        eventsOverride: events,
        transitionsOverride: {catalog[5].songKey: 2.5},
      );
      expect(warm, hasLength(15));

      final sw = Stopwatch()..start();
      final result = await engine.getRecommendedQueue(
        currentSongKey: catalog.first.songKey,
        dayPhase: 'night',
        limit: 15,
        transitionsOverride: {catalog[5].songKey: 2.5},
      );
      sw.stop();

      expect(result, hasLength(15));
      expect(sw.elapsedMilliseconds, lessThan(50));
    });
  });
}
