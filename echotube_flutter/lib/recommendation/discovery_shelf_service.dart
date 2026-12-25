import 'dart:math' as math;

import '../data/database_helper.dart';
import '../models/song.dart';
import 'metadata_enricher.dart';
import 'models/recommendation_models.dart';
import 'recommendation_config.dart';
import 'signal_scorer.dart';
import 'vector_engine.dart';

/// Builds Spotify-style offline discovery shelves and human-readable
/// "Why this song?" explanations on top of the cached recommendation vectors.
class DiscoveryShelfService {
  DiscoveryShelfService({
    this.config = RecommendationConfig.defaults,
  }) : _signalScorer = SignalScorer(config: config);

  final RecommendationConfig config;
  final SignalScorer _signalScorer;

  /// Generates a concise 1-line explanation from a candidate's score breakdown.
  static String explainCandidate(
    ScoredCandidate candidate, {
    String? anchorTitle,
    required String dayPhase,
  }) {
    final b = candidate.scoreBreakdown;
    final transition = b['transitionScore'] ?? 0.0;
    final phase = b['dayPhaseScore'] ?? 0.0;
    final sessionSim = b['sessionSim'] ?? 0.0;
    final ucb = b['ucbBonus'] ?? 0.0;
    final cleanPhase = dayPhase.trim().isEmpty ? 'current' : dayPhase.trim().toLowerCase();

    if (transition >= 0.35 && anchorTitle != null && anchorTitle.isNotEmpty) {
      return 'Flows well after $anchorTitle';
    }
    if (transition >= 0.35) {
      return 'Often plays next in your sessions';
    }
    if (phase >= 0.65) {
      return 'Matches your $cleanPhase listening vibe';
    }
    if (sessionSim >= 0.72) {
      return 'Fits your current session mood';
    }
    if (ucb >= 0.65) {
      return 'Fresh pick matching your taste';
    }
    return 'Matches your all-time favorites';
  }

  /// Maps a day phase to a warm shelf title and subtitle.
  static ({String title, String subtitle}) _timeOfDayCopy(String dayPhase) {
    return switch (dayPhase.trim().toLowerCase()) {
      'morning' => (
          title: 'Morning Boost',
          subtitle: 'Energy and familiar starts for your morning',
        ),
      'afternoon' => (
          title: 'Afternoon Flow',
          subtitle: 'Steady picks that match your midday groove',
        ),
      'evening' => (
          title: 'Evening Wind-Down',
          subtitle: 'Relaxed favorites for late-day listening',
        ),
      'night' => (
          title: 'Your Night Vibe',
          subtitle: 'Quiet, atmospheric tracks for late hours',
        ),
      _ => (
          title: 'Right Now Mix',
          subtitle: 'Picked for the time of day',
        ),
    };
  }

  /// Generates all non-empty discovery shelves with cross-shelf deduplication
  /// when the catalog has at least 25 active songs.
  List<DiscoveryShelf> buildAllShelves({
    required List<Song> activeSongs,
    required Map<String, SparseVector> vectors,
    required SignalProfile signals,
    required SparseVector uLong,
    required List<ListeningContextEvent> events,
    required Map<String, Map<String, double>> outgoingTransitionsByKey,
    required String dayPhase,
    required int nowMs,
    MetadataEnricher? enricher,
  }) {
    final visible = activeSongs.where((s) => !s.isRemoved).toList();
    if (visible.isEmpty) return const [];

    final dedupAcrossShelves = visible.length >= 25;
    final usedKeys = <String>{};
    final shelves = <DiscoveryShelf>[];

    final timeMix = buildTimeOfDayMix(
      activeSongs: visible,
      vectors: vectors,
      signals: signals,
      uLong: uLong,
      dayPhase: dayPhase,
      enricher: enricher,
      excludeKeys: const {},
    );
    if (timeMix != null && timeMix.songs.isNotEmpty) {
      shelves.add(timeMix);
      if (dedupAcrossShelves) {
        usedKeys.addAll(timeMix.songs.map((c) => c.song.songKey));
      }
    }

    final anchor = _pickAnchorSong(
      activeSongs: visible,
      events: events,
      nowMs: nowMs,
    );
    if (anchor != null) {
      final becauseShelf = buildBecauseYouPlayed(
        anchorSong: anchor,
        activeSongs: visible,
        vectors: vectors,
        uLong: uLong,
        outgoingTransitions: outgoingTransitionsByKey[anchor.songKey] ?? const {},
        dayPhase: dayPhase,
        enricher: enricher,
        excludeKeys: dedupAcrossShelves ? usedKeys : const {},
      );
      if (becauseShelf != null && becauseShelf.songs.isNotEmpty) {
        shelves.add(becauseShelf);
        if (dedupAcrossShelves) {
          usedKeys.addAll(becauseShelf.songs.map((c) => c.song.songKey));
        }
      }
    }

    final hiddenGems = buildHiddenGems(
      activeSongs: visible,
      vectors: vectors,
      uLong: uLong,
      dayPhase: dayPhase,
      nowMs: nowMs,
      enricher: enricher,
      excludeKeys: dedupAcrossShelves ? usedKeys : const {},
    );
    if (hiddenGems != null && hiddenGems.songs.isNotEmpty) {
      shelves.add(hiddenGems);
    }

    return shelves;
  }

  /// Shelf 1: Time-of-Day Mix (`0.45 * dayPhase + 0.35 * longSim + 0.12 * ucb + 0.08 * liked`).
  DiscoveryShelf? buildTimeOfDayMix({
    required List<Song> activeSongs,
    required Map<String, SparseVector> vectors,
    required SignalProfile signals,
    required SparseVector uLong,
    required String dayPhase,
    MetadataEnricher? enricher,
    Set<String> excludeKeys = const {},
    int limit = 12,
  }) {
    final candidates = activeSongs
        .where((s) => !s.isRemoved && !excludeKeys.contains(s.songKey))
        .toList();
    if (candidates.isEmpty) return null;

    var totalPlays = 0;
    for (final s in activeSongs) {
      if (!s.isRemoved && s.playCount > 0) totalPlays += s.playCount;
    }
    if (totalPlays < 1) totalPlays = 1;
    final lnTotal = math.log(totalPlays + 2.0);

    final scored = <ScoredCandidate>[];
    for (final song in candidates) {
      final vec = vectors[song.songKey] ?? SparseVector.empty;
      final longSim = uLong.isNotEmpty ? (vec.dot(uLong) + 1.0) * 0.5 : 0.5;
      final phaseScore = _signalScorer.dayPhaseScore(song, dayPhase, signals);
      final rawUcb = math.sqrt(lnTotal / (song.playCount + 1.0));
      var ucb = (rawUcb / config.ucbDivisor).clamp(0.0, 1.0);
      if (song.isNew && song.playCount == 0) {
        ucb = (ucb + config.newUnplayedUcbBonus).clamp(0.0, 1.0);
      }
      final likedBoost = song.isLiked ? 1.0 : 0.0;
      final score =
          0.45 * phaseScore + 0.35 * longSim + 0.12 * ucb + 0.08 * likedBoost;

      final enriched = enricher?.resolve(song);
      final breakdown = <String, double>{
        'longSim': longSim,
        'sessionSim': 0.5,
        'dayPhaseScore': phaseScore,
        'transitionScore': 0.0,
        'ucbBonus': ucb,
        'likedBoost': song.isLiked ? 0.08 : 0.0,
      };
      final item = ScoredCandidate(
        song: song,
        finalScore: score,
        scoreBreakdown: breakdown,
        explanation: explainCandidate(
          ScoredCandidate(song: song, finalScore: score, scoreBreakdown: breakdown),
          dayPhase: dayPhase,
        ),
        inferredMood: enriched?.hasInferredMood == true
            ? enriched!.formatMoodSummary()
            : null,
        inferredGenre: enriched?.hasInferredGenre == true
            ? enriched!.formatGenreSummary()
            : null,
      );
      scored.add(item);
    }

    scored.sort((a, b) => b.finalScore.compareTo(a.finalScore));
    final ranked = _mmrSelect(
      pool: scored.take(math.min(80, scored.length)).toList(),
      vectors: vectors,
      limit: math.min(limit, scored.length),
      lambda: 0.72,
    );
    final copy = _timeOfDayCopy(dayPhase);
    return DiscoveryShelf(
      id: 'time_of_day_${dayPhase.trim().toLowerCase()}',
      title: copy.title,
      subtitle: copy.subtitle,
      reasonTag: dayPhase.trim().toUpperCase(),
      songs: ranked,
    );
  }

  /// Picks the most recent strong positive play from the last 14 days as anchor.
  Song? pickAnchorSong({
    required List<Song> activeSongs,
    required List<ListeningContextEvent> events,
    required int nowMs,
  }) =>
      _pickAnchorSong(activeSongs: activeSongs, events: events, nowMs: nowMs);

  Song? _pickAnchorSong({
    required List<Song> activeSongs,
    required List<ListeningContextEvent> events,
    required int nowMs,
  }) {
    final activeByKey = {
      for (final s in activeSongs)
        if (!s.isRemoved) s.songKey: s,
    };
    final cutoff = nowMs - const Duration(days: 14).inMilliseconds;

    final sortedEvents = List<ListeningContextEvent>.from(events)
      ..sort((a, b) => b.playedAt.compareTo(a.playedAt));

    for (final ev in sortedEvents) {
      if (ev.playedAt < cutoff) break;
      final song = activeByKey[ev.songKey];
      if (song == null) continue;
      final isStrong = ev.wasRepeat ||
          song.isLiked ||
          ev.endReason == PlaybackEndReason.completed ||
          (ev.durationMs > 0 && (ev.listenedMs / ev.durationMs) >= 0.85);
      if (isStrong) return song;
    }

    // Secondary fallback: most recently played liked song if no 14d event exists.
    final liked = activeSongs
        .where((s) => !s.isRemoved && s.isLiked)
        .toList()
      ..sort((a, b) => (b.lastPlayedAt ?? 0).compareTo(a.lastPlayedAt ?? 0));
    return liked.isNotEmpty ? liked.first : null;
  }

  /// Shelf 2: Because You Played [anchorSong]
  /// (`0.50 * cosine(v_i, v_anchor) + 0.30 * transitionScore + 0.20 * longSim`).
  DiscoveryShelf? buildBecauseYouPlayed({
    required Song anchorSong,
    required List<Song> activeSongs,
    required Map<String, SparseVector> vectors,
    required SparseVector uLong,
    required Map<String, double> outgoingTransitions,
    required String dayPhase,
    MetadataEnricher? enricher,
    Set<String> excludeKeys = const {},
    int limit = 10,
  }) {
    final candidates = activeSongs
        .where(
          (s) =>
              !s.isRemoved &&
              s.songKey != anchorSong.songKey &&
              !excludeKeys.contains(s.songKey),
        )
        .toList();
    if (candidates.isEmpty) return null;

    final anchorVec = vectors[anchorSong.songKey] ?? SparseVector.empty;
    final scored = <ScoredCandidate>[];

    for (final song in candidates) {
      final vec = vectors[song.songKey] ?? SparseVector.empty;
      final anchorSim =
          anchorVec.isNotEmpty ? (vec.dot(anchorVec) + 1.0) * 0.5 : 0.5;
      final rawTrans = outgoingTransitions[song.songKey] ?? 0.0;
      final transScore = rawTrans > 0
          ? rawTrans / (rawTrans + config.transitionSaturation)
          : 0.0;
      final longSim = uLong.isNotEmpty ? (vec.dot(uLong) + 1.0) * 0.5 : 0.5;
      final score = 0.50 * anchorSim + 0.30 * transScore + 0.20 * longSim;

      final enriched = enricher?.resolve(song);
      final breakdown = <String, double>{
        'longSim': longSim,
        'sessionSim': 0.5,
        'dayPhaseScore': 0.5,
        'transitionScore': transScore,
        'anchorSim': anchorSim,
        'ucbBonus': 0.0,
        'likedBoost': song.isLiked ? 0.08 : 0.0,
      };
      final reason = transScore >= 0.35
          ? 'Flows well after ${anchorSong.title}'
          : 'Similar sound to ${anchorSong.title}';
      scored.add(
        ScoredCandidate(
          song: song,
          finalScore: score,
          scoreBreakdown: breakdown,
          explanation: reason,
          inferredMood: enriched?.hasInferredMood == true
              ? enriched!.formatMoodSummary()
              : null,
          inferredGenre: enriched?.hasInferredGenre == true
              ? enriched!.formatGenreSummary()
              : null,
        ),
      );
    }

    scored.sort((a, b) => b.finalScore.compareTo(a.finalScore));
    final ranked = _mmrSelect(
      pool: scored.take(math.min(80, scored.length)).toList(),
      vectors: vectors,
      limit: math.min(limit, scored.length),
      lambda: config.mmrLambda,
    );
    return DiscoveryShelf(
      id: 'because_${anchorSong.songKey}',
      title: 'Because you played ${anchorSong.title}',
      subtitle: 'Tracks that flow naturally from ${anchorSong.artist}',
      reasonTag: 'SIMILAR',
      songs: ranked,
    );
  }

  /// Shelf 3: Hidden Gems / Rediscover.
  DiscoveryShelf? buildHiddenGems({
    required List<Song> activeSongs,
    required Map<String, SparseVector> vectors,
    required SparseVector uLong,
    required String dayPhase,
    required int nowMs,
    MetadataEnricher? enricher,
    Set<String> excludeKeys = const {},
    int limit = 10,
  }) {
    final likedArtists = <String>{
      for (final s in activeSongs)
        if (!s.isRemoved && s.isLiked) VectorEngine.primaryArtist(s),
    };
    const twentyOneDaysMs = 21 * 86400000;

    var totalPlays = 0;
    for (final s in activeSongs) {
      if (!s.isRemoved && s.playCount > 0) totalPlays += s.playCount;
    }
    if (totalPlays < 1) totalPlays = 1;
    final lnTotal = math.log(totalPlays + 2.0);

    final scored = <ScoredCandidate>[];
    for (final song in activeSongs) {
      if (song.isRemoved || excludeKeys.contains(song.songKey)) continue;
      // Exclude frequently hard-skipped songs.
      if (song.earlySkipCount > song.fullPlayCount + 1) continue;

      final vec = vectors[song.songKey] ?? SparseVector.empty;
      final longSim = uLong.isNotEmpty ? (vec.dot(uLong) + 1.0) * 0.5 : 0.5;
      final artist = VectorEngine.primaryArtist(song);
      final matchesTaste = uLong.isEmpty ||
          longSim >= 0.55 ||
          likedArtists.contains(artist);
      if (!matchesTaste) continue;

      final isUnplayedOrFresh = song.playCount <= 2 || song.isNew;
      final staleMs = song.lastPlayedAt == null
          ? twentyOneDaysMs
          : math.max(0, nowMs - song.lastPlayedAt!);
      final isStaleFavorite =
          (song.fullPlayCount >= 2 || song.isLiked) && staleMs >= twentyOneDaysMs;
      if (!isUnplayedOrFresh && !isStaleFavorite) continue;

      final rawUcb = math.sqrt(lnTotal / (song.playCount + 1.0));
      var ucb = (rawUcb / config.ucbDivisor).clamp(0.0, 1.0);
      if (song.isNew && song.playCount == 0) {
        ucb = (ucb + config.newUnplayedUcbBonus).clamp(0.0, 1.0);
      }
      final stalenessBonus = song.lastPlayedAt == null
          ? 0.85
          : (staleMs / (45 * 86400000.0)).clamp(0.0, 1.0);
      final score = 0.50 * longSim + 0.35 * ucb + 0.15 * stalenessBonus;

      final enriched = enricher?.resolve(song);
      final breakdown = <String, double>{
        'longSim': longSim,
        'sessionSim': 0.5,
        'dayPhaseScore': 0.5,
        'transitionScore': 0.0,
        'ucbBonus': ucb,
        'stalenessBonus': stalenessBonus,
        'likedBoost': song.isLiked ? 0.08 : 0.0,
      };
      final reason = isStaleFavorite
          ? 'Loved earlier — ready to rediscover'
          : 'Fresh pick matching your taste';
      scored.add(
        ScoredCandidate(
          song: song,
          finalScore: score,
          scoreBreakdown: breakdown,
          explanation: reason,
          inferredMood: enriched?.hasInferredMood == true
              ? enriched!.formatMoodSummary()
              : null,
          inferredGenre: enriched?.hasInferredGenre == true
              ? enriched!.formatGenreSummary()
              : null,
        ),
      );
    }

    if (scored.isEmpty) return null;
    scored.sort((a, b) => b.finalScore.compareTo(a.finalScore));
    final ranked = _mmrSelect(
      pool: scored.take(math.min(80, scored.length)).toList(),
      vectors: vectors,
      limit: math.min(limit, scored.length),
      lambda: config.mmrLambda,
    );
    return DiscoveryShelf(
      id: 'hidden_gems',
      title: 'Hidden gems & rediscover',
      subtitle: 'Fresh finds and old favorites worth revisiting',
      reasonTag: 'REDISCOVER',
      songs: ranked,
    );
  }

  List<ScoredCandidate> _mmrSelect({
    required List<ScoredCandidate> pool,
    required Map<String, SparseVector> vectors,
    required int limit,
    required double lambda,
  }) {
    if (pool.isEmpty || limit <= 0) return const [];
    final remaining = List<ScoredCandidate>.from(pool);
    final selected = <ScoredCandidate>[];
    final oneMinusLambda = 1.0 - lambda;

    selected.add(remaining.removeAt(0));
    while (selected.length < limit && remaining.isNotEmpty) {
      final recentStart = math.max(0, selected.length - config.mmrLookbackWindow);
      final recent = selected.sublist(recentStart);
      final lastArtist = VectorEngine.primaryArtist(selected.last.song);
      final recentArtists = {
        for (final item in recent) VectorEngine.primaryArtist(item.song),
      };

      var bestIdx = 0;
      var bestMmr = double.negativeInfinity;
      var bestPenalty = 0.0;

      for (var i = 0; i < remaining.length; i++) {
        final cand = remaining[i];
        final vec = vectors[cand.song.songKey] ?? SparseVector.empty;
        var maxSim = 0.0;
        for (final picked in recent) {
          final pVec = vectors[picked.song.songKey] ?? SparseVector.empty;
          final sim = vec.dot(pVec);
          if (sim > maxSim) maxSim = sim;
        }
        final artist = VectorEngine.primaryArtist(cand.song);
        final artistPenalty = artist == lastArtist
            ? config.backToBackArtistPenalty
            : (recentArtists.contains(artist)
                ? config.recentArtistPenalty
                : 0.0);
        final totalPenalty = oneMinusLambda * maxSim + artistPenalty;
        final mmr = lambda * cand.finalScore - totalPenalty;
        if (mmr > bestMmr) {
          bestMmr = mmr;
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
