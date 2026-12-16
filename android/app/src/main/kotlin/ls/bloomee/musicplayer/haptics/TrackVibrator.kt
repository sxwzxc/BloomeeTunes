package ls.bloomee.musicplayer.haptics

import android.content.Context
import android.os.Build
import android.os.VibrationAttributes
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import java.util.concurrent.atomic.AtomicLong
import kotlin.math.roundToInt

/**
 * Low-level Android vibrator driver ported from BeatVibrator.
 * Supports:
 * - Android 13+ [VibrationAttributes.USAGE_MEDIA] so vibration continues during background / lock-screen playback.
 * - Continuous dual-modulated (amplitude + PWM duty-cycle) melody & envelope streaming.
 * - AIDL hardware RTP Composition primitives for gentle hits (< 0.42 drive).
 * - Xiaomi MiHaptic HE 1.0 JSON + dynamic hardware DAC gain for medium-to-strong beats.
 * - Dual-modulated physical beat waveform fallback and fixed-strength motor fallback.
 */
internal class TrackVibrator(context: Context) {
    private val appContext = context.applicationContext
    private val miHaptic = MiHapticEngine()
    private val motorLock = Any()
    private val activeSession = AtomicLong(0L)

    private val motor: Vibrator? = (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
        appContext.getSystemService(VibratorManager::class.java)?.defaultVibrator
    } else {
        @Suppress("DEPRECATION")
        appContext.getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
    })?.takeIf { it.hasVibrator() }

    val available: Boolean get() = motor != null
    val canAdjustStrength: Boolean get() =
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && motor?.hasAmplitudeControl() == true
    val miHapticAvailable: Boolean get() = motor != null && miHaptic.available

    val capabilities: HapticCapabilities
        get() = HapticCapabilities(
            hasMotor = available,
            adjustableStrength = canAdjustStrength,
            miHapticAvailable = miHapticAvailable,
        )

    fun beginSession(): Long = activeSession.incrementAndGet()

    fun followLoop(
        sessionId: Long,
        pulses: List<VibrationPulse>,
        profile: VibrationProfile,
        position: () -> Long?,
        shouldStop: () -> Boolean,
    ) {
        val vibrator = motor ?: return
        val stopCheck = { shouldStop() || activeSession.get() != sessionId }
        val continuousFallback = profile.outputMode == HapticOutputMode.CONTINUOUS_ENVELOPE
        val hasContinuousPhrases = profile.feelMode == HapticFeelMode.MELODY ||
            continuousFallback ||
            pulses.any { it.isContinuousContour }

        if (hasContinuousPhrases && canAdjustStrength && Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            followContinuousWaveform(sessionId, vibrator, pulses, profile, position, stopCheck)
        } else {
            followDiscreteBeats(sessionId, vibrator, pulses, profile, position, continuousFallback, stopCheck)
        }
    }

    private fun followContinuousWaveform(
        sessionId: Long,
        vibrator: Vibrator,
        pulses: List<VibrationPulse>,
        profile: VibrationProfile,
        position: () -> Long?,
        shouldStop: () -> Boolean,
    ) {
        synchronized(motorLock) {
            if (activeSession.get() != sessionId) return
            miHaptic.stop()
        }

        val sampler = HapticEcgSampler(pulses = pulses, profile = profile)
        val stepMs = 28L
        val chunkSteps = 18 // 504 ms chunk with 84 ms handoff margin over 420 ms cadence
        val cadenceMs = 420L

        try {
            var nextHandoffMs: Long? = null
            while (!shouldStop()) {
                val now = position()
                if (now == null) {
                    if (nextHandoffMs != null) cancelIfSession(sessionId)
                    nextHandoffMs = null
                    sleepInterruptible(12L)
                    continue
                }

                val target = nextHandoffMs
                if (target != null) {
                    val remaining = target - now
                    if (remaining > cadenceMs + 140L || remaining < -140L) {
                        cancelIfSession(sessionId)
                        nextHandoffMs = null
                    } else if (remaining > 0L) {
                        sleepInterruptible(remaining.coerceIn(4L, 16L))
                        continue
                    }
                }

                val chunk = sampler.sampleWaveformChunk(now, stepMs = stepMs, stepCount = chunkSteps)
                if (chunk != null) {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        vibrateEffectIfSession(
                            sessionId,
                            vibrator,
                            VibrationEffect.createWaveform(chunk.timings, chunk.amplitudes, -1),
                        )
                    }
                    nextHandoffMs = now + cadenceMs
                    sleepInterruptible(16L)
                } else {
                    nextHandoffMs = null
                    val nextActive = sampler.nextActiveStartMs(now)
                    if (nextActive == null) {
                        sleepInterruptible(25L)
                    } else {
                        sleepInterruptible((nextActive - now).coerceIn(6L, 25L))
                    }
                }
            }
        } catch (_: SecurityException) {
            // System restrictions on vibration should never interrupt audio playback.
        } finally {
            cancelIfSession(sessionId)
        }
    }

    private fun followDiscreteBeats(
        sessionId: Long,
        vibrator: Vibrator,
        pulses: List<VibrationPulse>,
        profile: VibrationProfile,
        position: () -> Long?,
        continuousFallback: Boolean,
        shouldStop: () -> Boolean,
    ) {
        val threshold = profile.sensitivityThreshold()
        val adjusted = pulses.asSequence()
            .filter { it.intensity >= threshold }
            .map { pulse ->
                pulse.copy(
                    timeMs = profile.pulseTimeMs(pulse.timeMs),
                    durationMs = profile.resolvedDurationMs(pulse),
                )
            }
            .sortedBy { it.timeMs }
            .toList()
        if (adjusted.isEmpty()) return

        var start = position()
        while (start == null && !shouldStop()) {
            sleepInterruptible(12L)
            start = position()
        }
        val initialPos = start ?: return
        var cursor = HapticPulseCursor(adjusted, initialPos, allowOpeningBeat = true)
        var lastPos = initialPos
        var hadClock = true

        try {
            while (!shouldStop()) {
                val now = position()
                if (now == null) {
                    if (hadClock) cancelIfSession(sessionId)
                    hadClock = false
                    sleepInterruptible(12L)
                    continue
                }
                hadClock = true
                if (now < lastPos - 80L || now > lastPos + 450L) {
                    cancelIfSession(sessionId)
                    cursor = HapticPulseCursor(adjusted, now, allowOpeningBeat = now <= 40L)
                }
                lastPos = now

                cursor.advance(now)?.let { pulse ->
                    playPulse(sessionId, vibrator, pulse, profile, continuousFallback)
                }
                val next = cursor.nextTimeMs
                if (next == null) {
                    sleepInterruptible(25L)
                } else {
                    sleepInterruptible((next - now).coerceIn(2L, 10L))
                }
            }
        } catch (_: SecurityException) {
            // System restrictions on vibration should never interrupt audio playback.
        } finally {
            cancelIfSession(sessionId)
        }
    }

    fun preview(profile: VibrationProfile) {
        val vibrator = motor ?: return
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && vibrator.hasAmplitudeControl()) {
                synchronized(motorLock) {
                    miHaptic.stop()
                    val envelope = MiHapticPatternBuilder.buildPreviewEnvelope(
                        profile.strengthPercent,
                        profile.feelMode,
                        profile.responseCurve,
                    )
                    vibrateEffectLocked(vibrator, VibrationEffect.createWaveform(envelope.timings, envelope.amplitudes, -1))
                }
                return
            }
            if (profile.outputMode == HapticOutputMode.MIHAPTIC_WAVEFORM && miHaptic.available) {
                val heJson = MiHapticPatternBuilder.buildPreviewHeJson(
                    profile.strengthPercent,
                    profile.feelMode,
                    profile.responseCurve,
                )
                val played = synchronized(motorLock) { miHaptic.playHeJson(heJson, amplitude255 = 255) }
                if (played) return
            }
            synchronized(motorLock) {
                miHaptic.stop()
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    vibrateEffectLocked(
                        vibrator,
                        VibrationEffect.createOneShot(
                            profile.scaledDurationMs(90L),
                            VibrationEffect.DEFAULT_AMPLITUDE,
                        ),
                    )
                } else {
                    @Suppress("DEPRECATION")
                    vibrator.vibrate(profile.scaledDurationMs(90L))
                }
            }
        } catch (_: SecurityException) {
            // Keep settings usable if vibration is restricted.
        }
    }

    private fun playPulse(
        sessionId: Long,
        vibrator: Vibrator,
        pulse: VibrationPulse,
        profile: VibrationProfile,
        continuousFallback: Boolean,
    ) {
        val drive = MiHapticPatternBuilder.effectiveDrive(
            pulse.intensity,
            profile.strengthPercent,
            profile.responseCurve,
        )

        if (pulse.crispTap) {
            synchronized(motorLock) {
                if (activeSession.get() != sessionId) return
                miHaptic.stop()
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    val amplitude = if (vibrator.hasAmplitudeControl()) {
                        (drive * 255f).roundToInt().coerceIn(1, 255)
                    } else {
                        VibrationEffect.DEFAULT_AMPLITUDE
                    }
                    vibrateEffectLocked(vibrator, buildPrimitiveEffect(vibrator, pulse, drive)
                        ?: VibrationEffect.createOneShot(pulse.durationMs, amplitude))
                } else {
                    @Suppress("DEPRECATION")
                    vibrator.vibrate(pulse.durationMs)
                }
            }
            return
        }

        // 1. Gentle hits: prefer AIDL hardware RTP Composition primitives on API 30+.
        if (!continuousFallback && !pulse.isContinuousContour && drive < 0.42f) {
            buildPrimitiveEffect(vibrator, pulse, drive)?.let { primitiveEffect ->
                synchronized(motorLock) {
                    if (activeSession.get() != sessionId) return
                    miHaptic.stop()
                    vibrateEffectLocked(vibrator, primitiveEffect)
                }
                return
            }
        }

        // 2. Medium-to-strong beats on Xiaomi MiHaptic: HE 1.0 JSON + dynamic hardware DAC amplitude255.
        if (!continuousFallback &&
            !pulse.isContinuousContour &&
            profile.outputMode == HapticOutputMode.MIHAPTIC_WAVEFORM &&
            miHaptic.available
        ) {
            val kineticDuration = (pulse.durationMs * (0.35f + 0.65f * drive)).roundToInt().toLong().coerceAtLeast(24L)
            val scaledPulse = pulse.copy(durationMs = kineticDuration)
            val heJson = MiHapticPatternBuilder.buildPulseHeJson(scaledPulse, profile.strengthPercent, profile.responseCurve)
            val hwAmplitude = (20f + drive * 235f).roundToInt().coerceIn(20, 255)
            val played = synchronized(motorLock) {
                if (activeSession.get() != sessionId) return
                miHaptic.playHeJson(heJson, amplitude255 = hwAmplitude)
            }
            if (played) return
        }

        // 3. Dual-modulated Android waveform fallback or legacy one-shot.
        synchronized(motorLock) {
            if (activeSession.get() != sessionId) return
            miHaptic.stop()
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val effect = if (vibrator.hasAmplitudeControl()) {
                    val envelope = if (continuousFallback || pulse.isContinuousContour) {
                        MiHapticPatternBuilder.buildWaveformEnvelope(
                            pulse = pulse,
                            strengthPercent = profile.strengthPercent,
                            continuousMode = continuousFallback,
                            responseCurve = profile.responseCurve,
                        )
                    } else {
                        MiHapticPatternBuilder.buildPhysicalBeatWaveform(
                            pulse = pulse,
                            strengthPercent = profile.strengthPercent,
                            responseCurve = profile.responseCurve,
                        )
                    }
                    VibrationEffect.createWaveform(envelope.timings, envelope.amplitudes, -1)
                } else {
                    val scaledDuration = (pulse.durationMs * (0.20f + 0.80f * drive)).roundToInt().toLong().coerceAtLeast(8L)
                    VibrationEffect.createOneShot(scaledDuration, VibrationEffect.DEFAULT_AMPLITUDE)
                }
                vibrateEffectLocked(vibrator, effect)
            } else {
                val scaledDuration = (pulse.durationMs * (0.20f + 0.80f * drive)).roundToInt().toLong().coerceAtLeast(8L)
                @Suppress("DEPRECATION")
                vibrator.vibrate(scaledDuration)
            }
        }
    }

    private fun buildPrimitiveEffect(
        vibrator: Vibrator,
        pulse: VibrationPulse,
        drive: Float,
    ): VibrationEffect? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return null
        val scale = drive.coerceIn(0.08f, 0.72f)
        val primitiveId = when {
            pulse.crispTap -> VibrationEffect.Composition.PRIMITIVE_TICK
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && pulse.sharpness < 0.34f ->
                VibrationEffect.Composition.PRIMITIVE_LOW_TICK
            pulse.sharpness >= 0.75f -> VibrationEffect.Composition.PRIMITIVE_TICK
            else -> VibrationEffect.Composition.PRIMITIVE_CLICK
        }
        return if (vibrator.areAllPrimitivesSupported(primitiveId)) {
            VibrationEffect.startComposition().addPrimitive(primitiveId, scale).compose()
        } else {
            null
        }
    }

    private fun vibrateEffectIfSession(sessionId: Long, vibrator: Vibrator, effect: VibrationEffect) {
        synchronized(motorLock) {
            if (activeSession.get() != sessionId) return
            vibrateEffectLocked(vibrator, effect)
        }
    }

    private fun vibrateEffectLocked(vibrator: Vibrator, effect: VibrationEffect) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            vibrator.vibrate(effect, VibrationAttributes.createForUsage(VibrationAttributes.USAGE_MEDIA))
        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            @Suppress("DEPRECATION")
            vibrator.vibrate(effect)
        }
    }

    private fun cancelIfSession(sessionId: Long) {
        synchronized(motorLock) {
            if (activeSession.get() != sessionId) return
            cancelLocked()
        }
    }

    fun cancel() {
        activeSession.incrementAndGet()
        synchronized(motorLock) {
            cancelLocked()
        }
    }

    private fun cancelLocked() {
        miHaptic.stop()
        try {
            motor?.cancel()
        } catch (_: SecurityException) {
            // Ignore if system denies cancellation.
        }
    }

    private fun sleepInterruptible(ms: Long) {
        if (ms <= 0L) return
        try {
            Thread.sleep(ms)
        } catch (_: InterruptedException) {
            // Woken early by stop/discontinuity signal.
        }
    }
}
