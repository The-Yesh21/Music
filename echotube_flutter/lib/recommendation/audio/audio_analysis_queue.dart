import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../data/database_helper.dart';
import '../models/audio_feature_models.dart';
import '../recommendation_engine.dart';
import 'audio_dsp_analyzer.dart';
import 'pcm_decoder_channel.dart';
import 'sqlite_audio_feature_provider.dart';

/// Polite, battery-safe sequential worker analyzing downloaded tracks inside
/// a background Dart Isolate (concurrency = 1, throttled, batched cache sync).
class AudioAnalysisQueue {
  AudioAnalysisQueue({
    required this.db,
    required this.featureProvider,
    required this.recommendationEngine,
    PcmDecoderChannel? decoder,
    this.throttleDelay = const Duration(milliseconds: 200),
    this.refreshBatchSize = 10,
    int Function()? clockMs,
  })  : _decoder = decoder ?? PcmDecoderChannel(),
        _clockMs = clockMs ?? (() => DateTime.now().millisecondsSinceEpoch);

  final DatabaseHelper db;
  final SqliteAudioFeatureProvider featureProvider;
  final RecommendationEngine recommendationEngine;
  final PcmDecoderChannel _decoder;
  final Duration throttleDelay;
  final int refreshBatchSize;
  final int Function() _clockMs;

  final ValueNotifier<AudioAnalysisProgress> progressNotifier =
      ValueNotifier<AudioAnalysisProgress>(AudioAnalysisProgress.idle);

  bool _isRunning = false;
  bool _isPaused = false;
  bool _stopRequested = false;

  bool get isRunning => _isRunning;
  bool get isPaused => _isPaused;

  /// Starts scanning pending local tracks sequentially. If already running,
  /// resumes if paused and returns immediately.
  Future<void> start({bool checkFileChanges = false}) async {
    if (_isRunning) {
      _isPaused = false;
      return;
    }
    _isRunning = true;
    _isPaused = false;
    _stopRequested = false;

    try {
      if (checkFileChanges) {
        await _markModifiedFilesPending();
      }
      final pending = await db.getSongsNeedingAudioAnalysis(limit: 500);
      if (pending.isEmpty) {
        progressNotifier.value = AudioAnalysisProgress.idle;
        return;
      }

      var processed = 0;
      var newlyCompletedSinceRefresh = 0;
      progressNotifier.value = AudioAnalysisProgress(
        isRunning: true,
        processed: 0,
        total: pending.length,
      );

      for (final song in pending) {
        if (_stopRequested) break;
        while (_isPaused && !_stopRequested) {
          await Future<void>.delayed(const Duration(milliseconds: 120));
        }
        if (_stopRequested) break;

        progressNotifier.value = AudioAnalysisProgress(
          isRunning: true,
          processed: processed,
          total: pending.length,
          currentTrackTitle: song.title,
        );

        final succeeded = await _analyzeSingleSong(
          songKey: song.songKey,
          path: song.localAudioPath ?? '',
        );
        processed++;
        if (succeeded) {
          newlyCompletedSinceRefresh++;
          if (newlyCompletedSinceRefresh >= refreshBatchSize) {
            await featureProvider.refreshFromDb();
            recommendationEngine.invalidateCatalogCache();
            newlyCompletedSinceRefresh = 0;
          }
        }

        progressNotifier.value = AudioAnalysisProgress(
          isRunning: true,
          processed: processed,
          total: pending.length,
          currentTrackTitle: song.title,
        );

        if (processed < pending.length &&
            !_stopRequested &&
            throttleDelay > Duration.zero) {
          await Future<void>.delayed(throttleDelay);
        }
      }

      if (newlyCompletedSinceRefresh > 0) {
        await featureProvider.refreshFromDb();
        recommendationEngine.invalidateCatalogCache();
      }
    } finally {
      _isRunning = false;
      _isPaused = false;
      progressNotifier.value = AudioAnalysisProgress(
        isRunning: false,
        processed: progressNotifier.value.processed,
        total: progressNotifier.value.total,
      );
    }
  }

  /// Pauses processing after the current track finishes.
  void pause() {
    _isPaused = true;
  }

  /// Resumes a paused scan.
  void resume() {
    _isPaused = false;
  }

  /// Stops scanning after the current track finishes.
  void stop() {
    _stopRequested = true;
    _isPaused = false;
  }

  /// Resets all `failed` rows to `pending` and starts scanning again.
  Future<void> retryFailed() async {
    await db.resetFailedAudioFeatures();
    await start(checkFileChanges: false);
  }

  Future<void> _markModifiedFilesPending() async {
    final completed = await db.getAllCompletedAudioFeatures();
    if (completed.isEmpty) return;
    final active = await db.getActiveSongs();
    final pathByKey = {
      for (final s in active)
        if (s.localAudioPath != null && s.localAudioPath!.isNotEmpty)
          s.songKey: s.localAudioPath!,
    };
    for (final feature in completed) {
      final path = pathByKey[feature.songKey];
      if (path == null) continue;
      try {
        final mtime = File(path).lastModifiedSync().millisecondsSinceEpoch;
        if (feature.fileMtimeMs != null && mtime != feature.fileMtimeMs) {
          await db.upsertSongAudioFeature(
            SongAudioFeature(
              songKey: feature.songKey,
              fileMtimeMs: mtime,
              status: AudioAnalysisStatus.pending,
              analyzedAt: _clockMs(),
            ),
          );
        }
      } catch (_) {
        // Leave row as-is if file is temporarily inaccessible.
      }
    }
  }

  Future<bool> _analyzeSingleSong({
    required String songKey,
    required String path,
  }) async {
    final nowMs = _clockMs();
    if (path.isEmpty) {
      await _recordFailure(songKey, 'missing_path', null, nowMs);
      return false;
    }

    int? mtime;
    try {
      final file = File(path);
      if (!file.existsSync()) {
        await _recordFailure(songKey, 'file_not_found', null, nowMs);
        return false;
      }
      mtime = file.lastModifiedSync().millisecondsSinceEpoch;
    } catch (e) {
      await _recordFailure(songKey, 'stat_failed: $e', null, nowMs);
      return false;
    }

    try {
      final slice = await _decoder.decodeSlice(path);
      final extracted = await AudioDspAnalyzer.extractFeaturesInIsolate(slice);
      final feature = SongAudioFeature(
        songKey: songKey,
        bpm: extracted.bpm,
        bpmConfidence: extracted.bpmConfidence,
        energy: extracted.energy,
        brightness: extracted.brightness,
        fileMtimeMs: mtime,
        status: AudioAnalysisStatus.done,
        analyzedAt: nowMs,
      );
      await db.upsertSongAudioFeature(feature);
      featureProvider.putInMemory(feature);
      return true;
    } catch (e) {
      await _recordFailure(songKey, e.toString(), mtime, nowMs);
      return false;
    }
  }

  Future<void> _recordFailure(
    String songKey,
    String reason,
    int? mtime,
    int nowMs,
  ) async {
    final trimmed =
        reason.length > 200 ? reason.substring(0, 200) : reason;
    await db.upsertSongAudioFeature(
      SongAudioFeature(
        songKey: songKey,
        fileMtimeMs: mtime,
        status: AudioAnalysisStatus.failed,
        errorReason: trimmed,
        analyzedAt: nowMs,
      ),
    );
  }

  void dispose() {
    _stopRequested = true;
    progressNotifier.dispose();
  }
}
