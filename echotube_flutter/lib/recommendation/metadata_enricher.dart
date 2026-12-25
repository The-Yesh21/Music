import '../models/song.dart';

/// Optional local audio features (`bpm`, `bpmConfidence`, `energy`,
/// `brightness`) extracted asynchronously from cached audio files.
class LocalAudioFeatures {
  const LocalAudioFeatures({
    this.bpm,
    this.bpmConfidence = 1.0,
    this.energy,
    this.brightness,
  });

  final double? bpm;
  final double bpmConfidence;
  final double? energy;
  final double? brightness;
}

/// Extensible hook for plugging in background Isolate audio analysis later.
abstract class AudioFeatureProvider {
  const AudioFeatureProvider();

  /// Returns extracted features for [songKey], or `null` if unavailable.
  LocalAudioFeatures? featuresFor(String songKey);
}

/// Default no-op implementation used when no local audio analyzer is attached.
class NoOpAudioFeatureProvider extends AudioFeatureProvider {
  const NoOpAudioFeatureProvider();

  @override
  LocalAudioFeatures? featuresFor(String songKey) => null;
}

/// Source used when filling a missing `mood` or `genre` tag at runtime.
enum MetadataInferenceSource {
  none,
  artistMajority,
  categoryMajority,
}

/// Non-destructive runtime metadata enrichment result for a single song.
class EnrichedTag {
  const EnrichedTag({
    required this.value,
    required this.source,
    required this.weightScale,
  });

  final String value;
  final MetadataInferenceSource source;
  final double weightScale;

  bool get isInferred => source != MetadataInferenceSource.none;
}

/// Resolved mood/genre tags for a song (never persisted back to SQLite).
class EnrichedSongMetadata {
  const EnrichedSongMetadata({
    required this.moods,
    required this.genres,
  });

  final List<EnrichedTag> moods;
  final List<EnrichedTag> genres;

  bool get hasInferredMood => moods.any((t) => t.isInferred);
  bool get hasInferredGenre => genres.any((t) => t.isInferred);

  /// Display helper marking inferred tags with `~` for the debug inspector.
  String formatMoodSummary() =>
      moods.map((t) => t.isInferred ? '~${t.value}' : t.value).join(', ');

  /// Display helper marking inferred tags with `~` for the debug inspector.
  String formatGenreSummary() =>
      genres.map((t) => t.isInferred ? '~${t.value}' : t.value).join(', ');
}

/// Non-destructive runtime fallback enricher for songs missing `mood`/`genre`.
///
/// Uses majority voting from:
/// 1. Other active songs by the same primary artist (`0.65x` weight).
/// 2. Other active songs in the same category (`0.35x` weight).
class MetadataEnricher {
  MetadataEnricher({
    required this.artistMajorityMood,
    required this.artistMajorityGenre,
    required this.categoryMajorityMood,
    required this.categoryMajorityGenre,
    this.artistWeightScale = 0.65,
    this.categoryWeightScale = 0.35,
    this.audioFeatureProvider = const NoOpAudioFeatureProvider(),
  });

  final Map<String, String> artistMajorityMood;
  final Map<String, String> artistMajorityGenre;
  final Map<String, String> categoryMajorityMood;
  final Map<String, String> categoryMajorityGenre;
  final double artistWeightScale;
  final double categoryWeightScale;
  final AudioFeatureProvider audioFeatureProvider;

  static final RegExp _artistSplit =
      RegExp(r',|&|\bfeat\.?\b|\bft\.?\b|/|;', caseSensitive: false);
  static final RegExp _tagSplit = RegExp(r',|/|\|');

  /// Extracts the normalized primary artist key for fallback lookups.
  static String primaryArtistKey(Song song) {
    final raw = song.artist.trim().toLowerCase();
    if (raw.isEmpty) return '';
    for (final part in raw.split(_artistSplit)) {
      final token = part.trim();
      if (token.isNotEmpty) return token;
    }
    return raw;
  }

  static List<String> _splitTags(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return const [];
    final out = <String>[];
    for (final part in trimmed.split(_tagSplit)) {
      final t = part.trim().toLowerCase();
      if (t.isNotEmpty) out.add(t);
    }
    return out;
  }

  /// Builds an immutable majority-vote fallback index from active songs.
  factory MetadataEnricher.fromCatalog(
    List<Song> activeSongs, {
    double artistWeightScale = 0.65,
    double categoryWeightScale = 0.35,
    AudioFeatureProvider audioFeatureProvider = const NoOpAudioFeatureProvider(),
  }) {
    final artistMoodCounts = <String, Map<String, int>>{};
    final artistGenreCounts = <String, Map<String, int>>{};
    final categoryMoodCounts = <String, Map<String, int>>{};
    final categoryGenreCounts = <String, Map<String, int>>{};

    void bump(Map<String, Map<String, int>> table, String group, String tag) {
      if (group.isEmpty || tag.isEmpty) return;
      final counts = table.putIfAbsent(group, () => {});
      counts[tag] = (counts[tag] ?? 0) + 1;
    }

    for (final song in activeSongs) {
      if (song.isRemoved) continue;
      final artist = primaryArtistKey(song);
      final category = song.category.trim().toLowerCase();

      for (final mood in _splitTags(song.mood)) {
        bump(artistMoodCounts, artist, mood);
        bump(categoryMoodCounts, category, mood);
      }
      for (final genre in _splitTags(song.genre)) {
        bump(artistGenreCounts, artist, genre);
        bump(categoryGenreCounts, category, genre);
      }
    }

    Map<String, String> pickMajority(Map<String, Map<String, int>> table) {
      final out = <String, String>{};
      for (final entry in table.entries) {
        String? bestTag;
        var bestCount = 0;
        for (final tagEntry in entry.value.entries) {
          if (tagEntry.value > bestCount ||
              (tagEntry.value == bestCount &&
                  (bestTag == null || tagEntry.key.compareTo(bestTag) < 0))) {
            bestTag = tagEntry.key;
            bestCount = tagEntry.value;
          }
        }
        if (bestTag != null) {
          out[entry.key] = bestTag;
        }
      }
      return Map.unmodifiable(out);
    }

    return MetadataEnricher(
      artistMajorityMood: pickMajority(artistMoodCounts),
      artistMajorityGenre: pickMajority(artistGenreCounts),
      categoryMajorityMood: pickMajority(categoryMoodCounts),
      categoryMajorityGenre: pickMajority(categoryGenreCounts),
      artistWeightScale: artistWeightScale,
      categoryWeightScale: categoryWeightScale,
      audioFeatureProvider: audioFeatureProvider,
    );
  }

  /// Resolves tags for [song] without mutating the underlying [Song] object.
  EnrichedSongMetadata resolve(Song song) {
    final artist = primaryArtistKey(song);
    final category = song.category.trim().toLowerCase();

    final rawMoods = _splitTags(song.mood);
    final moods = rawMoods.isNotEmpty
        ? [
            for (final m in rawMoods)
              EnrichedTag(
                value: m,
                source: MetadataInferenceSource.none,
                weightScale: 1.0,
              ),
          ]
        : _inferFallback(
            artistMap: artistMajorityMood,
            categoryMap: categoryMajorityMood,
            artist: artist,
            category: category,
          );

    final rawGenres = _splitTags(song.genre);
    final genres = rawGenres.isNotEmpty
        ? [
            for (final g in rawGenres)
              EnrichedTag(
                value: g,
                source: MetadataInferenceSource.none,
                weightScale: 1.0,
              ),
          ]
        : _inferFallback(
            artistMap: artistMajorityGenre,
            categoryMap: categoryMajorityGenre,
            artist: artist,
            category: category,
          );

    return EnrichedSongMetadata(moods: moods, genres: genres);
  }

  List<EnrichedTag> _inferFallback({
    required Map<String, String> artistMap,
    required Map<String, String> categoryMap,
    required String artist,
    required String category,
  }) {
    final fromArtist = artistMap[artist];
    if (fromArtist != null && fromArtist.isNotEmpty) {
      return [
        EnrichedTag(
          value: fromArtist,
          source: MetadataInferenceSource.artistMajority,
          weightScale: artistWeightScale,
        ),
      ];
    }
    final fromCategory = categoryMap[category];
    if (fromCategory != null && fromCategory.isNotEmpty) {
      return [
        EnrichedTag(
          value: fromCategory,
          source: MetadataInferenceSource.categoryMajority,
          weightScale: categoryWeightScale,
        ),
      ];
    }
    return const [];
  }
}
