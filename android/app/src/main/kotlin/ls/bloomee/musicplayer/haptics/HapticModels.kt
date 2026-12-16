package ls.bloomee.musicplayer.haptics

import kotlin.math.roundToInt

internal enum class HapticMusicalRole {
    /** Deep low-end beat anchor (kick drum, sub-bass drop). */
    KICK_BASS,

    /** Crisp percussive backbeat or bright transient (snare crack, clap, hi-hat accent). */
    SNARE_SNAP,

    /** Tonal lead melody, vocal attack, piano/guitar note change. */
    MELODY_LEAD,

    /** Balanced rhythmic groove event (default / fixed-band onset). */
    GROOVE,

    /** Smooth sustained harmonic or vocal phrase swell. */
    SWELL,
}

/**
 * Unnormalized per-event acoustic features extracted during track scanning,
 * used for track-wide dynamic grading into fine-grained [VibrationPulse] tiers.
 */
internal data class HapticCandidate(
    val timeMs: Long,
    val rawRms: Float,
    val peakAmplitude: Float,
    val sharpness: Float,
    val attackSharpness: Float,
    val naturalDurationMs: Long,
    val decayRatio: Float,
    val isSwell: Boolean = false,
    val saliency: Float = 0.5f,
    val role: HapticMusicalRole = HapticMusicalRole.GROOVE,
)

/**
 * A single 25 ms continuous melody contour sample capturing background-subtracted melodic
 * energy, instantaneous pitch sharpness, and spectral flatness for Melody mode phrasing.
 */
internal data class MelodyContourFrame(
    val timeMs: Long,
    val energy: Float,
    val sharpness: Float,
    val flatness: Float,
)

internal enum class HapticTexture {
    /** Short, crisp percussive tap (hi-hat, snare snap, light transient). */
    TRANSIENT,

    /** Defined attack transient followed by a decaying resonant body (kick, bass pluck). */
    PUNCH,

    /** Smooth rising and fading vibration for bass drops, vocals, or continuous melody phrases. */
    SUSTAINED,
}

internal data class HapticCurvePoint(
    val timeMs: Long,
    val intensity: Float,
    val sharpness: Float,
)

internal data class VibrationPulse(
    val timeMs: Long,
    val intensity: Float,
    val durationMs: Long,
    val sharpness: Float = 0.5f,
    val attackSharpness: Float = 0.6f,
    val decayRatio: Float = 0.65f,
    val texture: HapticTexture = HapticTexture.PUNCH,
    val level: Int = intensityToLevel(intensity),
    val curvePoints: List<HapticCurvePoint> = emptyList(),
    val crispTap: Boolean = false,
) {
    val isContinuousContour: Boolean
        get() = curvePoints.size >= 2

    companion object {
        const val MAX_HAPTIC_LEVEL = 32

        fun intensityToLevel(intensity: Float): Int =
            (intensity.coerceIn(0f, 1f) * (MAX_HAPTIC_LEVEL - 1)).roundToInt() + 1
    }
}

internal data class FrequencyBand(val lowHz: Int, val highHz: Int)

internal enum class HapticAnalysisMode(val band: FrequencyBand?) {
    AUTO(FrequencyBand(30, 8_500)),
    BASS(FrequencyBand(0, 200)),
    VOICE(FrequencyBand(250, 3_500)),
    BROAD(FrequencyBand(40, 8_000)),
    CUSTOM(null),
}

internal data class HapticAnalysisProfile(
    val mode: HapticAnalysisMode = HapticAnalysisMode.AUTO,
    val custom: FrequencyBand = FrequencyBand(80, 1_000),
) {
    val band: FrequencyBand get() = mode.band ?: custom
    val isAdaptive: Boolean get() = mode == HapticAnalysisMode.AUTO

    companion object {
        const val MIN_HZ = 40
        const val MAX_HZ = 8_000
        const val MIN_WIDTH_HZ = 40

        fun restore(mode: String?, low: Int, high: Int): HapticAnalysisProfile {
            val lowHz = low.coerceIn(MIN_HZ, MAX_HZ - MIN_WIDTH_HZ)
            return HapticAnalysisProfile(
                HapticAnalysisMode.entries.firstOrNull { it.name == mode } ?: HapticAnalysisMode.AUTO,
                FrequencyBand(lowHz, high.coerceIn(lowHz + MIN_WIDTH_HZ, MAX_HZ)),
            )
        }
    }
}

internal enum class HapticOutputMode {
    /** Xiaomi MiHaptic HE 1.0 dynamic waveform mode (with dual-modulated Android waveform fallback). */
    MIHAPTIC_WAVEFORM,

    /** Smooth continuous envelope waveform mode via Android Vibrator. */
    CONTINUOUS_ENVELOPE,
}

internal enum class HapticFeelMode {
    /** Discrete rhythmic impacts with crisp attacks and breathing room (drums, percussive grooves). */
    BEAT,

    /** Continuous flowing intensity and pitch contour following long notes, vocals, and legato phrases. */
    MELODY,
}

internal enum class HapticResponseCurve {
    /** Perceptual audio-taper logarithmic curve matching Weber-Fechner tactile perception. */
    LOGARITHMIC,

    /** Direct proportional intensity mapping with fuller presence on quieter beats. */
    LINEAR,
}

internal data class VibrationProfile(
    val enabled: Boolean = false,
    val strengthPercent: Int = 100,
    val sensitivityPercent: Int = 85,
    val lengthPercent: Int = 100,
    val timingMs: Int = 0,
    val outputMode: HapticOutputMode = HapticOutputMode.MIHAPTIC_WAVEFORM,
    val feelMode: HapticFeelMode = HapticFeelMode.BEAT,
    val responseCurve: HapticResponseCurve = HapticResponseCurve.LOGARITHMIC,
) {
    fun pulseTimeMs(beatTimeMs: Long): Long = (beatTimeMs + timingMs).coerceAtLeast(0L)

    fun sensitivityThreshold(): Float =
        (0.92f - 0.88f * (sensitivityPercent / 100f).coerceIn(0f, 1f)).coerceIn(0.04f, 0.92f)

    fun scaledDurationMs(baseMs: Long): Long = (baseMs * lengthPercent / 100L).coerceIn(16L, 450L)

    fun resolvedDurationMs(pulse: VibrationPulse): Long = when {
        pulse.crispTap -> pulse.durationMs
        pulse.isContinuousContour -> pulse.durationMs.coerceIn(40L, 2_200L)
        else -> scaledDurationMs(pulse.durationMs)
    }

    companion object {
        val DEFAULT = VibrationProfile()
        val strengthRange = 10..200
        val sensitivityRange = 0..100
        val lengthRange = 50..175
        val timingRange = -200..1_000

        fun fromMap(map: Map<*, *>?): VibrationProfile {
            if (map == null) return DEFAULT
            val enabled = (map["enabled"] as? Boolean) ?: DEFAULT.enabled
            val strength = ((map["strengthPercent"] as? Number)?.toInt() ?: DEFAULT.strengthPercent)
                .coerceIn(strengthRange)
            val sensitivity = ((map["sensitivityPercent"] as? Number)?.toInt() ?: DEFAULT.sensitivityPercent)
                .coerceIn(sensitivityRange)
            val length = ((map["lengthPercent"] as? Number)?.toInt() ?: DEFAULT.lengthPercent)
                .coerceIn(lengthRange)
            val timing = ((map["timingMs"] as? Number)?.toInt() ?: DEFAULT.timingMs)
                .coerceIn(timingRange)
            val outputModeName = map["outputMode"] as? String
            val outputMode = HapticOutputMode.entries.firstOrNull { it.name == outputModeName }
                ?: DEFAULT.outputMode
            val feelModeName = map["feelMode"] as? String
            val feelMode = HapticFeelMode.entries.firstOrNull { it.name == feelModeName }
                ?: DEFAULT.feelMode
            val curveName = map["responseCurve"] as? String
            val curve = HapticResponseCurve.entries.firstOrNull { it.name == curveName }
                ?: DEFAULT.responseCurve
            return VibrationProfile(
                enabled = enabled,
                strengthPercent = strength,
                sensitivityPercent = sensitivity,
                lengthPercent = length,
                timingMs = timing,
                outputMode = outputMode,
                feelMode = feelMode,
                responseCurve = curve,
            )
        }
    }
}

internal data class HapticCapabilities(
    val hasMotor: Boolean = false,
    val adjustableStrength: Boolean = false,
    val miHapticAvailable: Boolean = false,
) {
    fun toMap(): Map<String, Any> = mapOf(
        "available" to hasMotor,
        "adjustableStrength" to adjustableStrength,
        "miHapticAvailable" to miHapticAvailable,
    )
}
