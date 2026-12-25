import AVFoundation
import Flutter
import Foundation

/// Zero-dependency iOS audio decoder returning a representative 30-second
/// mono 11,025 Hz Int16 PCM slice via AVAssetReader.
final class AudioPcmDecoderPlugin {
  private static let channelName = "echotube/audio_pcm_decoder"
  private static let queue = DispatchQueue(label: "com.echotube.audio_pcm_decoder", qos: .utility)

  static func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      guard call.method == "decodePcmSlice" else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard
        let args = call.arguments as? [String: Any],
        let path = args["path"] as? String,
        FileManager.default.fileExists(atPath: path)
      else {
        result(FlutterError(code: "missing_file", message: "Audio file not found", details: nil))
        return
      }
      let targetRate = max(4000, min(48000, (args["targetSampleRate"] as? Int) ?? 11025))
      let maxSeconds = max(5, min(60, (args["maxSeconds"] as? Int) ?? 30))

      queue.async {
        do {
          let payload = try decodeSlice(path: path, targetRate: targetRate, maxSeconds: maxSeconds)
          DispatchQueue.main.async { result(payload) }
        } catch {
          DispatchQueue.main.async {
            result(FlutterError(code: "decode_failed", message: error.localizedDescription, details: nil))
          }
        }
      }
    }
  }

  private static func decodeSlice(path: String, targetRate: Int, maxSeconds: Int) throws -> [String: Any] {
    let url = URL(fileURLWithPath: path)
    let asset = AVURLAsset(url: url)
    guard let track = asset.tracks(withMediaType: .audio).first else {
      throw NSError(domain: "AudioPcmDecoder", code: 1, userInfo: [NSLocalizedDescriptionKey: "No audio track"])
    }

    let durationSec = CMTimeGetSeconds(asset.duration)
    let safeDuration = durationSec.isFinite && durationSec > 0 ? durationSec : 0
    let startSec = safeDuration > 45 ? safeDuration * 0.30 : 0
    let sliceSec = Double(maxSeconds)

    let reader = try AVAssetReader(asset: asset)
    if safeDuration > 0 {
      reader.timeRange = CMTimeRange(
        start: CMTime(seconds: startSec, preferredTimescale: 600),
        duration: CMTime(seconds: min(sliceSec, max(0.1, safeDuration - startSec)), preferredTimescale: 600)
      )
    }

    let outputSettings: [String: Any] = [
      AVFormatIDKey: kAudioFormatLinearPCM,
      AVSampleRateKey: targetRate,
      AVNumberOfChannelsKey: 1,
      AVLinearPCMBitDepthKey: 16,
      AVLinearPCMIsBigEndianKey: false,
      AVLinearPCMIsFloatKey: false,
      AVLinearPCMIsNonInterleaved: false,
    ]
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: outputSettings)
    guard reader.canAdd(output) else {
      throw NSError(domain: "AudioPcmDecoder", code: 2, userInfo: [NSLocalizedDescriptionKey: "Cannot add reader output"])
    }
    reader.add(output)
    guard reader.startReading() else {
      throw reader.error ?? NSError(domain: "AudioPcmDecoder", code: 3, userInfo: [NSLocalizedDescriptionKey: "Reader failed"])
    }

    let maxBytes = targetRate * maxSeconds * 2
    var pcmData = Data()
    pcmData.reserveCapacity(min(maxBytes, 700_000))

    while reader.status == .reading && pcmData.count < maxBytes {
      guard let sampleBuffer = output.copyNextSampleBuffer() else { break }
      guard let block = CMSampleBufferGetDataBuffer(sampleBuffer) else { continue }
      let length = CMBlockBufferGetDataLength(block)
      if length <= 0 { continue }
      let take = min(length, maxBytes - pcmData.count)
      var chunk = [UInt8](repeating: 0, count: take)
      CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: take, destination: &chunk)
      pcmData.append(contentsOf: chunk)
    }

    if pcmData.count < 2 {
      throw NSError(domain: "AudioPcmDecoder", code: 4, userInfo: [NSLocalizedDescriptionKey: "Decoded zero samples"])
    }

    return [
      "pcm16": FlutterStandardTypedData(bytes: pcmData),
      "sampleRate": targetRate,
      "durationMs": Int(safeDuration * 1000),
    ]
  }
}
