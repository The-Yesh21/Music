import 'dart:math' as math;

import '../data/database_helper.dart';
import '../models/song.dart';
import 'models/recommendation_models.dart';
import 'recommendation_config.dart';

/// Converts raw `play_events` into time-decayed engagement scores and
/// Bayesian-smoothed day-phase affinities.
class SignalScorer {
  SignalScorer({this.config = RecommendationConfig.defaults});

  final RecommendationConfig config;

  static final RegExp _multiValueSplit = RegExp(r',|/|\|');

  /// Computes the un-decayed base engagement score `s` for a single event.
  double scoreBaseEvent(ListeningContextEvent event) {
    final s = _rawPiecewiseScore(event);
    if (!event.automatic && s > 0) {
      return s * config.manualIntentMultiplier;
    }
    return s;
  }

  double _rawPiecewiseScore(ListeningContextEvent event) {
    if (event.durationMs <= 0) {
      if (event.preference != null) {
        return event.preference!.clamp(-1.0, 1.5);
      }
      if (event.wasRepeat) return config.repeatScore;
      if (event.wasEarlySkip) return config.hardSkipScore;
      return config.legacyNeutralScore;
    }

    final ratio = (event.listenedMs / event.durationMs).clamp(0.0, 2.0);
    if (event.wasRepeat) {
      return config.repeatScore;
    }
    if (ratio >= config.fullPlayRatioThreshold ||
        event.endReason == PlaybackEndReason.completed) {
      return config.fullPlayScore;
    }
    if (event.wasEarlySkip ||
        (event.listenedMs < config.hardSkipThresholdMs &&
            ratio < config.hardSkipRatioThreshold)) {
      return config.hardSkipScore;
    }
    if (ratio < config.softSkipRatioThreshold) {
      return config.softSkipScore;
    }
    return config.partialListenScore;
  }

  /// Applies exponential time decay (~14-day half-life at `0.05/day`).
  double scoreDecayedEvent(
    ListeningContextEvent event, {
    required int nowMs,
  }) {
    final base = scoreBaseEvent(event);
    final daysElapsed = math.max(0.0, (nowMs - event.playedAt) / 86400000.0);
    return base * math.exp(-config.eventDecayPerDay * daysElapsed);
  }

  /// Aggregates per-song affinity and day-phase positive engagement stats.
  SignalProfile buildProfile({
    required List<Song> activeSongs,
    required List<ListeningContextEvent> events,
    required int nowMs,
  }) {
    final songsByKey = <String, Song>{
      for (final song in activeSongs) song.songKey: song,
    };

    final rawAffinity = <String, double>{};
    final songPhasePos = <String, Map<String, double>>{};
    final songTotalPos = <String, double>{};
    final moodPhasePos = <String, Map<String, double>>{};
    final moodTotalPos = <String, double>{};
    final genrePhasePos = <String, Map<String, double>>{};
    final genreTotalPos = <String, double>{};

    for (final event in events) {
      final decayed = scoreDecayedEvent(event, nowMs: nowMs);
      rawAffinity[event.songKey] = (rawAffinity[event.songKey] ?? 0.0) + decayed;

      if (decayed <= 0) continue;

      final phase = event.dayPhase.trim().toLowerCase();
      songTotalPos[event.songKey] =
          (songTotalPos[event.songKey] ?? 0.0) + decayed;
      final sPhaseMap = songPhasePos.putIfAbsent(event.songKey, () => {});
      sPhaseMap[phase] = (sPhaseMap[phase] ?? 0.0) + decayed;

      final song = songsByKey[event.songKey];
      if (song == null) continue;

      for (final mood in splitTags(song.mood)) {
        moodTotalPos[mood] = (moodTotalPos[mood] ?? 0.0) + decayed;
        final mPhaseMap = moodPhasePos.putIfAbsent(mood, () => {});
        mPhaseMap[phase] = (mPhaseMap[phase] ?? 0.0) + decayed;
      }

      for (final genre in splitTags(song.genre)) {
        genreTotalPos[genre] = (genreTotalPos[genre] ?? 0.0) + decayed;
        final gPhaseMap = genrePhasePos.putIfAbsent(genre, () => {});
        gPhaseMap[phase] = (gPhaseMap[phase] ?? 0.0) + decayed;
      }
    }

    final finalAffinity = <String, double>{};
    for (final song in activeSongs) {
      final base =
          (rawAffinity[song.songKey] ?? 0.0).clamp(config.minAffinity, config.maxAffinity);
      final likedBoost = song.isLiked ? config.likedAffinityBoost : 0.0;
      final combined = base + likedBoost;
      if (combined != 0.0) {
        finalAffinity[song.songKey] = combined;
      }
    }

    return SignalProfile(
      songAffinity: Map.unmodifiable(finalAffinity),
      songPhasePositive: songPhasePos,
      songTotalPositive: songTotalPos,
      moodPhasePositive: moodPhasePos,
      moodTotalPositive: moodTotalPos,
      genrePhasePositive: genrePhasePos,
      genreTotalPositive: genreTotalPos,
      eventCount: events.length,
    );
  }

  /// Computes a smoothed `[0, 1]` day-phase affinity combining song, mood,
  /// and genre positive decayed engagement.
  double dayPhaseScore(
    Song song,
    String dayPhase,
    SignalProfile profile,
  ) {
    final phase = dayPhase.trim().toLowerCase();

    final songPos = profile.songPhasePositive[song.songKey]?[phase] ?? 0.0;
    final songTotal = profile.songTotalPositive[song.songKey] ?? 0.0;
    final songTerm = (songPos + 0.5) / (songTotal + 1.0);

    var moodPos = 0.0;
    var moodTotal = 0.0;
    for (final mood in splitTags(song.mood)) {
      moodPos += profile.moodPhasePositive[mood]?[phase] ?? 0.0;
      moodTotal += profile.moodTotalPositive[mood] ?? 0.0;
    }
    final moodTerm = (moodPos + 0.5) / (moodTotal + 1.0);

    var genrePos = 0.0;
    var genreTotal = 0.0;
    for (final genre in splitTags(song.genre)) {
      genrePos += profile.genrePhasePositive[genre]?[phase] ?? 0.0;
      genreTotal += profile.genreTotalPositive[genre] ?? 0.0;
    }
    final genreTerm = (genrePos + 0.5) / (genreTotal + 1.0);

    // Weighted blend favoring song-specific history when present while falling
    // back smoothly to mood and genre phase patterns.
    return (0.50 * songTerm + 0.30 * moodTerm + 0.20 * genreTerm)
        .clamp(0.0, 1.0);
  }

  /// Lowercases, trims, and splits multi-value metadata tags.
  static List<String> splitTags(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const [];
    final out = <String>[];
    for (final part in raw.split(_multiValueSplit)) {
      final token = part.trim().toLowerCase();
      if (token.isNotEmpty) {
        out.add(token);
      }
    }
    return out;
  }
}
