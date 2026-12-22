import 'dart:async';

import 'package:echotube_flutter/services/sleep_timer_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeSleepMonitorBridge implements SleepMonitorBridge {
  _FakeSleepMonitorBridge({
    this.hasAccess = false,
    this.window,
    this.interactive = true,
  });

  bool hasAccess;
  SleepWindow? window;
  bool interactive;
  bool openedSettings = false;
  final StreamController<ScreenActivityEvent> _controller =
      StreamController<ScreenActivityEvent>.broadcast();

  @override
  Stream<ScreenActivityEvent> get events => _controller.stream;

  void emit(ScreenActivityEvent event) => _controller.add(event);

  @override
  Future<({bool hasAccess, SleepWindow? window})> fetchSleepWindow({
    int days = 14,
  }) async {
    return (hasAccess: hasAccess, window: window);
  }

  @override
  Future<bool> hasUsageAccess() async => hasAccess;

  @override
  Future<bool> isScreenInteractive() async => interactive;

  @override
  Future<bool> openUsageAccessSettings() async {
    openedSettings = true;
    return true;
  }

  @override
  Future<void> startMonitoring() async {}

  @override
  Future<void> stopMonitoring() async {
    await _controller.close();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('SleepWindow', () {
    test('handles midnight wrap-around accurately', () {
      const window = SleepWindow.defaultNight; // 22:30 - 05:30
      expect(window.contains(DateTime(2026, 12, 19, 22, 29)), isFalse);
      expect(window.contains(DateTime(2026, 12, 19, 22, 30)), isTrue);
      expect(window.contains(DateTime(2026, 12, 20, 1, 15)), isTrue);
      expect(window.contains(DateTime(2026, 12, 20, 5, 29)), isTrue);
      expect(window.contains(DateTime(2026, 12, 20, 5, 30)), isFalse);
      expect(window.contains(DateTime(2026, 12, 20, 14, 0)), isFalse);
      expect(window.formatLabel(), '10:30 PM – 5:30 AM');
    });
  });

  group('SleepTimerService', () {
    test('smart auto keeps playing outside sleep window even when screen off',
        () async {
      var now = DateTime(2026, 12, 19, 14, 0); // 2:00 PM
      var playing = true;
      var fadeCalls = 0;
      final playingCtrl = StreamController<bool>.broadcast();
      final bridge = _FakeSleepMonitorBridge(interactive: true);

      final service = SleepTimerService(
        isPlaying: () => playing,
        playingStream: playingCtrl.stream,
        bridge: bridge,
        clock: () => now,
        tickInterval: const Duration(hours: 1),
        fadeOutDuration: Duration.zero,
        onFadeOutAndPause: ({
          required Duration duration,
          required bool Function() shouldCancel,
        }) async {
          fadeCalls++;
          playing = false;
          return true;
        },
        onCancelFadeOut: () {},
      );

      await service.init();
      service.handleScreenEvent(ScreenActivityEvent(
        event: 'screen_off',
        timestamp: now,
        isInteractive: false,
      ));

      now = now.add(const Duration(minutes: 45));
      await service.evaluateTick();

      expect(fadeCalls, 0);
      expect(playing, isTrue);

      service.dispose();
      await playingCtrl.close();
    });

    test('smart auto fades out and pauses after timeout during night window',
        () async {
      var now = DateTime(2026, 12, 19, 23, 0); // 11:00 PM
      var playing = true;
      var fadeCalls = 0;
      final playingCtrl = StreamController<bool>.broadcast();
      final bridge = _FakeSleepMonitorBridge(
        hasAccess: true,
        window: const SleepWindow(
          startMinutes: 22 * 60 + 30,
          endMinutes: 6 * 60,
          sampleNights: 5,
          isInferred: true,
        ),
        interactive: true,
      );

      final service = SleepTimerService(
        isPlaying: () => playing,
        playingStream: playingCtrl.stream,
        bridge: bridge,
        clock: () => now,
        tickInterval: const Duration(hours: 1),
        fadeOutDuration: Duration.zero,
        onFadeOutAndPause: ({
          required Duration duration,
          required bool Function() shouldCancel,
        }) async {
          fadeCalls++;
          playing = false;
          return true;
        },
        onCancelFadeOut: () {},
      );

      await service.init();
      expect(service.snapshot.hasUsageAccess, isTrue);
      expect(service.snapshot.sleepWindow.sampleNights, 5);

      service.handleScreenEvent(ScreenActivityEvent(
        event: 'screen_off',
        timestamp: now,
        isInteractive: false,
      ));

      now = now.add(const Duration(minutes: 34));
      await service.evaluateTick();
      expect(fadeCalls, 0);
      expect(service.snapshot.remaining, const Duration(minutes: 1));

      now = now.add(const Duration(minutes: 2));
      await service.evaluateTick();
      expect(fadeCalls, 1);
      expect(playing, isFalse);
      expect(service.snapshot.lastAutoStopAt, isNotNull);

      service.dispose();
      await playingCtrl.close();
    });

    test('waking or unlocking the phone resets inactivity countdown', () async {
      var now = DateTime(2026, 12, 19, 23, 30);
      var playing = true;
      var fadeCalls = 0;
      final playingCtrl = StreamController<bool>.broadcast();
      final bridge = _FakeSleepMonitorBridge(interactive: true);

      final service = SleepTimerService(
        isPlaying: () => playing,
        playingStream: playingCtrl.stream,
        bridge: bridge,
        clock: () => now,
        tickInterval: const Duration(hours: 1),
        fadeOutDuration: Duration.zero,
        onFadeOutAndPause: ({
          required Duration duration,
          required bool Function() shouldCancel,
        }) async {
          fadeCalls++;
          playing = false;
          return true;
        },
        onCancelFadeOut: () {},
      );

      await service.init();
      await service.setTimeoutMinutes(30);

      service.handleScreenEvent(ScreenActivityEvent(
        event: 'screen_off',
        timestamp: now,
        isInteractive: false,
      ));

      now = now.add(const Duration(minutes: 25));
      service.handleScreenEvent(ScreenActivityEvent(
        event: 'user_present',
        timestamp: now,
        isInteractive: true,
      ));
      expect(service.snapshot.elapsedInactive, isNull);

      // Turns screen back off; needs a fresh full 30 minutes.
      service.handleScreenEvent(ScreenActivityEvent(
        event: 'screen_off',
        timestamp: now,
        isInteractive: false,
      ));

      now = now.add(const Duration(minutes: 20));
      await service.evaluateTick();
      expect(fadeCalls, 0);

      now = now.add(const Duration(minutes: 10));
      await service.evaluateTick();
      expect(fadeCalls, 1);

      service.dispose();
      await playingCtrl.close();
    });

    test('manual mode works anytime and supports +5m extension', () async {
      var now = DateTime(2026, 12, 19, 15, 0);
      var playing = true;
      var fadeCalls = 0;
      final playingCtrl = StreamController<bool>.broadcast();
      final bridge = _FakeSleepMonitorBridge(interactive: true);

      final service = SleepTimerService(
        isPlaying: () => playing,
        playingStream: playingCtrl.stream,
        bridge: bridge,
        clock: () => now,
        tickInterval: const Duration(hours: 1),
        fadeOutDuration: Duration.zero,
        onFadeOutAndPause: ({
          required Duration duration,
          required bool Function() shouldCancel,
        }) async {
          fadeCalls++;
          playing = false;
          return true;
        },
        onCancelFadeOut: () {},
      );

      await service.init();
      await service.setTimeoutMinutes(40);
      await service.setMode(SleepTimerMode.manual);

      now = now.add(const Duration(minutes: 39));
      await service.evaluateTick();
      expect(fadeCalls, 0);

      service.extendManualTimer(extraMinutes: 5);
      now = now.add(const Duration(minutes: 5));
      await service.evaluateTick();
      expect(fadeCalls, 0);

      now = now.add(const Duration(minutes: 1));
      await service.evaluateTick();
      expect(fadeCalls, 1);
      expect(service.snapshot.mode, SleepTimerMode.off);

      service.dispose();
      await playingCtrl.close();
    });
  });
}
