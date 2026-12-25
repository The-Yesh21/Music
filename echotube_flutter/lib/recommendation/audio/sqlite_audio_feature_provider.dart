import '../../data/database_helper.dart';
import '../metadata_enricher.dart';
import '../models/audio_feature_models.dart';

/// Concrete [AudioFeatureProvider] backed by SQLite `song_audio_features`
/// with an O(1) in-memory cache of completed rows.
class SqliteAudioFeatureProvider extends AudioFeatureProvider {
  SqliteAudioFeatureProvider({required this.db});

  final DatabaseHelper db;
  final Map<String, SongAudioFeature> _cache = <String, SongAudioFeature>{};

  /// Loads all `status = 'done'` rows from SQLite into memory.
  Future<void> refreshFromDb() async {
    final completed = await db.getAllCompletedAudioFeatures();
    _cache
      ..clear()
      ..addEntries(
        completed.map((feature) => MapEntry(feature.songKey, feature)),
      );
  }

  /// Inserts or updates a single completed row directly in memory.
  void putInMemory(SongAudioFeature feature) {
    if (feature.isDone) {
      _cache[feature.songKey] = feature;
    } else {
      _cache.remove(feature.songKey);
    }
  }

  /// Returns the full persisted feature record for [songKey] if cached.
  SongAudioFeature? fullFeatureFor(String songKey) => _cache[songKey];

  /// Count of completed tracks currently loaded in memory.
  int get cachedCount => _cache.length;

  @override
  LocalAudioFeatures? featuresFor(String songKey) {
    final row = _cache[songKey];
    if (row == null || !row.isDone) return null;
    return LocalAudioFeatures(
      bpm: row.bpm,
      bpmConfidence: row.bpmConfidence,
      energy: row.energy,
      brightness: row.brightness,
    );
  }
}
