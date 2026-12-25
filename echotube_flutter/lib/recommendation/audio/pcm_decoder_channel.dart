import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart';

import '../models/audio_feature_models.dart';

/// Pure-Dart 16-bit PCM WAV decoder enabling offline unit tests without
/// native codecs or emulators.
class WavPcmDecoder {
  const WavPcmDecoder._();

  static const int targetSampleRate = 11025;
  static const int maxSliceSeconds = 30;
  static const int seekThresholdSeconds = 45;

  /// Decodes a WAV file into a mono [Float32List] slice at [outSampleRate].
  static Future<PcmSlice> decodeFile(
    String path, {
    int outSampleRate = targetSampleRate,
  }) async {
    final bytes = await File(path).readAsBytes();
    return decodeBytes(bytes, outSampleRate: outSampleRate);
  }

  /// Decodes raw 16-bit PCM WAV bytes into a representative mono slice.
  static PcmSlice decodeBytes(
    Uint8List bytes, {
    int outSampleRate = targetSampleRate,
  }) {
    if (bytes.length < 44) {
      throw const FormatException('WAV file too short');
    }
    final bd = ByteData.view(bytes.buffer, bytes.offsetInBytes, bytes.length);

    String readTag(int offset) => String.fromCharCodes([
          bytes[offset],
          bytes[offset + 1],
          bytes[offset + 2],
          bytes[offset + 3],
        ]);

    if (readTag(0) != 'RIFF' || readTag(8) != 'WAVE') {
      throw const FormatException('Invalid RIFF/WAVE header');
    }

    var channels = 0;
    var sampleRate = 0;
    var bitsPerSample = 0;
    var audioFormat = 0;
    var dataOffset = -1;
    var dataSize = 0;

    var offset = 12;
    while (offset + 8 <= bytes.length) {
      final chunkId = readTag(offset);
      final chunkSize = bd.getUint32(offset + 4, Endian.little);
      final bodyOffset = offset + 8;

      if (chunkId == 'fmt ' && bodyOffset + 16 <= bytes.length) {
        audioFormat = bd.getUint16(bodyOffset, Endian.little);
        channels = bd.getUint16(bodyOffset + 2, Endian.little);
        sampleRate = bd.getUint32(bodyOffset + 4, Endian.little);
        bitsPerSample = bd.getUint16(bodyOffset + 14, Endian.little);
      } else if (chunkId == 'data') {
        dataOffset = bodyOffset;
        dataSize = math.min(chunkSize, bytes.length - bodyOffset);
        break;
      }

      offset = bodyOffset + chunkSize + (chunkSize.isOdd ? 1 : 0);
    }

    if (audioFormat != 1 ||
        bitsPerSample != 16 ||
        channels < 1 ||
        sampleRate < 1 ||
        dataOffset < 0 ||
        dataSize <= 0) {
      throw const FormatException('Unsupported WAV format (need 16-bit PCM)');
    }

    final frameSize = channels * 2;
    final totalFrames = dataSize ~/ frameSize;
    final totalDurationSec = totalFrames / sampleRate;
    final startSec =
        totalDurationSec > seekThresholdSeconds ? totalDurationSec * 0.30 : 0.0;
    final startFrame = (startSec * sampleRate).round().clamp(0, totalFrames);
    final maxFrames = (maxSliceSeconds * sampleRate).round();
    final sliceFrames = math.min(maxFrames, totalFrames - startFrame);

    if (sliceFrames <= 0) {
      throw const FormatException('Empty WAV audio slice');
    }

    final monoSrc = Float32List(sliceFrames);
    var pos = dataOffset + startFrame * frameSize;
    for (var i = 0; i < sliceFrames; i++) {
      var sum = 0.0;
      for (var ch = 0; ch < channels; ch++) {
        sum += bd.getInt16(pos, Endian.little) / 32768.0;
        pos += 2;
      }
      monoSrc[i] = sum / channels;
    }

    final resampled = sampleRate == outSampleRate
        ? monoSrc
        : _linearResample(monoSrc, sampleRate, outSampleRate);

    return PcmSlice(
      samples: resampled,
      sampleRate: outSampleRate,
      durationMs: (totalDurationSec * 1000).round(),
    );
  }

  static Float32List _linearResample(
    Float32List input,
    int inRate,
    int outRate,
  ) {
    if (input.isEmpty || inRate == outRate) return input;
    final ratio = inRate / outRate;
    final outLen = math.max(1, (input.length / ratio).floor());
    final out = Float32List(outLen);
    for (var i = 0; i < outLen; i++) {
      final srcIdx = i * ratio;
      final idx0 = srcIdx.floor().clamp(0, input.length - 1);
      final idx1 = math.min(idx0 + 1, input.length - 1);
      final frac = srcIdx - idx0;
      out[i] = input[idx0] * (1.0 - frac) + input[idx1] * frac;
    }
    return out;
  }
}

/// Platform-channel PCM decoder using Android `MediaExtractor`/`MediaCodec`
/// and iOS `AVAssetReader`, with pure-Dart WAV fallback.
class PcmDecoderChannel {
  PcmDecoderChannel({
    this.decodeTimeout = const Duration(seconds: 4),
    this.customDecoder,
  });

  static const MethodChannel _channel =
      MethodChannel('echotube/audio_pcm_decoder');

  final Duration decodeTimeout;
  final Future<PcmSlice> Function(String path)? customDecoder;

  /// Decodes a representative 30s mono `11025 Hz` PCM slice from [path].
  Future<PcmSlice> decodeSlice(String path) async {
    final override = customDecoder;
    if (override != null) {
      return override(path).timeout(decodeTimeout);
    }

    if (path.toLowerCase().endsWith('.wav')) {
      return WavPcmDecoder.decodeFile(path).timeout(decodeTimeout);
    }

    final raw = await _channel
        .invokeMapMethod<Object?, Object?>(
          'decodePcmSlice',
          <String, Object>{
            'path': path,
            'targetSampleRate': WavPcmDecoder.targetSampleRate,
            'maxSeconds': WavPcmDecoder.maxSliceSeconds,
          },
        )
        .timeout(decodeTimeout);

    if (raw == null) {
      throw const FormatException('Native decoder returned empty payload');
    }

    final pcmBytes = raw['pcm16'] as Uint8List?;
    final sampleRate =
        (raw['sampleRate'] as num?)?.toInt() ?? WavPcmDecoder.targetSampleRate;
    final durationMs = (raw['durationMs'] as num?)?.toInt() ?? 0;

    if (pcmBytes == null || pcmBytes.length < 2) {
      throw const FormatException('Native decoder returned no PCM samples');
    }

    final bd = ByteData.view(
      pcmBytes.buffer,
      pcmBytes.offsetInBytes,
      pcmBytes.lengthInBytes,
    );
    final sampleCount = pcmBytes.lengthInBytes ~/ 2;
    final samples = Float32List(sampleCount);
    for (var i = 0; i < sampleCount; i++) {
      samples[i] = bd.getInt16(i * 2, Endian.little) / 32768.0;
    }

    return PcmSlice(
      samples: samples,
      sampleRate: sampleRate,
      durationMs: durationMs,
    );
  }
}
