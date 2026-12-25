import '../data/database_helper.dart';
import 'models/recommendation_models.dart';
import 'recommendation_config.dart';

/// Tracks the active listening session, 30-minute inactivity rollover, recent
/// interaction window for `uSession`, hard-skipped keys, and transition edges.
class SessionTracker {
  SessionTracker({this.config = RecommendationConfig.defaults});

  final RecommendationConfig config;

  String? _sessionId;
  int? _lastActivityMs;
  String? _previousSongKey;
  final List<SessionInteraction> _recentWindow = <SessionInteraction>[];
  final Set<String> _hardSkippedKeys = <String>{};

  /// Active session identifier, or `null` before the first interaction.
  String? get sessionId => _sessionId;

  /// Previous played song key in the current session (source for transitions).
  String? get previousSongKey => _previousSongKey;

  /// Unmodifiable rolling list of up to 5 recent interactions (most recent first).
  List<SessionInteraction> get recentInteractions =>
      List.unmodifiable(_recentWindow);

  /// Song keys hard-skipped during the current session.
  Set<String> get hardSkippedKeys => Set.unmodifiable(_hardSkippedKeys);

  /// Ensures a valid active session, rolling over if inactive for > 30 minutes.
  String ensureSession(int nowMs) {
    final last = _lastActivityMs;
    if (_sessionId == null ||
        last == null ||
        (nowMs - last) > config.sessionTimeoutMs) {
      _sessionId = 'sess_$nowMs';
      _previousSongKey = null;
      _recentWindow.clear();
      _hardSkippedKeys.clear();
    }
    return _sessionId!;
  }

  /// Records an interaction in memory and updates sequential transition weights
  /// in SQLite when applicable.
  Future<String> recordInteraction({
    required DatabaseHelper db,
    required String songKey,
    required double signalScore,
    required bool automatic,
    required int listenedMs,
    required int durationMs,
    required PlaybackEndReason endReason,
    required int nowMs,
    bool forceHardSkip = false,
    double? penaltyWeight,
  }) async {
    final activeSessionId = ensureSession(nowMs);
    final wasHardSkip = forceHardSkip || signalScore <= -0.9;
    final ratio = durationMs > 0
        ? (listenedMs / durationMs).clamp(0.0, 2.0)
        : (wasHardSkip ? 0.0 : 0.5);

    final prevKey = _previousSongKey;
    if (prevKey != null && prevKey != songKey) {
      if (wasHardSkip) {
        await db.decaySongTransition(
          fromSongKey: prevKey,
          toSongKey: songKey,
          factor: config.transitionHardSkipFactor,
          nowMs: nowMs,
        );
      } else if (ratio >= config.softSkipRatioThreshold ||
          endReason == PlaybackEndReason.completed) {
        await db.upsertSongTransition(
          fromSongKey: prevKey,
          toSongKey: songKey,
          deltaWeight: automatic
              ? config.autoTransitionDelta
              : config.manualTransitionDelta,
          nowMs: nowMs,
          decayRatePerDay: config.transitionDecayPerDay,
        );
      }
    }

    if (wasHardSkip) {
      _hardSkippedKeys.add(songKey);
    }

    _recentWindow.insert(
      0,
      SessionInteraction(
        songKey: songKey,
        signalScore: signalScore,
        wasHardSkip: wasHardSkip,
        timestampMs: nowMs,
        penaltyWeight: penaltyWeight,
      ),
    );
    if (_recentWindow.length > config.sessionWindowSize) {
      _recentWindow.removeRange(config.sessionWindowSize, _recentWindow.length);
    }

    _previousSongKey = songKey;
    _lastActivityMs = nowMs;
    return activeSessionId;
  }

  /// Resets in-memory session state (useful on explicit logout or tests).
  void reset() {
    _sessionId = null;
    _lastActivityMs = null;
    _previousSongKey = null;
    _recentWindow.clear();
    _hardSkippedKeys.clear();
  }
}
