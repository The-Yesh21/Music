import 'dart:math' as math;

import 'package:echotube_flutter/data/database_helper.dart';
import 'package:echotube_flutter/models/song.dart';
import 'package:echotube_flutter/recommendation/discovery_shelf_service.dart';
import 'package:echotube_flutter/recommendation/metadata_enricher.dart';
import 'package:echotube_flutter/recommendation/recommendation_analytics.dart';
import 'package:echotube_flutter/recommendation/recommendation_config.dart';
import 'package:echotube_flutter/recommendation/recommendation_engine.dart';
import 'package:echotube_flutter/recommendation/signal_scorer.dart';
import 'package:echotube_flutter/recommendation/vector_engine.dart';
import 'package:echotube_flutter/ui/screens/recommendation_debug_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Song _song({
  required String id,
  String artist = 'Artist A',
  String mood = 'Calm',
  String genre = 'Indie',
  String category = 'Happy',
  bool isLiked = false,
  bool isNew = false,
  bool isRemoved = false,
  int playCount = 0,
  int earlySkipCount = 0,
  int fullPlayCount = 0,
  int? lastPlayedAt,
}) {
  return Song(
    songKey: 's_$id::${artist.toLowerCase()}',
    title: 'Track $id',
    artist: artist,
    mood: mood,
    genre: genre,
    category: category,
    isLiked: isLiked,
    isNew: isNew,
    isRemoved: isRemoved,
    playCount: playCount,
    earlySkipCount: earlySkipCount,
    fullPlayCount: fullPlayCount,
    lastPlayedAt: lastPlayedAt,
    createdAt: 1000,
  );
}

void main() {
  sqfliteFfiInit();

  group('MetadataEnricher fallback', () {
    test('inherits artist majority at 0.65x and category majority at 0.35x without mutating DB',
        () async {
      final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
      try {
        await DatabaseHelper.createSchema(db);
        final helper = DatabaseHelper.forTesting(db);

        final labeled1 = _song(id: '1', artist: 'Nova', mood: 'Dreamy', genre: 'Synthwave', category: 'Lonely');
        final labeled2 = _song(id: '2', artist: 'Nova', mood: 'Dreamy', genre: 'Synthwave', category: 'Lonely');
        final missingArtistMatch = _song(id: '3', artist: 'Nova', mood: '', genre: '', category: 'Happy');
        final missingCategoryOnly = _song(id: '4', artist: 'Mystery', mood: '', genre: '', category: 'Lonely');

        final catalog = [labeled1, labeled2, missingArtistMatch, missingCategoryOnly];
        await helper.upsertSongs(catalog);

        final enricher = MetadataEnricher.fromCatalog(catalog);
        final fromArtist = enricher.resolve(missingArtistMatch);
        expect(fromArtist.moods.single.value, 'dreamy');
        expect(fromArtist.moods.single.source, MetadataInferenceSource.artistMajority);
        expect(fromArtist.moods.single.weightScale, closeTo(0.65, 1e-9));
        expect(fromArtist.genres.single.value, 'synthwave');
        expect(fromArtist.genres.single.weightScale, closeTo(0.65, 1e-9));
        expect(fromArtist.formatMoodSummary(), '~dreamy');

        final fromCategory = enricher.resolve(missingCategoryOnly);
        expect(fromCategory.moods.single.source, MetadataInferenceSource.categoryMajority);
        expect(fromCategory.moods.single.weightScale, closeTo(0.35, 1e-9));

        final engine = VectorEngine();
        final vectors = engine.buildCatalogVectors(catalog, enricher: enricher);
        expect(vectors[missingArtistMatch.songKey]!.values.containsKey('mood:dreamy'), isTrue);
        expect(vectors[missingArtistMatch.songKey]!.values.containsKey('genre:synthwave'), isTrue);

        // Verify SQLite row remains untouched (empty mood & genre).
        final stored = await helper.getActiveSongs();
        final storedMissing = stored.firstWhere((s) => s.songKey == missingArtistMatch.songKey);
        expect(storedMissing.mood, isEmpty);
        expect(storedMissing.genre, isEmpty);
      } finally {
        await db.close();
      }
    });
  });

  group('DiscoveryShelfService', () {
    test('builds TimeOfDayMix, BecauseYouPlayed, and HiddenGems excluding removed songs',
        () {
      final nowMs = DateTime(2026, 12, 25, 22).millisecondsSinceEpoch;
      final nightSong = _song(id: 'n1', artist: 'Luna', mood: 'Dreamy', genre: 'Ambient', fullPlayCount: 3);
      final nightFlow = _song(id: 'n2', artist: 'Sol', mood: 'Dreamy', genre: 'Ambient', playCount: 1);
      final gemSong = _song(
        id: 'gem',
        artist: 'Luna',
        mood: 'Dreamy',
        genre: 'Ambient',
        isLiked: true,
        playCount: 1,
        fullPlayCount: 2,
        lastPlayedAt: nowMs - const Duration(days: 30).inMilliseconds,
      );
      final skippedBad = _song(
        id: 'bad',
        artist: 'Luna',
        mood: 'Dreamy',
        genre: 'Ambient',
        playCount: 1,
        earlySkipCount: 4,
        fullPlayCount: 1,
      );
      final morningSong = _song(id: 'm1', artist: 'Rooster', mood: 'Energetic', genre: 'Pop', playCount: 3);
      final removedSong = _song(id: 'rem', artist: 'Luna', mood: 'Dreamy', genre: 'Ambient', isRemoved: true);

      final catalog = [nightSong, nightFlow, gemSong, skippedBad, morningSong, removedSong];
      final events = [
        for (var i = 0; i < 4; i++)
          ListeningContextEvent(
            songKey: nightSong.songKey,
            dayPhase: 'night',
            hourOfDay: 22,
            listenedMs: 195000,
            durationMs: 200000,
            automatic: false,
            endReason: PlaybackEndReason.completed,
            wasEarlySkip: false,
            wasRepeat: false,
            playedAt: nowMs - const Duration(days: 1).inMilliseconds - i * 1000,
          ),
      ];

      final active = catalog.where((s) => !s.isRemoved).toList();
      final enricher = MetadataEnricher.fromCatalog(active);
      final vecEngine = VectorEngine();
      final vectors = vecEngine.buildCatalogVectors(active, enricher: enricher);
      final signals = SignalScorer().buildProfile(
        activeSongs: active,
        events: events,
        nowMs: nowMs,
      );
      final uLong = vecEngine.computeLongTermProfile(
        catalogVectors: vectors,
        songAffinity: signals.songAffinity,
      );
      final shelfService = DiscoveryShelfService();

      final timeMix = shelfService.buildTimeOfDayMix(
        activeSongs: catalog,
        vectors: vectors,
        signals: signals,
        uLong: uLong,
        dayPhase: 'night',
        enricher: enricher,
      );
      expect(timeMix, isNotNull);
      expect(timeMix!.title, 'Your Night Vibe');
      expect(timeMix.songs.first.song.mood, 'Dreamy');
      expect(timeMix.songs.any((c) => c.song.songKey == removedSong.songKey), isFalse);

      final because = shelfService.buildBecauseYouPlayed(
        anchorSong: nightSong,
        activeSongs: catalog,
        vectors: vectors,
        uLong: uLong,
        outgoingTransitions: {nightFlow.songKey: 3.0},
        dayPhase: 'night',
        enricher: enricher,
      );
      expect(because, isNotNull);
      expect(because!.songs.any((c) => c.song.songKey == nightSong.songKey), isFalse);
      expect(because.songs.any((c) => c.song.songKey == removedSong.songKey), isFalse);
      expect(because.songs.first.song.songKey, nightFlow.songKey);
      expect(because.songs.first.explanation, contains('Flows well after'));

      final gems = shelfService.buildHiddenGems(
        activeSongs: catalog,
        vectors: vectors,
        uLong: uLong,
        dayPhase: 'night',
        nowMs: nowMs,
        enricher: enricher,
      );
      expect(gems, isNotNull);
      expect(gems!.songs.any((c) => c.song.songKey == gemSong.songKey), isTrue);
      expect(gems.songs.any((c) => c.song.songKey == skippedBad.songKey), isFalse);
      expect(gems.songs.any((c) => c.song.songKey == removedSong.songKey), isFalse);
    });
  });

  group('Not Feeling This pivot & Smart Autoplay refill', () {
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
        config: const RecommendationConfig(tieBreakJitter: 0.0, coldStartJitter: 0.0),
        clockMs: () => nowMs,
        random: math.Random(7),
      );
    });

    tearDown(() async {
      await db.close();
    });

    test('handleNotFeelingThis pivots away from rock and excludes skipped track',
        () async {
      final rock1 = _song(id: 'r1', artist: 'RockA', mood: 'Energetic', genre: 'Rock');
      final rock2 = _song(id: 'r2', artist: 'RockB', mood: 'Energetic', genre: 'Rock');
      final calm1 = _song(id: 'c1', artist: 'CalmA', mood: 'Peaceful', genre: 'Ambient');
      final calm2 = _song(id: 'c2', artist: 'CalmB', mood: 'Peaceful', genre: 'LoFi');
      await helper.upsertSongs([rock1, rock2, calm1, calm2]);

      for (var i = 0; i < 3; i++) {
        await helper.recordContextEvent(
          ListeningContextEvent(
            songKey: rock2.songKey,
            dayPhase: 'night',
            hourOfDay: 22,
            listenedMs: 200000,
            durationMs: 200000,
            automatic: false,
            endReason: PlaybackEndReason.completed,
            wasEarlySkip: false,
            wasRepeat: false,
            playedAt: nowMs - const Duration(days: 2).inMilliseconds - i * 1000,
          ),
        );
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
            playedAt: nowMs - const Duration(days: 2).inMilliseconds - i * 1000,
          ),
        );
      }

      final nextQueue = await engine.handleNotFeelingThis(
        rock1.songKey,
        dayPhase: 'night',
        limit: 5,
      );
      expect(nextQueue.any((c) => c.song.songKey == rock1.songKey), isFalse);
      expect(nextQueue.first.song.mood, 'Peaceful');

      final savedEvents = await helper.getRecentPlayEvents();
      expect(
        savedEvents.any(
          (e) =>
              e.songKey == rock1.songKey &&
              e.endReason == PlaybackEndReason.notFeelingThis &&
              e.wasEarlySkip,
        ),
        isTrue,
      );
    });

    test('refillAutoplayQueueIfNeeded only triggers at <= 2 remaining and deduplicates',
        () async {
      final songs = [
        for (var i = 0; i < 8; i++)
          _song(id: '$i', artist: 'Art$i', mood: 'Calm', genre: 'Ambient'),
      ];
      await helper.upsertSongs(songs);

      final existingKeys = {songs[0].songKey, songs[1].songKey, songs[2].songKey};

      final skipped = await engine.refillAutoplayQueueIfNeeded(
        autoplayEnabled: true,
        remainingQueueLength: 3,
        lastQueuedKey: songs[2].songKey,
        dayPhase: 'night',
        currentQueueKeys: existingKeys,
      );
      expect(skipped, isEmpty);

      final refilled = await engine.refillAutoplayQueueIfNeeded(
        autoplayEnabled: true,
        remainingQueueLength: 2,
        lastQueuedKey: songs[2].songKey,
        dayPhase: 'night',
        currentQueueKeys: existingKeys,
        batchSize: 5,
      );
      expect(refilled, isNotEmpty);
      expect(
        refilled.every((c) => !existingKeys.contains(c.song.songKey)),
        isTrue,
      );
    });
  });

  group('RecommendationAnalytics', () {
    const analytics = RecommendationAnalytics();

    test('handles 0 events safely without NaN', () {
      final metrics = analytics.compute(
        events: const [],
        activeSongs: const [],
        nowMs: DateTime(2026, 12, 25).millisecondsSinceEpoch,
      );
      expect(metrics.totalPlays, 0);
      expect(metrics.earlySkipRate, 0.0);
      expect(metrics.completionRate, 0.0);
      expect(metrics.earlySkipRateDelta.isNaN, isFalse);
      expect(metrics.artistDiversityRatio.isNaN, isFalse);
    });

    test('computes rolling 7-day rates and trend delta accurately', () {
      final nowMs = DateTime(2026, 12, 25, 12).millisecondsSinceEpoch;
      final s1 = _song(id: '1', artist: 'Alpha');
      final s2 = _song(id: '2', artist: 'Beta');
      final events = [
        // Current 7 days: 4 plays, 1 early skip (auto), 2 completions, 2 artists
        ListeningContextEvent(
          songKey: s1.songKey,
          dayPhase: 'afternoon',
          hourOfDay: 12,
          listenedMs: 190000,
          durationMs: 200000,
          automatic: true,
          endReason: PlaybackEndReason.completed,
          wasEarlySkip: false,
          wasRepeat: false,
          playedAt: nowMs - const Duration(days: 1).inMilliseconds,
        ),
        ListeningContextEvent(
          songKey: s2.songKey,
          dayPhase: 'afternoon',
          hourOfDay: 12,
          listenedMs: 180000,
          durationMs: 200000,
          automatic: false,
          endReason: PlaybackEndReason.skipped,
          wasEarlySkip: false,
          wasRepeat: false,
          playedAt: nowMs - const Duration(days: 2).inMilliseconds,
        ),
        ListeningContextEvent(
          songKey: s1.songKey,
          dayPhase: 'afternoon',
          hourOfDay: 12,
          listenedMs: 10000,
          durationMs: 200000,
          automatic: true,
          endReason: PlaybackEndReason.skipped,
          wasEarlySkip: true,
          wasRepeat: false,
          playedAt: nowMs - const Duration(days: 3).inMilliseconds,
        ),
        ListeningContextEvent(
          songKey: s2.songKey,
          dayPhase: 'afternoon',
          hourOfDay: 12,
          listenedMs: 100000,
          durationMs: 200000,
          automatic: false,
          endReason: PlaybackEndReason.skipped,
          wasEarlySkip: false,
          wasRepeat: false,
          playedAt: nowMs - const Duration(days: 4).inMilliseconds,
        ),
        // Prior 7 days (days 8-14): 2 plays, 1 early skip (0.50)
        ListeningContextEvent(
          songKey: s1.songKey,
          dayPhase: 'afternoon',
          hourOfDay: 12,
          listenedMs: 5000,
          durationMs: 200000,
          automatic: true,
          endReason: PlaybackEndReason.skipped,
          wasEarlySkip: true,
          wasRepeat: false,
          playedAt: nowMs - const Duration(days: 9).inMilliseconds,
        ),
        ListeningContextEvent(
          songKey: s2.songKey,
          dayPhase: 'afternoon',
          hourOfDay: 12,
          listenedMs: 200000,
          durationMs: 200000,
          automatic: false,
          endReason: PlaybackEndReason.completed,
          wasEarlySkip: false,
          wasRepeat: false,
          playedAt: nowMs - const Duration(days: 10).inMilliseconds,
        ),
      ];

      final m = analytics.compute(
        events: events,
        activeSongs: [s1, s2],
        nowMs: nowMs,
      );
      expect(m.totalPlays, 4);
      expect(m.earlySkipRate, closeTo(0.25, 1e-9));
      expect(m.priorEarlySkipRate, closeTo(0.50, 1e-9));
      expect(m.earlySkipRateDelta, closeTo(-0.25, 1e-9));
      expect(m.automaticEarlySkipRate, closeTo(0.50, 1e-9));
      expect(m.completionRate, closeTo(0.50, 1e-9));
      expect(m.uniqueArtistsPlayed, 2);
      expect(m.artistDiversityRatio, closeTo(0.50, 1e-9));
    });
  });

  group('RecommendationDebugScreen widget', () {
    testWidgets('renders metrics, sliders, and updates scores on slider drag',
        (tester) async {
      final songs = [
        _song(id: '1', artist: 'Alpha', mood: 'Calm', genre: 'LoFi', isLiked: true),
        _song(id: '2', artist: 'Beta', mood: 'Energetic', genre: 'Pop', isNew: true),
        _song(id: '3', artist: 'Gamma', mood: '', genre: ''),
      ];
      final engine = RecommendationEngine(
        db: DatabaseHelper.instance,
        config: const RecommendationConfig(tieBreakJitter: 0.0, coldStartJitter: 0.0),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: RecommendationDebugScreen(
            engine: engine,
            dayPhase: 'night',
            songsOverride: songs,
            eventsOverride: const <ListeningContextEvent>[],
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('7-Day Recommendation Health'), findsOneWidget);
      expect(find.text('Live Weight Tuning'), findsOneWidget);

      final slider = find.descendant(
        of: find.byKey(const ValueKey('slider-likedBoost')),
        matching: find.byType(Slider),
      );
      await tester.ensureVisible(slider);
      await tester.pumpAndSettle();

      await tester.drag(slider, const Offset(120, 0));
      await tester.pumpAndSettle();

      expect(engine.config.likedScoreBoost, greaterThan(0.08));

      await tester.scrollUntilVisible(
        find.textContaining('Top 3 Scored Queue'),
        200,
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Top 3 Scored Queue'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
