import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum SleepTimerMode {
  off,
  smartAuto,
  manual;

  String get label => switch (this) {
        SleepTimerMode.off => 'Off',
        SleepTimerMode.smartAuto => 'Smart Auto',
        SleepTimerMode.manual => 'Manual',
      };
}

class SleepWindow {
  const SleepWindow({
    required this.startMinutes,
    required this.endMinutes,
    this.sampleNights = 0,
    this.isInferred = false,
  });

  /// Default night window (10:30 PM – 5:30 AM) used until Usage Access
  /// learns the user's actual sleep pattern.
  static const SleepWindow defaultNight = SleepWindow(
    startMinutes: 22 * 60 + 30,
    endMinutes: 5 * 60 + 30,
    sampleNights: 0,
    isInferred: false,
  );

  final int startMinutes;
  final int endMinutes;
  final int sampleNights;
  final bool isInferred;

  bool contains(DateTime time) {
    final mins = time.hour * 60 + time.minute;
    if (startMinutes == endMinutes) return true;
    if (startMinutes < endMinutes) {
      return mins >= startMinutes && mins < endMinutes;
    }
    // Midnight wrap-around (e.g., 22:30 -> 05:30).
    return mins >= startMinutes || mins < endMinutes;
  }

  String formatLabel() =>
      '${formatMinutes(startMinutes)} – ${formatMinutes(endMinutes)}';

  static String formatMinutes(int rawMinutes) {
    final normalized = ((rawMinutes % 1440) + 1440) % 1440;
    final h24 = normalized ~/ 60;
    final m = normalized % 60;
    final period = h24 >= 12 ? 'PM' : 'AM';
    final h12 = h24 % 12 == 0 ? 12 : h24 % 12;
    return '$h12:${m.toString().padLeft(2, '0')} $period';
  }
}

class ScreenActivityEvent {
  const ScreenActivityEvent({
    required this.event,
    required this.timestamp,
    required this.isInteractive,
  });

  final String event; // 'screen_off' | 'screen_on' | 'user_present'
  final DateTime timestamp;
  final bool isInteractive;

  bool get isWake => event == 'screen_on' || event == 'user_present';
}

abstract class SleepMonitorBridge {
  Future<bool> hasUsageAccess();
  Future<bool> openUsageAccessSettings();
  Future<bool> isScreenInteractive();
  Future<({bool hasAccess, SleepWindow? window})> fetchSleepWindow({
    int days = 14,
  });
  Future<void> startMonitoring();
  Future<void> stopMonitoring();
  Stream<ScreenActivityEvent> get events;
}

class MethodChannelSleepMonitorBridge implements SleepMonitorBridge {
  static const MethodChannel _channel =
      MethodChannel('com.echotube.app/sleep_monitor');
  static const EventChannel _eventChannel =
      EventChannel('com.echotube.app/sleep_monitor/events');

  Stream<ScreenActivityEvent>? _cachedStream;

  bool get _isAndroid => !kIsWeb && Platform.isAndroid;

  @override
  Future<bool> hasUsageAccess() async {
    if (!_isAndroid) return false;
    try {
      return (await _channel.invokeMethod<bool>('hasUsageAccess')) ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> openUsageAccessSettings() async {
    if (!_isAndroid) return false;
    try {
      return (await _channel.invokeMethod<bool>('openUsageAccessSettings')) ??
          false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> isScreenInteractive() async {
    if (!_isAndroid) return true;
    try {
      return (await _channel.invokeMethod<bool>('isScreenInteractive')) ?? true;
    } catch (_) {
      return true;
    }
  }

  @override
  Future<({bool hasAccess, SleepWindow? window})> fetchSleepWindow({
    int days = 14,
  }) async {
    if (!_isAndroid) return (hasAccess: false, window: null);
    try {
      final raw = await _channel.invokeMapMethod<Object?, Object?>(
        'getSleepWindow',
        <String, Object>{'days': days},
      );
      if (raw == null) return (hasAccess: false, window: null);
      final hasAccess = raw['hasAccess'] == true;
      final start = (raw['startMinutes'] as num?)?.toInt();
      final end = (raw['endMinutes'] as num?)?.toInt();
      final nights = (raw['sampleNights'] as num?)?.toInt() ?? 0;
      if (start != null && end != null && nights > 0) {
        return (
          hasAccess: hasAccess,
          window: SleepWindow(
            startMinutes: start,
            endMinutes: end,
            sampleNights: nights,
            isInferred: true,
          ),
        );
      }
      return (hasAccess: hasAccess, window: null);
    } catch (_) {
      return (hasAccess: false, window: null);
    }
  }

  @override
  Future<void> startMonitoring() async {
    if (!_isAndroid) return;
    try {
      await _channel.invokeMethod<bool>('startMonitoring');
    } catch (_) {
      // Ignore on unsupported platforms.
    }
  }

  @override
  Future<void> stopMonitoring() async {
    if (!_isAndroid) return;
    try {
      await _channel.invokeMethod<bool>('stopMonitoring');
    } catch (_) {
      // Ignore.
    }
  }

  @override
  Stream<ScreenActivityEvent> get events {
    if (!_isAndroid) return const Stream<ScreenActivityEvent>.empty();
    return _cachedStream ??= _eventChannel.receiveBroadcastStream().map((raw) {
      final map = raw is Map ? raw : const <Object?, Object?>{};
      final event = (map['event'] as String?) ?? 'screen_on';
      final ts = (map['timestampMs'] as num?)?.toInt() ??
          DateTime.now().millisecondsSinceEpoch;
      final interactive = map['isInteractive'] != false;
      return ScreenActivityEvent(
        event: event,
        timestamp: DateTime.fromMillisecondsSinceEpoch(ts),
        isInteractive: interactive,
      );
    }).asBroadcastStream();
  }
}

class SleepTimerSnapshot {
  const SleepTimerSnapshot({
    required this.mode,
    required this.timeoutMinutes,
    required this.hasUsageAccess,
    required this.sleepWindow,
    required this.inSleepWindow,
    required this.isScreenOff,
    required this.isFadingOut,
    this.elapsedInactive,
    this.manualRemaining,
    this.lastAutoStopAt,
    this.statusMessage,
  });

  final SleepTimerMode mode;
  final int timeoutMinutes;
  final bool hasUsageAccess;
  final SleepWindow sleepWindow;
  final bool inSleepWindow;
  final bool isScreenOff;
  final bool isFadingOut;
  final Duration? elapsedInactive;
  final Duration? manualRemaining;
  final DateTime? lastAutoStopAt;
  final String? statusMessage;

  bool get isActive => mode != SleepTimerMode.off;
  bool get isCountingDown =>
      (mode == SleepTimerMode.smartAuto && elapsedInactive != null) ||
      (mode == SleepTimerMode.manual && manualRemaining != null);

  Duration? get remaining {
    if (mode == SleepTimerMode.manual) return manualRemaining;
    if (mode == SleepTimerMode.smartAuto && elapsedInactive != null) {
      final target = Duration(minutes: timeoutMinutes);
      final left = target - elapsedInactive!;
      return left.isNegative ? Duration.zero : left;
    }
    return null;
  }

  String get shortBadge {
    if (isFadingOut) return 'Fading';
    final left = remaining;
    if (left != null) {
      final mins = (left.inSeconds / 60).ceil().clamp(0, 999);
      return '${mins}m';
    }
    if (mode == SleepTimerMode.smartAuto) return 'Auto';
    return '';
  }
}

typedef FadeOutCallback = Future<bool> Function({
  required Duration duration,
  required bool Function() shouldCancel,
});

class SleepTimerService extends ChangeNotifier {
  SleepTimerService({
    required this.isPlaying,
    required this.playingStream,
    required this.onFadeOutAndPause,
    required this.onCancelFadeOut,
    SleepMonitorBridge? bridge,
    DateTime Function()? clock,
    Duration tickInterval = const Duration(seconds: 15),
    this.fadeOutDuration = const Duration(seconds: 20),
  })  : _bridge = bridge ?? MethodChannelSleepMonitorBridge(),
        _clock = clock ?? DateTime.now,
        _tickInterval = tickInterval;

  static const List<int> selectableMinutes = <int>[30, 35, 40];
  static const int defaultTimeoutMinutes = 35;

  static const String _prefMode = 'echotube_sleep_mode';
  static const String _prefTimeout = 'echotube_sleep_timeout_min';
  static const String _prefHistory = 'echotube_sleep_stop_history';

  final bool Function() isPlaying;
  final Stream<bool> playingStream;
  final FadeOutCallback onFadeOutAndPause;
  final VoidCallback onCancelFadeOut;
  final SleepMonitorBridge _bridge;
  final DateTime Function() _clock;
  final Duration _tickInterval;
  final Duration fadeOutDuration;

  SleepTimerMode _mode = SleepTimerMode.smartAuto;
  int _timeoutMinutes = defaultTimeoutMinutes;
  bool _hasUsageAccess = false;
  SleepWindow _sleepWindow = SleepWindow.defaultNight;
  bool _isScreenOff = false;
  bool _isFadingOut = false;
  bool _cancelFadeRequested = false;
  DateTime? _screenOffSince;
  DateTime? _manualEndsAt;
  DateTime? _lastAutoStopAt;
  String? _statusMessage;
  List<int> _autoStopHistory = <int>[];

  StreamSubscription<ScreenActivityEvent>? _screenSub;
  StreamSubscription<bool>? _playingSub;
  Timer? _tickTimer;
  bool _initialized = false;

  SleepTimerSnapshot get snapshot {
    final now = _clock();
    final inWindow = _sleepWindow.contains(now);
    Duration? elapsed;
    if (_mode == SleepTimerMode.smartAuto &&
        _isScreenOff &&
        _screenOffSince != null &&
        inWindow &&
        isPlaying()) {
      final diff = now.difference(_screenOffSince!);
      elapsed = diff.isNegative ? Duration.zero : diff;
    }

    Duration? manualLeft;
    if (_mode == SleepTimerMode.manual && _manualEndsAt != null) {
      final diff = _manualEndsAt!.difference(now);
      manualLeft = diff.isNegative ? Duration.zero : diff;
    }

    return SleepTimerSnapshot(
      mode: _mode,
      timeoutMinutes: _timeoutMinutes,
      hasUsageAccess: _hasUsageAccess,
      sleepWindow: _sleepWindow,
      inSleepWindow: inWindow,
      isScreenOff: _isScreenOff,
      isFadingOut: _isFadingOut,
      elapsedInactive: elapsed,
      manualRemaining: manualLeft,
      lastAutoStopAt: _lastAutoStopAt,
      statusMessage: _statusMessage,
    );
  }

  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;

    try {
      final prefs = await SharedPreferences.getInstance();
      final savedMode = prefs.getString(_prefMode);
      _mode = SleepTimerMode.values
              .where((m) => m.name == savedMode)
              .firstOrNull ??
          SleepTimerMode.smartAuto;
      final savedTimeout = prefs.getInt(_prefTimeout);
      if (savedTimeout != null && selectableMinutes.contains(savedTimeout)) {
        _timeoutMinutes = savedTimeout;
      }
      final rawHistory = prefs.getString(_prefHistory);
      if (rawHistory != null && rawHistory.isNotEmpty) {
        final decoded = jsonDecode(rawHistory);
        if (decoded is List) {
          _autoStopHistory = decoded
              .whereType<num>()
              .map((n) => n.toInt())
              .toList(growable: true);
          if (_autoStopHistory.isNotEmpty) {
            _lastAutoStopAt =
                DateTime.fromMillisecondsSinceEpoch(_autoStopHistory.last);
          }
        }
      }
    } catch (_) {
      // Keep defaults if preferences are unavailable (e.g. unit tests).
    }

    await _bridge.startMonitoring();
    _screenSub = _bridge.events.listen(handleScreenEvent);
    _playingSub = playingStream.listen(_handlePlayingChanged);
    _isScreenOff = !(await _bridge.isScreenInteractive());
    if (_isScreenOff && isPlaying()) {
      _screenOffSince = _clock();
    }

    await refreshUsageAccessAndWindow();
    _syncTicker();
    notifyListeners();
  }

  Future<void> refreshUsageAccessAndWindow() async {
    final result = await _bridge.fetchSleepWindow(days: 14);
    _hasUsageAccess = result.hasAccess;
    if (result.window != null) {
      _sleepWindow = result.window!;
    } else if (_autoStopHistory.length >= 2) {
      _sleepWindow = _windowFromLocalHistory(_autoStopHistory);
    } else {
      _sleepWindow = SleepWindow.defaultNight;
    }
    notifyListeners();
  }

  SleepWindow _windowFromLocalHistory(List<int> timestamps) {
    final shiftedBeds = <int>[];
    for (final ts in timestamps) {
      final dt = DateTime.fromMillisecondsSinceEpoch(ts);
      // Recorded timestamp is when deep sleep was assumed (after timeout).
      final approxBed = dt.subtract(Duration(minutes: _timeoutMinutes));
      final mins = approxBed.hour * 60 + approxBed.minute;
      final shifted = mins >= 18 * 60 ? mins - 18 * 60 : mins + 6 * 60;
      shiftedBeds.add(shifted);
    }
    shiftedBeds.sort();
    final medianShifted = shiftedBeds[shiftedBeds.length ~/ 2];
    final startMins = (medianShifted + 18 * 60) % 1440;
    // Default ~7h window anchored on learned sleep onset.
    final endMins = (startMins + 7 * 60) % 1440;
    return SleepWindow(
      startMinutes: startMins,
      endMinutes: endMins,
      sampleNights: shiftedBeds.length,
      isInferred: true,
    );
  }

  Future<bool> openUsageAccessSettings() async {
    final opened = await _bridge.openUsageAccessSettings();
    return opened;
  }

  Future<void> setMode(SleepTimerMode mode) async {
    _mode = mode;
    _cancelActiveFade();
    _statusMessage = null;

    if (mode == SleepTimerMode.manual) {
      _manualEndsAt = _clock().add(Duration(minutes: _timeoutMinutes));
    } else {
      _manualEndsAt = null;
      if (mode == SleepTimerMode.smartAuto && _isScreenOff && isPlaying()) {
        _screenOffSince ??= _clock();
      }
    }

    _syncTicker();
    await _persistSettings();
    notifyListeners();
  }

  Future<void> setTimeoutMinutes(int minutes) async {
    final clamped = minutes.clamp(5, 180);
    _timeoutMinutes = clamped;
    _statusMessage = null;
    if (_mode == SleepTimerMode.manual) {
      _manualEndsAt = _clock().add(Duration(minutes: clamped));
    }
    await _persistSettings();
    notifyListeners();
  }

  void extendManualTimer({int extraMinutes = 5}) {
    if (_mode != SleepTimerMode.manual) return;
    _cancelActiveFade();
    final base = _manualEndsAt ?? _clock();
    final now = _clock();
    final startFrom = base.isAfter(now) ? base : now;
    _manualEndsAt = startFrom.add(Duration(minutes: extraMinutes));
    _statusMessage = 'Extended by $extraMinutes min';
    _syncTicker();
    notifyListeners();
  }

  void cancelFadeOrPause() {
    _cancelActiveFade();
    if (_mode == SleepTimerMode.smartAuto) {
      _screenOffSince = null;
      _statusMessage = 'Fade cancelled — timer reset';
    } else if (_mode == SleepTimerMode.manual) {
      _manualEndsAt = null;
      _mode = SleepTimerMode.off;
      _statusMessage = 'Sleep timer cancelled';
    }
    _syncTicker();
    notifyListeners();
  }

  @visibleForTesting
  void handleScreenEvent(ScreenActivityEvent event) {
    if (event.event == 'screen_off') {
      _isScreenOff = true;
      if (isPlaying()) {
        _screenOffSince = event.timestamp;
        _statusMessage = null;
      }
    } else if (event.isWake) {
      _isScreenOff = false;
      _screenOffSince = null;
      if (_isFadingOut && _mode == SleepTimerMode.smartAuto) {
        _cancelActiveFade();
        _statusMessage = 'Phone woke up — timer reset';
      }
    }
    _syncTicker();
    notifyListeners();
  }

  void _handlePlayingChanged(bool playing) {
    if (!playing) {
      if (_mode == SleepTimerMode.smartAuto) {
        _screenOffSince = null;
      }
      if (_isFadingOut) {
        _isFadingOut = false;
      }
    } else if (_mode == SleepTimerMode.smartAuto && _isScreenOff) {
      _screenOffSince ??= _clock();
    }
    _syncTicker();
    notifyListeners();
  }

  void _syncTicker() {
    final shouldTick = _mode != SleepTimerMode.off;
    if (shouldTick && _tickTimer == null) {
      _tickTimer = Timer.periodic(_tickInterval, (_) => evaluateTick());
    } else if (!shouldTick && _tickTimer != null) {
      _tickTimer?.cancel();
      _tickTimer = null;
    }
  }

  @visibleForTesting
  Future<void> evaluateTick() async {
    if (_isFadingOut || _mode == SleepTimerMode.off) return;
    final now = _clock();

    if (_mode == SleepTimerMode.manual) {
      final endsAt = _manualEndsAt;
      if (endsAt == null) return;
      if (!isPlaying()) {
        notifyListeners();
        return;
      }
      if (now.isAfter(endsAt) || now.isAtSameMomentAs(endsAt)) {
        await _triggerFadeOut(
          reason: 'Paused after $_timeoutMinutes min sleep timer',
          recordAsSleep: _sleepWindow.contains(now),
        );
      } else {
        notifyListeners();
      }
      return;
    }

    // Smart Auto mode: keep playing freely outside sleep window or while user
    // is actively using the phone. Only fade out once screen stays dark and
    // locked for timeoutMinutes during the sleep window.
    if (!isPlaying()) {
      _screenOffSince = null;
      notifyListeners();
      return;
    }

    if (!_sleepWindow.contains(now)) {
      _screenOffSince = null;
      notifyListeners();
      return;
    }

    if (!_isScreenOff) {
      _screenOffSince = null;
      notifyListeners();
      return;
    }

    final offSince = _screenOffSince;
    if (offSince == null) {
      _screenOffSince = now;
      notifyListeners();
      return;
    }

    final elapsed = now.difference(offSince);
    if (elapsed >= Duration(minutes: _timeoutMinutes)) {
      await _triggerFadeOut(
        reason:
            'Paused after $_timeoutMinutes min untouched (deep sleep assumed)',
        recordAsSleep: true,
      );
    } else {
      notifyListeners();
    }
  }

  Future<void> _triggerFadeOut({
    required String reason,
    required bool recordAsSleep,
  }) async {
    _isFadingOut = true;
    _cancelFadeRequested = false;
    _statusMessage = 'Fading out gently…';
    notifyListeners();

    final paused = await onFadeOutAndPause(
      duration: fadeOutDuration,
      shouldCancel: () =>
          _cancelFadeRequested ||
          (_mode == SleepTimerMode.smartAuto && !_isScreenOff),
    );

    _isFadingOut = false;
    if (paused) {
      final stopTime = _clock();
      _screenOffSince = null;
      if (_mode == SleepTimerMode.manual) {
        _manualEndsAt = null;
        _mode = SleepTimerMode.off;
      }
      _statusMessage = reason;
      if (recordAsSleep) {
        _lastAutoStopAt = stopTime;
        _autoStopHistory.add(stopTime.millisecondsSinceEpoch);
        if (_autoStopHistory.length > 14) {
          _autoStopHistory.removeRange(0, _autoStopHistory.length - 14);
        }
        await _persistHistory();
      }
    } else {
      _statusMessage = 'Fade cancelled';
    }
    _syncTicker();
    notifyListeners();
  }

  void _cancelActiveFade() {
    if (_isFadingOut) {
      _cancelFadeRequested = true;
      _isFadingOut = false;
      onCancelFadeOut();
    }
  }

  Future<void> _persistSettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefMode, _mode.name);
      await prefs.setInt(_prefTimeout, _timeoutMinutes);
    } catch (_) {
      // Ignore persistence failures.
    }
  }

  Future<void> _persistHistory() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefHistory, jsonEncode(_autoStopHistory));
    } catch (_) {
      // Ignore persistence failures.
    }
  }

  @override
  void dispose() {
    _tickTimer?.cancel();
    _screenSub?.cancel();
    _playingSub?.cancel();
    unawaited(_bridge.stopMonitoring());
    super.dispose();
  }
}
