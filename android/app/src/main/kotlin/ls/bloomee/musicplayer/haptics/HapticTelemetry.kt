package ls.bloomee.musicplayer.haptics

import kotlin.math.roundToInt

internal data class TrackHapticsAnalysis(
    val pulses: List<VibrationPulse> = emptyList(),
    val spectrum: TrackSpectrum = TrackSpectrum(),
)

internal class TrackSpectrum(
    val maxHz: Int = MAX_HZ,
    internal val frames: ByteArray = ByteArray(0),
) {
    fun window(startMs: Long, columns: Int, stepMs: Long): ByteArray {
        if (frames.isEmpty()) return ByteArray(0)
        return ByteArray(columns * BANDS).also { output ->
            for (column in 0 until columns) {
                val time = startMs + column * stepMs
                if (time < 0L) continue
                val frame = time / FRAME_MS
                if (frame >= frames.size / BANDS) continue
                val offset = frame.toInt() * BANDS
                frames.copyInto(output, column * BANDS, offset, offset + BANDS)
            }
        }
    }

    class Builder {
        private var frames = ByteArray(0)
        private var used = 0

        fun record(timeMs: Long, levels: FloatArray) {
            val frame = timeMs / FRAME_MS
            if (timeMs < 0 || frame >= MAX_FRAMES) return
            val offset = frame.toInt() * BANDS
            val end = offset + BANDS
            if (end > frames.size) {
                frames = frames.copyOf(maxOf(end, 4_096, frames.size * 2).coerceAtMost(MAX_FRAMES * BANDS))
            }
            used = maxOf(used, end)
            for (band in 0 until minOf(BANDS, levels.size)) {
                // The FFT already emits log-compressed magnitudes. Store one byte per band.
                val level = ((levels[band] / 2.8f).coerceIn(0f, 1f) * 255f).roundToInt()
                val index = offset + band
                if (level > (frames[index].toInt() and 0xff)) frames[index] = level.toByte()
            }
        }

        fun build(sampleRate: Int) = TrackSpectrum(
            maxHz = minOf(MAX_HZ, (sampleRate * 0.48f).toInt()),
            frames = frames.copyOf(used),
        )
    }

    companion object {
        const val BANDS = 24
        const val MIN_HZ = 30
        const val MAX_HZ = 8_000
        private const val FRAME_MS = 25L
        private const val MAX_FRAMES = 72_000
        const val MAX_BYTES = BANDS * MAX_FRAMES
    }
}

internal class HapticTelemetry(analysis: TrackHapticsAnalysis, profile: VibrationProfile) {
    private val sampler = HapticEcgSampler(analysis.pulses, profile)
    private val spectrum = analysis.spectrum
    private var timelineStartMs = Long.MIN_VALUE
    private var waveform = ByteArray(0)
    private var spectrumWindow = ByteArray(0)

    fun frame(positionMs: Long, rate: Double, revision: Long,
              knownStart: Long? = null, knownRevision: Long? = null): Map<String, Any> {
        val startMs = positionMs / CHUNK_MS * CHUNK_MS - HISTORY_MS - LOOK_BEHIND_MS
        if (startMs != timelineStartMs) {
            waveform = ByteArray(WAVE_SAMPLES) { index ->
                val from = startMs + index * WAVE_STEP_MS
                (sampler.sampleBucketPeak(from, from + WAVE_STEP_MS).amplitude * 255f).roundToInt().toByte()
            }
            spectrumWindow = spectrum.window(startMs, SPECTRUM_COLUMNS, SPECTRUM_STEP_MS)
            timelineStartMs = startMs
        }
        val frame = mapOf<String, Any>(
            "state" to "ready",
            "drive" to (sampler.sampleAt(positionMs).amplitude * 100f).roundToInt(),
            "positionMs" to positionMs,
            "rate" to rate,
            "timelineStartMs" to timelineStartMs,
            "timelineRevision" to revision,
            "bands" to TrackSpectrum.BANDS,
            "minHz" to TrackSpectrum.MIN_HZ,
            "maxHz" to spectrum.maxHz,
        )
        return if (knownStart == timelineStartMs && knownRevision == revision) frame
            else frame + mapOf("waveform" to waveform, "spectrum" to spectrumWindow)
    }

    private companion object {
        const val HISTORY_MS = 4_500L
        const val CHUNK_MS = 600L
        const val LOOK_BEHIND_MS = 100L
        // 5.7 s viewport plus padding for smooth motion between clock updates.
        const val TIMELINE_MS = 7_300
        const val WAVE_STEP_MS = 20L
        const val SPECTRUM_STEP_MS = 50L
        const val WAVE_SAMPLES = TIMELINE_MS / 20
        const val SPECTRUM_COLUMNS = TIMELINE_MS / 50
    }
}
