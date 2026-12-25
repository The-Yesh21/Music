import 'dart:typed_data';

/// Persisted audio DSP analysis status for a downloaded track.
enum AudioAnalysisStatus {
  pending,
  done,
  failed;

  static AudioAnalysisStatus fromName(String? raw) => switch (raw) {
        'done' => AudioAnalysisStatus.done,
        'failed' => AudioAnalysisStatus.failed,
        _ => AudioAnalysisStatus.pending,
      };
}

/// Immutable row in `song_audio_features` (SQLite v7).
class SongAudioFeature {
  const SongAudioFeature({
    required this.songKey,
    this.bpm,
    this.bpmConfidence = 0.0,
    this.energy,
    this.brightness,
    this.fileMtimeMs,
    this.status = AudioAnalysisStatus.pending,
    this.errorReason,
    required this.analyzedAt,
  });

  final String songKey;
  final double? bpm;
  final double bpmConfidence;
  final double? energy;
  final double? brightness;
  final int? fileMtimeMs;
  final AudioAnalysisStatus status;
  final String? errorReason;
  final int analyzedAt;

  bool get isDone => status == AudioAnalysisStatus.done;

  factory SongAudioFeature.fromDbMap(Map<String, dynamic> map) {
    return SongAudioFeature(
      songKey: map['song_key'] as String,
      bpm: (map['bpm'] as num?)?.toDouble(),
      bpmConfidence: (map['bpm_confidence'] as num?)?.toDouble() ?? 0.0,
      energy: (map['energy'] as num?)?.toDouble(),
      brightness: (map['brightness'] as num?)?.toDouble(),
      fileMtimeMs: (map['file_mtime_ms'] as num?)?.toInt(),
      status: AudioAnalysisStatus.fromName(map['status'] as String?),
      errorReason: map['error_reason'] as String?,
      analyzedAt: (map['analyzed_at'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, Object?> toDbMap() => {
        'song_key': songKey,
        'bpm': bpm,
        'bpm_confidence': bpmConfidence,
        'energy': energy,
        'brightness': brightness,
        'file_mtime_ms': fileMtimeMs,
        'status': status.name,
        'error_reason': errorReason,
        'analyzed_at': analyzedAt,
      };
}

/// Downsampled mono PCM audio slice ready for background Isolate DSP.
class PcmSlice {
  const PcmSlice({
    required this.samples,
    required this.sampleRate,
    this.durationMs = 0,
  });

  /// Normalized mono PCM samples in `[-1.0, 1.0]`.
  final Float32List samples;

  /// Target sample rate (typically `11025` Hz).
  final int sampleRate;

  /// Total duration of the original track in milliseconds.
  final int durationMs;
}

/// Aggregate progress counters queried from `songs` and `song_audio_features`.
class AudioAnalysisStats {
  const AudioAnalysisStats({
    required this.totalLocalSongs,
    required this.doneCount,
    required this.pendingCount,
    required this.failedCount,
  });

  static const AudioAnalysisStats empty = AudioAnalysisStats(
    totalLocalSongs: 0,
    doneCount: 0,
    pendingCount: 0,
    failedCount: 0,
  );

  final int totalLocalSongs;
  final int doneCount;
  final int pendingCount;
  final int failedCount;
}

/// Live progress snapshot published by `AudioAnalysisQueue` for the UI.
class AudioAnalysisProgress {
  const AudioAnalysisProgress({
    required this.isRunning,
    required this.processed,
    required this.total,
    this.currentTrackTitle,
  });

  static const AudioAnalysisProgress idle = AudioAnalysisProgress(
    isRunning: false,
    processed: 0,
    total: 0,
  );

  final bool isRunning;
  final int processed;
  final int total;
  final String? currentTrackTitle;

  double get fraction => total > 0 ? (processed / total).clamp(0.0, 1.0) : 0.0;
}
