package ls.bloomee.musicplayer.haptics

import java.nio.ByteBuffer
import java.nio.ByteOrder

/** Reads the validated native score and adapts it to the Android renderer. */
internal class RustHapticScore private constructor(
    private val beats: List<VibrationPulse>,
    private val melody: List<VibrationPulse>,
    private val spectrum: TrackSpectrum,
) {
    fun select(feel: HapticFeelMode) = TrackHapticsAnalysis(
        if (feel == HapticFeelMode.MELODY) melody else beats, spectrum,
    )

    companion object {
        private const val CRISP_TAP = 3

        fun read(bytes: ByteArray): RustHapticScore {
            val data = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN)
            require(data.int == 0x50414842 && data.short.toInt() == 2)
            // Rust validates the timeline before crossing JNI. Skip its band and duration header.
            data.position(24)
            val maxHz = data.int
            val beats = data.int
            val melody = data.int
            val frames = data.int
            fun track(count: Int): List<VibrationPulse> = List(count) {
                val time = data.int.toLong()
                val duration = data.short.toLong()
                val kind = data.get().toInt()
                val crisp = kind == CRISP_TAP
                val texture = if (crisp) HapticTexture.TRANSIENT else HapticTexture.entries[kind]
                val level = data.get().toInt()
                val intensity = data.float
                val sharpness = data.float
                val attack = data.float
                val decay = data.float
                val points = List(data.short.toInt()) {
                    val offset = data.short.toLong()
                    val absolute = data.float
                    // Rust's timeline stores track-relative amplitudes. The Android
                    // renderer multiplies a phrase-relative shape by its peak.
                    val relative = if (intensity > 0f) (absolute / intensity).coerceIn(0f, 1f) else 0f
                    HapticCurvePoint(offset, relative, data.float)
                }
                VibrationPulse(time, intensity, duration, sharpness, attack, decay, texture, level, points, crispTap = crisp)
            }
            val beatTrack = track(beats)
            val melodyTrack = track(melody)
            require(data.remaining() - 32 == frames * TrackSpectrum.BANDS)
            val spectrum = ByteArray(frames * TrackSpectrum.BANDS).also { data.get(it) }
            return RustHapticScore(beatTrack, melodyTrack, TrackSpectrum(maxHz, spectrum))
        }
    }
}
