import 'package:flutter/material.dart';

import '../data/database_helper.dart';
import '../models/song.dart';
import 'jiosaavn_service.dart';
import 'youtube_playlist_service.dart';

enum EmotionCluster {
  euphoria(
    'Euphoria & Hype',
    'Upbeat, party, dance & energetic',
    Color(0xFFFF6B2C),
    Icons.bolt_rounded,
  ),
  heartbreak(
    'Heartbreak & Solitude',
    'Melancholic, lonely & acoustic',
    Color(0xFF6366F1),
    Icons.nights_stay_rounded,
  ),
  warmth(
    'Warmth & Nostalgia',
    'Soulful, romantic & heartfelt',
    Color(0xFFEC4899),
    Icons.favorite_rounded,
  ),
  chill(
    'Chill & Late Night',
    'Smooth, lo-fi, R&B & calm',
    Color(0xFF14B8A6),
    Icons.headphones_rounded,
  ),
  sunshine(
    'Feel-Good & Sunshine',
    'Bright, cheerful & uplifting',
    Color(0xFFF59E0B),
    Icons.wb_sunny_rounded,
  );

  const EmotionCluster(this.label, this.subtitle, this.color, this.icon);

  final String label;
  final String subtitle;
  final Color color;
  final IconData icon;
}

class EmotionCollection {
  const EmotionCollection({
    required this.emotion,
    required this.songs,
    required this.topArtists,
  });

  final EmotionCluster emotion;
  final List<Song> songs;
  final List<String> topArtists;
}

class TasteProfile {
  const TasteProfile({
    required this.artistScores,
    required this.categoryScores,
    required this.genreScores,
    required this.moodScores,
    required this.topArtists,
    required this.topGenres,
    required this.dominantCategory,
  });

  final Map<String, double> artistScores;
  final Map<String, double> categoryScores;
  final Map<String, double> genreScores;
  final Map<String, double> moodScores;
  final List<String> topArtists;
  final List<String> topGenres;
  final String dominantCategory;
}

class RecommendedSong {
  const RecommendedSong({
    required this.song,
    required this.score,
    required this.reason,
  });

  final Song song;
  final double score;
  final String reason;
}

class DiscoveredRecommendation {
  const DiscoveredRecommendation({
    required this.track,
    required this.suggestedCategory,
    required this.reason,
  });

  final JioSaavnTrack track;
  final String suggestedCategory;
  final String reason;
}

enum DayPhase {
  morning(
    'Morning Energy • Cortisol & Dopamine',
    'High-tempo tracks to match your Cortisol Awakening Response and boost dopamine alertness.',
    Icons.wb_sunny_rounded,
    Color(0xFFFF6B2C),
  ),
  afternoon(
    'Afternoon Flow • Focus & Groove',
    'Steady rhythmic tracks to sustain dopamine focus and prevent the midday slump.',
    Icons.bolt_rounded,
    Color(0xFFF59E0B),
  ),
  evening(
    'Evening Unwind • Cortisol Reset',
    'Soulful and nostalgic melodies that lower daytime cortisol and aid emotional processing.',
    Icons.wb_twilight_rounded,
    Color(0xFFEC4899),
  ),
  night(
    'Late Night Calm • Parasympathetic Rest',
    'Low-arousal lo-fi, acoustic, and gentle songs that ease heart rate for sleep readiness.',
    Icons.nights_stay_rounded,
    Color(0xFF6366F1),
  );

  const DayPhase(this.title, this.mentalAdvantage, this.icon, this.color);

  final String title;
  final String mentalAdvantage;
  final IconData icon;
  final Color color;
}

class SongInsight {
  const SongInsight({
    required this.feeling,
    required this.intention,
    required this.message,
    required this.mentalBenefit,
    required this.emotion,
  });

  final String feeling;
  final String intention;
  final String message;
  final String mentalBenefit;
  final EmotionCluster emotion;
}

class SongFrequencyStatus {
  const SongFrequencyStatus({
    required this.totalPlays,
    required this.recent24hPlays,
    required this.maxRepeatsPerWindow,
    required this.tierLabel,
    required this.scienceNote,
    required this.isCapped,
    required this.needsCooldown,
  });

  final int totalPlays;
  final int recent24hPlays;
  final int maxRepeatsPerWindow;
  final String tierLabel;
  final String scienceNote;
  final bool isCapped;
  final bool needsCooldown;

  int get remainingRepeats =>
      (maxRepeatsPerWindow - recent24hPlays).clamp(0, maxRepeatsPerWindow);
}

class ContextTasteSummary {
  const ContextTasteSummary({
    required this.songContextScores,
    required this.phaseSongScores,
    required this.phaseArtistScores,
    required this.phaseEmotionScores,
    required this.phaseTopArtists,
  });

  static const empty = ContextTasteSummary(
    songContextScores: <String, double>{},
    phaseSongScores: <DayPhase, Map<String, double>>{},
    phaseArtistScores: <DayPhase, Map<String, double>>{},
    phaseEmotionScores: <DayPhase, Map<EmotionCluster, double>>{},
    phaseTopArtists: <DayPhase, List<String>>{},
  );

  final Map<String, double> songContextScores;
  final Map<DayPhase, Map<String, double>> phaseSongScores;
  final Map<DayPhase, Map<String, double>> phaseArtistScores;
  final Map<DayPhase, Map<EmotionCluster, double>> phaseEmotionScores;
  final Map<DayPhase, List<String>> phaseTopArtists;
}

/// On-device recommendation engine that builds a weighted taste profile
/// from the user's library, likes, play history, and SQLite context events.
class TasteEngine {
  TasteEngine._();

  static final TasteEngine instance = TasteEngine._();

  static const int maxRepeatsPerWindow = 2;
  static const int _dayMs = 86400000;

  /// Evaluates playback frequency and hedonic satiation risk using Berlyne's
  /// Inverted-U Curve & dopamine prediction-error spacing principles.
  SongFrequencyStatus frequencyStatusFor(
    Song song, {
    List<ListeningContextEvent> contextEvents = const [],
    DateTime? now,
  }) {
    final nowMs = (now ?? DateTime.now()).millisecondsSinceEpoch;
    final recent24h = _countRecent24hPlays(song, contextEvents, nowMs);

    final isCapped = recent24h >= maxRepeatsPerWindow;
    final needsCooldown = isCapped || song.playCount > maxRepeatsPerWindow;

    final String tierLabel;
    final String scienceNote;
    if (isCapped) {
      tierLabel = 'Cooling Down (Max 2/day)';
      scienceNote = 'Frequency cap active: after 2 plays, dopamine prediction error drops toward zero and hedonic adaptation causes earworm fatigue. Spacing keeps this track fresh.';
    } else if (song.playCount == 0) {
      tierLabel = 'Unplayed • Fresh';
      scienceNote = 'Berlyne Inverted-U ascent: zero habituation gives maximum novelty reward and crisp auditory attention.';
    } else if (song.playCount <= maxRepeatsPerWindow) {
      tierLabel = 'Sweet Spot (${song.playCount} plays)';
      scienceNote = 'Berlyne Inverted-U peak (1–2 plays): optimal familiarity + prediction error balance without neural fatigue.';
    } else {
      tierLabel = 'High Frequency (${song.playCount} plays)';
      scienceNote =
          'Repeated ${song.playCount}x overall: recommendation weight is lowered automatically so spaced breaks restore emotional punch.';
    }

    return SongFrequencyStatus(
      totalPlays: song.playCount,
      recent24hPlays: recent24h,
      maxRepeatsPerWindow: maxRepeatsPerWindow,
      tierLabel: tierLabel,
      scienceNote: scienceNote,
      isCapped: isCapped,
      needsCooldown: needsCooldown,
    );
  }

  /// Lowers recommendation score as play frequency rises past 2 plays so
  /// fresh and moderately played songs stay dominant.
  static double frequencyScoreAdjustment(
    Song song, {
    required int recent24hPlays,
  }) {
    if (recent24hPlays >= maxRepeatsPerWindow) return -25.0;
    if (song.playCount == 0) return 3.5;
    if (song.playCount <= maxRepeatsPerWindow) return 1.5;
    return -((song.playCount - maxRepeatsPerWindow) * 3.5).clamp(0.0, 21.0);
  }

  static int _countRecent24hPlays(
    Song song,
    List<ListeningContextEvent> contextEvents,
    int nowMs,
  ) {
    var count = 0;
    var hasRecentHistory = false;
    for (final ev in contextEvents) {
      if (ev.songKey == song.songKey && (nowMs - ev.playedAt) <= _dayMs) {
        hasRecentHistory = true;
        if (ev.endReason != PlaybackEndReason.error &&
            ev.endReason != PlaybackEndReason.sleepTimer) {
          count += 1;
        }
      }
    }
    if (!hasRecentHistory &&
        song.lastPlayedAt != null &&
        (nowMs - song.lastPlayedAt!) <= _dayMs &&
        song.playCount > 0) {
      return song.playCount.clamp(1, maxRepeatsPerWindow);
    }
    return count;
  }

  ContextTasteSummary buildContextSummary(
    List<Song> library,
    List<ListeningContextEvent> events, {
    DateTime? now,
  }) {
    if (events.isEmpty) return ContextTasteSummary.empty;

    final songByKey = <String, Song>{for (final s in library) s.songKey: s};
    final nowMs = (now ?? DateTime.now()).millisecondsSinceEpoch;
    const weekMs = 7 * 86400000;

    final songContextScores = <String, double>{};
    final phaseSongScores = <DayPhase, Map<String, double>>{};
    final phaseArtistScores = <DayPhase, Map<String, double>>{};
    final phaseEmotionScores = <DayPhase, Map<EmotionCluster, double>>{};
    final artistDisplay = <String, String>{};

    for (final ev in events) {
      final phase = DayPhase.values.firstWhere(
        (p) => p.name == ev.dayPhase,
        orElse: () => dayPhaseForHour(ev.hourOfDay),
      );
      final song = songByKey[ev.songKey];
      final recencyDecay = (nowMs - ev.playedAt) <= weekMs ? 1.0 : 0.65;

      var delta = 0.0;
      if (ev.endReason != PlaybackEndReason.legacy) {
        final days = (nowMs - ev.playedAt).clamp(0, 365 * _dayMs) / _dayMs;
        delta = playbackPreference(ev) / (1 + days / 14);
      } else if (ev.preference != null) {
        final days = (nowMs - ev.playedAt).clamp(0, 365 * _dayMs) / _dayMs;
        delta = ev.preference! / (1 + days / 14);
      } else if (ev.wasEarlySkip) {
        // Skipped < 30s applies a clear negative signal in that context.
        delta -= 4.5 * recencyDecay;
      } else {
        final durationBoost = (ev.listenedMs / 60000.0).clamp(0.25, 3.5);
        delta += durationBoost * 1.4 * recencyDecay;
        if (ev.wasRepeat) {
          delta += 3.0 * recencyDecay;
        }
      }

      songContextScores[ev.songKey] =
          (songContextScores[ev.songKey] ?? 0) + delta;

      final pSongs = phaseSongScores.putIfAbsent(
        phase,
        () => <String, double>{},
      );
      pSongs[ev.songKey] = (pSongs[ev.songKey] ?? 0) + delta;

      if (song != null) {
        final pEmotions = phaseEmotionScores.putIfAbsent(
          phase,
          () => <EmotionCluster, double>{},
        );
        final emotion = classifyEmotion(song);
        pEmotions[emotion] = (pEmotions[emotion] ?? 0) + delta;

        final pArtists = phaseArtistScores.putIfAbsent(
          phase,
          () => <String, double>{},
        );
        for (final raw in song.artist.split(',')) {
          final trimmed = raw.trim();
          final lower = trimmed.toLowerCase();
          if (lower.isEmpty || lower == 'unknown artist') continue;
          artistDisplay.putIfAbsent(lower, () => trimmed);
          pArtists[lower] = (pArtists[lower] ?? 0) + delta;
        }
      }
    }

    final phaseTopArtists = <DayPhase, List<String>>{};
    for (final entry in phaseArtistScores.entries) {
      final ranked = entry.value.entries.where((e) => e.value > 0).toList()
        ..sort((a, b) => b.value.compareTo(a.value));
      phaseTopArtists[entry.key] = ranked
          .take(4)
          .map((e) => artistDisplay[e.key] ?? e.key)
          .toList();
    }

    return ContextTasteSummary(
      songContextScores: songContextScores,
      phaseSongScores: phaseSongScores,
      phaseArtistScores: phaseArtistScores,
      phaseEmotionScores: phaseEmotionScores,
      phaseTopArtists: phaseTopArtists,
    );
  }

  static double listenScore({
    required int listenedMs,
    required int durationMs,
    required bool skipped,
    bool automatic = false,
    bool replay = false,
  }) {
    if (listenedMs < 500) return 0;
    // Ten minutes of active listening is strong evidence for a long mix.
    final window = durationMs > 0 ? durationMs.clamp(1, 750000) : 240000;
    final fraction = listenedMs / window;
    double score;
    if (fraction >= .8) {
      score = 5;
    } else if (skipped && listenedMs < 10000) {
      score = -5;
    } else if (fraction < .25) {
      score = skipped ? -2 : 0;
    } else {
      score = fraction < .5 ? 1 : 3;
    }
    if (score > 0 && replay && !automatic) score += 6;
    return automatic && score > 0 ? score * .65 : score;
  }

  static double playbackPreference(ListeningContextEvent event) {
    switch (event.endReason) {
      case PlaybackEndReason.error:
      case PlaybackEndReason.sleepTimer:
        return 0;
      case PlaybackEndReason.legacy:
        return event.preference ??
            listenScore(
              listenedMs: event.listenedMs,
              durationMs: event.durationMs,
              skipped: event.wasEarlySkip,
              automatic: event.automatic,
              replay: event.wasRepeat,
            );
      default:
        final score = listenScore(
          listenedMs: event.listenedMs,
          durationMs: event.durationMs,
          skipped: event.endReason == PlaybackEndReason.skipped,
          automatic: event.automatic,
          replay: event.wasRepeat,
        );
        final sourceWeight = switch (event.source) {
          PlaybackSource.search => 1.15,
          PlaybackSource.recommendation => .85,
          PlaybackSource.peaceful => .5,
          _ => 1.0,
        };
        if (score < 0) {
          return score * sourceWeight * (event.automatic ? .4 : .65);
        }
        if (event.endReason == PlaybackEndReason.replaced ||
            event.endReason == PlaybackEndReason.stopped) {
          return score * sourceWeight * .5;
        }
        return score * sourceWeight;
    }
  }

  /// Rank an adaptive queue for the current session using recent plays and skips.
  List<Song> rankUpNext(
    List<Song> candidates, {
    required List<Song> library,
    required List<ListeningContextEvent> events,
    Song? currentSong,
    DateTime? now,
  }) {
    final cutoff = (now ?? DateTime.now())
        .subtract(const Duration(minutes: 45))
        .millisecondsSinceEpoch;
    final recent = events.where((event) => event.playedAt >= cutoff).toList()
      ..sort((a, b) => b.playedAt.compareTo(a.playedAt));
    final signals = recent
        .where((event) => playbackPreference(event) != 0)
        .take(12)
        .toList();
    final byKey = {
      for (final song in [...library, ...candidates]) song.songKey: song,
    };
    if (currentSong != null) byKey[currentSong.songKey] = currentSong;

    double similarity(Song a, Song b) {
      final artists = a.artist
          .toLowerCase()
          .split(',')
          .map((name) => name.trim())
          .toSet();
      final sharedArtist = b.artist
          .toLowerCase()
          .split(',')
          .any(
            (name) =>
                name.trim().isNotEmpty &&
                name.trim() != 'unknown artist' &&
                artists.contains(name.trim()),
          );
      return (sharedArtist ? 2.0 : 0.0) +
          (a.genre.isNotEmpty && a.genre.toLowerCase() == b.genre.toLowerCase()
              ? 1.0
              : 0.0) +
          (a.category == b.category ? .75 : 0.0);
    }

    final lastOutcome = recent
        .where((event) => event.songKey == currentSong?.songKey)
        .firstOrNull;
    final useSeed =
        currentSong != null &&
        (lastOutcome == null || playbackPreference(lastOutcome) > 0);
    final ranked =
        candidates.indexed.map((entry) {
          final (index, song) = entry;
          var score = useSeed ? similarity(currentSong, song) : 0.0;
          for (final (offset, event) in signals.indexed) {
            final previous = byKey[event.songKey];
            if (previous == null) continue;
            final affinity = song.songKey == event.songKey
                ? 3.0
                : similarity(previous, song);
            score += affinity * playbackPreference(event) / (offset + 2);
          }
          return (song: song, score: score, index: index);
        }).toList()..sort((a, b) {
          final score = b.score.compareTo(a.score);
          return score == 0 ? a.index.compareTo(b.index) : score;
        });
    return ranked.map((item) => item.song).toList();
  }

  TasteProfile buildProfile(
    List<Song> library, {
    List<String> favoriteArtists = const [],
    List<String> favoriteMoods = const [],
    List<ListeningContextEvent> contextEvents = const [],
    DateTime? now,
    Song? currentSong,
  }) {
    final artistScores = <String, double>{};
    final artistDisplay = <String, String>{};
    final categoryScores = <String, double>{};
    for (final mood in favoriteMoods) {
      categoryScores[mood] = 12;
    }
    final genreScores = <String, double>{};
    final genreDisplay = <String, String>{};
    final moodScores = <String, double>{};

    final nowMs = (now ?? DateTime.now()).millisecondsSinceEpoch;
    final outcomes = buildContextSummary(
      library,
      contextEvents,
      now: now,
    ).songContextScores;
    const dayMs = 86400000;

    void addWeight(Song song, double weight) {
      final cat = song.category.trim();
      if (cat.isNotEmpty) {
        categoryScores[cat] = (categoryScores[cat] ?? 0) + weight;
      }

      for (final rawArtist in song.artist.split(',')) {
        final trimmed = rawArtist.trim();
        final lower = trimmed.toLowerCase();
        if (lower.isEmpty || lower == 'unknown artist') continue;
        artistDisplay.putIfAbsent(lower, () => trimmed);
        artistScores[lower] = (artistScores[lower] ?? 0) + weight;
      }

      for (final token in _splitTokens(song.genre)) {
        final lower = token.toLowerCase();
        genreDisplay.putIfAbsent(lower, () => token);
        genreScores[lower] = (genreScores[lower] ?? 0) + weight;
      }

      for (final token in _splitTokens(song.mood)) {
        final lower = token.toLowerCase();
        moodScores[lower] = (moodScores[lower] ?? 0) + weight;
      }
    }

    for (final artist in favoriteArtists) {
      final key = artist.trim().toLowerCase();
      if (key.isEmpty) continue;
      artistDisplay[key] = artist.trim();
      artistScores[key] = 8;
    }
    for (final song in library) {
      if (song.isRemoved) continue;
      var w = 0.0;
      if (song.isLiked) w += 8.0;
      if (song.isCustom) w += 2.0;
      final measured = outcomes[song.songKey];
      if (measured != null) {
        addWeight(song, w + measured.clamp(-10.0, 16.0));
        continue;
      }
      if (song.playCount > 0) {
        // Cap play-count influence at 2 so overplayed songs don't monopolize taste.
        w += (song.playCount.clamp(1, maxRepeatsPerWindow)) * 1.1;
      }
      if (song.totalListenMs > 0) {
        w += (song.totalListenMs / 60000.0).clamp(0.0, 6.0) * 1.5;
      }
      if (song.fullPlayCount > 0) {
        w += song.fullPlayCount * 2.0;
      }
      if (song.lastPlayedAt != null) {
        final age = nowMs - song.lastPlayedAt!;
        if (age <= dayMs) {
          w += 2.0;
        } else if (age <= 7 * dayMs) {
          w += 1.0;
        }
      }
      if (!song.isLiked && song.earlySkipCount > 0) {
        w = (w - song.earlySkipCount * 3.0).clamp(-6.0, double.infinity);
      }
      if (w != 0) addWeight(song, w);
    }

    if (currentSong != null) {
      addWeight(currentSong, 5.5);
    }

    final sortedArtists =
        artistScores.entries.where((e) => e.value > 0).toList()
          ..sort((a, b) => b.value.compareTo(a.value));
    final sortedGenres = genreScores.entries.where((e) => e.value > 0).toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final sortedCategories =
        categoryScores.entries.where((e) => e.value > 0).toList()
          ..sort((a, b) => b.value.compareTo(a.value));

    return TasteProfile(
      artistScores: artistScores,
      categoryScores: categoryScores,
      genreScores: genreScores,
      moodScores: moodScores,
      topArtists: sortedArtists
          .take(8)
          .map((e) => artistDisplay[e.key] ?? e.key)
          .toList(),
      topGenres: sortedGenres
          .take(6)
          .map((e) => genreDisplay[e.key] ?? e.key)
          .toList(),
      dominantCategory: sortedCategories.isNotEmpty
          ? sortedCategories.first.key
          : (currentSong?.category ?? 'Happy'),
    );
  }

  /// Hybrid ranking combining long-term [profile], [currentSong], real-time
  /// [DayPhase], and SQLite [contextEvents] (duration, repeats, and <30s skips).
  List<RecommendedSong> recommendFromLibrary(
    List<Song> library, {
    Song? currentSong,
    TasteProfile? tasteProfile,
    List<ListeningContextEvent> contextEvents = const [],
    DateTime? now,
    int limit = 15,
  }) {
    final profile =
        tasteProfile ??
        buildProfile(
          library,
          currentSong: currentSong,
          contextEvents: contextEvents,
          now: now,
        );
    final phase = currentDayPhase(now: now);
    final contextSummary = buildContextSummary(
      library,
      contextEvents,
      now: now,
    );
    final phaseSongMap = contextSummary.phaseSongScores[phase] ?? const {};
    final phaseArtistMap = contextSummary.phaseArtistScores[phase] ?? const {};
    final phaseEmotionMap =
        contextSummary.phaseEmotionScores[phase] ?? const {};

    final currentArtists = currentSong != null
        ? currentSong.artist
              .split(',')
              .map((a) => a.trim().toLowerCase())
              .where((a) => a.isNotEmpty)
              .toSet()
        : <String>{};
    final currentGenres = currentSong != null
        ? _splitTokens(currentSong.genre).map((g) => g.toLowerCase()).toSet()
        : <String>{};
    final currentMoods = currentSong != null
        ? _splitTokens(currentSong.mood).map((m) => m.toLowerCase()).toSet()
        : <String>{};
    final currentEmotion = currentSong != null
        ? classifyEmotion(currentSong)
        : null;

    final nowMs = (now ?? DateTime.now()).millisecondsSinceEpoch;
    final scored = <RecommendedSong>[];

    for (final song in library) {
      if (song.isRemoved) continue;
      if (currentSong != null && song.songKey == currentSong.songKey) continue;
      final recentScore = contextSummary.songContextScores[song.songKey];
      if (!song.isLiked &&
          (recentScore != null
              ? recentScore <= -4
              : song.earlySkipCount > song.fullPlayCount)) {
        continue;
      }
      final recent24h = _countRecent24hPlays(song, contextEvents, nowMs);
      // Enforce max-2-repeats guard so no song keeps repeating in recommendations.
      if (recent24h >= maxRepeatsPerWindow) continue;

      var score = 0.0;
      String? reason;

      final songArtists = song.artist
          .split(',')
          .map((a) => a.trim())
          .where((a) => a.isNotEmpty)
          .toList();

      for (final a in songArtists) {
        final lower = a.toLowerCase();
        if (currentArtists.contains(lower)) {
          score += 8.0;
          reason ??= 'More from $a';
        }
        final artistAffinity = profile.artistScores[lower] ?? 0;
        score += artistAffinity * 1.4;
        score += (phaseArtistMap[lower] ?? 0) * 0.7;
        if (artistAffinity > 0) reason ??= 'More from $a';
      }

      if (currentSong != null &&
          song.category.toLowerCase() == currentSong.category.toLowerCase()) {
        score += 3.5;
        reason ??= 'Matches ${currentSong.category} vibe';
      }
      final categoryAffinity = profile.categoryScores[song.category] ?? 0;
      score += categoryAffinity * 0.25;

      for (final g in _splitTokens(song.genre)) {
        final lower = g.toLowerCase();
        if (currentGenres.contains(lower)) {
          score += 3.0;
          reason ??= 'Similar $g sound';
        }
        final affinity = profile.genreScores[lower] ?? 0;
        score += affinity * 0.2;
        if (affinity > 0) reason ??= 'Matches your $g picks';
      }

      for (final m in _splitTokens(song.mood)) {
        final lower = m.toLowerCase();
        if (currentMoods.contains(lower)) {
          score += 2.5;
          reason ??= 'Similar $m mood';
        }
        final affinity = profile.moodScores[lower] ?? 0;
        score += affinity * 0.15;
        if (affinity > 0) reason ??= 'Matches your $m picks';
      }

      // Context-aware hybrid weighting (time-of-day emotion + SQLite history).
      final emotion = classifyEmotion(song);
      if (currentEmotion != null && emotion == currentEmotion) {
        score += 4.5;
        reason ??= 'Matches ${emotion.label} vibe';
      }
      score += _phaseEmotionAffinity(phase, emotion) * 0.55;
      score += (phaseEmotionMap[emotion] ?? 0) * 0.35;
      score += (contextSummary.songContextScores[song.songKey] ?? 0) * 0.45;
      final phaseSongDelta = phaseSongMap[song.songKey] ?? 0;
      score += phaseSongDelta * 0.85;
      if (phaseSongDelta >= 3.0) {
        reason ??= 'On repeat this ${phase.name}';
      }

      // Keep listening frequency low (boost fresh 0-2 play tracks; decay >2 plays).
      score += frequencyScoreAdjustment(song, recent24hPlays: recent24h);
      if (song.isLiked) {
        score += 1.5;
      }

      if (recentScore == null && song.earlySkipCount == 1 && !song.isLiked) {
        score -= 12.0;
      }
      if (song.fullPlayCount > 0) {
        score += song.fullPlayCount.clamp(0, maxRepeatsPerWindow) * 1.2;
      }
      if (song.totalListenMs > 0) {
        score += (song.totalListenMs / 60000.0).clamp(0.0, 2.5);
      }

      if (score > 0) {
        scored.add(
          RecommendedSong(
            song: song,
            score: score,
            reason:
                reason ??
                (categoryAffinity > 0
                    ? 'More from your ${song.category} picks'
                    : 'Explore ${song.category} music'),
          ),
        );
      }
    }

    scored.sort((a, b) {
      final byScore = b.score.compareTo(a.score);
      return byScore != 0 ? byScore : a.song.songKey.compareTo(b.song.songKey);
    });
    if (limit < 5 || scored.length <= limit) return scored.take(limit).toList();
    final picks = scored.take((limit * .60).round()).toList();
    final remaining = scored.skip(picks.length).toList();
    final discovery = remaining
        .where((r) => r.score > 0 && r.song.playCount == 0 && !r.song.isLiked)
        .take((limit * .25).round())
        .toList();
    picks.addAll(discovery);
    remaining.removeWhere(discovery.contains);
    final artists = picks.map((r) => r.song.artist.toLowerCase()).toSet();
    final explore = remaining.reversed
        .where(
          (r) =>
              r.score > 0 &&
              r.song.earlySkipCount == 0 &&
              artists.add(r.song.artist.toLowerCase()),
        )
        .take((limit - picks.length).clamp(0, (limit * .15).round()))
        .toList();
    picks.addAll(explore);
    picks.addAll(
      remaining.where((r) => !explore.contains(r)).take(limit - picks.length),
    );
    return picks;
  }

  /// Queries JioSaavn using hybrid taste + real-time context ([DayPhase] &
  /// [contextEvents]) to discover new songs NOT already in [allExistingSongs].
  Future<List<DiscoveredRecommendation>> discoverNewSongs({
    required List<Song> allExistingSongs,
    List<String> favoriteArtists = const [],
    List<String> favoriteMoods = const [],
    Song? currentSong,
    List<ListeningContextEvent> contextEvents = const [],
    DateTime? now,
    JioSaavnService? jiosaavn,
    int limit = 15,
  }) async {
    final service = jiosaavn ?? JioSaavnService.instance;
    final visibleLibrary = allExistingSongs.where((s) => !s.isRemoved).toList();
    final profile = buildProfile(
      visibleLibrary,
      favoriteArtists: favoriteArtists,
      favoriteMoods: favoriteMoods,
      currentSong: currentSong,
      contextEvents: contextEvents,
      now: now,
    );
    final phase = currentDayPhase(now: now);
    final contextSummary = buildContextSummary(
      visibleLibrary,
      contextEvents,
      now: now,
    );

    final queries = <({String query, String reason, String category})>[];
    final contextArtists =
        contextSummary.phaseTopArtists[phase] ?? const <String>[];
    for (final artist in contextArtists.take(2)) {
      queries.add((
        query: '$artist ${_phaseMoodSeed(phase)}',
        reason: 'Picked for your ${phase.name} vibe • $artist',
        category: _phaseDefaultCategory(
          phase,
          fallback: profile.dominantCategory,
        ),
      ));
    }

    switch (phase) {
      case DayPhase.morning:
        queries.addAll(const [
          (
            query: 'Without Me Eminem',
            reason: 'Morning Cortisol & Dopamine boost',
            category: 'Enjoyment',
          ),
          (
            query: 'Where Have You Been Rihanna',
            reason: 'High-energy morning ignition',
            category: 'Enjoyment',
          ),
          (
            query: 'As It Was Harry Styles',
            reason: 'Upbeat morning momentum',
            category: 'Happy',
          ),
        ]);
      case DayPhase.afternoon:
        queries.addAll(const [
          (
            query: 'upbeat focus pop workout hits',
            reason: 'Afternoon focus & momentum',
            category: 'Enjoyment',
          ),
          (
            query: 'feel good rhythmic pop',
            reason: 'Midday groove & energy',
            category: 'Happy',
          ),
        ]);
      case DayPhase.evening:
        queries.addAll(const [
          (
            query: 'soulful acoustic evening unwind',
            reason: 'Evening cortisol reset',
            category: 'Happy',
          ),
          (
            query: 'warm nostalgic acoustic hits',
            reason: 'Golden hour nostalgia',
            category: 'Lonely',
          ),
        ]);
      case DayPhase.night:
        queries.addAll(const [
          (
            query: 'lofi chill late night beats',
            reason: 'Late-night parasympathetic calm',
            category: 'Lonely',
          ),
          (
            query: 'smooth midnight r&b chill',
            reason: 'Calm & low-arousal night unwind',
            category: 'Lonely',
          ),
        ]);
    }

    if (currentSong != null) {
      final firstArtist = currentSong.artist.split(',').first.trim();
      if (firstArtist.isNotEmpty) {
        queries.add((
          query: firstArtist,
          reason: 'Similar to ${currentSong.title}',
          category: currentSong.category,
        ));
      }
    }
    for (final artist in profile.topArtists.take(3)) {
      if (queries.any((q) => q.query.toLowerCase() == artist.toLowerCase())) {
        continue;
      }
      queries.add((
        query: artist,
        reason: 'Matches your taste in $artist',
        category: profile.dominantCategory,
      ));
    }
    if (profile.topGenres.isNotEmpty) {
      queries.add((
        query: '${profile.topGenres.first} ${_phaseMoodSeed(phase)}',
        reason: '${profile.topGenres.first} • ${phase.name} picks',
        category: profile.dominantCategory,
      ));
    }

    final discovered = <DiscoveredRecommendation>[];
    final seenKeys = <String>{};

    // Put learned artists ahead of generic time-of-day seeds.
    final personalized = queries
        .where((q) => profile.topArtists.contains(q.query))
        .toList();
    final preferred = [
      for (final artist in favoriteArtists)
        (
          query: artist,
          reason: 'From your favorite artists',
          category: profile.dominantCategory,
        ),
    ];
    final ordered = [
      ...preferred,
      ...personalized,
      ...queries.where((q) => !personalized.contains(q)),
    ];
    final queried = <String>{};
    final perArtist = favoriteArtists.isEmpty
        ? 4
        : (limit ~/ favoriteArtists.length).clamp(1, 4);
    for (final q
        in ordered
            .where((q) => queried.add(q.query.toLowerCase()))
            .take(5 + favoriteArtists.length)) {
      if (discovered.length >= limit) break;
      try {
        final results = await service.searchSongs(q.query, limit: 10);
        var accepted = 0;
        for (final track in results) {
          if (discovered.length >= limit || accepted >= perArtist) break;
          if (track.downloadUrls.isEmpty) continue;
          if (favoriteArtists.contains(q.query) &&
              !track.artist.toLowerCase().contains(q.query.toLowerCase())) {
            continue;
          }
          final key = Song.computeKey(track.title, track.artist);
          if (!seenKeys.add(key)) continue;

          final ytLike = YouTubePlaylistTrack(
            videoId: track.id,
            title: track.title,
            artist: track.artist,
          );
          if (YouTubePlaylistService.isDuplicateTrack(
            ytLike,
            allExistingSongs,
          )) {
            continue;
          }

          accepted++;
          discovered.add(
            DiscoveredRecommendation(
              track: track,
              suggestedCategory: q.category,
              reason: q.reason,
            ),
          );
        }
      } catch (_) {
        // Continue with remaining taste queries if one fails.
      }
    }

    return discovered;
  }

  static String _phaseMoodSeed(DayPhase phase) {
    switch (phase) {
      case DayPhase.morning:
        return 'upbeat hits';
      case DayPhase.afternoon:
        return 'pop groove';
      case DayPhase.evening:
        return 'acoustic';
      case DayPhase.night:
        return 'lofi chill';
    }
  }

  static String _phaseDefaultCategory(
    DayPhase phase, {
    required String fallback,
  }) {
    switch (phase) {
      case DayPhase.morning:
      case DayPhase.afternoon:
        return 'Enjoyment';
      case DayPhase.evening:
        return fallback;
      case DayPhase.night:
        return 'Lonely';
    }
  }

  static Iterable<String> _splitTokens(String raw) {
    return raw
        .split(RegExp(r'[/,&]+'))
        .map((t) => t.trim())
        .where(
          (t) =>
              t.isNotEmpty &&
              t.toLowerCase() != 'custom' &&
              t.toLowerCase() != 'discovered' &&
              t.toLowerCase() != 'imported',
        );
  }

  /// Classifies a [song] into a fine-grained common emotion cluster based on
  /// its mood, genre, title, and category metadata.
  EmotionCluster classifyEmotion(Song song) {
    final text = '${song.mood} ${song.genre} ${song.title} ${song.category}'
        .toLowerCase();

    final scores = <EmotionCluster, int>{
      for (final c in EmotionCluster.values) c: 0,
    };

    void scoreKeywords(EmotionCluster cluster, List<String> words, int weight) {
      for (final w in words) {
        if (text.contains(w)) {
          scores[cluster] = scores[cluster]! + weight;
        }
      }
    }

    scoreKeywords(EmotionCluster.euphoria, const [
      'party',
      'dance',
      'anthem',
      'hype',
      'club',
      'edm',
      'electronic',
      'upbeat',
      'flirtatious',
      'energetic',
      'enjoyment',
      'banger',
      'remix',
    ], 3);
    scoreKeywords(EmotionCluster.heartbreak, const [
      'lonely',
      'sad',
      'melancholic',
      'heartbreak',
      'breakup',
      'pain',
      'alone',
      'miss',
      'cry',
      'tears',
      'indie rock',
      'acoustic',
      'sorrow',
    ], 3);
    scoreKeywords(EmotionCluster.warmth, const [
      'romantic',
      'love',
      'soulful',
      'nostalgic',
      'bollywood',
      'heart',
      'affection',
      'warm',
      'memories',
      'ishq',
      'pyaar',
      'tum',
      'dil',
    ], 3);
    scoreKeywords(EmotionCluster.chill, const [
      'chill',
      'lofi',
      'lo-fi',
      'smooth',
      'r&b',
      'rnb',
      'calm',
      'sleep',
      'unplugged',
      'late night',
      'ambient',
      'slowed',
      'reverb',
      'soft',
    ], 3);
    scoreKeywords(EmotionCluster.sunshine, const [
      'happy',
      'sunny',
      'cheerful',
      'joy',
      'feel good',
      'smile',
      'bright',
      'pop',
      'good vibes',
      'refreshing',
    ], 2);

    // Category tie-breakers when metadata is sparse.
    switch (song.category.trim().toLowerCase()) {
      case 'lonely':
        scores[EmotionCluster.heartbreak] =
            scores[EmotionCluster.heartbreak]! + 2;
      case 'enjoyment':
        scores[EmotionCluster.euphoria] = scores[EmotionCluster.euphoria]! + 2;
      case 'happy':
        scores[EmotionCluster.sunshine] = scores[EmotionCluster.sunshine]! + 2;
    }

    EmotionCluster best = EmotionCluster.sunshine;
    var bestScore = -1;
    for (final entry in scores.entries) {
      if (entry.value > bestScore) {
        bestScore = entry.value;
        best = entry.key;
      }
    }
    return best;
  }

  /// Segregates all non-removed songs in [library] into common emotion groups.
  List<EmotionCollection> segregateByEmotion(List<Song> library) {
    final grouped = <EmotionCluster, List<Song>>{};
    for (final song in library) {
      if (song.isRemoved) continue;
      final emotion = classifyEmotion(song);
      grouped.putIfAbsent(emotion, () => <Song>[]).add(song);
    }

    final collections = <EmotionCollection>[];
    for (final entry in grouped.entries) {
      final artists = entry.value
          .map((s) => s.artist.split(',').first.trim())
          .where((a) => a.isNotEmpty)
          .toSet()
          .take(3)
          .toList();
      collections.add(
        EmotionCollection(
          emotion: entry.key,
          songs: entry.value,
          topArtists: artists,
        ),
      );
    }

    collections.sort((a, b) => b.songs.length.compareTo(a.songs.length));
    return collections;
  }

  /// Analyzes a [song]'s title, mood, genre, and category to describe the
  /// feeling it evokes, the creative intention behind it, and its core message.
  SongInsight analyzeSongInsight(Song song) {
    final emotion = classifyEmotion(song);
    final title = song.title.trim().isNotEmpty
        ? song.title.trim()
        : 'This track';
    final rawArtist = song.artist.trim();
    final hasArtist =
        rawArtist.isNotEmpty && rawArtist.toLowerCase() != 'unknown artist';
    final byArtist = hasArtist ? ' by $rawArtist' : '';
    final moodTokens = _splitTokens(song.mood).toList();
    final genreTokens = _splitTokens(song.genre).toList();
    final moodPhrase = moodTokens.isNotEmpty
        ? moodTokens.take(2).join(' & ').toLowerCase()
        : song.category.toLowerCase();
    final genrePhrase = genreTokens.isNotEmpty
        ? genreTokens.first
        : song.category;

    final text = '${song.title} ${song.mood} ${song.genre} ${song.category}'
        .toLowerCase();

    bool hasAny(List<String> keywords) => keywords.any(text.contains);

    final isHeartbreakLoss = hasAny(const [
      'heartbreak',
      'breakup',
      'cry',
      'tears',
      'pain',
      'sorrow',
      'alone',
      'lonely',
      'miss',
      'goodbye',
      'broken',
      'judai',
      'dard',
      'tanhai',
      'bewafa',
      'alvida',
      'sad',
    ]);
    final isDevotionLove = hasAny(const [
      'love',
      'romantic',
      'ishq',
      'pyaar',
      'dil',
      'tum',
      'jaan',
      'mohabbat',
      'affection',
      'forever',
      'soulmate',
      'crush',
      'serenade',
      'dua',
      'heart',
    ]);
    final isLateNightCalm = hasAny(const [
      'late night',
      'midnight',
      'night',
      'sleep',
      'lofi',
      'lo-fi',
      'ambient',
      'slowed',
      'reverb',
      'unplugged',
      'calm',
      'rain',
      'moon',
      'dream',
      'chill',
    ]);
    final isHighEnergy = hasAny(const [
      'party',
      'dance',
      'club',
      'edm',
      'banger',
      'hype',
      'anthem',
      'remix',
      'celebrat',
      'groove',
      'pump',
      'dj',
      'nach',
      'josh',
      'upbeat',
      'energetic',
    ]);
    final isNostalgiaReflection = hasAny(const [
      'nostalgic',
      'nostalgia',
      'memories',
      'memory',
      'retro',
      'classic',
      'reflect',
      'melanchol',
      'acoustic',
      'folk',
      'yaad',
      'bittersweet',
      'past',
    ]);
    final isSunlitOptimism = hasAny(const [
      'sunny',
      'sunshine',
      'bright',
      'cheerful',
      'smile',
      'joy',
      'happy',
      'good vibes',
      'refreshing',
      'morning',
      'hope',
      'freedom',
      'uplifting',
    ]);

    if (isHeartbreakLoss ||
        (emotion == EmotionCluster.heartbreak && !isNostalgiaReflection)) {
      return SongInsight(
        feeling: 'Raw vulnerability, quiet ache, and emotional release',
        intention: 'To give voice to unspoken hurt and sit beside you through solitude',
        message:
            '"$title"$byArtist leans into a $moodPhrase $genrePhrase pulse to remind you that feeling the weight of loss is part of healing.',
        mentalBenefit: 'Iso-principle regulation: matching sadness co-activates the amygdala & prefrontal cortex to release emotional tension.',
        emotion: emotion,
      );
    }

    if (isDevotionLove ||
        (emotion == EmotionCluster.warmth && !isNostalgiaReflection)) {
      return SongInsight(
        feeling: 'Tender affection, closeness, and heartfelt devotion',
        intention: 'To capture the warmth of cherishing someone deeply without holding back',
        message:
            'Through its $moodPhrase $genrePhrase phrasing, "$title"$byArtist speaks to wholehearted commitment and the quiet pull of love.',
        mentalBenefit: 'Engages reward & bonding circuits, increasing oxytocin warmth and lowering HPA-axis stress cortisol.',
        emotion: emotion,
      );
    }

    if (isLateNightCalm || emotion == EmotionCluster.chill) {
      return SongInsight(
        feeling: 'Unrushed stillness, late-night ease, and grounded calm',
        intention: 'To slow down a racing mind and create a soft, unbothered headspace',
        message:
            '"$title"$byArtist settles into a $moodPhrase $genrePhrase groove made for quiet hours when the noise fades and thoughts clear.',
        mentalBenefit: 'Slows heart rate via neural entrainment, boosts parasympathetic tone, and supports evening melatonin.',
        emotion: emotion,
      );
    }

    if (isHighEnergy || emotion == EmotionCluster.euphoria) {
      return SongInsight(
        feeling: 'Electric momentum, confidence, and shared celebration',
        intention: 'To ignite the room, lift your pulse, and turn the moment into a celebration',
        message:
            'Driven by a $moodPhrase $genrePhrase rush, "$title"$byArtist pushes you to let go of hesitation and move with the high.',
        mentalBenefit: 'Triggers striatal dopamine surges and morning-aligned alertness, lifting motivation and clearing sluggishness.',
        emotion: emotion,
      );
    }

    if (isNostalgiaReflection || emotion == EmotionCluster.warmth) {
      return SongInsight(
        feeling: 'Bittersweet nostalgia, reflection, and lingering memories',
        intention: 'To revisit moments that shaped you and honor how far you have come',
        message:
            '"$title"$byArtist carries a $moodPhrase $genrePhrase warmth that brings familiar faces, places, and seasons back into focus.',
        mentalBenefit: 'Connects autobiographical hippocampus memories with reward pathways to ground mood and reduce anxiety.',
        emotion: emotion,
      );
    }

    if (isSunlitOptimism || emotion == EmotionCluster.sunshine) {
      return SongInsight(
        feeling: 'Lighthearted joy, clarity, and sunlit optimism',
        intention: 'To brighten your outlook and keep an easy, hopeful rhythm in your step',
        message:
            'With its $moodPhrase $genrePhrase lift, "$title"$byArtist celebrates simple joys and fresh-start energy.',
        mentalBenefit: 'Promotes positive cognitive reappraisal and steady dopamine-serotonin tone for daytime focus.',
        emotion: emotion,
      );
    }

    return SongInsight(
      feeling: 'Balanced $moodPhrase resonance',
      intention: 'To match your ${song.category.toLowerCase()} headspace',
      message:
          '"$title"$byArtist blends $moodPhrase and $genrePhrase textures to fit the moment naturally.',
      mentalBenefit: 'Supports steady emotional regulation and intentional mood alignment.',
      emotion: emotion,
    );
  }

  static bool _isDislikedByEarlySkip(Song song) =>
      song.earlySkipCount >= 2 ||
      (song.earlySkipCount > song.fullPlayCount && !song.isLiked);

  static DayPhase dayPhaseForHour(int hour) {
    if (hour >= 6 && hour < 12) return DayPhase.morning;
    if (hour >= 12 && hour < 17) return DayPhase.afternoon;
    if (hour >= 17 && hour < 21) return DayPhase.evening;
    return DayPhase.night;
  }

  /// Returns the current biological/circadian phase for music selection.
  DayPhase currentDayPhase({DateTime? now}) =>
      dayPhaseForHour((now ?? DateTime.now()).hour);

  static double _phaseEmotionAffinity(DayPhase phase, EmotionCluster emotion) {
    switch (phase) {
      case DayPhase.morning:
        if (emotion == EmotionCluster.euphoria) return 10.0;
        if (emotion == EmotionCluster.sunshine) return 8.0;
        if (emotion == EmotionCluster.warmth) return 2.0;
        return -3.0;
      case DayPhase.afternoon:
        if (emotion == EmotionCluster.sunshine ||
            emotion == EmotionCluster.euphoria) {
          return 8.0;
        }
        if (emotion == EmotionCluster.chill) return 5.0;
        if (emotion == EmotionCluster.warmth) return 4.0;
        return 0.0;
      case DayPhase.evening:
        if (emotion == EmotionCluster.warmth) return 9.0;
        if (emotion == EmotionCluster.chill) return 7.0;
        if (emotion == EmotionCluster.heartbreak) return 5.0;
        if (emotion == EmotionCluster.sunshine) return 4.0;
        return 0.0;
      case DayPhase.night:
        if (emotion == EmotionCluster.chill) return 10.0;
        if (emotion == EmotionCluster.heartbreak ||
            emotion == EmotionCluster.warmth) {
          return 7.0;
        }
        if (emotion == EmotionCluster.euphoria) return -4.0;
        return 0.0;
    }
  }

  /// Ranks library songs specifically for [now]'s time-of-day neurochemical needs
  /// combined with SQLite [contextEvents] (listening duration, <30s skips, repeats).
  List<RecommendedSong> recommendForTimeOfDay(
    List<Song> library, {
    List<ListeningContextEvent> contextEvents = const [],
    DateTime? now,
    Song? currentSong,
    int limit = 15,
  }) {
    final phase = currentDayPhase(now: now);
    final profile = buildProfile(
      library,
      currentSong: currentSong,
      contextEvents: contextEvents,
      now: now,
    );
    final contextSummary = buildContextSummary(
      library,
      contextEvents,
      now: now,
    );
    final phaseSongMap = contextSummary.phaseSongScores[phase] ?? const {};
    final phaseArtistMap = contextSummary.phaseArtistScores[phase] ?? const {};
    final nowMs = (now ?? DateTime.now()).millisecondsSinceEpoch;
    final scored = <RecommendedSong>[];

    for (final song in library) {
      if (song.isRemoved) continue;
      if (_isDislikedByEarlySkip(song)) continue;
      final recent24h = _countRecent24hPlays(song, contextEvents, nowMs);
      if (recent24h >= maxRepeatsPerWindow) continue;

      final emotion = classifyEmotion(song);
      var score = _phaseEmotionAffinity(phase, emotion);

      score += frequencyScoreAdjustment(song, recent24hPlays: recent24h);
      if (song.isLiked) score += 2.5;
      if (song.fullPlayCount > 0) {
        score += song.fullPlayCount.clamp(0, maxRepeatsPerWindow) * 1.2;
      }
      if (song.earlySkipCount == 1 && !song.isLiked) score -= 10.0;
      score += (contextSummary.songContextScores[song.songKey] ?? 0) * 0.4;
      score += (phaseSongMap[song.songKey] ?? 0) * 0.9;
      for (final raw in song.artist.split(',')) {
        final lower = raw.trim().toLowerCase();
        if (lower.isNotEmpty) {
          score += (profile.artistScores[lower] ?? 0) * 0.4;
          score += (phaseArtistMap[lower] ?? 0) * 0.55;
        }
      }

      scored.add(
        RecommendedSong(
          song: song,
          score: score,
          reason: '${emotion.label} • ${phase.title.split(' • ').first}',
        ),
      );
    }

    scored.sort((a, b) => b.score.compareTo(a.score));
    return scored.take(limit).toList();
  }
}
