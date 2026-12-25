import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import '../models/audio_feature_models.dart';

/// Result returned by pure-Dart DSP analysis on a mono PCM slice.
class ExtractedAudioFeatures {
  const ExtractedAudioFeatures({
    required this.energy,
    required this.brightness,
    required this.bpm,
    required this.bpmConfidence,
  });

  final double energy;
  final double brightness;
  final double? bpm;
  final double bpmConfidence;
}

/// Pure-Dart, zero-dependency DSP engine extracting Energy, Brightness (ZCR),
/// and Tempo (BPM + confidence) inside a background [Isolate].
class AudioDspAnalyzer {
  const AudioDspAnalyzer._();

  /// Runs feature extraction inside a background isolate using
  /// [TransferableTypedData] for zero-copy buffer handoff.
  static Future<ExtractedAudioFeatures> extractFeaturesInIsolate(
    PcmSlice slice,
  ) {
    final sampleRate = slice.sampleRate;
    final transferable = TransferableTypedData.fromList([
      slice.samples.buffer.asUint8List(
        slice.samples.offsetInBytes,
        slice.samples.lengthInBytes,
      ),
    ]);
    return Isolate.run(() {
      final bytes = transferable.materialize().asUint8List();
      final samples = Float32List.view(
        bytes.buffer,
        bytes.offsetInBytes,
        bytes.lengthInBytes ~/ Float32List.bytesPerElement,
      );
      return analyzeSamples(samples, sampleRate: sampleRate);
    });
  }

  /// Synchronous DSP analysis entry point (also directly testable in Dart).
  static ExtractedAudioFeatures analyzeSamples(
    Float32List samples, {
    required int sampleRate,
  }) {
    if (samples.isEmpty || sampleRate <= 0) {
      return const ExtractedAudioFeatures(
        energy: 0.0,
        brightness: 0.0,
        bpm: null,
        bpmConfidence: 0.0,
      );
    }

    // 1. Energy & Brightness across 50ms frames with 50% overlap.
    final frameLen = math.max(16, (sampleRate * 0.05).round());
    final frameHop = math.max(8, frameLen ~/ 2);
    final activeRms = <double>[];
    var zcrSum = 0.0;

    for (var start = 0; start + frameLen <= samples.length; start += frameHop) {
      var sumSq = 0.0;
      var crossings = 0;
      var prev = samples[start];
      sumSq += prev * prev;

      for (var i = 1; i < frameLen; i++) {
        final cur = samples[start + i];
        sumSq += cur * cur;
        if ((prev >= 0 && cur < 0) || (prev < 0 && cur >= 0)) {
          crossings++;
        }
        prev = cur;
      }

      final rms = math.sqrt(sumSq / frameLen);
      if (rms >= 0.005) {
        activeRms.add(rms);
        zcrSum += crossings / (frameLen - 1);
      }
    }

    if (activeRms.isEmpty) {
      return const ExtractedAudioFeatures(
        energy: 0.0,
        brightness: 0.0,
        bpm: null,
        bpmConfidence: 0.0,
      );
    }

    var rmsMean = 0.0;
    for (final v in activeRms) {
      rmsMean += v;
    }
    rmsMean /= activeRms.length;
    activeRms.sort();
    final p75Idx =
        ((activeRms.length - 1) * 0.75).round().clamp(0, activeRms.length - 1);
    final p75Rms = activeRms[p75Idx];
    final effectiveRms = 0.6 * rmsMean + 0.4 * p75Rms;
    final db = 20.0 * (math.log(math.max(effectiveRms, 1e-6)) / math.ln10);
    final energy = ((db - (-32.0)) / ((-6.0) - (-32.0))).clamp(0.0, 1.0);

    final meanZcr = zcrSum / activeRms.length;
    final brightness = ((meanZcr - 0.02) / (0.22 - 0.02)).clamp(0.0, 1.0);

    // 2. BPM & Confidence via Onset Strength Function + Normalized Autocorrelation.
    final tempo = _estimateBpm(samples, sampleRate);

    return ExtractedAudioFeatures(
      energy: energy,
      brightness: brightness,
      bpm: tempo.bpm,
      bpmConfidence: tempo.confidence,
    );
  }

  static ({double? bpm, double confidence}) _estimateBpm(
    Float32List samples,
    int sampleRate,
  ) {
    const envWin = 256;
    const envHop = 128;
    if (samples.length < envWin * 8) {
      return (bpm: null, confidence: 0.0);
    }

    final envSampleRate = sampleRate / envHop;
    final frameCount = ((samples.length - envWin) ~/ envHop) + 1;
    final env = Float64List(frameCount);

    for (var f = 0; f < frameCount; f++) {
      final start = f * envHop;
      var sumSq = 0.0;
      for (var i = 0; i < envWin; i++) {
        final s = samples[start + i];
        sumSq += s * s;
      }
      env[f] = math.sqrt(sumSq / envWin);
    }

    // Half-wave rectified log-flux OSF.
    final flux = Float64List(frameCount);
    for (var t = 1; t < frameCount; t++) {
      final cur = math.log(1.0 + 10.0 * env[t]);
      final prev = math.log(1.0 + 10.0 * env[t - 1]);
      final diff = cur - prev;
      flux[t] = diff > 0 ? diff : 0.0;
    }

    // Subtract local moving mean (window +/- 8 frames) and clamp >= 0.
    const halfWin = 8;
    final osf = Float64List(frameCount);
    var osfEnergy = 0.0;
    for (var t = 0; t < frameCount; t++) {
      final lo = math.max(0, t - halfWin);
      final hi = math.min(frameCount - 1, t + halfWin);
      var sum = 0.0;
      for (var k = lo; k <= hi; k++) {
        sum += flux[k];
      }
      final centered = flux[t] - (sum / (hi - lo + 1));
      if (centered > 0) {
        osf[t] = centered;
        osfEnergy += centered * centered;
      }
    }

    if (osfEnergy < 1e-8) {
      return (bpm: null, confidence: 0.0);
    }

    // Light 3-tap triangular smoothing prevents sharp transients from falling
    // between integer autocorrelation lags (e.g. 150 BPM = 34.45 frames).
    final smoothedOsf = Float64List(frameCount);
    for (var t = 0; t < frameCount; t++) {
      final prev = t > 0 ? osf[t - 1] : 0.0;
      final next = t + 1 < frameCount ? osf[t + 1] : 0.0;
      smoothedOsf[t] = 0.25 * prev + 0.5 * osf[t] + 0.25 * next;
    }

    final lagMin = math.max(4, (envSampleRate * 60.0 / 190.0).round());
    final lagMax = math.min(frameCount ~/ 2, (envSampleRate * 60.0 / 60.0).round());
    if (lagMax <= lagMin + 2) {
      return (bpm: null, confidence: 0.0);
    }

    final rawCorr = Float64List(lagMax + 1);
    final weightedCorr = Float64List(lagMax + 1);
    var meanCorr = 0.0;
    var count = 0;

    for (var lag = lagMin; lag <= lagMax; lag++) {
      var dot = 0.0;
      var normA = 0.0;
      var normB = 0.0;
      final limit = frameCount - lag;
      for (var t = 0; t < limit; t++) {
        final a = smoothedOsf[t];
        final b = smoothedOsf[t + lag];
        dot += a * b;
        normA += a * a;
        normB += b * b;
      }
      final denom = math.sqrt(normA * normB);
      final r = denom > 1e-12 ? (dot / denom) : 0.0;
      rawCorr[lag] = r;
      meanCorr += r;
      count++;

      // Gentle Gaussian tempo prior centered at 118 BPM (sigma = 40 BPM).
      final candBpm = 60.0 * envSampleRate / lag;
      final z = (candBpm - 118.0) / 40.0;
      final prior = math.exp(-0.5 * z * z);
      weightedCorr[lag] = r * (0.4 + 0.6 * prior);
    }

    meanCorr = count > 0 ? meanCorr / count : 0.0;

    var bestLag = lagMin;
    var bestScore = double.negativeInfinity;
    for (var lag = lagMin; lag <= lagMax; lag++) {
      final doubleLag = lag * 2;
      final harmonic =
          doubleLag <= lagMax ? 0.35 * weightedCorr[doubleLag] : 0.0;
      final score = weightedCorr[lag] + harmonic;
      if (score > bestScore) {
        bestScore = score;
        bestLag = lag;
      }
    }

    // 3-point parabolic peak interpolation around bestLag.
    var refinedLag = bestLag.toDouble();
    if (bestLag > lagMin && bestLag < lagMax) {
      final y0 = rawCorr[bestLag - 1];
      final y1 = rawCorr[bestLag];
      final y2 = rawCorr[bestLag + 1];
      final denom = y0 - 2.0 * y1 + y2;
      if (denom.abs() > 1e-9) {
        final delta = ((y0 - y2) / (2.0 * denom)).clamp(-0.5, 0.5);
        refinedLag = bestLag + delta;
      }
    }

    final bpm = (60.0 * envSampleRate / refinedLag).clamp(60.0, 190.0);
    final peakR = rawCorr[bestLag];
    final ratio = meanCorr > 1e-6 ? (peakR / meanCorr) : 0.0;
    // Map peak-to-mean autocorrelation ratio smoothly into [0.0, 1.0].
    final confidence = ((ratio - 1.2) / 3.8).clamp(0.0, 1.0);

    return (
      bpm: bpm.isFinite ? bpm : null,
      confidence: confidence.isFinite ? confidence : 0.0,
    );
  }
}
