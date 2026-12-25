import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:echotube_flutter/data/database_helper.dart';
import 'package:echotube_flutter/models/song.dart';
import 'package:echotube_flutter/recommendation/audio/audio_analysis_queue.dart';
import 'package:echotube_flutter/recommendation/audio/audio_dsp_analyzer.dart';
import 'package:echotube_flutter/recommendation/audio/pcm_decoder_channel.dart';
import 'package:echotube_flutter/recommendation/audio/sqlite_audio_feature_provider.dart';
import 'package:echotube_flutter/recommendation/metadata_enricher.dart';
import 'package:echotube_flutter/recommendation/models/audio_feature_models.dart';
import 'package:echotube_flutter/recommendation/models/recommendation_models.dart';
import 'package:echotube_flutter/recommendation/recommendation_config.dart';
import 'package:echotube_flutter/recommendation/recommendation_engine.dart';
import 'package:echotube_flutter/recommendation/vector_engine.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Float32List _generateRhythmicPulse({
  required double bpm,
  required int sampleRate,
  int durationSeconds = 30,
  double amplitude = 0.7,
}) {
  final total = sampleRate * durationSeconds;
  final out = Float32List(total);
  final beatInterval = (sampleRate * 60.0 / bpm);
  var nextBeat = 0.0;
  final rng = math.Random(42);

  while (nextBeat < total) {
    final start = nextBeat.round();
    final burstLen = (sampleRate * 0.045).round();
    for (var i = 0; i < burstLen && start + i < total; i++) {
      final t = i / sampleRate;
      final env = math.exp(-t * 65.0);
      final body = math.sin(2.0 * math.pi * 110.0 * t);
      final click = (rng.nextDouble() * 2.0 - 1.0) * 0.25;
      out[start + i] = (amplitude * env * (0.8 * body + click)).clamp(-1.0, 1.0);
    }
    nextBeat += beatInterval;
  }
  return out;
}

Uint8List _buildWavBytes({
  required int sampleRate,
  required int channels,
  required int totalFrames,
  double Function(int frame, int channel)? generator,
}) {
  final dataSize = totalFrames * channels * 2;
  final fileSize = 44 + dataSize;
  final bytes = Uint8List(fileSize);
  final bd = ByteData.view(bytes.buffer);

  void writeTag(int offset, String tag) {
    for (var i = 0; i < 4; i++) {
      bytes[offset + i] = tag.codeUnitAt(i);
    }
  }

  writeTag(0, 'RIFF');
  bd.setUint32(4, fileSize - 8, Endian.little);
  writeTag(8, 'WAVE');
  writeTag(12, 'fmt ');
  bd.setUint32(16, 16, Endian.little); // PCM header size
  bd.setUint16(20, 1, Endian.little); // PCM format
  bd.setUint16(22, channels, Endian.little);
  bd.setUint32(24, sampleRate, Endian.little);
  bd.setUint32(28, sampleRate * channels * 2, Endian.little);
  bd.setUint16(32, channels * 2, Endian.little);
  bd.setUint16(34, 16, Endian.little);
  writeTag(36, 'data');
  bd.setUint32(40, dataSize, Endian.little);

  var offset = 44;
  for (var f = 0; f < totalFrames; f++) {
    for (var ch = 0; ch < channels; ch++) {
      final v = (generator?.call(f, ch) ?? 0.0).clamp(-1.0, 1.0);
      bd.setInt16(offset, (v * 32767.0).round(), Endian.little);
      offset += 2;
    }
  }
  return bytes;
}

class _MapAudioFeatureProvider extends AudioFeatureProvider {
  _MapAudioFeatureProvider(this.map);

  final Map<String, LocalAudioFeatures> map;

  @override
  LocalAudioFeatures? featuresFor(String songKey) => map[songKey];
}

void main() {
  sqfliteFfiInit();

  group('DatabaseHelper v6 -> v7 migration', () {
    test('preserves existing tables and creates song_audio_features + index',
        () async {
      final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
      try {
        // Build exact v6 schema without song_audio_features.
        await db.execute('''
          CREATE TABLE songs (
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
        await db.execute('''
          CREATE TABLE play_events (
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
        await db.execute('''
          CREATE TABLE song_transitions (
            from_song_key TEXT NOT NULL,
            to_song_key TEXT NOT NULL,
            weight REAL NOT NULL DEFAULT 0.0,
            transition_count INTEGER NOT NULL DEFAULT 0,
            updated_at INTEGER NOT NULL,
            PRIMARY KEY (from_song_key, to_song_key)
          )
        ''');

        await db.insert('songs', {
          'song_key': 'a::artist',
          'title': 'Song A',
          'artist': 'Artist',
          'mood': 'Calm',
          'genre': 'Indie',
          'category': 'Happy',
          'local_audio_path': '/tmp/song_a.mp3',
          'created_at': 100,
        });
        await db.insert('play_events', {
          'song_key': 'a::artist',
          'day_phase': 'night',
          'hour_of_day': 22,
          'listened_ms': 180000,
          'duration_ms': 200000,
          'session_id': 'sess_1',
          'played_at': 5000,
        });
        await db.insert('song_transitions', {
          'from_song_key': 'a::artist',
          'to_song_key': 'b::artist',
          'weight': 2.0,
          'transition_count': 2,
          'updated_at': 5000,
        });

        await DatabaseHelper.upgradeSchema(db, 6, 7);

        final helper = DatabaseHelper.forTesting(db);
        expect((await helper.getActiveSongs()).length, 1);
        expect((await helper.getRecentPlayEvents()).length, 1);
        expect((await helper.getOutgoingTransitions('a::artist'))['b::artist'], 2.0);

        final pending = await helper.getSongsNeedingAudioAnalysis();
        expect(pending.map((s) => s.songKey), ['a::artist']);

        await helper.upsertSongAudioFeature(
          const SongAudioFeature(
            songKey: 'a::artist',
            bpm: 120.0,
            bpmConfidence: 0.9,
            energy: 0.72,
            brightness: 0.45,
            fileMtimeMs: 1234,
            status: AudioAnalysisStatus.done,
            analyzedAt: 9999,
          ),
        );
        final stats = await helper.getAudioAnalysisStats();
        expect(stats.totalLocalSongs, 1);
        expect(stats.doneCount, 1);
        expect(stats.pendingCount, 0);
        expect(stats.failedCount, 0);
      } finally {
        await db.close();
      }
    });
  });

  group('AudioDspAnalyzer BPM & Energy', () {
    const sr = 11025;

    test('estimates 120, 85, and 150 BPM accurately inside Isolate', () async {
      final slice120 = PcmSlice(
        samples: _generateRhythmicPulse(bpm: 120, sampleRate: sr),
        sampleRate: sr,
      );
      final res120 = await AudioDspAnalyzer.extractFeaturesInIsolate(slice120);
      expect(res120.bpm, isNotNull);
      expect((res120.bpm! - 120.0).abs(), lessThanOrEqualTo(3.0));
      expect(res120.bpmConfidence, greaterThanOrEqualTo(0.35));

      final slice85 = PcmSlice(
        samples: _generateRhythmicPulse(bpm: 85, sampleRate: sr),
        sampleRate: sr,
      );
      final res85 = await AudioDspAnalyzer.extractFeaturesInIsolate(slice85);
      expect(res85.bpm, isNotNull);
      expect((res85.bpm! - 85.0).abs(), lessThanOrEqualTo(3.0));

      final slice150 = PcmSlice(
        samples: _generateRhythmicPulse(bpm: 150, sampleRate: sr),
        sampleRate: sr,
      );
      final res150 = await AudioDspAnalyzer.extractFeaturesInIsolate(slice150);
      expect(res150.bpm, isNotNull);
      expect((res150.bpm! - 150.0).abs(), lessThanOrEqualTo(4.0));
    });

    test('separates loud vs quiet energy and handles silence safely', () {
      final n = sr * 10;
      final loud = Float32List(n);
      final quiet = Float32List(n);
      final silence = Float32List(n);

      for (var i = 0; i < n; i++) {
        final w = math.sin(2.0 * math.pi * 440.0 * i / sr);
        loud[i] = 0.7 * w;
        quiet[i] = 0.03 * w;
      }

      final rLoud = AudioDspAnalyzer.analyzeSamples(loud, sampleRate: sr);
      final rQuiet = AudioDspAnalyzer.analyzeSamples(quiet, sampleRate: sr);
      final rSilence = AudioDspAnalyzer.analyzeSamples(silence, sampleRate: sr);

      expect(rLoud.energy, greaterThan(0.75));
      expect(rQuiet.energy, lessThan(0.25));
      expect(rSilence.energy, 0.0);
      expect(rSilence.bpmConfidence, 0.0);
      expect(rSilence.brightness.isNaN, isFalse);
      expect(rSilence.energy.isFinite, isTrue);
    });
  });

  group('WavPcmDecoder', () {
    test('decodes stereo 16-bit WAV to mono 11025Hz and slices at 30% when > 45s',
        () async {
      final tempDir = await Directory.systemTemp.createTemp('echotube_wav_test_');
      addTearDown(() => tempDir.delete(recursive: true));
      final wavFile = File('${tempDir.path}/long.wav');

      const sr = 22050;
      const seconds = 60;
      final bytes = _buildWavBytes(
        sampleRate: sr,
        channels: 2,
        totalFrames: sr * seconds,
        generator: (frame, ch) {
          // Silence before 25% (15s), strong signal after 25%.
          if (frame < sr * 15) return 0.0;
          final tone = math.sin(2.0 * math.pi * 220.0 * frame / sr);
          return ch == 0 ? 0.8 * tone : 0.4 * tone;
        },
      );
      await wavFile.writeAsBytes(bytes);

      final slice = await WavPcmDecoder.decodeFile(wavFile.path);
      expect(slice.sampleRate, 11025);
      expect(slice.durationMs, closeTo(60000, 100));
      // 30s at 11025 Hz.
      expect(slice.samples.length, 30 * 11025);
      // Because we sought to 30% (18s), the slice contains the strong signal.
      final rms = math.sqrt(
        slice.samples.fold<double>(0.0, (acc, s) => acc + s * s) /
            slice.samples.length,
      );
      expect(rms, greaterThan(0.3));
    });
  });

  group('Triangular basis encoding & MMR energy smoothness', () {
    test('119 vs 121 BPM share > 0.95 similarity while 75 vs 165 BPM have 0 overlap',
        () {
      Map<String, double> buildAudioVec(double bpm) {
        final raw = <String, double>{};
        VectorEngine.encodeAudioFeaturesInto(
          raw,
          LocalAudioFeatures(bpm: bpm, bpmConfidence: 1.0),
        );
        return raw;
      }

      final v119 = SparseVector(buildAudioVec(119)).l2Normalize();
      final v121 = SparseVector(buildAudioVec(121)).l2Normalize();
      final v75 = SparseVector(buildAudioVec(75)).l2Normalize();
      final v165 = SparseVector(buildAudioVec(165)).l2Normalize();

      expect(v119.dot(v121), greaterThan(0.95));
      expect(v75.dot(v165), closeTo(0.0, 1e-9));
    });

    test('MMR penalizes huge energy jump from 0.15 -> 0.95 in favor of 0.25',
        () async {
      final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
      addTearDown(() => db.close());
      await DatabaseHelper.createSchema(db);
      final helper = DatabaseHelper.forTesting(db);

      const anchor = Song(
        songKey: 'anchor::a',
        title: 'Calm Anchor',
        artist: 'A',
        mood: 'Calm',
        genre: 'Ambient',
        category: 'Lonely',
        isLiked: true,
        createdAt: 1,
      );
      const smooth = Song(
        songKey: 'smooth::b',
        title: 'Smooth Match',
        artist: 'B',
        mood: 'Calm',
        genre: 'Ambient',
        category: 'Lonely',
        isLiked: true,
        createdAt: 2,
      );
      const jarring = Song(
        songKey: 'jarring::c',
        title: 'Loud Jarring',
        artist: 'C',
        mood: 'Calm',
        genre: 'Ambient',
        category: 'Lonely',
        isLiked: true,
        createdAt: 3,
      );

      final provider = _MapAudioFeatureProvider({
        anchor.songKey: const LocalAudioFeatures(energy: 0.15),
        smooth.songKey: const LocalAudioFeatures(energy: 0.25),
        jarring.songKey: const LocalAudioFeatures(energy: 0.95),
      });

      final engine = RecommendationEngine(
        db: helper,
        audioFeatureProvider: provider,
        config: const RecommendationConfig(
          tieBreakJitter: 0.0,
          coldStartJitter: 0.0,
        ),
      );

      final queue = await engine.getRecommendedQueue(
        dayPhase: 'night',
        limit: 3,
        songsOverride: [anchor, smooth, jarring],
        eventsOverride: const [],
      );
      expect(queue, hasLength(3));
      // When anchor (0.15) is picked first, smooth (0.25) must precede jarring (0.95).
      final idxSmooth = queue.indexWhere((c) => c.song.songKey == smooth.songKey);
      final idxJarring = queue.indexWhere((c) => c.song.songKey == jarring.songKey);
      expect(idxSmooth, lessThan(idxJarring));
    });
  });

  group('AudioAnalysisQueue resilience', () {
    test('marks corrupt file as failed without throwing and finishes next valid WAV',
        () async {
      final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
      addTearDown(() => db.close());
      await DatabaseHelper.createSchema(db);
      final helper = DatabaseHelper.forTesting(db);

      final tempDir = await Directory.systemTemp.createTemp('echotube_queue_test_');
      addTearDown(() => tempDir.delete(recursive: true));

      final corruptFile = File('${tempDir.path}/corrupt.wav');
      await corruptFile.writeAsBytes([1, 2, 3, 4, 5, 6]);

      final validFile = File('${tempDir.path}/valid.wav');
      final pulse = _generateRhythmicPulse(bpm: 120, sampleRate: 11025, durationSeconds: 6);
      final wavBytes = _buildWavBytes(
        sampleRate: 11025,
        channels: 1,
        totalFrames: pulse.length,
        generator: (f, _) => pulse[f],
      );
      await validFile.writeAsBytes(wavBytes);

      final badSong = Song(
        songKey: 'bad::a',
        title: 'Corrupt',
        artist: 'A',
        mood: 'Calm',
        genre: 'Pop',
        category: 'Happy',
        isLiked: true, // Prioritized first!
        localAudioPath: corruptFile.path,
        createdAt: 1,
      );
      final goodSong = Song(
        songKey: 'good::b',
        title: 'Valid',
        artist: 'B',
        mood: 'Happy',
        genre: 'Pop',
        category: 'Happy',
        localAudioPath: validFile.path,
        createdAt: 2,
      );
      await helper.upsertSongs([badSong, goodSong]);

      final provider = SqliteAudioFeatureProvider(db: helper);
      final engine = RecommendationEngine(
        db: helper,
        audioFeatureProvider: provider,
      );
      final queue = AudioAnalysisQueue(
        db: helper,
        featureProvider: provider,
        recommendationEngine: engine,
        throttleDelay: Duration.zero,
      );

      await queue.start();

      final stats = await helper.getAudioAnalysisStats();
      expect(stats.totalLocalSongs, 2);
      expect(stats.failedCount, 1);
      expect(stats.doneCount, 1);
      expect(provider.featuresFor(goodSong.songKey), isNotNull);
      expect(provider.featuresFor(badSong.songKey), isNull);

      await queue.retryFailed();
      final statsAfterRetry = await helper.getAudioAnalysisStats();
      expect(statsAfterRetry.failedCount, 1);
      expect(statsAfterRetry.doneCount, 1);
    });
  });
}
