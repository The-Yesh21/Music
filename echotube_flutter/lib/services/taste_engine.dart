import 'package:flutter/material.dart';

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

/// On-device recommendation engine that builds a weighted taste profile
/// from the user's library, likes, play history, and currently playing track.
class TasteEngine {
  TasteEngine._();

  static final TasteEngine instance = TasteEngine._();

  TasteProfile buildProfile(
    List<Song> library, {
    Song? currentSong,
  }) {
    final artistScores = <String, double>{};
    final artistDisplay = <String, String>{};
    final categoryScores = <String, double>{};
    final genreScores = <String, double>{};
    final genreDisplay = <String, String>{};
    final moodScores = <String, double>{};

    final nowMs = DateTime.now().millisecondsSinceEpoch;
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

    for (final song in library) {
      if (song.isRemoved) continue;
      var w = 0.0;
      if (song.isLiked) w += 4.0;
      if (song.isCustom) w += 2.0;
      if (song.playCount > 0) {
        w += (song.playCount.clamp(1, 10)) * 1.2;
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

    final sortedArtists = artistScores.entries.where((e) => e.value > 0).toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final sortedGenres = genreScores.entries.where((e) => e.value > 0).toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final sortedCategories = categoryScores.entries
        .where((e) => e.value > 0)
        .toList()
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

  /// Ranks songs from the existing library based on [profile] and [currentSong].
  List<RecommendedSong> recommendFromLibrary(
    List<Song> library, {
    Song? currentSong,
    TasteProfile? tasteProfile,
    int limit = 15,
  }) {
    final profile =
        tasteProfile ?? buildProfile(library, currentSong: currentSong);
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

    final scored = <RecommendedSong>[];

    for (final song in library) {
      if (song.isRemoved) continue;
      if (currentSong != null && song.songKey == currentSong.songKey) continue;
      if (song.earlySkipCount >= 2 ||
          (song.earlySkipCount > song.fullPlayCount && !song.isLiked)) {
        continue;
      }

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

      // Surface fresh/unplayed gems in the user's taste instead of only overplayed tracks.
      if (song.playCount == 0) {
        score += 2.5;
      } else if (song.isLiked) {
        score += 1.5;
      }

      if (song.earlySkipCount == 1 && !song.isLiked) {
        score -= 12.0;
      }
      if (song.fullPlayCount > 0) {
        score += song.fullPlayCount * 1.5;
      }
      if (song.totalListenMs > 0) {
        score += (song.totalListenMs / 60000.0).clamp(0.0, 4.0);
      }

      if (score > 0) {
        scored.add(
          RecommendedSong(
            song: song,
            score: score,
            reason: reason ??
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
    return scored.take(limit).toList();
  }

  /// Queries JioSaavn using the user's taste profile & current track to discover
  /// new songs that are NOT already in [allExistingSongs].
  Future<List<DiscoveredRecommendation>> discoverNewSongs({
    required List<Song> allExistingSongs,
    Song? currentSong,
    JioSaavnService? jiosaavn,
    int limit = 15,
  }) async {
    final service = jiosaavn ?? JioSaavnService.instance;
    final visibleLibrary = allExistingSongs.where((s) => !s.isRemoved).toList();
    final profile = buildProfile(visibleLibrary, currentSong: currentSong);
    final phase = currentDayPhase();

    final queries = <({String query, String reason, String category})>[];
    if (phase == DayPhase.morning) {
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
        query: '${profile.topGenres.first} ${profile.dominantCategory}',
        reason: '${profile.topGenres.first} picks for you',
        category: profile.dominantCategory,
      ));
    }

    final discovered = <DiscoveredRecommendation>[];
    final seenKeys = <String>{};

    for (final q in queries.take(4)) {
      if (discovered.length >= limit) break;
      try {
        final results = await service.searchSongs(q.query, limit: 10);
        for (final track in results) {
          if (discovered.length >= limit) break;
          final key = Song.computeKey(track.title, track.artist);
          if (!seenKeys.add(key)) continue;

          final ytLike = YouTubePlaylistTrack(
            videoId: track.id,
            title: track.title,
            artist: track.artist,
          );
          if (YouTubePlaylistService.isDuplicateTrack(ytLike, allExistingSongs)) {
            continue;
          }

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

  static Iterable<String> _splitTokens(String raw) {
    return raw
        .split(RegExp(r'[/,&]+'))
        .map((t) => t.trim())
        .where((t) =>
            t.isNotEmpty &&
            t.toLowerCase() != 'custom' &&
            t.toLowerCase() != 'discovered' &&
            t.toLowerCase() != 'imported');
  }

  /// Classifies a [song] into a fine-grained common emotion cluster based on
  /// its mood, genre, title, and category metadata.
  EmotionCluster classifyEmotion(Song song) {
    final text =
        '${song.mood} ${song.genre} ${song.title} ${song.category}'.toLowerCase();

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
      'party', 'dance', 'anthem', 'hype', 'club', 'edm', 'electronic',
      'upbeat', 'flirtatious', 'energetic', 'enjoyment', 'banger', 'remix',
    ], 3);
    scoreKeywords(EmotionCluster.heartbreak, const [
      'lonely', 'sad', 'melancholic', 'heartbreak', 'breakup', 'pain',
      'alone', 'miss', 'cry', 'tears', 'indie rock', 'acoustic', 'sorrow',
    ], 3);
    scoreKeywords(EmotionCluster.warmth, const [
      'romantic', 'love', 'soulful', 'nostalgic', 'bollywood', 'heart',
      'affection', 'warm', 'memories', 'ishq', 'pyaar', 'tum', 'dil',
    ], 3);
    scoreKeywords(EmotionCluster.chill, const [
      'chill', 'lofi', 'lo-fi', 'smooth', 'r&b', 'rnb', 'calm', 'sleep',
      'unplugged', 'late night', 'ambient', 'slowed', 'reverb', 'soft',
    ], 3);
    scoreKeywords(EmotionCluster.sunshine, const [
      'happy', 'sunny', 'cheerful', 'joy', 'feel good', 'smile', 'bright',
      'pop', 'good vibes', 'refreshing',
    ], 2);

    // Category tie-breakers when metadata is sparse.
    switch (song.category.trim().toLowerCase()) {
      case 'lonely':
        scores[EmotionCluster.heartbreak] =
            scores[EmotionCluster.heartbreak]! + 2;
      case 'enjoyment':
        scores[EmotionCluster.euphoria] =
            scores[EmotionCluster.euphoria]! + 2;
      case 'happy':
        scores[EmotionCluster.sunshine] =
            scores[EmotionCluster.sunshine]! + 2;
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
    final title = song.title.trim().isNotEmpty ? song.title.trim() : 'This track';
    final rawArtist = song.artist.trim();
    final hasArtist =
        rawArtist.isNotEmpty && rawArtist.toLowerCase() != 'unknown artist';
    final byArtist = hasArtist ? ' by $rawArtist' : '';
    final moodTokens = _splitTokens(song.mood).toList();
    final genreTokens = _splitTokens(song.genre).toList();
    final moodPhrase = moodTokens.isNotEmpty
        ? moodTokens.take(2).join(' & ').toLowerCase()
        : song.category.toLowerCase();
    final genrePhrase =
        genreTokens.isNotEmpty ? genreTokens.first : song.category;

    final text =
        '${song.title} ${song.mood} ${song.genre} ${song.category}'.toLowerCase();

    bool hasAny(List<String> keywords) => keywords.any(text.contains);

    final isHeartbreakLoss = hasAny(const [
      'heartbreak', 'breakup', 'cry', 'tears', 'pain', 'sorrow', 'alone',
      'lonely', 'miss', 'goodbye', 'broken', 'judai', 'dard', 'tanhai',
      'bewafa', 'alvida', 'sad',
    ]);
    final isDevotionLove = hasAny(const [
      'love', 'romantic', 'ishq', 'pyaar', 'dil', 'tum', 'jaan', 'mohabbat',
      'affection', 'forever', 'soulmate', 'crush', 'serenade', 'dua', 'heart',
    ]);
    final isLateNightCalm = hasAny(const [
      'late night', 'midnight', 'night', 'sleep', 'lofi', 'lo-fi', 'ambient',
      'slowed', 'reverb', 'unplugged', 'calm', 'rain', 'moon', 'dream', 'chill',
    ]);
    final isHighEnergy = hasAny(const [
      'party', 'dance', 'club', 'edm', 'banger', 'hype', 'anthem', 'remix',
      'celebrat', 'groove', 'pump', 'dj', 'nach', 'josh', 'upbeat', 'energetic',
    ]);
    final isNostalgiaReflection = hasAny(const [
      'nostalgic', 'nostalgia', 'memories', 'memory', 'retro', 'classic',
      'reflect', 'melanchol', 'acoustic', 'folk', 'yaad', 'bittersweet', 'past',
    ]);
    final isSunlitOptimism = hasAny(const [
      'sunny', 'sunshine', 'bright', 'cheerful', 'smile', 'joy', 'happy',
      'good vibes', 'refreshing', 'morning', 'hope', 'freedom', 'uplifting',
    ]);

    if (isHeartbreakLoss ||
        (emotion == EmotionCluster.heartbreak && !isNostalgiaReflection)) {
      return SongInsight(
        feeling: 'Raw vulnerability, quiet ache, and emotional release',
        intention:
            'To give voice to unspoken hurt and sit beside you through solitude',
        message:
            '"$title"$byArtist leans into a $moodPhrase $genrePhrase pulse to remind you that feeling the weight of loss is part of healing.',
        mentalBenefit:
            'Iso-principle regulation: matching sadness co-activates the amygdala & prefrontal cortex to release emotional tension.',
        emotion: emotion,
      );
    }

    if (isDevotionLove ||
        (emotion == EmotionCluster.warmth && !isNostalgiaReflection)) {
      return SongInsight(
        feeling: 'Tender affection, closeness, and heartfelt devotion',
        intention:
            'To capture the warmth of cherishing someone deeply without holding back',
        message:
            'Through its $moodPhrase $genrePhrase phrasing, "$title"$byArtist speaks to wholehearted commitment and the quiet pull of love.',
        mentalBenefit:
            'Engages reward & bonding circuits, increasing oxytocin warmth and lowering HPA-axis stress cortisol.',
        emotion: emotion,
      );
    }

    if (isLateNightCalm || emotion == EmotionCluster.chill) {
      return SongInsight(
        feeling: 'Unrushed stillness, late-night ease, and grounded calm',
        intention:
            'To slow down a racing mind and create a soft, unbothered headspace',
        message:
            '"$title"$byArtist settles into a $moodPhrase $genrePhrase groove made for quiet hours when the noise fades and thoughts clear.',
        mentalBenefit:
            'Slows heart rate via neural entrainment, boosts parasympathetic tone, and supports evening melatonin.',
        emotion: emotion,
      );
    }

    if (isHighEnergy || emotion == EmotionCluster.euphoria) {
      return SongInsight(
        feeling: 'Electric momentum, confidence, and shared celebration',
        intention:
            'To ignite the room, lift your pulse, and turn the moment into a celebration',
        message:
            'Driven by a $moodPhrase $genrePhrase rush, "$title"$byArtist pushes you to let go of hesitation and move with the high.',
        mentalBenefit:
            'Triggers striatal dopamine surges and morning-aligned alertness, lifting motivation and clearing sluggishness.',
        emotion: emotion,
      );
    }

    if (isNostalgiaReflection || emotion == EmotionCluster.warmth) {
      return SongInsight(
        feeling: 'Bittersweet nostalgia, reflection, and lingering memories',
        intention:
            'To revisit moments that shaped you and honor how far you have come',
        message:
            '"$title"$byArtist carries a $moodPhrase $genrePhrase warmth that brings familiar faces, places, and seasons back into focus.',
        mentalBenefit:
            'Connects autobiographical hippocampus memories with reward pathways to ground mood and reduce anxiety.',
        emotion: emotion,
      );
    }

    if (isSunlitOptimism || emotion == EmotionCluster.sunshine) {
      return SongInsight(
        feeling: 'Lighthearted joy, clarity, and sunlit optimism',
        intention:
            'To brighten your outlook and keep an easy, hopeful rhythm in your step',
        message:
            'With its $moodPhrase $genrePhrase lift, "$title"$byArtist celebrates simple joys and fresh-start energy.',
        mentalBenefit:
            'Promotes positive cognitive reappraisal and steady dopamine-serotonin tone for daytime focus.',
        emotion: emotion,
      );
    }

    return SongInsight(
      feeling: 'Balanced $moodPhrase resonance',
      intention: 'To match your ${song.category.toLowerCase()} headspace',
      message:
          '"$title"$byArtist blends $moodPhrase and $genrePhrase textures to fit the moment naturally.',
      mentalBenefit:
          'Supports steady emotional regulation and intentional mood alignment.',
      emotion: emotion,
    );
  }

  static bool _isDislikedByEarlySkip(Song song) =>
      song.earlySkipCount >= 2 ||
      (song.earlySkipCount > song.fullPlayCount && !song.isLiked);

  /// Returns the current biological/circadian phase for music selection.
  DayPhase currentDayPhase({DateTime? now}) {
    final hour = (now ?? DateTime.now()).hour;
    if (hour >= 6 && hour < 12) return DayPhase.morning;
    if (hour >= 12 && hour < 17) return DayPhase.afternoon;
    if (hour >= 17 && hour < 21) return DayPhase.evening;
    return DayPhase.night;
  }

  /// Ranks library songs specifically for [now]'s time-of-day neurochemical needs
  /// (e.g., high-energy cortisol/dopamine tracks in the morning, calm at night).
  List<RecommendedSong> recommendForTimeOfDay(
    List<Song> library, {
    DateTime? now,
    Song? currentSong,
    int limit = 15,
  }) {
    final phase = currentDayPhase(now: now);
    final profile = buildProfile(library, currentSong: currentSong);
    final scored = <RecommendedSong>[];

    for (final song in library) {
      if (song.isRemoved) continue;
      if (_isDislikedByEarlySkip(song)) continue;

      final emotion = classifyEmotion(song);
      var score = 0.0;

      switch (phase) {
        case DayPhase.morning:
          if (emotion == EmotionCluster.euphoria) {
            score += 10.0;
          } else if (emotion == EmotionCluster.sunshine) {
            score += 8.0;
          } else if (emotion == EmotionCluster.warmth) {
            score += 2.0;
          } else {
            score -= 3.0;
          }
        case DayPhase.afternoon:
          if (emotion == EmotionCluster.sunshine ||
              emotion == EmotionCluster.euphoria) {
            score += 8.0;
          } else if (emotion == EmotionCluster.chill) {
            score += 5.0;
          } else if (emotion == EmotionCluster.warmth) {
            score += 4.0;
          }
        case DayPhase.evening:
          if (emotion == EmotionCluster.warmth) {
            score += 9.0;
          } else if (emotion == EmotionCluster.chill) {
            score += 7.0;
          } else if (emotion == EmotionCluster.heartbreak) {
            score += 5.0;
          } else if (emotion == EmotionCluster.sunshine) {
            score += 4.0;
          }
        case DayPhase.night:
          if (emotion == EmotionCluster.chill) {
            score += 10.0;
          } else if (emotion == EmotionCluster.heartbreak ||
              emotion == EmotionCluster.warmth) {
            score += 7.0;
          } else if (emotion == EmotionCluster.euphoria) {
            score -= 4.0;
          }
      }

      if (song.isLiked) score += 2.5;
      if (song.fullPlayCount > 0) score += song.fullPlayCount * 1.2;
      if (song.earlySkipCount == 1 && !song.isLiked) score -= 10.0;
      for (final raw in song.artist.split(',')) {
        final lower = raw.trim().toLowerCase();
        if (lower.isNotEmpty) {
          score += (profile.artistScores[lower] ?? 0) * 0.4;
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
