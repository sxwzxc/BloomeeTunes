package ls.bloomee.musicplayer.haptics

import kotlin.math.PI
import kotlin.math.exp
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlin.math.sin

internal data class HapticEcgSample(
    val amplitude: Float,
    val sharpness: Float,
    val level: Int,
    val texture: HapticTexture?,
) {
    companion object {
        val SILENT = HapticEcgSample(amplitude = 0f, sharpness = 0.5f, level = 0, texture = null)
    }
}

/**
 * Evaluates the exact real-time haptic drive envelope at millisecond precision and samples
 * dual-modulated (amplitude + PWM ON/OFF duty-cycle) waveform chunks for continuous playback.
 */
internal class HapticEcgSampler(
    pulses: List<VibrationPulse>,
    private val profile: VibrationProfile,
) {
    private val intensityThreshold: Float = profile.sensitivityThreshold()
    private val continuousEnvelopeMode: Boolean =
        profile.outputMode == HapticOutputMode.CONTINUOUS_ENVELOPE

    private val activePulses: List<VibrationPulse> = if (!profile.enabled) {
        emptyList()
    } else {
        val threshold = profile.sensitivityThreshold()
        pulses.asSequence()
            .filter { it.intensity >= threshold }
            .map { pulse ->
                pulse.copy(
                    timeMs = profile.pulseTimeMs(pulse.timeMs),
                    durationMs = profile.resolvedDurationMs(pulse),
                )
            }
            .sortedBy { it.timeMs }
            .toList()
    }

    private val maxPulseDurationMs: Long = activePulses.maxOfOrNull { it.durationMs } ?: 0L

    fun sampleAt(timeMs: Long): HapticEcgSample = sampleAt(timeMs, includeCrisp = true)

    private fun sampleAt(timeMs: Long, includeCrisp: Boolean): HapticEcgSample {
        if (!profile.enabled || timeMs < 0L || activePulses.isEmpty()) return HapticEcgSample.SILENT

        val lastIdx = lastStartAtOrBefore(timeMs)
        if (lastIdx < 0) return HapticEcgSample.SILENT

        var bestAmp = 0f
        var bestSharpness = 0.5f
        var bestLevel = 0
        var bestTexture: HapticTexture? = null

        var i = lastIdx
        while (i >= 0) {
            val pulse = activePulses[i]
            val elapsed = timeMs - pulse.timeMs
            if (elapsed > maxPulseDurationMs) break
            val active = if (pulse.crispTap) includeCrisp && elapsed < pulse.durationMs
                else elapsed <= pulse.durationMs
            if (active) {
                val (amp, sharp) = evaluatePulseState(pulse, elapsed)
                if (amp > bestAmp) {
                    bestAmp = amp
                    bestSharpness = sharp
                    bestLevel = VibrationPulse.intensityToLevel(amp)
                    bestTexture = pulse.texture
                }
            }
            i--
        }

        return if (bestAmp > 0.002f) {
            HapticEcgSample(
                amplitude = bestAmp.coerceIn(0f, 1f),
                sharpness = bestSharpness,
                level = bestLevel.coerceIn(1, VibrationPulse.MAX_HAPTIC_LEVEL),
                texture = bestTexture,
            )
        } else {
            HapticEcgSample.SILENT
        }
    }

    fun sampleBucketPeak(bucketStartMs: Long, bucketEndMs: Long): HapticEcgSample =
        sampleBucketPeak(bucketStartMs, bucketEndMs, includeCrisp = true)

    private fun sampleBucketPeak(bucketStartMs: Long, bucketEndMs: Long, includeCrisp: Boolean): HapticEcgSample {
        if (!profile.enabled || bucketEndMs < 0L || activePulses.isEmpty()) return HapticEcgSample.SILENT
        val clampedStart = bucketStartMs.coerceAtLeast(0L)
        val clampedEnd = bucketEndMs.coerceAtLeast(clampedStart)

        val span = clampedEnd - clampedStart
        val probeStep = if (span <= 6L) 2L else (span / 3L).coerceIn(2L, 6L)
        var peak = sampleAt(clampedStart, includeCrisp)
        var t = clampedStart + probeStep
        while (t < clampedEnd) {
            val candidate = sampleAt(t, includeCrisp)
            if (candidate.amplitude > peak.amplitude) peak = candidate
            t += probeStep
        }
        if (clampedEnd > clampedStart) {
            val endSample = sampleAt(clampedEnd, includeCrisp)
            if (endSample.amplitude > peak.amplitude) peak = endSample
        }

        val firstInBucket = firstStartAtOrAfter(clampedStart)
        var idx = firstInBucket
        while (idx < activePulses.size && activePulses[idx].timeMs <= clampedEnd) {
            val pulse = activePulses[idx]
            val peakOffset = peakOffsetMs(pulse)
            val probeTime = (pulse.timeMs + peakOffset).coerceIn(clampedStart, clampedEnd)
            val hit = sampleAt(probeTime, includeCrisp)
            if (hit.amplitude > peak.amplitude) peak = hit
            idx++
        }
        return peak
    }

    fun sampleWaveformChunk(
        startMs: Long,
        stepMs: Long = 28L,
        stepCount: Int = 18,
    ): WaveformEnvelope? {
        if (!profile.enabled || stepCount <= 0 || stepMs <= 0L) return null
        val timingsList = ArrayList<Long>(stepCount * 2)
        val ampsList = ArrayList<Int>(stepCount * 2)
        val taps = crispOverlay(startMs, (stepMs * stepCount).toInt())
        var anyActive = taps != null
        var offset = 0

        fun appendSegment(durationMs: Long, amplitude: Int) {
            if (durationMs <= 0L) return
            if (ampsList.isNotEmpty() && ampsList[ampsList.lastIndex] == amplitude) {
                timingsList[timingsList.lastIndex] = timingsList[timingsList.lastIndex] + durationMs
            } else {
                timingsList += durationMs
                ampsList += amplitude
            }
        }

        fun appendWithTaps(durationMs: Long, amplitude: Int) {
            if (taps == null) {
                appendSegment(durationMs, amplitude)
                return
            }
            val end = offset + durationMs.toInt()
            while (offset < end) {
                val amp = maxOf(amplitude, taps[offset])
                val from = offset++
                while (offset < end && maxOf(amplitude, taps[offset]) == amp) offset++
                appendSegment((offset - from).toLong(), amp)
            }
        }

        for (i in 0 until stepCount) {
            val t0 = startMs + i * stepMs
            val t1 = t0 + stepMs
            val drive = sampleBucketPeak(t0, t1, includeCrisp = false).amplitude
            if (drive > 0.025f) {
                anyActive = true
                val amp = (16f + drive.coerceIn(0f, 1f) * 239f).roundToInt().coerceIn(16, 255)
                val duty = if (drive >= 0.86f) {
                    1.0f
                } else {
                    (0.14f + 0.86f * drive.pow(1.15f)).coerceIn(0.14f, 1.0f)
                }
                val onMs = (stepMs * duty).roundToInt().toLong().coerceIn(4L, stepMs)
                val offMs = stepMs - onMs
                appendWithTaps(onMs, amp)
                if (offMs > 0L) appendWithTaps(offMs, 0)
            } else {
                appendWithTaps(stepMs, 0)
            }
        }

        return if (anyActive) {
            WaveformEnvelope(timingsList.toLongArray(), ampsList.toIntArray())
        } else {
            null
        }
    }

    // A tap that straddles a sampling bucket still starts and ends at its own
    // timestamps. The existing coarse sampler continues to drive other hits.
    private fun crispOverlay(startMs: Long, length: Int): IntArray? {
        val endMs = startMs + length
        var taps: IntArray? = null
        var i = firstStartAtOrAfter(startMs - maxPulseDurationMs)
        while (i < activePulses.size) {
            val pulse = activePulses[i++]
            if (pulse.timeMs >= endMs) break
            if (!pulse.crispTap || pulse.timeMs + pulse.durationMs <= startMs) continue
            val drive = MiHapticPatternBuilder.effectiveDrive(pulse.intensity, profile.strengthPercent, profile.responseCurve)
            val amp = (drive * 255f).roundToInt().coerceIn(1, 255)
            val from = (pulse.timeMs - startMs).coerceAtLeast(0L).toInt()
            val until = (pulse.timeMs + pulse.durationMs - startMs).coerceAtMost(length.toLong()).toInt()
            val overlay = taps ?: IntArray(length).also { taps = it }
            for (ms in from until until) overlay[ms] = maxOf(overlay[ms], amp)
        }
        return taps
    }

    fun nextActiveStartMs(fromMs: Long): Long? {
        if (!profile.enabled || activePulses.isEmpty()) return null
        val idx = firstStartAtOrAfter(fromMs)
        return activePulses.getOrNull(idx)?.timeMs
    }

    private fun evaluatePulseState(pulse: VibrationPulse, elapsedMs: Long): Pair<Float, Float> {
        if (pulse.isContinuousContour) {
            val (localAmp, localSharp) = MiHapticPatternBuilder.interpolateCurve(pulse.curvePoints, elapsedMs)
            val instantIntensity = (pulse.intensity * localAmp).coerceIn(0f, 1f)
            if (instantIntensity < intensityThreshold) {
                return 0f to localSharp
            }
            val gateRamp = ((instantIntensity - intensityThreshold) / 0.045f).coerceIn(0.25f, 1f)
            val drive = MiHapticPatternBuilder.effectiveDrive(
                instantIntensity,
                profile.strengthPercent,
                profile.responseCurve,
            ) * gateRamp
            return drive.coerceIn(0f, 1f) to localSharp
        }

        val scaledPeak = MiHapticPatternBuilder.effectiveDrive(
            pulse.intensity,
            profile.strengthPercent,
            profile.responseCurve,
        )
        if (pulse.crispTap) return scaledPeak to pulse.attackSharpness
        val overdrive = MiHapticPatternBuilder.overdriveFactor(profile.strengthPercent)

        val duration = pulse.durationMs.coerceAtLeast(1L)
        val progress = (elapsedMs.toFloat() / duration.toFloat()).coerceIn(0f, 1f)
        val attackSharpness = pulse.attackSharpness.coerceIn(0f, 1f)
        val decayRatio = pulse.decayRatio.coerceIn(0.25f, 0.9f)
        val fullnessExponent = (1f - 0.52f * overdrive).coerceIn(0.45f, 1f)

        val rawShape = when {
            continuousEnvelopeMode || pulse.texture == HapticTexture.SUSTAINED -> {
                val bell = sin(PI * progress.toDouble()).toFloat().coerceAtLeast(0f)
                bell.pow(0.70f)
            }

            pulse.texture == HapticTexture.TRANSIENT -> {
                val attackEnd = 0.14f
                if (progress <= attackEnd) {
                    progress / attackEnd
                } else {
                    val tail = ((progress - attackEnd) / (1f - attackEnd)).coerceIn(0f, 1f)
                    val decayRate = 2.2f + attackSharpness * 1.1f
                    exp((-decayRate * tail).toDouble()).toFloat() * (1f - tail * 0.10f)
                }
            }

            else -> {
                val peakPos = ((1f - decayRatio) * 0.42f).coerceIn(0.08f, 0.28f)
                if (progress <= peakPos) {
                    (progress / peakPos).pow(0.6f)
                } else {
                    val tailProgress = ((progress - peakPos) / (1f - peakPos)).coerceIn(0f, 1f)
                    val decayRate = 1.65f + (1f - decayRatio) * 1.25f
                    exp((-decayRate * tailProgress).toDouble()).toFloat() * (1f - tailProgress * 0.06f)
                }
            }
        }
        val shaped = if (rawShape <= 0f) 0f else rawShape.coerceIn(0f, 1f).pow(fullnessExponent)
        return (scaledPeak * shaped).coerceIn(0f, 1f) to pulse.sharpness
    }

    private fun peakOffsetMs(pulse: VibrationPulse): Long {
        if (pulse.crispTap) return 0L
        if (pulse.isContinuousContour) {
            return pulse.curvePoints.maxByOrNull { it.intensity }?.timeMs?.coerceIn(0L, pulse.durationMs) ?: 0L
        }
        val duration = pulse.durationMs.coerceAtLeast(1L)
        val frac = when {
            continuousEnvelopeMode || pulse.texture == HapticTexture.SUSTAINED -> 0.50f
            pulse.texture == HapticTexture.TRANSIENT -> 0.14f
            else -> ((1f - pulse.decayRatio.coerceIn(0.25f, 0.9f)) * 0.42f).coerceIn(0.08f, 0.28f)
        }
        return (duration * frac).roundToInt().toLong().coerceIn(0L, duration)
    }

    private fun lastStartAtOrBefore(timeMs: Long): Int {
        var lo = 0
        var hi = activePulses.lastIndex
        var ans = -1
        while (lo <= hi) {
            val mid = (lo + hi) ushr 1
            if (activePulses[mid].timeMs <= timeMs) {
                ans = mid
                lo = mid + 1
            } else {
                hi = mid - 1
            }
        }
        return ans
    }

    private fun firstStartAtOrAfter(timeMs: Long): Int {
        var lo = 0
        var hi = activePulses.size
        while (lo < hi) {
            val mid = (lo + hi) ushr 1
            if (activePulses[mid].timeMs < timeMs) lo = mid + 1 else hi = mid
        }
        return lo
    }
}
