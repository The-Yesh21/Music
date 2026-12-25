package com.echotube.echotube_flutter

import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.nio.ByteOrder
import java.util.concurrent.Executors
import kotlin.math.min

/**
 * Zero-dependency Android audio decoder returning a representative 30-second
 * mono 11,025 Hz Int16 PCM slice via MediaExtractor + MediaCodec.
 */
object AudioPcmDecoderPlugin : MethodChannel.MethodCallHandler {
    private const val CHANNEL = "echotube/audio_pcm_decoder"
    private const val SEEK_THRESHOLD_US = 45_000_000L

    private val mainHandler = Handler(Looper.getMainLooper())
    private val executor = Executors.newSingleThreadExecutor()

    fun attach(flutterEngine: FlutterEngine) {
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            CHANNEL,
        ).setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "decodePcmSlice") {
            result.notImplemented()
            return
        }
        val path = call.argument<String>("path")
        val targetRate = (call.argument<Number>("targetSampleRate")?.toInt() ?: 11025)
            .coerceIn(4000, 48000)
        val maxSeconds = (call.argument<Number>("maxSeconds")?.toInt() ?: 30)
            .coerceIn(5, 60)

        if (path.isNullOrBlank() || !File(path).exists()) {
            result.error("missing_file", "Audio file not found", null)
            return
        }

        executor.execute {
            try {
                val payload = decodeSlice(path, targetRate, maxSeconds)
                mainHandler.post { result.success(payload) }
            } catch (e: Throwable) {
                mainHandler.post {
                    result.error("decode_failed", e.message ?: "Decode error", null)
                }
            }
        }
    }

    private fun decodeSlice(
        path: String,
        targetSampleRate: Int,
        maxSeconds: Int,
    ): Map<String, Any> {
        val extractor = MediaExtractor()
        var codec: MediaCodec? = null
        try {
            extractor.setDataSource(path)
            var audioTrackIndex = -1
            var inputFormat: MediaFormat? = null
            for (i in 0 until extractor.trackCount) {
                val format = extractor.getTrackFormat(i)
                val mime = format.getString(MediaFormat.KEY_MIME) ?: continue
                if (mime.startsWith("audio/")) {
                    audioTrackIndex = i
                    inputFormat = format
                    break
                }
            }
            if (audioTrackIndex < 0 || inputFormat == null) {
                throw IllegalStateException("No audio track found")
            }

            extractor.selectTrack(audioTrackIndex)
            val mime = inputFormat.getString(MediaFormat.KEY_MIME)!!
            val durationUs = if (inputFormat.containsKey(MediaFormat.KEY_DURATION)) {
                inputFormat.getLong(MediaFormat.KEY_DURATION)
            } else {
                0L
            }
            val startUs = if (durationUs > SEEK_THRESHOLD_US) {
                (durationUs * 30L) / 100L
            } else {
                0L
            }
            if (startUs > 0L) {
                extractor.seekTo(startUs, MediaExtractor.SEEK_TO_CLOSEST_SYNC)
            }

            codec = MediaCodec.createDecoderByType(mime)
            codec.configure(inputFormat, null, null, 0)
            codec.start()

            val bufferInfo = MediaCodec.BufferInfo()
            var inputDone = false
            var outputDone = false
            val maxOutSamples = targetSampleRate * maxSeconds
            val outBytes = ByteArrayOutputStream(min(maxOutSamples * 2, 700_000))
            var outSamplesWritten = 0

            var srcRate = if (inputFormat.containsKey(MediaFormat.KEY_SAMPLE_RATE)) {
                inputFormat.getInteger(MediaFormat.KEY_SAMPLE_RATE)
            } else {
                44100
            }
            var srcChannels = if (inputFormat.containsKey(MediaFormat.KEY_CHANNEL_COUNT)) {
                inputFormat.getInteger(MediaFormat.KEY_CHANNEL_COUNT).coerceAtLeast(1)
            } else {
                1
            }
            var pcmEncoding = AudioFormat.ENCODING_PCM_16BIT
            var resamplePhase = 0.0
            val deadlineNs = System.nanoTime() + 3_500_000_000L

            while (!outputDone && outSamplesWritten < maxOutSamples && System.nanoTime() < deadlineNs) {
                if (!inputDone) {
                    val inIdx = codec.dequeueInputBuffer(10_000L)
                    if (inIdx >= 0) {
                        val inBuf = codec.getInputBuffer(inIdx)!!
                        val sampleSize = extractor.readSampleData(inBuf, 0)
                        if (sampleSize < 0) {
                            codec.queueInputBuffer(
                                inIdx,
                                0,
                                0,
                                0L,
                                MediaCodec.BUFFER_FLAG_END_OF_STREAM,
                            )
                            inputDone = true
                        } else {
                            val ptsUs = extractor.sampleTime
                            codec.queueInputBuffer(inIdx, 0, sampleSize, ptsUs, 0)
                            extractor.advance()
                        }
                    }
                }

                val outIdx = codec.dequeueOutputBuffer(bufferInfo, 10_000L)
                when {
                    outIdx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                        val outFmt = codec.outputFormat
                        if (outFmt.containsKey(MediaFormat.KEY_SAMPLE_RATE)) {
                            srcRate = outFmt.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                        }
                        if (outFmt.containsKey(MediaFormat.KEY_CHANNEL_COUNT)) {
                            srcChannels = outFmt.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                                .coerceAtLeast(1)
                        }
                        if (outFmt.containsKey(MediaFormat.KEY_PCM_ENCODING)) {
                            pcmEncoding = outFmt.getInteger(MediaFormat.KEY_PCM_ENCODING)
                        }
                    }
                    outIdx >= 0 -> {
                        if (bufferInfo.size > 0) {
                            val outBuf = codec.getOutputBuffer(outIdx)
                            if (outBuf != null) {
                                outBuf.position(bufferInfo.offset)
                                outBuf.limit(bufferInfo.offset + bufferInfo.size)
                                outBuf.order(ByteOrder.LITTLE_ENDIAN)

                                val isFloat = pcmEncoding == AudioFormat.ENCODING_PCM_FLOAT
                                val bytesPerSample = if (isFloat) 4 else 2
                                val frameBytes = bytesPerSample * srcChannels
                                val frameCount = bufferInfo.size / frameBytes
                                val step = srcRate.toDouble() / targetSampleRate.toDouble()

                                var srcIdx = resamplePhase
                                while (srcIdx < frameCount && outSamplesWritten < maxOutSamples) {
                                    val fi = srcIdx.toInt()
                                    val frameStart = bufferInfo.offset + fi * frameBytes
                                    var sum = 0.0
                                    for (ch in 0 until srcChannels) {
                                        val sPos = frameStart + ch * bytesPerSample
                                        val v = if (isFloat) {
                                            outBuf.getFloat(sPos).toDouble().coerceIn(-1.0, 1.0)
                                        } else {
                                            outBuf.getShort(sPos).toDouble() / 32768.0
                                        }
                                        sum += v
                                    }
                                    val mono = (sum / srcChannels).coerceIn(-1.0, 1.0)
                                    val pcm16 = (mono * 32767.0).toInt().coerceIn(-32768, 32767)
                                    outBytes.write(pcm16 and 0xFF)
                                    outBytes.write((pcm16 shr 8) and 0xFF)
                                    outSamplesWritten++
                                    srcIdx += step
                                }
                                resamplePhase = srcIdx - frameCount
                            }
                        }
                        codec.releaseOutputBuffer(outIdx, false)
                        if ((bufferInfo.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) {
                            outputDone = true
                        }
                    }
                }
            }

            if (outSamplesWritten == 0) {
                throw IllegalStateException("Decoded zero audio samples")
            }

            return mapOf(
                "pcm16" to outBytes.toByteArray(),
                "sampleRate" to targetSampleRate,
                "durationMs" to (durationUs / 1000L).toInt(),
            )
        } finally {
            try {
                codec?.stop()
            } catch (_: Throwable) {
            }
            try {
                codec?.release()
            } catch (_: Throwable) {
            }
            try {
                extractor.release()
            } catch (_: Throwable) {
            }
        }
    }
}
