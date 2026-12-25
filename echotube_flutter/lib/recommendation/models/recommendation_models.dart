import 'dart:math' as math;

import '../../models/song.dart';

/// Immutable sparse feature vector optimized for fast dot products and
/// L2-normalized cosine similarity on metadata tokens.
class SparseVector {
  SparseVector._(this._values, this._norm);

  factory SparseVector(Map<String, double> raw) {
    final cleaned = <String, double>{};
    var sumSq = 0.0;
    for (final entry in raw.entries) {
      if (entry.value == 0.0 || !entry.value.isFinite) continue;
      cleaned[entry.key] = entry.value;
      sumSq += entry.value * entry.value;
    }
    return SparseVector._(Map.unmodifiable(cleaned), math.sqrt(sumSq));
  }

  /// Empty zero-norm vector used when no signal is available.
  static final SparseVector empty = SparseVector._(const {}, 0.0);

  final Map<String, double> _values;
  final double _norm;

  /// Read-only view of non-zero feature weights.
  Map<String, double> get values => _values;

  /// Precomputed Euclidean norm.
  double get norm => _norm;

  /// Whether this vector has negligible magnitude.
  bool get isEmpty => _values.isEmpty || _norm < 1e-9;

  /// Whether this vector contains meaningful magnitude.
  bool get isNotEmpty => !isEmpty;

  /// Fast sparse dot product in `O(min(|this|, |other|))`.
  double dot(SparseVector other) {
    if (isEmpty || other.isEmpty) return 0.0;
    final smaller =
        _values.length <= other._values.length ? _values : other._values;
    final larger = identical(smaller, _values) ? other._values : _values;
    var acc = 0.0;
    for (final entry in smaller.entries) {
      final rhs = larger[entry.key];
      if (rhs != null) {
        acc += entry.value * rhs;
      }
    }
    return acc;
  }

  /// Adds `other * scale` into a mutable accumulator map.
  static void addScaledInto(
    Map<String, double> target,
    SparseVector other,
    double scale,
  ) {
    if (scale == 0.0 || !scale.isFinite || other.isEmpty) return;
    for (final entry in other._values.entries) {
      target[entry.key] = (target[entry.key] ?? 0.0) + entry.value * scale;
    }
  }

  /// Returns a new L2-normalized vector, or [empty] when norm is near zero.
  SparseVector l2Normalize() {
    if (isEmpty) return empty;
    if ((_norm - 1.0).abs() < 1e-9) return this;
    final inv = 1.0 / _norm;
    final normalized = <String, double>{};
    for (final entry in _values.entries) {
      normalized[entry.key] = entry.value * inv;
    }
    return SparseVector._(Map.unmodifiable(normalized), 1.0);
  }

  /// Builds a normalized vector directly from a mutable accumulator map.
  static SparseVector fromAccumulator(Map<String, double> acc) {
    var sumSq = 0.0;
    for (final value in acc.values) {
      if (value != 0.0 && value.isFinite) {
        sumSq += value * value;
      }
    }
    final norm = math.sqrt(sumSq);
    if (norm < 1e-9) return empty;
    final inv = 1.0 / norm;
    final normalized = <String, double>{};
    for (final entry in acc.entries) {
      final v = entry.value;
      if (v != 0.0 && v.isFinite) {
        normalized[entry.key] = v * inv;
      }
    }
    return SparseVector._(Map.unmodifiable(normalized), 1.0);
  }
}

/// Immutable interaction captured inside the active listening session.
class SessionInteraction {
  const SessionInteraction({
    required this.songKey,
    required this.signalScore,
    required this.wasHardSkip,
    required this.timestampMs,
    this.penaltyWeight,
  });

  final String songKey;
  final double signalScore;
  final bool wasHardSkip;
  final int timestampMs;

  /// Optional override for Rocchio negative feedback (e.g. `0.55` for
  /// "Not Feeling This"). When `null`, uses config's hard-skip weight.
  final double? penaltyWeight;
}

/// Ranked recommendation output with debuggable sub-score breakdown.
class ScoredCandidate {
  const ScoredCandidate({
    required this.song,
    required this.finalScore,
    required this.scoreBreakdown,
    this.explanation = '',
    this.inferredMood,
    this.inferredGenre,
  });

  final Song song;
  final double finalScore;
  final Map<String, double> scoreBreakdown;
  final String explanation;
  final String? inferredMood;
  final String? inferredGenre;
}

/// Immutable Spotify-style discovery shelf displayed on Home.
class DiscoveryShelf {
  const DiscoveryShelf({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.reasonTag,
    required this.songs,
  });

  final String id;
  final String title;
  final String subtitle;
  final String reasonTag;
  final List<ScoredCandidate> songs;
}

/// Rolling 7-day recommendation health metrics derived from `play_events`.
class RecommendationHealthMetrics {
  const RecommendationHealthMetrics({
    required this.totalPlays,
    required this.earlySkipRate,
    required this.priorEarlySkipRate,
    required this.earlySkipRateDelta,
    required this.automaticEarlySkipRate,
    required this.completionRate,
    required this.averageCompletionPct,
    required this.uniqueArtistsPlayed,
    required this.artistDiversityRatio,
  });

  static const RecommendationHealthMetrics empty = RecommendationHealthMetrics(
    totalPlays: 0,
    earlySkipRate: 0.0,
    priorEarlySkipRate: 0.0,
    earlySkipRateDelta: 0.0,
    automaticEarlySkipRate: 0.0,
    completionRate: 0.0,
    averageCompletionPct: 0.0,
    uniqueArtistsPlayed: 0,
    artistDiversityRatio: 0.0,
  );

  final int totalPlays;
  final double earlySkipRate;
  final double priorEarlySkipRate;

  /// `earlySkipRate - priorEarlySkipRate` (negative delta = improving!).
  final double earlySkipRateDelta;
  final double automaticEarlySkipRate;
  final double completionRate;
  final double averageCompletionPct;
  final int uniqueArtistsPlayed;
  final double artistDiversityRatio;
}

/// Snapshot powering the hidden "Why This Song?" Debug Inspector.
class RecommendationDebugSnapshot {
  const RecommendationDebugSnapshot({
    required this.sessionId,
    required this.dayPhase,
    required this.hardSkippedCount,
    required this.topLongTokens,
    required this.topSessionTokens,
    required this.rankedQueue,
    required this.health,
    required this.catalogSize,
    required this.elapsedMs,
    required this.enrichedBySongKey,
  });

  final String? sessionId;
  final String dayPhase;
  final int hardSkippedCount;
  final List<MapEntry<String, double>> topLongTokens;
  final List<MapEntry<String, double>> topSessionTokens;
  final List<ScoredCandidate> rankedQueue;
  final RecommendationHealthMetrics health;
  final int catalogSize;
  final double elapsedMs;
  final Map<String, ({String moodLabel, String genreLabel})> enrichedBySongKey;
}

/// Aggregated decayed signal statistics derived from `play_events` and likes.
class SignalProfile {
  const SignalProfile({
    required this.songAffinity,
    required this.songPhasePositive,
    required this.songTotalPositive,
    required this.moodPhasePositive,
    required this.moodTotalPositive,
    required this.genrePhasePositive,
    required this.genreTotalPositive,
    required this.eventCount,
  });

  static const SignalProfile empty = SignalProfile(
    songAffinity: {},
    songPhasePositive: {},
    songTotalPositive: {},
    moodPhasePositive: {},
    moodTotalPositive: {},
    genrePhasePositive: {},
    genreTotalPositive: {},
    eventCount: 0,
  );

  final Map<String, double> songAffinity;
  final Map<String, Map<String, double>> songPhasePositive;
  final Map<String, double> songTotalPositive;
  final Map<String, Map<String, double>> moodPhasePositive;
  final Map<String, double> moodTotalPositive;
  final Map<String, Map<String, double>> genrePhasePositive;
  final Map<String, double> genreTotalPositive;
  final int eventCount;
}
