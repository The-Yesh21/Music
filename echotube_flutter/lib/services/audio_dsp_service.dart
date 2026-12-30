import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum EqPreset {
  flat(
    id: 'flat',
    label: 'Flat / Off',
    shortLabel: 'EQ Off',
    subtitle: 'Uncolored studio bypass',
    loudnessBoostDb: 0.0,
  ),
  vocalStudio(
    id: 'vocal_studio',
    label: 'Vocal Boost / Studio',
    shortLabel: 'Vocal Studio',
    subtitle: 'Crisp 1kHz–4kHz vocals, tight bass & loudness balance',
    loudnessBoostDb: 3.0,
  ),
  deepBass(
    id: 'deep_bass',
    label: 'Deep Bass',
    shortLabel: 'Deep Bass',
    subtitle: 'Sub-bass punch with balanced treble',
    loudnessBoostDb: 2.2,
  ),
  lateNightWarm(
    id: 'late_night',
    label: 'Late Night Warm',
    shortLabel: 'Late Night',
    subtitle: 'Gentle highs & soft dynamic leveling for night listening',
    loudnessBoostDb: 2.0,
  ),
  acousticClarity(
    id: 'acoustic_clarity',
    label: 'Acoustic Clarity',
    shortLabel: 'Clarity',
    subtitle: 'Airy strings, warm mids & crisp separation',
    loudnessBoostDb: 2.5,
  ),
  classicalCompressed(
    id: 'classical_compressed',
    label: 'Classical Warmth',
    shortLabel: 'Classical',
    subtitle:
        'Gentle midrange clarity, reduced harsh highs and modest amplification',
    loudnessBoostDb: 1.5,
  );

  const EqPreset({
    required this.id,
    required this.label,
    required this.shortLabel,
    required this.subtitle,
    required this.loudnessBoostDb,
  });

  final String id;
  final String label;
  final String shortLabel;
  final String subtitle;
  final double loudnessBoostDb;

  static EqPreset fromId(String? id) {
    for (final preset in EqPreset.values) {
      if (preset.id == id) return preset;
    }
    return EqPreset.vocalStudio;
  }
}

/// Manages native Android audio DSP (`AndroidEqualizer` + `AndroidLoudnessEnhancer`)
/// inside `just_audio`'s `AudioPipeline`, persisting EQ preset & loudness settings.
class AudioDspService {
  AudioDspService._();

  static final AudioDspService instance = AudioDspService._();

  static const String _presetPrefKey = 'echotube_eq_preset_v1';
  static const String _loudnessPrefKey = 'echotube_loudness_norm_v1';

  final ValueNotifier<EqPreset> presetNotifier = ValueNotifier<EqPreset>(
    EqPreset.vocalStudio,
  );
  final ValueNotifier<bool> loudnessNormNotifier = ValueNotifier<bool>(true);
  final ValueNotifier<bool> hardwareEffectsSupportedNotifier =
      ValueNotifier<bool>(!kIsWeb && Platform.isAndroid);
  final ValueNotifier<List<({double centerHz, double gainDb})>>
  activeBandsNotifier = ValueNotifier<List<({double centerHz, double gainDb})>>(
    previewCurve(EqPreset.vocalStudio),
  );

  AndroidEqualizer? _equalizer;
  AndroidLoudnessEnhancer? _loudnessEnhancer;
  bool _preferencesLoaded = false;

  /// Creates fresh platform effects bound to a single `AudioPlayer` instance.
  /// Returns `null` on non-Android targets to keep desktop/tests safe.
  AudioPipeline? createPipeline() {
    if (kIsWeb || !Platform.isAndroid) {
      hardwareEffectsSupportedNotifier.value = false;
      return null;
    }
    final eq = AndroidEqualizer();
    final loudness = AndroidLoudnessEnhancer();
    _equalizer = eq;
    _loudnessEnhancer = loudness;
    return AudioPipeline(
      androidAudioEffects: <AndroidAudioEffect>[eq, loudness],
    );
  }

  Future<void> initPreferences() async {
    if (_preferencesLoaded) return;
    _preferencesLoaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedPreset = EqPreset.fromId(prefs.getString(_presetPrefKey));
      final savedLoudness = prefs.getBool(_loudnessPrefKey) ?? true;
      presetNotifier.value = savedPreset;
      loudnessNormNotifier.value = savedLoudness;
      activeBandsNotifier.value = previewCurve(savedPreset);
    } catch (_) {
      // Keep safe defaults if SharedPreferences is unavailable (e.g. unit tests).
    }
  }

  Future<void> setPreset(EqPreset preset) async {
    presetNotifier.value = preset;
    activeBandsNotifier.value = previewCurve(preset);
    await _applyToHardware();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_presetPrefKey, preset.id);
    } catch (e) {
      debugPrint('DSP: Failed to save preset: $e');
    }
  }

  Future<void> setLoudnessNormalization(bool enabled) async {
    loudnessNormNotifier.value = enabled;
    await _applyToHardware();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_loudnessPrefKey, enabled);
    } catch (e) {
      debugPrint('DSP: Failed to save loudness normalization: $e');
    }
  }

  /// Must be called after an `AudioSource` activates the Android session.
  Future<void> syncAfterPlaybackStart() async {
    await initPreferences();
    await _applyToHardware();
  }

  Future<void> _applyToHardware() async {
    if (kIsWeb || !Platform.isAndroid) return;
    final eq = _equalizer;
    final loudness = _loudnessEnhancer;
    final preset = presetNotifier.value;
    final normEnabled = loudnessNormNotifier.value;

    if (loudness != null) {
      try {
        final enableLoudness = normEnabled && preset.loudnessBoostDb > 0;
        await loudness.setEnabled(enableLoudness);
        if (enableLoudness) {
          await loudness.setTargetGain(preset.loudnessBoostDb);
        } else {
          await loudness.setTargetGain(0.0);
        }
      } catch (_) {
        // Ignore devices/ROMs where LoudnessEnhancer fails to attach.
      }
    }

    if (eq != null) {
      try {
        final isFlat = preset == EqPreset.flat;
        await eq.setEnabled(!isFlat);
        if (!isFlat) {
          final params = await eq.parameters.timeout(
            const Duration(seconds: 2),
          );
          final minDb = params.minDecibels;
          final maxDb = params.maxDecibels;
          final liveBands = <({double centerHz, double gainDb})>[];
          for (final band in params.bands) {
            final targetDb = gainForCenterFrequency(
              preset,
              band.centerFrequency,
            ).clamp(minDb, maxDb);
            await band.setGain(targetDb);
            liveBands.add((centerHz: band.centerFrequency, gainDb: targetDb));
          }
          if (liveBands.isNotEmpty) {
            activeBandsNotifier.value = liveBands;
          }
        } else {
          activeBandsNotifier.value = previewCurve(EqPreset.flat);
        }
        hardwareEffectsSupportedNotifier.value = true;
      } catch (_) {
        // Some emulator/manufacturer ROMs do not expose Android Equalizer parameters.
        hardwareEffectsSupportedNotifier.value = false;
      }
    }
  }

  /// Maps any equalizer band center frequency (in Hz) to target gain (in dB)
  /// so presets work uniformly across 5-band and 10-band hardware DSPs.
  static double gainForCenterFrequency(EqPreset preset, double centerHz) {
    switch (preset) {
      case EqPreset.flat:
        return 0.0;
      case EqPreset.vocalStudio:
        // Enhance vocal fundamentals & clarity (1 kHz - 4 kHz), scoop muddy low-mids.
        if (centerHz < 120) return 1.2;
        if (centerHz < 360) return -1.5;
        if (centerHz < 900) return 0.8;
        if (centerHz <= 4500) return 3.8;
        if (centerHz <= 9000) return 2.4;
        return 2.0;
      case EqPreset.deepBass:
        if (centerHz < 120) return 4.5;
        if (centerHz < 360) return 2.2;
        if (centerHz < 1500) return -0.5;
        if (centerHz <= 4500) return 1.0;
        return 2.0;
      case EqPreset.lateNightWarm:
        if (centerHz < 180) return 2.0;
        if (centerHz < 900) return 0.5;
        if (centerHz <= 4000) return 1.2;
        return -1.5;
      case EqPreset.acousticClarity:
        if (centerHz < 150) return -0.5;
        if (centerHz < 700) return 1.0;
        if (centerHz <= 4500) return 2.8;
        return 3.2;
      case EqPreset.classicalCompressed:
        if (centerHz < 120) return 0.5;
        if (centerHz < 350) return -1.0;
        if (centerHz < 1000) return 0.5;
        if (centerHz <= 4500) return 1.5;
        if (centerHz <= 9000) return -0.5;
        return -2.0;
    }
  }

  static List<({double centerHz, double gainDb})> previewCurve(
    EqPreset preset,
  ) {
    const standard5Bands = <double>[60, 230, 910, 3600, 14000];
    return standard5Bands
        .map((hz) => (centerHz: hz, gainDb: gainForCenterFrequency(preset, hz)))
        .toList();
  }
}
