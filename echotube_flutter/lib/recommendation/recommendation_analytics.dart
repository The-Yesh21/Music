import 'dart:math' as math;

import '../data/database_helper.dart';
import '../models/song.dart';
import 'models/recommendation_models.dart';
import 'vector_engine.dart';

/// Computes rolling 7-day recommendation health metrics vs the prior 7 days
/// (Days 8–14) directly from existing v6 `play_events` rows.
class RecommendationAnalytics {
  const RecommendationAnalytics();

  static const int _sevenDaysMs = 7 * 86400000;
  static const int _fourteenDaysMs = 14 * 86400000;

  /// Computes safe, NaN-free health stats for the rolling 7-day window.
  RecommendationHealthMetrics compute({
    required List<ListeningContextEvent> events,
    required List<Song> activeSongs,
    required int nowMs,
  }) {
    final currentStart = nowMs - _sevenDaysMs;
    final priorStart = nowMs - _fourteenDaysMs;

    final artistBySongKey = <String, String>{
      for (final song in activeSongs)
        song.songKey: VectorEngine.primaryArtist(song),
    };

    var totalPlays = 0;
    var earlySkips = 0;
    var autoPlays = 0;
    var autoEarlySkips = 0;
    var completions = 0;
    var completionRatioCount = 0;
    var completionRatioSum = 0.0;
    final uniqueArtists = <String>{};

    var priorTotal = 0;
    var priorEarlySkips = 0;

    for (final ev in events) {
      if (ev.playedAt >= currentStart && ev.playedAt <= nowMs + 60000) {
        totalPlays++;
        if (ev.wasEarlySkip) earlySkips++;
        if (ev.automatic) {
          autoPlays++;
          if (ev.wasEarlySkip) autoEarlySkips++;
        }

        final hasDuration = ev.durationMs > 0;
        final ratio = hasDuration
            ? (ev.listenedMs / ev.durationMs).clamp(0.0, 1.0)
            : (ev.endReason == PlaybackEndReason.completed ? 1.0 : 0.0);
        if (hasDuration || ev.endReason == PlaybackEndReason.completed) {
          completionRatioCount++;
          completionRatioSum += ratio;
        }
        if ((hasDuration && (ev.listenedMs / ev.durationMs) >= 0.85) ||
            ev.endReason == PlaybackEndReason.completed) {
          completions++;
        }

        final artist = artistBySongKey[ev.songKey] ?? _artistFromKey(ev.songKey);
        if (artist.isNotEmpty) {
          uniqueArtists.add(artist);
        }
      } else if (ev.playedAt >= priorStart && ev.playedAt < currentStart) {
        priorTotal++;
        if (ev.wasEarlySkip) priorEarlySkips++;
      }
    }

    if (totalPlays == 0 && priorTotal == 0) {
      return RecommendationHealthMetrics.empty;
    }

    final earlySkipRate = totalPlays > 0 ? earlySkips / totalPlays : 0.0;
    final priorEarlySkipRate =
        priorTotal > 0 ? priorEarlySkips / priorTotal : 0.0;
    final autoEarlySkipRate =
        autoPlays > 0 ? autoEarlySkips / autoPlays : 0.0;
    final completionRate = totalPlays > 0 ? completions / totalPlays : 0.0;
    final avgCompletionPct = completionRatioCount > 0
        ? (completionRatioSum / completionRatioCount) * 100.0
        : 0.0;
    final diversityRatio = uniqueArtists.length / math.max(1, totalPlays);

    return RecommendationHealthMetrics(
      totalPlays: totalPlays,
      earlySkipRate: earlySkipRate,
      priorEarlySkipRate: priorEarlySkipRate,
      earlySkipRateDelta: earlySkipRate - priorEarlySkipRate,
      automaticEarlySkipRate: autoEarlySkipRate,
      completionRate: completionRate,
      averageCompletionPct: avgCompletionPct,
      uniqueArtistsPlayed: uniqueArtists.length,
      artistDiversityRatio: diversityRatio,
    );
  }

  String _artistFromKey(String songKey) {
    final parts = songKey.split('::');
    return parts.length >= 2 ? parts.last.trim().toLowerCase() : '';
  }
}
