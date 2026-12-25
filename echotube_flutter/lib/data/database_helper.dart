import 'dart:convert';
import 'dart:math' as math;

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../models/song.dart';
import '../models/song_identity.dart';
import '../recommendation/models/audio_feature_models.dart';

enum PlaybackSource { legacy, library, search, recommendation, peaceful }

enum PlaybackEndReason {
  legacy,
  completed,
  skipped,
  notFeelingThis,
  replaced,
  stopped,
  sleepTimer,
  error,
}

class ListeningContextEvent {
  const ListeningContextEvent({
    this.id,
    this.durationMs = 0,
    this.preference,
    this.automatic = false,
    this.source = PlaybackSource.legacy,
    this.endReason = PlaybackEndReason.legacy,
    this.sessionId,
    required this.songKey,
    required this.dayPhase,
    required this.hourOfDay,
    required this.listenedMs,
    required this.wasEarlySkip,
    required this.wasRepeat,
    required this.playedAt,
  });

  final int? id;
  final int durationMs;
  final double? preference;
  final bool automatic;
  final PlaybackSource source;
  final PlaybackEndReason endReason;
  final String? sessionId;
  bool get isPeaceful =>
      source == PlaybackSource.peaceful ||
      songKey.startsWith('essential_classics::') ||
      songKey.startsWith('gdrive::');
  final String songKey;
  final String dayPhase;
  final int hourOfDay;
  final int listenedMs;
  final bool wasEarlySkip;
  final bool wasRepeat;
  final int playedAt;

  factory ListeningContextEvent.fromDbMap(Map<String, dynamic> map) {
    return ListeningContextEvent(
      id: map['id'] as int?,
      durationMs: map['duration_ms'] as int? ?? 0,
      preference: (map['preference'] as num?)?.toDouble(),
      automatic: map['automatic'] == 1,
      source: PlaybackSource.values.firstWhere(
        (value) => value.name == map['playback_source'],
        orElse: () => PlaybackSource.legacy,
      ),
      endReason: PlaybackEndReason.values.firstWhere(
        (value) => value.name == map['end_reason'],
        orElse: () => PlaybackEndReason.legacy,
      ),
      sessionId: map['session_id'] as String?,
      songKey: map['song_key'] as String,
      dayPhase: (map['day_phase'] as String?) ?? 'afternoon',
      hourOfDay: map['hour_of_day'] as int? ?? 12,
      listenedMs: map['listened_ms'] as int? ?? 0,
      wasEarlySkip: (map['was_early_skip'] as int? ?? 0) == 1,
      wasRepeat: (map['was_repeat'] as int? ?? 0) == 1,
      playedAt: map['played_at'] as int? ?? 0,
    );
  }

  Map<String, Object?> toDbMap() => {
    'song_key': songKey,
    'day_phase': dayPhase,
    'hour_of_day': hourOfDay,
    'listened_ms': listenedMs,
    'duration_ms': durationMs,
    'preference': preference,
    'automatic': automatic ? 1 : 0,
    'playback_source': source.name,
    'end_reason': endReason.name,
    'session_id': sessionId,
    'was_early_skip': wasEarlySkip ? 1 : 0,
    'was_repeat': wasRepeat ? 1 : 0,
    'played_at': playedAt,
  };
}

class DatabaseHelper {
  DatabaseHelper._init();

  DatabaseHelper.forTesting(Database db) : _database = db;

  static final DatabaseHelper instance = DatabaseHelper._init();

  static const String _dbName = 'echotube.db';
  static const int _dbVersion = 7;
  static const String songsTable = 'songs';
  static const String playEventsTable = 'play_events';
  static const String songTransitionsTable = 'song_transitions';
  static const String songAudioFeaturesTable = 'song_audio_features';

  Database? _database;

  Future<Database> get database async {
    final existing = _database;
    if (existing != null && existing.isOpen) {
      return existing;
    }
    _database = await _initDb();
    return _database!;
  }

  Future<Database> _initDb() async {
    final dbPath = await getDatabasesPath();
    final path = p.join(dbPath, _dbName);
    return openDatabase(
      path,
      version: _dbVersion,
      onCreate: (db, version) => createSchema(db),
      onUpgrade: upgradeSchema,
    );
  }

  /// Safely upgrades an existing SQLite database from [oldVersion] to [newVersion].
  static Future<void> upgradeSchema(
    Database db,
    int oldVersion,
    int newVersion,
  ) async {
    if (oldVersion < 2) {
      for (final stmt in const [
        'ALTER TABLE $songsTable ADD COLUMN total_listen_ms INTEGER NOT NULL DEFAULT 0',
        'ALTER TABLE $songsTable ADD COLUMN early_skip_count INTEGER NOT NULL DEFAULT 0',
        'ALTER TABLE $songsTable ADD COLUMN full_play_count INTEGER NOT NULL DEFAULT 0',
      ]) {
        try {
          await db.execute(stmt);
        } catch (_) {
          // Column may already exist if migrated partially.
        }
      }
    }
    if (oldVersion < 3) {
      await _createContextEventsSchema(db);
    } else if (oldVersion < 4) {
      await db.execute(
        'ALTER TABLE $playEventsTable ADD COLUMN duration_ms INTEGER NOT NULL DEFAULT 0',
      );
      await db.execute(
        'ALTER TABLE $playEventsTable ADD COLUMN preference REAL',
      );
      await db.execute(
        'ALTER TABLE $playEventsTable ADD COLUMN automatic INTEGER NOT NULL DEFAULT 0',
      );
    }
    if (oldVersion >= 3 && oldVersion < 5) {
      await db.execute(
        "ALTER TABLE $playEventsTable ADD COLUMN playback_source TEXT NOT NULL DEFAULT 'legacy'",
      );
      await db.execute(
        "ALTER TABLE $playEventsTable ADD COLUMN end_reason TEXT NOT NULL DEFAULT 'legacy'",
      );
    }
    if (oldVersion < 6) {
      if (oldVersion >= 3) {
        try {
          await db.execute(
            'ALTER TABLE $playEventsTable ADD COLUMN session_id TEXT',
          );
        } catch (_) {
          // Column may already exist if partially migrated.
        }
        await db.execute(
          'CREATE INDEX IF NOT EXISTS idx_play_events_session ON $playEventsTable (session_id, played_at)',
        );
      }
      await _createSongTransitionsSchema(db);
    }
    if (oldVersion < 7) {
      await db.transaction((txn) async {
        await _createAudioFeaturesSchema(txn);
      });
    }
  }

  static Future<void> _createAudioFeaturesSchema(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $songAudioFeaturesTable (
        song_key TEXT PRIMARY KEY,
        bpm REAL,
        bpm_confidence REAL NOT NULL DEFAULT 0.0,
        energy REAL,
        brightness REAL,
        file_mtime_ms INTEGER,
        status TEXT NOT NULL DEFAULT 'pending',
        error_reason TEXT,
        analyzed_at INTEGER NOT NULL
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_audio_features_status ON $songAudioFeaturesTable (status)',
    );
  }

  static Future<void> _createSongTransitionsSchema(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $songTransitionsTable (
        from_song_key TEXT NOT NULL,
        to_song_key TEXT NOT NULL,
        weight REAL NOT NULL DEFAULT 0.0,
        transition_count INTEGER NOT NULL DEFAULT 0,
        updated_at INTEGER NOT NULL,
        PRIMARY KEY (from_song_key, to_song_key)
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_song_transitions_from ON $songTransitionsTable (from_song_key, weight DESC)',
    );
  }

  static Future<void> _createContextEventsSchema(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $playEventsTable (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        song_key TEXT NOT NULL,
        day_phase TEXT NOT NULL,
        hour_of_day INTEGER NOT NULL,
        listened_ms INTEGER NOT NULL DEFAULT 0,
        duration_ms INTEGER NOT NULL DEFAULT 0,
        preference REAL,
        automatic INTEGER NOT NULL DEFAULT 0,
        playback_source TEXT NOT NULL DEFAULT 'legacy',
        end_reason TEXT NOT NULL DEFAULT 'legacy',
        session_id TEXT,
        was_early_skip INTEGER NOT NULL DEFAULT 0,
        was_repeat INTEGER NOT NULL DEFAULT 0,
        played_at INTEGER NOT NULL
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_play_events_phase ON $playEventsTable (day_phase, played_at)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_play_events_song ON $playEventsTable (song_key, played_at)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_play_events_session ON $playEventsTable (session_id, played_at)',
    );
  }

  static Future<void> createSchema(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $songsTable (
        song_key TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        artist TEXT NOT NULL,
        mood TEXT,
        genre TEXT,
        category TEXT NOT NULL,
        image_url TEXT,
        stream_url TEXT,
        local_audio_path TEXT,
        api_id TEXT,
        is_new INTEGER NOT NULL DEFAULT 0,
        is_custom INTEGER NOT NULL DEFAULT 0,
        is_removed INTEGER NOT NULL DEFAULT 0,
        is_liked INTEGER NOT NULL DEFAULT 0,
        play_count INTEGER NOT NULL DEFAULT 0,
        total_listen_ms INTEGER NOT NULL DEFAULT 0,
        early_skip_count INTEGER NOT NULL DEFAULT 0,
        full_play_count INTEGER NOT NULL DEFAULT 0,
        last_played_at INTEGER,
        created_at INTEGER NOT NULL,
        pending_sync INTEGER NOT NULL DEFAULT 0
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_songs_category ON $songsTable (category)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_songs_is_liked ON $songsTable (is_liked)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_songs_last_played_at ON $songsTable (last_played_at)',
    );
    await _createContextEventsSchema(db);
    await _createSongTransitionsSchema(db);
    await _createAudioFeaturesSchema(db);
  }

  /// Returns all active (non-removed) songs from SQLite.
  Future<List<Song>> getActiveSongs() async {
    final db = await database;
    final rows = await db.query(
      songsTable,
      where: 'is_removed = 0',
      orderBy:
          'is_custom DESC, CASE WHEN is_custom = 1 THEN -created_at ELSE created_at END ASC',
    );
    return rows.map(Song.fromDbMap).toList();
  }

  Future<void> seedFromAssetJson(String jsonString) async {
    final db = await database;
    final countResult = await db.rawQuery('SELECT COUNT(*) FROM $songsTable');
    final existingCount = Sqflite.firstIntValue(countResult) ?? 0;
    if (existingCount > 0) {
      return;
    }

    final decoded = jsonDecode(jsonString);
    if (decoded is! List) return;

    final now = DateTime.now().millisecondsSinceEpoch;
    final batch = db.batch();
    for (var i = 0; i < decoded.length; i++) {
      final item = decoded[i];
      if (item is! Map<String, dynamic>) continue;
      final song = Song.fromCatalogJson(item).copyWith(createdAt: now + i);
      batch.insert(
        songsTable,
        song.toDbMap(),
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
    }
    await batch.commit(noResult: true);
  }

  Future<List<Song>> getAllSongs({bool includeRemoved = false}) async {
    final db = await database;
    final rows = await db.query(
      songsTable,
      orderBy: 'is_custom DESC, CASE WHEN is_custom = 1 THEN -created_at ELSE created_at END ASC',
    );
    final songs = rows.map(Song.fromDbMap);
    return includeRemoved ? songs.toList() : SongIdentity.visibleLibrary(songs);
  }

  Future<void> insertSongIfMissing(Song song) async {
    final db = await database;
    await db.insert(
      songsTable,
      song.toDbMap(),
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
  }

  Future<void> saveCustomSong(Song song) async {
    final db = await database;
    final batch = db.batch();
    batch.insert(
      songsTable,
      song.toDbMap(),
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
    batch.update(
      songsTable,
      {
        'title': song.title,
        'artist': song.artist,
        'category': song.category,
        if (song.mood.isNotEmpty) 'mood': song.mood,
        if (song.genre.isNotEmpty) 'genre': song.genre,
        'is_new': 1,
        'is_custom': 1,
        'is_removed': 0,
        'pending_sync': 1,
        'created_at': song.createdAt,
        if (song.streamUrl != null) 'stream_url': song.streamUrl,
        if (song.imageUrl != null) 'image_url': song.imageUrl,
        if (song.apiId != null) 'api_id': song.apiId,
      },
      where: 'song_key = ?',
      whereArgs: [song.songKey],
    );
    await batch.commit(noResult: true);
  }

  Future<void> upsertSong(Song song) async {
    final db = await database;
    await db.insert(
      songsTable,
      song.toDbMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> upsertSongs(List<Song> songs) async {
    if (songs.isEmpty) return;
    final db = await database;
    final batch = db.batch();
    for (final song in songs) {
      batch.insert(
        songsTable,
        song.toDbMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  Future<void> mergeCloudSongs(List<Song> songs) async {
    if (songs.isEmpty) return;
    final db = await database;
    final batch = db.batch();
    for (final song in songs) {
      batch.insert(
        songsTable,
        song.toDbMap(),
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
      if (song.imageUrl != null || song.streamUrl != null) {
        batch.rawUpdate(
          '''
          UPDATE $songsTable
          SET image_url = COALESCE(NULLIF(image_url, ''), ?),
              stream_url = COALESCE(NULLIF(stream_url, ''), ?)
          WHERE song_key = ? AND (
            ((image_url IS NULL OR image_url = '') AND ? IS NOT NULL) OR
            ((stream_url IS NULL OR stream_url = '') AND ? IS NOT NULL)
          )
          ''',
          [
            song.imageUrl,
            song.streamUrl,
            song.songKey,
            song.imageUrl,
            song.streamUrl,
          ],
        );
      }
    }
    await batch.commit(noResult: true);
  }

  Future<void> updateStreamAndImage(
    String songKey, {
    String? streamUrl,
    String? imageUrl,
    String? apiId,
  }) async {
    final updates = <String, Object?>{};
    if (streamUrl != null) updates['stream_url'] = streamUrl;
    if (imageUrl != null) updates['image_url'] = imageUrl;
    if (apiId != null) updates['api_id'] = apiId;
    if (updates.isEmpty) return;

    final db = await database;
    await db.update(
      songsTable,
      updates,
      where: 'song_key = ?',
      whereArgs: [songKey],
    );
  }

  Future<void> setLocalAudioPath(String songKey, String? path) async {
    final db = await database;
    await db.update(
      songsTable,
      {'local_audio_path': path},
      where: 'song_key = ?',
      whereArgs: [songKey],
    );
  }

  Future<void> toggleLike(String songKey, bool isLiked) async {
    final db = await database;
    await db.update(
      songsTable,
      {'is_liked': isLiked ? 1 : 0},
      where: 'song_key = ?',
      whereArgs: [songKey],
    );
  }

  Future<void> setRecordingRemoved(Song song, bool removed) async {
    final db = await database;
    final target = SongIdentity(song);
    await db.transaction((txn) async {
      await txn.insert(
        songsTable,
        song.copyWith(isRemoved: removed).toDbMap(),
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
      final rows = await txn.query(songsTable);
      final batch = txn.batch();
      for (final alias in rows.map(Song.fromDbMap)) {
        if (alias.isRemoved == removed || !target.matches(SongIdentity(alias))) {
          continue;
        }
        batch.update(
          songsTable,
          {'is_removed': removed ? 1 : 0},
          where: 'song_key = ?',
          whereArgs: [alias.songKey],
        );
      }
      await batch.commit(noResult: true);
    });
  }

  Future<void> recordPlay(String songKey) async {
    final db = await database;
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.rawUpdate(
      '''
      UPDATE $songsTable
      SET play_count = play_count + 1,
          last_played_at = ?
      WHERE song_key = ?
      ''',
      [now, songKey],
    );
  }

  Future<void> recordListenOutcome(
    String songKey, {
    required int listenedMs,
    required bool isEarlySkip,
    required bool isFullPlay,
    ListeningContextEvent? event,
    String? sessionId,
  }) async {
    final db = await database;
    final safeMs = listenedMs < 0 ? 0 : listenedMs;
    await db.transaction((txn) async {
      await txn.rawUpdate(
        '''
      UPDATE $songsTable
      SET total_listen_ms = total_listen_ms + ?,
          early_skip_count = early_skip_count + ?,
          full_play_count = full_play_count + ?
      WHERE song_key = ?
      ''',
        [safeMs, isEarlySkip ? 1 : 0, isFullPlay ? 1 : 0, songKey],
      );
      if (event != null) {
        final payload = event.toDbMap();
        if (sessionId != null && (payload['session_id'] as String?) == null) {
          payload['session_id'] = sessionId;
        }
        await txn.insert(playEventsTable, payload);
      }
    });
  }

  Future<void> recordContextEvent(
    ListeningContextEvent event, {
    String? sessionId,
  }) async {
    final db = await database;
    final payload = event.toDbMap();
    if (sessionId != null && (payload['session_id'] as String?) == null) {
      payload['session_id'] = sessionId;
    }
    await db.insert(playEventsTable, payload);
  }

  /// Returns recent play events ordered by `played_at DESC`.
  Future<List<ListeningContextEvent>> getRecentPlayEvents({
    int limit = 2000,
  }) =>
      getRecentContextEvents(limit: limit);

  /// Upserts a directed transition edge `(fromSongKey -> toSongKey)` applying
  /// light exponential time decay before adding [deltaWeight].
  Future<void> upsertSongTransition({
    required String fromSongKey,
    required String toSongKey,
    required double deltaWeight,
    required int nowMs,
    double decayRatePerDay = 0.02,
  }) async {
    if (fromSongKey.isEmpty ||
        toSongKey.isEmpty ||
        fromSongKey == toSongKey) {
      return;
    }
    final db = await database;
    await db.transaction((txn) async {
      final rows = await txn.query(
        songTransitionsTable,
        columns: ['weight', 'transition_count', 'updated_at'],
        where: 'from_song_key = ? AND to_song_key = ?',
        whereArgs: [fromSongKey, toSongKey],
        limit: 1,
      );
      if (rows.isEmpty) {
        await txn.insert(songTransitionsTable, {
          'from_song_key': fromSongKey,
          'to_song_key': toSongKey,
          'weight': math.max(0.0, deltaWeight),
          'transition_count': 1,
          'updated_at': nowMs,
        });
        return;
      }
      final prev = rows.first;
      final prevWeight = (prev['weight'] as num?)?.toDouble() ?? 0.0;
      final prevCount = (prev['transition_count'] as num?)?.toInt() ?? 0;
      final prevUpdatedAt = (prev['updated_at'] as num?)?.toInt() ?? nowMs;
      final daysSinceUpdated =
          math.max(0.0, (nowMs - prevUpdatedAt) / 86400000.0);
      final decayed = prevWeight * math.exp(-decayRatePerDay * daysSinceUpdated);
      final nextWeight = math.max(0.0, decayed + deltaWeight);
      await txn.update(
        songTransitionsTable,
        {
          'weight': nextWeight,
          'transition_count': prevCount + 1,
          'updated_at': nowMs,
        },
        where: 'from_song_key = ? AND to_song_key = ?',
        whereArgs: [fromSongKey, toSongKey],
      );
    });
  }

  /// Decays an existing transition edge `(fromSongKey -> toSongKey)` when the
  /// user hard-skips [toSongKey] immediately after [fromSongKey].
  Future<void> decaySongTransition({
    required String fromSongKey,
    required String toSongKey,
    double factor = 0.7,
    required int nowMs,
  }) async {
    if (fromSongKey.isEmpty ||
        toSongKey.isEmpty ||
        fromSongKey == toSongKey) {
      return;
    }
    final db = await database;
    await db.rawUpdate(
      '''
      UPDATE $songTransitionsTable
      SET weight = weight * ?,
          updated_at = ?
      WHERE from_song_key = ? AND to_song_key = ?
      ''',
      [factor.clamp(0.0, 1.0), nowMs, fromSongKey, toSongKey],
    );
  }

  /// Returns outgoing transition weights `to_song_key -> weight` ordered by
  /// descending weight.
  Future<Map<String, double>> getOutgoingTransitions(
    String fromSongKey, {
    int limit = 50,
  }) async {
    if (fromSongKey.isEmpty || limit <= 0) return const {};
    final db = await database;
    final rows = await db.query(
      songTransitionsTable,
      columns: ['to_song_key', 'weight'],
      where: 'from_song_key = ?',
      whereArgs: [fromSongKey],
      orderBy: 'weight DESC',
      limit: limit,
    );
    final result = <String, double>{};
    for (final row in rows) {
      final toKey = row['to_song_key'] as String?;
      final weight = (row['weight'] as num?)?.toDouble() ?? 0.0;
      if (toKey != null && toKey.isNotEmpty && weight > 0) {
        result[toKey] = weight;
      }
    }
    return result;
  }

  /// Returns all completed (`status = 'done'`) audio feature rows.
  Future<List<SongAudioFeature>> getAllCompletedAudioFeatures() async {
    final db = await database;
    final rows = await db.query(
      songAudioFeaturesTable,
      where: "status = 'done'",
    );
    return rows.map(SongAudioFeature.fromDbMap).toList();
  }

  /// Returns active downloaded songs that have no feature row yet or are still
  /// marked `pending`, prioritizing liked and recently played tracks first.
  Future<List<Song>> getSongsNeedingAudioAnalysis({int limit = 25}) async {
    if (limit <= 0) return const [];
    final db = await database;
    final rows = await db.rawQuery(
      '''
      SELECT s.*
      FROM $songsTable s
      LEFT JOIN $songAudioFeaturesTable f ON s.song_key = f.song_key
      WHERE s.is_removed = 0
        AND s.local_audio_path IS NOT NULL
        AND s.local_audio_path != ''
        AND (f.song_key IS NULL OR f.status = 'pending')
      ORDER BY s.is_liked DESC, COALESCE(s.last_played_at, 0) DESC, s.created_at DESC
      LIMIT ?
      ''',
      [limit],
    );
    return rows.map(Song.fromDbMap).toList();
  }

  /// Upserts a song's extracted DSP audio features row.
  Future<void> upsertSongAudioFeature(SongAudioFeature feature) async {
    final db = await database;
    await db.insert(
      songAudioFeaturesTable,
      feature.toDbMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// Resets all `failed` audio feature rows back to `pending` for retry.
  Future<void> resetFailedAudioFeatures() async {
    final db = await database;
    await db.update(
      songAudioFeaturesTable,
      {'status': 'pending', 'error_reason': null},
      where: "status = 'failed'",
    );
  }

  /// Returns counts of active local songs across `done`, `pending`, and `failed`.
  Future<AudioAnalysisStats> getAudioAnalysisStats() async {
    final db = await database;
    final rows = await db.rawQuery(
      '''
      SELECT
        COUNT(*) AS total_local,
        SUM(CASE WHEN f.status = 'done' THEN 1 ELSE 0 END) AS done_cnt,
        SUM(CASE WHEN f.status = 'failed' THEN 1 ELSE 0 END) AS failed_cnt
      FROM $songsTable s
      LEFT JOIN $songAudioFeaturesTable f ON s.song_key = f.song_key
      WHERE s.is_removed = 0
        AND s.local_audio_path IS NOT NULL
        AND s.local_audio_path != ''
      ''',
    );
    if (rows.isEmpty) return AudioAnalysisStats.empty;
    final row = rows.first;
    final total = (row['total_local'] as num?)?.toInt() ?? 0;
    final done = (row['done_cnt'] as num?)?.toInt() ?? 0;
    final failed = (row['failed_cnt'] as num?)?.toInt() ?? 0;
    final pending = (total - done - failed).clamp(0, total);
    return AudioAnalysisStats(
      totalLocalSongs: total,
      doneCount: done,
      pendingCount: pending,
      failedCount: failed,
    );
  }

  Future<List<ListeningContextEvent>> getRecentContextEvents({
    int limit = 400,
  }) async {
    if (limit <= 0) return const [];
    final db = await database;
    final rows = await db.query(
      playEventsTable,
      orderBy: 'played_at DESC',
      limit: limit,
    );
    return rows.map(ListeningContextEvent.fromDbMap).toList();
  }

  Future<List<Song>> getPendingSyncSongs() async {
    final db = await database;
    final rows = await db.query(
      songsTable,
      where: 'pending_sync = 1',
      orderBy: 'created_at ASC',
    );
    return rows.map(Song.fromDbMap).toList();
  }

  Future<void> markSynced(String songKey) async {
    final db = await database;
    await db.update(
      songsTable,
      {'pending_sync': 0},
      where: 'song_key = ?',
      whereArgs: [songKey],
    );
  }

  Future<List<MapEntry<String, int>>> getTopArtists({int limit = 6}) async {
    final db = await database;
    final rows = await db.query(
      songsTable,
      columns: ['artist'],
      where: 'is_removed = 0',
    );
    return _countTopValues(
      rows.map((row) => row['artist'] as String? ?? ''),
      limit: limit,
      splitComma: true,
    );
  }

  Future<List<MapEntry<String, int>>> getTopGenres({int limit = 6}) async {
    final db = await database;
    final rows = await db.query(
      songsTable,
      columns: ['genre'],
      where: 'is_removed = 0',
    );
    return _countTopValues(
      rows.map((row) => row['genre'] as String? ?? ''),
      limit: limit,
      splitComma: false,
    );
  }

  List<MapEntry<String, int>> _countTopValues(
    Iterable<String> rawValues, {
    required int limit,
    required bool splitComma,
  }) {
    if (limit <= 0) return const [];
    final counts = <String, int>{};
    for (final raw in rawValues) {
      final parts = splitComma ? raw.split(',') : [raw];
      for (final part in parts) {
        final normalized = part.trim();
        if (normalized.isEmpty) continue;
        counts[normalized] = (counts[normalized] ?? 0) + 1;
      }
    }
    final sorted = counts.entries.toList()
      ..sort((a, b) {
        final byCount = b.value.compareTo(a.value);
        return byCount != 0 ? byCount : a.key.compareTo(b.key);
      });
    return sorted.take(limit).toList();
  }
}
