import 'dart:math' as math;

import '../models/song.dart';
import 'metadata_enricher.dart';
import 'models/recommendation_models.dart';
import 'recommendation_config.dart';

/// Builds L2-normalized sparse metadata vectors for songs, computes `uLong`
/// and `uSession` taste vectors, and performs fast cosine similarity.
class VectorEngine {
  VectorEngine({
    this.config = RecommendationConfig.defaults,
    this.audioFeatureProvider = const NoOpAudioFeatureProvider(),
  });

  final RecommendationConfig config;
  final AudioFeatureProvider audioFeatureProvider;

  static final RegExp _artistSplit =
      RegExp(r',|&|\bfeat\.?\b|\bft\.?\b|/|;', caseSensitive: false);

  /// Extracts raw artist tokens normalized to lowercase.
  static List<String> extractArtistTokens(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const [];
    final tokens = <String>[];
    for (final part in raw.split(_artistSplit)) {
      final t = part.trim().toLowerCase();
      if (t.isNotEmpty) tokens.add(t);
    }
    return tokens;
  }

  /// Returns the normalized primary artist identifier for MMR diversity checks.
  static String primaryArtist(Song song) {
    final tokens = extractArtistTokens(song.artist);
    return tokens.isNotEmpty ? tokens.first : song.artist.trim().toLowerCase();
  }

  /// Builds weighted raw feature map before IDF smoothing & L2 normalization.
  Map<String, double> _rawFeaturesForSong(
    Song song,
    EnrichedSongMetadata enriched,
  ) {
    final features = <String, double>{};

    void addFeature(String key, double weight) {
      final current = features[key] ?? 0.0;
      if (weight > current) {
        features[key] = weight;
      }
    }

    for (final artist in extractArtistTokens(song.artist)) {
      addFeature('artist:$artist', config.artistFeatureWeight);
    }

    for (final mood in enriched.moods) {
      addFeature(
        'mood:${mood.value}',
        config.moodFeatureWeight * mood.weightScale,
      );
    }

    for (final genre in enriched.genres) {
      addFeature(
        'genre:${genre.value}',
        config.genreFeatureWeight * genre.weightScale,
      );
    }

    final category = song.category.trim().toLowerCase();
    if (category.isNotEmpty) {
      addFeature('cat:$category', config.categoryFeatureWeight);
    }

    final audio = audioFeatureProvider.featuresFor(song.songKey);
    if (audio != null) {
      encodeAudioFeaturesInto(features, audio);
    }

    return features;
  }

  /// Encodes continuous BPM, Energy, and Brightness values using overlapping
  /// triangular basis functions so sparse cosine similarity stays smooth
  /// across tempo and energy boundaries.
  static void encodeAudioFeaturesInto(
    Map<String, double> target,
    LocalAudioFeatures audio,
  ) {
    // BPM triangular basis: [70, 95, 120, 145, 170] (step 25)
    if (audio.bpm != null &&
        audio.bpm!.isFinite &&
        audio.bpmConfidence >= 0.20) {
      const anchors = [70.0, 95.0, 120.0, 145.0, 170.0];
      const step = 25.0;
      final clamped = audio.bpm!.clamp(70.0, 170.0);
      final base = 0.95 * audio.bpmConfidence.clamp(0.4, 1.0);
      for (final anchor in anchors) {
        final w = math.max(0.0, 1.0 - (clamped - anchor).abs() / step);
        if (w > 0.01) {
          target['audio_bpm:${anchor.round()}'] = base * w;
        }
      }
    }

    // Energy triangular basis: [0.15, 0.40, 0.65, 0.90] (step 0.25)
    if (audio.energy != null && audio.energy!.isFinite) {
      const anchors = [0.15, 0.40, 0.65, 0.90];
      const step = 0.25;
      final clamped = audio.energy!.clamp(0.0, 1.0);
      const base = 1.15;
      for (final anchor in anchors) {
        final w = math.max(0.0, 1.0 - (clamped - anchor).abs() / step);
        if (w > 0.01) {
          target['audio_energy:${(anchor * 100).round()}'] = base * w;
        }
      }
    }

    // Brightness triangular basis: [0.20, 0.50, 0.80] (step 0.30)
    if (audio.brightness != null && audio.brightness!.isFinite) {
      const anchors = [0.20, 0.50, 0.80];
      const step = 0.30;
      final clamped = audio.brightness!.clamp(0.0, 1.0);
      const base = 0.55;
      for (final anchor in anchors) {
        final w = math.max(0.0, 1.0 - (clamped - anchor).abs() / step);
        if (w > 0.01) {
          target['audio_bright:${(anchor * 100).round()}'] = base * w;
        }
      }
    }
  }

  /// Builds L2-normalized sparse vectors for the full catalog using mild IDF
  /// smoothing (`1.0 + ln((N + 1) / (df + 1)) * 0.25`) and non-destructive
  /// metadata fallback enrichment.
  Map<String, SparseVector> buildCatalogVectors(
    List<Song> songs, {
    MetadataEnricher? enricher,
  }) {
    if (songs.isEmpty) return const {};
    final resolvedEnricher = enricher ??
        MetadataEnricher.fromCatalog(
          songs,
          artistWeightScale: config.artistInferredWeightScale,
          categoryWeightScale: config.categoryInferredWeightScale,
          audioFeatureProvider: audioFeatureProvider,
        );
    final rawBySong = <String, Map<String, double>>{};
    final docFreq = <String, int>{};

    for (final song in songs) {
      final enriched = resolvedEnricher.resolve(song);
      final raw = _rawFeaturesForSong(song, enriched);
      rawBySong[song.songKey] = raw;
      for (final token in raw.keys) {
        docFreq[token] = (docFreq[token] ?? 0) + 1;
      }
    }

    final n = songs.length;
    final vectors = <String, SparseVector>{};
    for (final entry in rawBySong.entries) {
      final weighted = <String, double>{};
      for (final feat in entry.value.entries) {
        final df = docFreq[feat.key] ?? 1;
        final idf = 1.0 + math.log((n + 1) / (df + 1)) * config.idfStrength;
        weighted[feat.key] = feat.value * idf;
      }
      vectors[entry.key] = SparseVector(weighted).l2Normalize();
    }
    return vectors;
  }

  /// Computes the all-time L2-normalized user taste vector (`uLong`), damping
  /// negative affinities by `0.5` so a few skips don't invert the profile.
  SparseVector computeLongTermProfile({
    required Map<String, SparseVector> catalogVectors,
    required Map<String, double> songAffinity,
  }) {
    final acc = <String, double>{};
    for (final entry in songAffinity.entries) {
      final aff = entry.value;
      if (aff == 0.0) continue;
      final vec = catalogVectors[entry.key];
      if (vec == null || vec.isEmpty) continue;
      final weight =
          aff < 0 ? aff * config.negativeLongProfileDamping : aff;
      SparseVector.addScaledInto(acc, vec, weight);
    }
    return SparseVector.fromAccumulator(acc);
  }

  /// Computes the live vibe vector (`uSession`) from the last 5 interactions
  /// with Rocchio negative feedback for hard skips.
  SparseVector computeSessionProfile({
    required Map<String, SparseVector> catalogVectors,
    required List<SessionInteraction> recentInteractions,
  }) {
    if (recentInteractions.isEmpty) return SparseVector.empty;
    final acc = <String, double>{};
    final weights = config.sessionRecencyWeights;
    final count = math.min(recentInteractions.length, weights.length);
    for (var i = 0; i < count; i++) {
      final interaction = recentInteractions[i];
      final vec = catalogVectors[interaction.songKey];
      if (vec == null || vec.isEmpty) continue;
      final recency = weights[i];
      if (interaction.wasHardSkip) {
        final penalty =
            interaction.penaltyWeight ?? config.sessionHardSkipPenaltyWeight;
        SparseVector.addScaledInto(
          acc,
          vec,
          -penalty * recency,
        );
      } else if (interaction.signalScore > 0) {
        SparseVector.addScaledInto(
          acc,
          vec,
          recency * interaction.signalScore,
        );
      }
    }
    return SparseVector.fromAccumulator(acc);
  }

  /// Builds a liked-songs fallback vector for cold-start users (< 5 events).
  SparseVector computeLikedSeedProfile({
    required List<Song> activeSongs,
    required Map<String, SparseVector> catalogVectors,
  }) {
    final acc = <String, double>{};
    for (final song in activeSongs) {
      if (!song.isLiked) continue;
      final vec = catalogVectors[song.songKey];
      if (vec != null && vec.isNotEmpty) {
        SparseVector.addScaledInto(acc, vec, 1.0);
      }
    }
    return SparseVector.fromAccumulator(acc);
  }
}
