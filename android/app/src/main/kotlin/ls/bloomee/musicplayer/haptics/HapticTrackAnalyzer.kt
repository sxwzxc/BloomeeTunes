package ls.bloomee.musicplayer.haptics

import android.content.Context
import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.net.Uri
import android.os.Build
import android.os.SystemClock
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder

/**
 * Decodes a local audio file offline via [MediaExtractor] + [MediaCodec] and runs BeatVibrator's
 * full-track [SmartMusicHapticsEngine] + [BeatPulseShaper] pipeline so quiet verses and loud
 * chorus drops preserve their true track-wide dynamic contrast.
 */
internal class HapticTrackAnalyzer(private val context: Context) {
    fun analyzeLocalTrack(
        uriString: String,
        analysisProfile: HapticAnalysisProfile,
        feelMode: HapticFeelMode,
        cancelled: () -> Boolean,
        pcmSink: ((Int, FloatArray) -> Unit)? = null,
    ): TrackHapticsAnalysis {
        val uri = Uri.parse(uriString)
        val scheme = uri.scheme?.lowercase()
        val isLocal = scheme == "file" || scheme == "content" || (scheme == null && uriString.startsWith("/"))
        if (!isLocal) return TrackHapticsAnalysis()

        val extractor = MediaExtractor()
        var decoder: MediaCodec? = null
        try {
            when (scheme) {
                "content" -> extractor.setDataSource(context, uri, null)
                "file" -> {
                    val filePath = uri.path
                    if (!filePath.isNullOrEmpty() && File(filePath).exists()) {
                        extractor.setDataSource(filePath)
                    } else {
                        extractor.setDataSource(context, uri, null)
                    }
                }
                else -> extractor.setDataSource(uriString)
            }
            if (cancelled()) return TrackHapticsAnalysis()

            val trackIndex = (0 until extractor.trackCount).firstOrNull {
                extractor.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true
            } ?: return TrackHapticsAnalysis()
            val format = extractor.getTrackFormat(trackIndex)
            val mime = format.getString(MediaFormat.KEY_MIME) ?: return TrackHapticsAnalysis()
            extractor.selectTrack(trackIndex)

            val fixedBand = if (analysisProfile.isAdaptive) null else analysisProfile.band
            val candidates = mutableListOf<HapticCandidate>()
            val melodyBuilder = if (feelMode == HapticFeelMode.MELODY) MelodyContourAccumulator() else null
            val spectrumBuilder = TrackSpectrum.Builder()

            decoder = MediaCodec.createDecoderByType(mime)
            decoder.configure(format, null, null, 0)
            decoder.start()

            val info = MediaCodec.BufferInfo()
            var inputEnded = false
            val startedAt = SystemClock.elapsedRealtime()
            var lastProgress = startedAt
            var pcm = PcmFormat.fromFormatOrNull(format)
            var window: SmartPcmWindow? = null

            while (!cancelled()) {
                val now = SystemClock.elapsedRealtime()
                if (now - startedAt > MAX_ANALYSIS_TIME_MS || now - lastProgress > STALL_TIMEOUT_MS) {
                    error("Audio analysis timed out")
                }

                if (!inputEnded) {
                    val inputIndex = decoder.dequeueInputBuffer(DEQUEUE_TIMEOUT_US)
                    if (inputIndex >= 0) {
                        val buffer = checkNotNull(decoder.getInputBuffer(inputIndex))
                        buffer.clear()
                        val size = extractor.readSampleData(buffer, 0)
                        if (size < 0) {
                            decoder.queueInputBuffer(inputIndex, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                            inputEnded = true
                        } else {
                            decoder.queueInputBuffer(inputIndex, 0, size, extractor.sampleTime, 0)
                            extractor.advance()
                        }
                    }
                }

                val outputIndex = decoder.dequeueOutputBuffer(info, DEQUEUE_TIMEOUT_US)
                if (outputIndex == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    val updated = PcmFormat.fromFormatOrNull(decoder.outputFormat)
                    if (updated != null) {
                        if (window != null && window.sampleRate != updated.sampleRate) {
                            window.finish()
                            window = null
                        }
                        pcm = updated
                    }
                } else if (outputIndex >= 0) {
                    val ended = (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0
                    val activePcm = pcm
                    val samples = try {
                        if (info.size > 0 && activePcm != null) {
                            val data = checkNotNull(decoder.getOutputBuffer(outputIndex))
                            activePcm.monoSamples(data, info)
                        } else {
                            null
                        }
                    } finally {
                        decoder.releaseOutputBuffer(outputIndex, false)
                    }

                    if (samples != null && samples.isNotEmpty() && activePcm != null) {
                        if (pcmSink != null) {
                            pcmSink(activePcm.sampleRate, samples)
                        } else {
                        val resolvedBand = fixedBand?.let { band ->
                            val upper = minOf(band.highHz.toFloat(), activePcm.sampleRate * 0.48f).toInt()
                            if (band.lowHz >= upper) null else FrequencyBand(band.lowHz, upper)
                        }
                        if (fixedBand == null || resolvedBand != null) {
                            val active = window ?: SmartPcmWindow(
                                sampleRate = activePcm.sampleRate,
                                fixedBand = resolvedBand,
                                candidates = candidates,
                                melodyAccumulator = melodyBuilder,
                                spectrumBuilder = spectrumBuilder,
                            ).also { window = it }
                            active.append(samples)
                        }
                        }
                    }

                    lastProgress = SystemClock.elapsedRealtime()
                    if (ended) break
                }
            }

            if (cancelled()) return TrackHapticsAnalysis()
            if (pcmSink != null) return TrackHapticsAnalysis()
            window?.finish()
            if (cancelled()) return TrackHapticsAnalysis()

            val pulses = if (melodyBuilder != null) {
                BeatPulseShaper.shapeMelody(melodyBuilder.build())
            } else {
                BeatPulseShaper.shape(candidates)
            }
            return TrackHapticsAnalysis(pulses, spectrumBuilder.build(window?.sampleRate ?: 44_100))
        } finally {
            runCatching { decoder?.stop() }
            runCatching { decoder?.release() }
            runCatching { extractor.release() }
        }
    }

    private class PcmFormat(format: MediaFormat) {
        companion object {
            fun fromFormatOrNull(format: MediaFormat): PcmFormat? =
                if (format.containsKey(MediaFormat.KEY_SAMPLE_RATE) &&
                    format.containsKey(MediaFormat.KEY_CHANNEL_COUNT)
                ) {
                    runCatching { PcmFormat(format) }.getOrNull()
                } else {
                    null
                }
        }
        val sampleRate: Int = format.getInteger(MediaFormat.KEY_SAMPLE_RATE)
        private val channels: Int = format.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
        private val encoding: Int = if (
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.N &&
            format.containsKey(MediaFormat.KEY_PCM_ENCODING)
        ) {
            format.getInteger(MediaFormat.KEY_PCM_ENCODING)
        } else {
            AudioFormat.ENCODING_PCM_16BIT
        }

        init {
            require(sampleRate in 8_000..384_000 && channels in 1..32) {
                "Unsupported PCM format: sr=$sampleRate, ch=$channels"
            }
            require(encoding == AudioFormat.ENCODING_PCM_16BIT || encoding == AudioFormat.ENCODING_PCM_FLOAT) {
                "Unsupported PCM encoding: $encoding"
            }
        }

        fun monoSamples(data: ByteBuffer, info: MediaCodec.BufferInfo): FloatArray {
            data.limit(info.offset + info.size)
            data.position(info.offset)
            data.order(ByteOrder.nativeOrder())
            val bytesPerSample = if (encoding == AudioFormat.ENCODING_PCM_FLOAT) 4 else 2
            val frameCount = info.size / (bytesPerSample * channels)
            if (frameCount <= 0) return FloatArray(0)
            return FloatArray(frameCount) {
                var sum = 0f
                repeat(channels) {
                    sum += if (bytesPerSample == 4) data.float else data.short / 32768f
                }
                val avg = sum / channels
                if (avg.isFinite()) avg.coerceIn(-1f, 1f) else 0f
            }
        }
    }

    private class MelodyContourAccumulator {
        private val stepMs = 25
        private val energyMax = ArrayList<Float>()
        private val sharpWeighted = ArrayList<Float>()
        private val weightTotal = ArrayList<Float>()
        private val flatnessMax = ArrayList<Float>()

        fun record(timeMs: Long, energy: Float, sharpness: Float, flatness: Float) {
            if (timeMs < 0L || !energy.isFinite()) return
            val index = (timeMs / stepMs).toInt()
            if (index !in 0 until MAX_MELODY_FRAMES) return
            while (energyMax.size <= index) {
                energyMax.add(0f)
                sharpWeighted.add(0f)
                weightTotal.add(0f)
                flatnessMax.add(0f)
            }
            if (energy > energyMax[index]) energyMax[index] = energy
            val w = energy.coerceAtLeast(1e-4f)
            sharpWeighted[index] = sharpWeighted[index] + sharpness.coerceIn(0f, 1f) * w
            weightTotal[index] = weightTotal[index] + w
            if (flatness > flatnessMax[index]) flatnessMax[index] = flatness
        }

        fun build(): List<MelodyContourFrame> = List(energyMax.size) { i ->
            val w = weightTotal[i]
            val sharp = if (w > 1e-5f) (sharpWeighted[i] / w).coerceIn(0f, 1f) else 0.5f
            MelodyContourFrame(
                timeMs = i.toLong() * stepMs,
                energy = energyMax[i],
                sharpness = sharp,
                flatness = flatnessMax[i],
            )
        }
    }

    private class SmartPcmWindow(
        val sampleRate: Int,
        private val fixedBand: FrequencyBand?,
        private val candidates: MutableList<HapticCandidate>,
        private val melodyAccumulator: MelodyContourAccumulator?,
        private val spectrumBuilder: TrackSpectrum.Builder,
    ) {
        private val engine = SmartMusicHapticsEngine(sampleRate)
        private val overlap = (sampleRate * 3) / 4
        private val buffer = FloatArray(sampleRate * 10 + 2 * overlap)
        private var filled = 0
        private var offset = 0L

        fun append(samples: FloatArray) {
            var consumed = 0
            while (consumed < samples.size) {
                val count = minOf(samples.size - consumed, buffer.size - filled)
                samples.copyInto(buffer, filled, consumed, consumed + count)
                consumed += count
                filled += count
                if (filled == buffer.size) {
                    val step = buffer.size - 2 * overlap
                    analyzeWindow(filled - overlap)
                    buffer.copyInto(buffer, 0, step, filled)
                    offset += step
                    filled -= step
                }
            }
        }

        fun finish() = analyzeWindow(filled)

        private fun analyzeWindow(end: Int) {
            val start = if (offset == 0L) 0 else overlap
            if (end <= start || filled == 0) return
            val pcm = if (filled == buffer.size) buffer else buffer.copyOf(filled)
            candidates += engine.analyzeWindow(
                samples = pcm,
                offsetSamples = offset,
                startSample = start,
                endSample = end,
                fixedBand = fixedBand,
                onSpectrumFrame = spectrumBuilder::record,
                onMelodyFrame = melodyAccumulator?.let { acc ->
                    { timeMs, energy, sharpness, flatness -> acc.record(timeMs, energy, sharpness, flatness) }
                },
            )
        }
    }

    private companion object {
        const val DEQUEUE_TIMEOUT_US = 10_000L
        const val MAX_ANALYSIS_TIME_MS = 30_000L
        const val STALL_TIMEOUT_MS = 8_000L
        const val MAX_MELODY_FRAMES = 72_000
    }
}
