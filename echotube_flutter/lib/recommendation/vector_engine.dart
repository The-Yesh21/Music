import 'dart:math' as math;

import '../models/song.dart';
import 'models/recommendation_models.dart';
import 'recommendation_config.dart';

/// Builds L2-normalized sparse metadata vectors for songs, computes `uLong`
/// and `uSession` taste vectors, and performs fast cosine similarity.
class VectorEngine {
  VectorEngine({this.config = RecommendationConfig.defaults});

  final RecommendationConfig config;

  static final RegExp _artistSplit =
      RegExp(r',|&|\bfeat\.?\b|\bft\.?\b|/|;', caseSensitive: false);
  static final RegExp _tagSplit = RegExp(r',|/|\|');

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
  Map<String, double> _rawFeaturesForSong(Song song) {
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

    for (final mood in _splitTags(song.mood)) {
      addFeature('mood:$mood', config.moodFeatureWeight);
    }

    for (final genre in _splitTags(song.genre)) {
      addFeature('genre:$genre', config.genreFeatureWeight);
    }

    final category = song.category.trim().toLowerCase();
    if (category.isNotEmpty) {
      addFeature('cat:$category', config.categoryFeatureWeight);
    }

    return features;
  }

  List<String> _splitTags(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const [];
    final out = <String>[];
    for (final part in raw.split(_tagSplit)) {
      final t = part.trim().toLowerCase();
      if (t.isNotEmpty) out.add(t);
    }
    return out;
  }

  /// Builds L2-normalized sparse vectors for the full catalog using mild IDF
  /// smoothing (`1.0 + ln((N + 1) / (df + 1)) * 0.25`).
  Map<String, SparseVector> buildCatalogVectors(List<Song> songs) {
    if (songs.isEmpty) return const {};
    final rawBySong = <String, Map<String, double>>{};
    final docFreq = <String, int>{};

    for (final song in songs) {
      final raw = _rawFeaturesForSong(song);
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
        SparseVector.addScaledInto(
          acc,
          vec,
          -config.sessionHardSkipPenaltyWeight * recency,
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
