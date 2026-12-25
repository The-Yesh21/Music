import 'dart:math' as math;

import '../data/database_helper.dart';
import '../models/song.dart';
import 'discovery_shelf_service.dart';
import 'metadata_enricher.dart';
import 'models/recommendation_models.dart';
import 'recommendation_analytics.dart';
import 'recommendation_config.dart';
import 'session_tracker.dart';
import 'signal_scorer.dart';
import 'vector_engine.dart';

/// 3-stage offline hybrid recommendation engine with Phase 2 metadata fallback,
/// discovery shelves, live "Not Feeling This" pivots, smart autoplay refill,
/// rolling 7-day analytics, and a live-tunable debug snapshot.
class RecommendationEngine {
  RecommendationEngine({
    required this.db,
    RecommendationConfig config = RecommendationConfig.defaults,
    SessionTracker? sessionTracker,
    this.audioFeatureProvider = const NoOpAudioFeatureProvider(),
    int Function()? clockMs,
    math.Random? random,
  })  : _config = config,
        _signalScorer = SignalScorer(config: config),
        _vectorEngine = VectorEngine(
          config: config,
          audioFeatureProvider: audioFeatureProvider,
        ),
        _shelfService = DiscoveryShelfService(config: config),
        _analytics = const RecommendationAnalytics(),
        sessionTracker = sessionTracker ?? SessionTracker(config: config),
        _clockMs = clockMs ?? (() => DateTime.now().millisecondsSinceEpoch),
        _random = random ?? math.Random();

  final DatabaseHelper db;
  final AudioFeatureProvider audioFeatureProvider;
  final RecommendationAnalytics _analytics;
  final SessionTracker sessionTracker;
  final int Function() _clockMs;
  final math.Random _random;

  RecommendationConfig _config;
  SignalScorer _signalScorer;
  VectorEngine _vectorEngine;
  DiscoveryShelfService _shelfService;

  /// Active tunable configuration.
  RecommendationConfig get config => _config;

  List<Song>? _cachedSongs;
  List<ListeningContextEvent>? _cachedEvents;
  MetadataEnricher? _cachedEnricher;
  Map<String, SparseVector>? _cachedVectors;
  Map<String, String> _primaryArtistCache = const {};
  SignalProfile? _cachedSignals;
  SparseVector _cachedLongProfile = SparseVector.empty;
  bool _catalogDirty = true;
  bool _longProfileDirty = true;

  /// Applies a live-tuned [RecommendationConfig] (used by Debug Inspector).
  void updateConfig(RecommendationConfig next) {
    final vectorsNeedRebuild =
        next.artistFeatureWeight != _config.artistFeatureWeight ||
        next.moodFeatureWeight != _config.moodFeatureWeight ||
        next.genreFeatureWeight != _config.genreFeatureWeight ||
        next.categoryFeatureWeight != _config.categoryFeatureWeight ||
        next.artistInferredWeightScale != _config.artistInferredWeightScale ||
        next.categoryInferredWeightScale != _config.categoryInferredWeightScale ||
        next.idfStrength != _config.idfStrength;
    _config = next;
    _signalScorer = SignalScorer(config: next);
    _vectorEngine = VectorEngine(
      config: next,
      audioFeatureProvider: audioFeatureProvider,
    );
    _shelfService = DiscoveryShelfService(config: next);
    if (vectorsNeedRebuild) {
      _catalogDirty = true;
    }
    _longProfileDirty = true;
  }

  /// Restores default recommendation weights and rebuilds derived profiles.
  void resetConfig() => updateConfig(RecommendationConfig.defaults);

  /// Clears live session memory (`uSession` and hard-skip list).
  void resetSessionMemory() {
    sessionTracker.reset();
  }

  /// Invalidates cached song vectors, enricher, and primary artist lookup
  /// (call after songs are added, edited, removed, or synced).
  void invalidateCatalogCache() {
    _catalogDirty = true;
    _longProfileDirty = true;
  }

  /// Marks `uLong` and signal aggregates dirty without dropping song vectors.
  void invalidateProfileCache() {
    _longProfileDirty = true;
  }

  /// Persists a playback event with active `session_id`, updates in-memory
  /// session state (`uSession`, hard-skip set), updates `song_transitions`,
  /// and marks `uLong` dirty.
  Future<ListeningContextEvent> recordPlaybackEvent(
    ListeningContextEvent event, {
    int listenedMs = 0,
    bool updateSongAggregates = true,
    bool isEarlySkip = false,
    bool isFullPlay = false,
  }) async {
    final nowMs = event.playedAt > 0 ? event.playedAt : _clockMs();
    final signalScore = _signalScorer.scoreBaseEvent(event);

    final sessionId = await sessionTracker.recordInteraction(
      db: db,
      songKey: event.songKey,
      signalScore: signalScore,
      automatic: event.automatic,
      listenedMs: event.listenedMs,
      durationMs: event.durationMs,
      endReason: event.endReason,
      nowMs: nowMs,
    );

    final enriched = ListeningContextEvent(
      id: event.id,
      durationMs: event.durationMs,
      preference: event.preference,
      automatic: event.automatic,
      source: event.source,
      endReason: event.endReason,
      sessionId: sessionId,
      songKey: event.songKey,
      dayPhase: event.dayPhase,
      hourOfDay: event.hourOfDay,
      listenedMs: event.listenedMs,
      wasEarlySkip: event.wasEarlySkip,
      wasRepeat: event.wasRepeat,
      playedAt: nowMs,
    );

    if (updateSongAggregates) {
      await db.recordListenOutcome(
        event.songKey,
        listenedMs: listenedMs > 0 ? listenedMs : event.listenedMs,
        isEarlySkip: isEarlySkip,
        isFullPlay: isFullPlay,
        event: enriched,
        sessionId: sessionId,
      );
    } else {
      await db.recordContextEvent(enriched, sessionId: sessionId);
    }

    _longProfileDirty = true;
    return enriched;
  }

  /// Logs an explicit "Not Feeling This" negative signal (`-1.2` weight,
  /// `-0.55` Rocchio vector subtraction), adds [songKey] to
  /// `sessionHardSkippedKeys`, and returns the regenerated upcoming queue.
  Future<List<ScoredCandidate>> handleNotFeelingThis(
    String songKey, {
    required String dayPhase,
    int limit = 15,
    Set<String> excludeSongKeys = const {},
    int listenedMs = 0,
    int durationMs = 0,
    List<Song>? songsOverride,
    List<ListeningContextEvent>? eventsOverride,
  }) async {
    final nowMs = _clockMs();
    final nowDt = DateTime.fromMillisecondsSinceEpoch(nowMs);
    final sessionId = await sessionTracker.recordInteraction(
      db: db,
      songKey: songKey,
      signalScore: _config.notFeelingThisSignalScore,
      automatic: false,
      listenedMs: listenedMs,
      durationMs: durationMs,
      endReason: PlaybackEndReason.notFeelingThis,
      nowMs: nowMs,
      forceHardSkip: true,
      penaltyWeight: _config.notFeelingThisPenaltyWeight,
    );

    final event = ListeningContextEvent(
      songKey: songKey,
      dayPhase: dayPhase,
      hourOfDay: nowDt.hour,
      listenedMs: listenedMs,
      durationMs: durationMs,
      automatic: false,
      source: PlaybackSource.recommendation,
      endReason: PlaybackEndReason.notFeelingThis,
      sessionId: sessionId,
      wasEarlySkip: true,
      wasRepeat: false,
      playedAt: nowMs,
    );
    await db.recordListenOutcome(
      songKey,
      listenedMs: listenedMs,
      isEarlySkip: true,
      isFullPlay: false,
      event: event,
      sessionId: sessionId,
    );
    _longProfileDirty = true;

    return getRecommendedQueue(
      currentSongKey: songKey,
      dayPhase: dayPhase,
      limit: limit,
      excludeSongKeys: {...excludeSongKeys, songKey},
      songsOverride: songsOverride,
      eventsOverride: eventsOverride,
    );
  }

  /// Smart Autoplay / Endless Radio refill helper. Returns up to [batchSize]
  /// new recommended songs when [remainingQueueLength] `<= threshold`, or an
  /// empty list if no refill is needed.
  Future<List<ScoredCandidate>> refillAutoplayQueueIfNeeded({
    required bool autoplayEnabled,
    required int remainingQueueLength,
    required String? lastQueuedKey,
    required String dayPhase,
    required Set<String> currentQueueKeys,
    int threshold = 2,
    int batchSize = 10,
    List<Song>? songsOverride,
    List<ListeningContextEvent>? eventsOverride,
  }) async {
    if (!autoplayEnabled || remainingQueueLength > threshold) {
      return const [];
    }
    final next = await getRecommendedQueue(
      currentSongKey: lastQueuedKey,
      dayPhase: dayPhase,
      limit: batchSize,
      excludeSongKeys: currentQueueKeys,
      songsOverride: songsOverride,
      eventsOverride: eventsOverride,
    );
    return next
        .where((c) => !currentQueueKeys.contains(c.song.songKey))
        .toList();
  }

  Future<void> _ensureCachesLoaded({
    required int nowMs,
    List<Song>? songsOverride,
    List<ListeningContextEvent>? eventsOverride,
  }) async {
    if (_catalogDirty || _cachedSongs == null || songsOverride != null) {
      final songs = songsOverride ?? await db.getActiveSongs();
      final active = songs.where((s) => !s.isRemoved).toList();
      final enricher = MetadataEnricher.fromCatalog(
        active,
        artistWeightScale: _config.artistInferredWeightScale,
        categoryWeightScale: _config.categoryInferredWeightScale,
        audioFeatureProvider: audioFeatureProvider,
      );
      _cachedSongs = active;
      _cachedEnricher = enricher;
      _cachedVectors = _vectorEngine.buildCatalogVectors(
        active,
        enricher: enricher,
      );
      _primaryArtistCache = {
        for (final song in active)
          song.songKey: VectorEngine.primaryArtist(song),
      };
      _catalogDirty = false;
      _longProfileDirty = true;
    }

    if (_longProfileDirty || _cachedSignals == null || eventsOverride != null) {
      final songs = _cachedSongs!;
      final events = eventsOverride ?? await db.getRecentPlayEvents(limit: 2000);
      final signals = _signalScorer.buildProfile(
        activeSongs: songs,
        events: events,
        nowMs: nowMs,
      );
      _cachedEvents = events;
      _cachedSignals = signals;
      _cachedLongProfile = _vectorEngine.computeLongTermProfile(
        catalogVectors: _cachedVectors!,
        songAffinity: signals.songAffinity,
      );
      _longProfileDirty = false;
    }
  }

  /// Runs the full 3-stage hybrid recommendation pipeline and returns up to
  /// [limit] diversity-ranked candidates.
  Future<List<ScoredCandidate>> getRecommendedQueue({
    String? currentSongKey,
    required String dayPhase,
    int limit = 15,
    Set<String> excludeSongKeys = const {},
    List<Song>? songsOverride,
    List<ListeningContextEvent>? eventsOverride,
    Map<String, double>? transitionsOverride,
  }) async {
    if (limit <= 0) return const [];
    final nowMs = _clockMs();
    await _ensureCachesLoaded(
      nowMs: nowMs,
      songsOverride: songsOverride,
      eventsOverride: eventsOverride,
    );

    final activeSongs = _cachedSongs ?? const [];
    if (activeSongs.isEmpty) return const [];
    final vectors = _cachedVectors ?? const {};
    final signals = _cachedSignals ?? SignalProfile.empty;

    final outgoingTransitions = transitionsOverride ??
        (currentSongKey != null && currentSongKey.isNotEmpty
            ? await db.getOutgoingTransitions(currentSongKey, limit: 50)
            : const <String, double>{});

    final anchorTitle = currentSongKey == null
        ? null
        : activeSongs
            .where((s) => s.songKey == currentSongKey)
            .firstOrNull
            ?.title;

    return _rankWithState(
      activeSongs: activeSongs,
      vectors: vectors,
      enricher: _cachedEnricher,
      signals: signals,
      uLong: _cachedLongProfile,
      outgoingTransitions: outgoingTransitions,
      currentSongKey: currentSongKey,
      anchorTitle: anchorTitle,
      dayPhase: dayPhase,
      limit: limit,
      excludeSongKeys: excludeSongKeys,
      nowMs: nowMs,
    );
  }

  /// Generates all Spotify-style discovery shelves asynchronously from the
  /// cached catalog vectors and SQLite history/transitions.
  Future<List<DiscoveryShelf>> getDiscoveryShelves({
    required String dayPhase,
    List<Song>? songsOverride,
    List<ListeningContextEvent>? eventsOverride,
    Map<String, Map<String, double>>? transitionsByKeyOverride,
  }) async {
    final nowMs = _clockMs();
    await _ensureCachesLoaded(
      nowMs: nowMs,
      songsOverride: songsOverride,
      eventsOverride: eventsOverride,
    );
    final activeSongs = _cachedSongs ?? const [];
    if (activeSongs.isEmpty) return const [];
    final events = _cachedEvents ?? const [];

    final anchor = _shelfService.pickAnchorSong(
      activeSongs: activeSongs,
      events: events,
      nowMs: nowMs,
    );
    final transMap = transitionsByKeyOverride ?? <String, Map<String, double>>{};
    if (transitionsByKeyOverride == null && anchor != null) {
      transMap[anchor.songKey] =
          await db.getOutgoingTransitions(anchor.songKey, limit: 50);
    }

    return _shelfService.buildAllShelves(
      activeSongs: activeSongs,
      vectors: _cachedVectors ?? const {},
      signals: _cachedSignals ?? SignalProfile.empty,
      uLong: _cachedLongProfile,
      events: events,
      outgoingTransitionsByKey: transMap,
      dayPhase: dayPhase,
      nowMs: nowMs,
      enricher: _cachedEnricher,
    );
  }

  /// Synchronous shelf generator for UI updates without extra SQLite reads.
  List<DiscoveryShelf> buildDiscoveryShelvesSync({
    required List<Song> songs,
    required List<ListeningContextEvent> events,
    required String dayPhase,
    Map<String, Map<String, double>> outgoingTransitionsByKey = const {},
  }) {
    final active = songs.where((s) => !s.isRemoved).toList();
    if (active.isEmpty) return const [];
    final nowMs = _clockMs();
    final enricher = MetadataEnricher.fromCatalog(
      active,
      artistWeightScale: _config.artistInferredWeightScale,
      categoryWeightScale: _config.categoryInferredWeightScale,
      audioFeatureProvider: audioFeatureProvider,
    );
    final vectors = _vectorEngine.buildCatalogVectors(
      active,
      enricher: enricher,
    );
    final signals = _signalScorer.buildProfile(
      activeSongs: active,
      events: events,
      nowMs: nowMs,
    );
    final uLong = _vectorEngine.computeLongTermProfile(
      catalogVectors: vectors,
      songAffinity: signals.songAffinity,
    );
    return _shelfService.buildAllShelves(
      activeSongs: active,
      vectors: vectors,
      signals: signals,
      uLong: uLong,
      events: events,
      outgoingTransitionsByKey: outgoingTransitionsByKey,
      dayPhase: dayPhase,
      nowMs: nowMs,
      enricher: enricher,
    );
  }

  /// Computes rolling 7-day recommendation health metrics from `play_events`.
  Future<RecommendationHealthMetrics> getHealthMetrics({
    List<Song>? songsOverride,
    List<ListeningContextEvent>? eventsOverride,
  }) async {
    final nowMs = _clockMs();
    await _ensureCachesLoaded(
      nowMs: nowMs,
      songsOverride: songsOverride,
      eventsOverride: eventsOverride,
    );
    return _analytics.compute(
      events: _cachedEvents ?? const [],
      activeSongs: _cachedSongs ?? const [],
      nowMs: nowMs,
    );
  }

  /// Returns a complete snapshot for the hidden "Why This Song?" Debug Inspector.
  Future<RecommendationDebugSnapshot> getDebugSnapshot({
    String? currentSongKey,
    required String dayPhase,
    int limit = 15,
    List<Song>? songsOverride,
    List<ListeningContextEvent>? eventsOverride,
    Map<String, double>? transitionsOverride,
  }) async {
    final nowMs = _clockMs();
    await _ensureCachesLoaded(
      nowMs: nowMs,
      songsOverride: songsOverride,
      eventsOverride: eventsOverride,
    );
    final activeSongs = _cachedSongs ?? const [];
    final vectors = _cachedVectors ?? const {};
    final enricher = _cachedEnricher;
    final outgoingTransitions = transitionsOverride ??
        (currentSongKey != null && currentSongKey.isNotEmpty
            ? await db.getOutgoingTransitions(currentSongKey, limit: 50)
            : const <String, double>{});
    final anchorTitle = currentSongKey == null
        ? null
        : activeSongs
            .where((s) => s.songKey == currentSongKey)
            .firstOrNull
            ?.title;

    final sw = Stopwatch()..start();
    final queue = _rankWithState(
      activeSongs: activeSongs,
      vectors: vectors,
      enricher: enricher,
      signals: _cachedSignals ?? SignalProfile.empty,
      uLong: _cachedLongProfile,
      outgoingTransitions: outgoingTransitions,
      currentSongKey: currentSongKey,
      anchorTitle: anchorTitle,
      dayPhase: dayPhase,
      limit: limit,
      excludeSongKeys: const {},
      nowMs: nowMs,
    );
    sw.stop();

    final uSession = _vectorEngine.computeSessionProfile(
      catalogVectors: vectors,
      recentInteractions: sessionTracker.recentInteractions,
    );
    final health = _analytics.compute(
      events: _cachedEvents ?? const [],
      activeSongs: activeSongs,
      nowMs: nowMs,
    );

    final enrichedLabels = <String, ({String moodLabel, String genreLabel})>{};
    if (enricher != null) {
      for (final item in queue) {
        final resolved = enricher.resolve(item.song);
        enrichedLabels[item.song.songKey] = (
          moodLabel: resolved.formatMoodSummary(),
          genreLabel: resolved.formatGenreSummary(),
        );
      }
    }

    return RecommendationDebugSnapshot(
      sessionId: sessionTracker.sessionId,
      dayPhase: dayPhase,
      hardSkippedCount: sessionTracker.hardSkippedKeys.length,
      topLongTokens: _topTokens(_cachedLongProfile, 6),
      topSessionTokens: _topTokens(uSession, 6),
      rankedQueue: queue,
      health: health,
      catalogSize: activeSongs.length,
      elapsedMs: sw.elapsedMicroseconds / 1000.0,
      enrichedBySongKey: enrichedLabels,
    );
  }

  List<MapEntry<String, double>> _topTokens(SparseVector vec, int count) {
    if (vec.isEmpty) return const [];
    final entries = vec.values.entries.toList()
      ..sort((a, b) => b.value.abs().compareTo(a.value.abs()));
    return entries.take(count).toList();
  }

  /// Synchronous ranking path for adapting an existing upcoming queue slice
  /// without touching SQLite on the hot UI thread.
  List<ScoredCandidate> rankCandidatesSync({
    required List<Song> candidates,
    required String dayPhase,
    String? currentSongKey,
    List<ListeningContextEvent> events = const [],
    Map<String, double> outgoingTransitions = const {},
    Set<String> excludeSongKeys = const {},
    int? limit,
  }) {
    if (candidates.isEmpty) return const [];
    final nowMs = _clockMs();
    final active = candidates.where((s) => !s.isRemoved).toList();
    if (active.isEmpty) return const [];

    final enricher = MetadataEnricher.fromCatalog(
      active,
      artistWeightScale: _config.artistInferredWeightScale,
      categoryWeightScale: _config.categoryInferredWeightScale,
      audioFeatureProvider: audioFeatureProvider,
    );
    final vectors = _vectorEngine.buildCatalogVectors(
      active,
      enricher: enricher,
    );
    final artistMap = {
      for (final s in active) s.songKey: VectorEngine.primaryArtist(s),
    };
    _primaryArtistCache = {..._primaryArtistCache, ...artistMap};

    final signals = _signalScorer.buildProfile(
      activeSongs: active,
      events: events,
      nowMs: nowMs,
    );
    final uLong = _vectorEngine.computeLongTermProfile(
      catalogVectors: vectors,
      songAffinity: signals.songAffinity,
    );
    final anchorTitle = currentSongKey == null
        ? null
        : active
            .where((s) => s.songKey == currentSongKey)
            .firstOrNull
            ?.title;

    return _rankWithState(
      activeSongs: active,
      vectors: vectors,
      enricher: enricher,
      signals: signals,
      uLong: uLong,
      outgoingTransitions: outgoingTransitions,
      currentSongKey: currentSongKey,
      anchorTitle: anchorTitle,
      dayPhase: dayPhase,
      limit: limit ?? active.length,
      excludeSongKeys: excludeSongKeys,
      nowMs: nowMs,
    );
  }

  List<ScoredCandidate> _rankWithState({
    required List<Song> activeSongs,
    required Map<String, SparseVector> vectors,
    required MetadataEnricher? enricher,
    required SignalProfile signals,
    required SparseVector uLong,
    required Map<String, double> outgoingTransitions,
    required String? currentSongKey,
    required String? anchorTitle,
    required String dayPhase,
    required int limit,
    required Set<String> excludeSongKeys,
    required int nowMs,
  }) {
    // Stage 1: Progressive cooldown filtering.
    final hardSkipped = sessionTracker.hardSkippedKeys;
    final candidates = _filterWithProgressiveCooldown(
      activeSongs: activeSongs,
      currentSongKey: currentSongKey,
      excludeSongKeys: excludeSongKeys,
      hardSkippedKeys: hardSkipped,
      limit: limit,
      nowMs: nowMs,
    );
    if (candidates.isEmpty) return const [];

    // Stage 2: Hybrid scoring.
    final uSession = _vectorEngine.computeSessionProfile(
      catalogVectors: vectors,
      recentInteractions: sessionTracker.recentInteractions,
    );
    final isColdStart = signals.eventCount < _config.coldStartEventThreshold;
    final likedProfile = isColdStart
        ? _vectorEngine.computeLikedSeedProfile(
            activeSongs: activeSongs,
            catalogVectors: vectors,
          )
        : SparseVector.empty;

    var totalPlays = 0;
    for (final song in activeSongs) {
      if (song.playCount > 0) totalPlays += song.playCount;
    }
    if (totalPlays < 1) totalPlays = 1;
    final lnTotalPlays = math.log(totalPlays + 2.0);

    final scored = <ScoredCandidate>[];
    for (final song in candidates) {
      final vec = vectors[song.songKey] ?? SparseVector.empty;

      final longSim = uLong.isNotEmpty ? (vec.dot(uLong) + 1.0) * 0.5 : 0.5;
      final sessionSim =
          uSession.isNotEmpty ? (vec.dot(uSession) + 1.0) * 0.5 : 0.5;
      final phaseScore = _signalScorer.dayPhaseScore(song, dayPhase, signals);

      final rawTransition = outgoingTransitions[song.songKey] ?? 0.0;
      final transitionScore = rawTransition > 0
          ? rawTransition / (rawTransition + _config.transitionSaturation)
          : 0.0;

      final rawUcb = math.sqrt(lnTotalPlays / (song.playCount + 1.0));
      var ucbBonus = (rawUcb / _config.ucbDivisor).clamp(0.0, 1.0);
      if (song.isNew && song.playCount == 0) {
        ucbBonus = (ucbBonus + _config.newUnplayedUcbBonus).clamp(0.0, 1.0);
      }

      final likedBoost = song.isLiked ? _config.likedScoreBoost : 0.0;
      final jitter =
          (_random.nextDouble() * 2.0 - 1.0) * _config.tieBreakJitter;

      double score;
      String mode;
      if (isColdStart) {
        mode = 'cold_start';
        final likedSim = likedProfile.isNotEmpty
            ? (vec.dot(likedProfile) + 1.0) * 0.5
            : 0.5;
        final coldJitter =
            (_random.nextDouble() * 2.0 - 1.0) * _config.coldStartJitter;
        score = 0.35 * likedSim +
            0.40 * ucbBonus +
            0.15 * (song.isNew ? 1.0 : 0.0) +
            likedBoost +
            coldJitter;
      } else if (uLong.isNotEmpty && uSession.isNotEmpty) {
        mode = 'normal';
        score = _config.normalLongWeight * longSim +
            _config.normalSessionWeight * sessionSim +
            _config.normalDayPhaseWeight * phaseScore +
            _config.normalTransitionWeight * transitionScore +
            _config.normalUcbWeight * ucbBonus +
            likedBoost +
            jitter;
      } else if (uLong.isNotEmpty) {
        mode = 'fresh_session';
        score = _config.freshLongWeight * longSim +
            _config.freshDayPhaseWeight * phaseScore +
            _config.freshTransitionWeight * transitionScore +
            _config.freshUcbWeight * ucbBonus +
            likedBoost +
            jitter;
      } else {
        mode = 'session_only';
        score = 0.50 * sessionSim +
            0.20 * phaseScore +
            0.15 * transitionScore +
            0.15 * ucbBonus +
            likedBoost +
            jitter;
      }

      final breakdown = <String, double>{
        'longSim': longSim,
        'sessionSim': sessionSim,
        'dayPhaseScore': phaseScore,
        'transitionScore': transitionScore,
        'ucbBonus': ucbBonus,
        'likedBoost': likedBoost,
        'mode': mode == 'normal'
            ? 0.0
            : mode == 'fresh_session'
                ? 1.0
                : mode == 'cold_start'
                    ? 2.0
                    : 3.0,
      };
      final enriched = enricher?.resolve(song);
      final baseCandidate = ScoredCandidate(
        song: song,
        finalScore: score,
        scoreBreakdown: breakdown,
        inferredMood: enriched?.hasInferredMood == true
            ? enriched!.formatMoodSummary()
            : null,
        inferredGenre: enriched?.hasInferredGenre == true
            ? enriched!.formatGenreSummary()
            : null,
      );
      scored.add(
        ScoredCandidate(
          song: song,
          finalScore: score,
          scoreBreakdown: breakdown,
          explanation: DiscoveryShelfService.explainCandidate(
            baseCandidate,
            anchorTitle: anchorTitle,
            dayPhase: dayPhase,
          ),
          inferredMood: baseCandidate.inferredMood,
          inferredGenre: baseCandidate.inferredGenre,
        ),
      );
    }

    scored.sort((a, b) => b.finalScore.compareTo(a.finalScore));
    final poolSize = math.min(_config.mmrCandidatePoolSize, scored.length);
    final pool = scored.sublist(0, poolSize);

    // Stage 3: Greedy MMR diversity & smooth-flow re-ranking.
    return _mmrRerank(
      pool: pool,
      vectors: vectors,
      limit: math.min(limit, pool.length),
    );
  }

  List<Song> _filterWithProgressiveCooldown({
    required List<Song> activeSongs,
    required String? currentSongKey,
    required Set<String> excludeSongKeys,
    required Set<String> hardSkippedKeys,
    required int limit,
    required int nowMs,
  }) {
    bool passesHardExcludes(Song s) =>
        s.songKey != currentSongKey &&
        !excludeSongKeys.contains(s.songKey) &&
        !hardSkippedKeys.contains(s.songKey);

    // Tier 1: Default 2-hour cooldown.
    final tier1 = activeSongs.where((s) {
      if (!passesHardExcludes(s)) return false;
      final last = s.lastPlayedAt;
      return last == null || (nowMs - last) >= _config.primaryCooldownMs;
    }).toList();
    if (tier1.length >= limit) return tier1;

    // Tier 2: Relax cooldown to 30 minutes.
    final tier2 = activeSongs.where((s) {
      if (!passesHardExcludes(s)) return false;
      final last = s.lastPlayedAt;
      return last == null || (nowMs - last) >= _config.fallbackCooldownMs;
    }).toList();
    if (tier2.length >= limit) return tier2;

    // Tier 3: Drop time cooldown (keep hard excludes & session hard skips).
    final tier3 = activeSongs.where(passesHardExcludes).toList();
    if (tier3.length >= limit || tier3.isNotEmpty) return tier3;

    // Tier 4: Emergency fallback — only exclude currentSongKey so playback never stalls.
    final tier4 =
        activeSongs.where((s) => s.songKey != currentSongKey).toList();
    if (tier4.isNotEmpty) return tier4;
    return activeSongs;
  }

  List<ScoredCandidate> _mmrRerank({
    required List<ScoredCandidate> pool,
    required Map<String, SparseVector> vectors,
    required int limit,
  }) {
    if (pool.isEmpty || limit <= 0) return const [];
    final remaining = List<ScoredCandidate>.from(pool);
    final selected = <ScoredCandidate>[];
    final lambda = _config.mmrLambda;
    final oneMinusLambda = 1.0 - lambda;
    final lookback = _config.mmrLookbackWindow;

    // Slot 1: highest raw hybrid relevance.
    final first = remaining.removeAt(0);
    selected.add(
      ScoredCandidate(
        song: first.song,
        finalScore: first.finalScore,
        scoreBreakdown: {...first.scoreBreakdown, 'mmrPenalty': 0.0},
        explanation: first.explanation,
        inferredMood: first.inferredMood,
        inferredGenre: first.inferredGenre,
      ),
    );

    while (selected.length < limit && remaining.isNotEmpty) {
      final windowStart = math.max(0, selected.length - lookback);
      final recent = selected.sublist(windowStart);
      final lastArtist =
          _primaryArtistCache[selected.last.song.songKey] ??
              VectorEngine.primaryArtist(selected.last.song);
      final recentArtists = <String>{
        for (final item in recent)
          _primaryArtistCache[item.song.songKey] ??
              VectorEngine.primaryArtist(item.song),
      };

      var bestIdx = 0;
      var bestMmr = double.negativeInfinity;
      var bestPenalty = 0.0;

      for (var i = 0; i < remaining.length; i++) {
        final candidate = remaining[i];
        final vec = vectors[candidate.song.songKey] ?? SparseVector.empty;

        var maxSim = 0.0;
        for (final picked in recent) {
          final pickedVec = vectors[picked.song.songKey] ?? SparseVector.empty;
          final sim = vec.dot(pickedVec);
          if (sim > maxSim) maxSim = sim;
        }

        final artist = _primaryArtistCache[candidate.song.songKey] ??
            VectorEngine.primaryArtist(candidate.song);
        final artistPenalty = artist == lastArtist
            ? _config.backToBackArtistPenalty
            : (recentArtists.contains(artist)
                ? _config.recentArtistPenalty
                : 0.0);

        final prevEnergy =
            audioFeatureProvider.featuresFor(selected.last.song.songKey)?.energy;
        final candEnergy =
            audioFeatureProvider.featuresFor(candidate.song.songKey)?.energy;
        final energyPenalty =
            (prevEnergy != null && candEnergy != null)
                ? (() {
                    final jump = (candEnergy - prevEnergy).abs();
                    return jump > 0.45
                        ? (jump - 0.45) * _config.energyJumpPenaltyWeight
                        : 0.0;
                  })()
                : 0.0;

        final totalPenalty =
            oneMinusLambda * maxSim + artistPenalty + energyPenalty;
        final mmrScore = lambda * candidate.finalScore - totalPenalty;

        if (mmrScore > bestMmr) {
          bestMmr = mmrScore;
          bestIdx = i;
          bestPenalty = totalPenalty;
        }
      }

      final chosen = remaining.removeAt(bestIdx);
      selected.add(
        ScoredCandidate(
          song: chosen.song,
          finalScore: chosen.finalScore,
          scoreBreakdown: {
            ...chosen.scoreBreakdown,
            'mmrPenalty': bestPenalty,
          },
          explanation: chosen.explanation,
          inferredMood: chosen.inferredMood,
          inferredGenre: chosen.inferredGenre,
        ),
      );
    }

    return selected;
  }
}
