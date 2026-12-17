package ls.bloomee.musicplayer.haptics

import android.content.Context
import android.net.Uri
import android.os.Process
import android.os.SystemClock
import android.util.Log
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong
import java.util.concurrent.atomic.AtomicReference

/**
 * Application-scoped music haptics controller for BloomeeTunes on Android.
 *
 * Kept at application scope so Activity recreation or background/lock-screen playback under
 * [com.ryanheise.audioservice.AudioService] never drops the analysis cache or interrupts
 * active rhythm-synchronized vibration.
 */
class MusicHapticsController private constructor(context: Context) {
    private enum class AnalysisBackend(val reaccent: Boolean = false) {
        KOTLIN, RUST, RUST_REACCENT(true), RUST_ENHANCED(true),
    }

    private data class PlaybackClock(
        val anchorTrackMs: Long,
        val anchorRealtimeMs: Long,
        val rate: Double,
    ) {
        fun currentPositionMs(nowMs: Long = SystemClock.elapsedRealtime()): Long? {
            val elapsed = (nowMs - anchorRealtimeMs).coerceAtLeast(0L)
            // Do not keep advancing vibration on an unconfirmed audio clock,
            // for example while a Bluetooth route is reconnecting.
            if (elapsed > MAX_CLOCK_AGE_MS) return null
            return (anchorTrackMs + (elapsed * rate).toLong()).coerceAtLeast(0L)
        }
    }

    private val appContext = context.applicationContext
    private val vibrator = TrackVibrator(appContext)
    private val analyzer = HapticTrackAnalyzer(appContext)
    private val analysisCache = HapticAnalysisCache(appContext)
    private val sharedAnalyzer by lazy { RustHapticAnalyzer(appContext, analyzer, analysisCache) }
    private val analysisExecutor = Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, "BloomeeHapticsAnalyzer").apply { isDaemon = true }
    }
    private val telemetryExecutor = Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, "BloomeeHapticsMonitor").apply { isDaemon = true }
    }
    // Accessed only on the telemetry executor. Reuse the sampler across frames.
    private var telemetryInput: Pair<TrackHapticsAnalysis, VibrationProfile>? = null
    private var telemetry: HapticTelemetry? = null
    private var telemetryRevision = 0L

    private val stateLock = Any()

    @Volatile private var vibrationProfile = VibrationProfile.DEFAULT
    @Volatile private var analysisProfile = HapticAnalysisProfile()
    private var analysisBackend = AnalysisBackend.KOTLIN
    private var resultBackend = AnalysisBackend.KOTLIN
    @Volatile private var currentUri: String? = null
    @Volatile private var currentAnalysis = TrackHapticsAnalysis()
    @Volatile private var analysisState: String = STATE_IDLE

    private val analysisGeneration = AtomicLong(0L)
    private val preloadGeneration = AtomicLong(0L)
    private val clockRef = AtomicReference<PlaybackClock?>(null)
    private var nextUri: String? = null
    private var preloadQueued = false

    private var schedulerThread: Thread? = null
    private var schedulerStopFlag: AtomicBoolean? = null
    private var schedulerConfigVersion = 0L

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "available" -> result.success(vibrator.available)
            "capabilities" -> result.success(vibrator.capabilities.toMap())
            "status" -> result.success(buildStatusMap())
            "telemetry" -> readTelemetry(
                call.argument<Number>("position")?.toLong() ?: 0L,
                call.argument<Number>("timelineStartMs")?.toLong(),
                call.argument<Number>("timelineRevision")?.toLong(),
                result,
            )
            "configure" -> {
                val map = call.arguments as? Map<*, *>
                applyConfiguration(map)
                result.success(null)
            }
            "source" -> {
                val uri = call.argument<String>("uri")
                setSource(uri)
                result.success(null)
            }
            "nextSource" -> {
                setNextSource(call.argument<String>("uri"))
                result.success(null)
            }
            "sync" -> {
                val positionMs = (call.argument<Number>("position"))?.toLong() ?: 0L
                val rate = (call.argument<Number>("rate"))?.toDouble()?.coerceIn(0.25, 4.0) ?: 1.0
                syncClock(positionMs, rate)
                result.success(null)
            }
            "suspend" -> {
                suspendPlayback()
                result.success(null)
            }
            "clear" -> {
                clearSource()
                result.success(null)
            }
            "preview" -> {
                val map = call.arguments as? Map<*, *>
                val previewProfile = if (map != null) VibrationProfile.fromMap(map) else vibrationProfile
                vibrator.preview(previewProfile)
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun applyConfiguration(map: Map<*, *>?) {
        if (map == null) return
        val nextVibration = VibrationProfile.fromMap(map)
        val nextAnalysis = HapticAnalysisProfile.restore(
            mode = map["analysisMode"] as? String,
            low = (map["customLowHz"] as? Number)?.toInt() ?: 80,
            high = (map["customHighHz"] as? Number)?.toInt() ?: 1_000,
        )
        val nextBackend = when (map["analysisBackend"]) {
            "RUST" -> AnalysisBackend.RUST
            "RUST_REACCENT" -> AnalysisBackend.RUST_REACCENT
            "RUST_ENHANCED" -> AnalysisBackend.RUST_ENHANCED
            else -> AnalysisBackend.KOTLIN
        }

        var shouldAnalyzeUri: String? = null
        synchronized(stateLock) {
            val prevVibration = vibrationProfile
            val prevAnalysis = analysisProfile
            val backendChanged = analysisBackend != nextBackend
            if (prevVibration == nextVibration && prevAnalysis == nextAnalysis && !backendChanged) return
            val reaccentChanged = nextBackend.reaccent &&
                nextVibration.feelMode == HapticFeelMode.BEAT && (
                    prevVibration.lengthPercent != nextVibration.lengthPercent ||
                    prevVibration.sensitivityPercent != nextVibration.sensitivityPercent ||
                    prevVibration.strengthPercent != nextVibration.strengthPercent ||
                    prevVibration.timingMs != nextVibration.timingMs ||
                    prevVibration.outputMode != nextVibration.outputMode
                )
            val analysisChanged = backendChanged || reaccentChanged || prevVibration.feelMode != nextVibration.feelMode ||
                prevAnalysis.mode != nextAnalysis.mode || prevAnalysis.band != nextAnalysis.band

            vibrationProfile = nextVibration
            analysisProfile = nextAnalysis
            analysisBackend = nextBackend
            if (analysisChanged || !nextVibration.enabled) cancelPreloadLocked()

            if (!nextVibration.enabled || !vibrator.available) {
                stopSchedulerLocked()
                analysisGeneration.incrementAndGet()
                if (analysisChanged || analysisState == STATE_ANALYZING || currentUri == null) {
                    currentAnalysis = TrackHapticsAnalysis()
                    analysisState = STATE_IDLE
                }
                return
            }

            val uri = currentUri
            val needsReanalysis = uri != null && (
                analysisChanged ||
                    (analysisState != STATE_READY && analysisState != STATE_ANALYZING)
                )

            if (needsReanalysis) {
                stopSchedulerLocked()
                currentAnalysis = TrackHapticsAnalysis()
                analysisState = STATE_IDLE
                analysisGeneration.incrementAndGet()
                shouldAnalyzeUri = uri
            } else {
                // Live parameter tweak (strength, sensitivity, length, timing, curve, output mode):
                // restart scheduler with the updated profile immediately without re-decoding audio.
                restartSchedulerIfActiveLocked()
                queuePreloadIfReadyLocked()
            }
        }

        shouldAnalyzeUri?.let { startAnalysis(it) }
    }

    private fun setSource(uri: String?) {
        var shouldAnalyzeUri: String? = null
        synchronized(stateLock) {
            if (uri == currentUri && (analysisState == STATE_READY || analysisState == STATE_ANALYZING)) {
                return
            }
            stopSchedulerLocked()
            clockRef.set(null)
            currentUri = uri
            currentAnalysis = TrackHapticsAnalysis()
            analysisGeneration.incrementAndGet()
            cancelPreloadLocked(clearSource = true)

            if (uri.isNullOrBlank()) {
                analysisState = STATE_IDLE
                return
            }
            if (!isLocalUri(uri)) {
                analysisState = STATE_UNSUPPORTED_SOURCE
                return
            }
            if (!vibrator.available) {
                analysisState = STATE_IDLE
                return
            }
            if (vibrationProfile.enabled) {
                shouldAnalyzeUri = uri
            } else {
                analysisState = STATE_IDLE
            }
        }

        shouldAnalyzeUri?.let { startAnalysis(it) }
    }

    private fun clearSource() {
        synchronized(stateLock) {
            stopSchedulerLocked()
            clockRef.set(null)
            currentUri = null
            currentAnalysis = TrackHapticsAnalysis()
            analysisState = STATE_IDLE
            analysisGeneration.incrementAndGet()
            cancelPreloadLocked(clearSource = true)
        }
    }

    private fun syncClock(positionMs: Long, rate: Double) {
        val nowRt = SystemClock.elapsedRealtime()
        val prev = clockRef.get()
        val next = PlaybackClock(positionMs.coerceAtLeast(0L), nowRt, rate)
        clockRef.set(next)

        val expected = prev?.currentPositionMs(nowRt)
        val discontinuity = prev != null && (expected == null || kotlin.math.abs(expected - positionMs) > 180L)
        synchronized(stateLock) {
            if (!vibrationProfile.enabled || !vibrator.available) return
            if (currentAnalysis.pulses.isNotEmpty() && (discontinuity || schedulerThread?.isAlive != true)) {
                restartSchedulerIfActiveLocked()
            }
            queuePreloadIfReadyLocked()
        }
    }

    private fun suspendPlayback() {
        clockRef.set(null)
        synchronized(stateLock) {
            stopSchedulerLocked()
        }
    }

    private fun startAnalysis(uri: String) {
        if (!isLocalUri(uri)) {
            synchronized(stateLock) {
                if (currentUri == uri) analysisState = STATE_UNSUPPORTED_SOURCE
            }
            return
        }

        val profileSnapshot: VibrationProfile
        val analysisSnapshot: HapticAnalysisProfile
        val backendSnapshot: AnalysisBackend
        val gen: Long

        synchronized(stateLock) {
            profileSnapshot = vibrationProfile
            analysisSnapshot = analysisProfile
            backendSnapshot = analysisBackend
            if (!profileSnapshot.enabled || !vibrator.available || currentUri != uri) return
            gen = analysisGeneration.incrementAndGet()
            cancelPreloadLocked()
            analysisState = STATE_ANALYZING
        }

        analysisExecutor.execute {
            val cancelled = { analysisGeneration.get() != gen }
            if (cancelled()) return@execute
            try {
                analyzeWithCache(uri, analysisSnapshot, profileSnapshot, backendSnapshot, cancelled) { analysis, usedBackend ->
                    synchronized(stateLock) {
                        if (cancelled() || currentUri != uri) return@synchronized
                        currentAnalysis = analysis
                        resultBackend = usedBackend
                        analysisState = STATE_READY
                        restartSchedulerIfActiveLocked()
                        queuePreloadIfReadyLocked()
                    }
                }
            } catch (error: Throwable) {
                Log.w(TAG, "Local haptic analysis failed: ${error.javaClass.simpleName}: ${error.message}")
                synchronized(stateLock) {
                    if (analysisGeneration.get() != gen || currentUri != uri) return@synchronized
                    currentAnalysis = TrackHapticsAnalysis()
                    analysisState = STATE_ERROR
                }
            }
        }
    }

    private fun setNextSource(uri: String?) {
        val candidate = uri?.takeIf(::isLocalUri)
        synchronized(stateLock) {
            if (candidate != nextUri) {
                cancelPreloadLocked()
                nextUri = candidate
            }
            queuePreloadIfReadyLocked()
        }
    }

    private fun cancelPreloadLocked(clearSource: Boolean = false) {
        preloadGeneration.incrementAndGet()
        preloadQueued = false
        if (clearSource) nextUri = null
    }

    private fun queuePreloadIfReadyLocked() {
        val uri = nextUri ?: return
        if (preloadQueued || currentUri == uri || analysisState != STATE_READY ||
            !vibrationProfile.enabled || !vibrator.available || clockRef.get()?.currentPositionMs() == null
        ) return

        preloadQueued = true
        val gen = preloadGeneration.get()
        val profile = analysisProfile
        val vibration = vibrationProfile
        val backend = analysisBackend
        analysisExecutor.execute {
            val cancelled = { preloadGeneration.get() != gen }
            synchronized(stateLock) {
                if (cancelled()) return@execute
                if (clockRef.get()?.currentPositionMs() == null) {
                    preloadQueued = false
                    return@execute
                }
            }
            try {
                runCatching { Process.setThreadPriority(Process.THREAD_PRIORITY_BACKGROUND) }
                analyzeWithCache(uri, profile, vibration, backend, cancelled)
            } catch (error: Exception) {
                if (!cancelled()) Log.w(TAG, "Haptic preload failed: ${error.javaClass.simpleName}")
            } finally {
                runCatching { Process.setThreadPriority(Process.THREAD_PRIORITY_DEFAULT) }
            }
        }
    }

    private fun analyzeWithCache(
        uri: String,
        profile: HapticAnalysisProfile,
        vibration: VibrationProfile,
        backend: AnalysisBackend,
        cancelled: () -> Boolean,
        publish: (TrackHapticsAnalysis, AnalysisBackend) -> Unit = { _, _ -> },
    ) {
        if (cancelled()) return
        if (backend != AnalysisBackend.KOTLIN) {
            val shared = sharedAnalyzer.analyze(uri, profile, vibration, backend.reaccent,
                backend == AnalysisBackend.RUST_ENHANCED, cancelled)
            if (cancelled()) return
            if (shared != null) {
                publish(shared, backend)
                return
            }
        }
        val feelMode = vibration.feelMode
        val key = analysisCache.keyFor(uri, profile, feelMode)
        val cached = key?.let { runCatching { analysisCache.read(it) }.getOrNull() }
        if (cancelled()) return
        if (cached != null) {
            publish(cached, AnalysisBackend.KOTLIN)
            return
        }
        val analysis = analyzer.analyzeLocalTrack(uri, profile, feelMode, cancelled)
        if (cancelled()) return
        // Start the current track's motor as soon as the result is ready; disk
        // writing must not extend the time it waits for vibration.
        publish(analysis, AnalysisBackend.KOTLIN)
        if (key != null && (analysis.pulses.isNotEmpty() || analysis.spectrum.frames.isNotEmpty()) &&
            analysisCache.keyFor(uri, profile, feelMode) == key
        ) {
            analysisCache.remember(key, analysis)
            analysisCache.save(key, analysis)
        }
    }

    private fun restartSchedulerIfActiveLocked() {
        stopSchedulerLocked()
        val profile = vibrationProfile
        val pulses = currentAnalysis.pulses
        if (!profile.enabled || !vibrator.available || pulses.isEmpty() || clockRef.get()?.currentPositionMs() == null) {
            return
        }

        val stopFlag = AtomicBoolean(false)
        val sessionId = vibrator.beginSession()
        val version = ++schedulerConfigVersion
        val thread = Thread(
            {
                runCatching { Process.setThreadPriority(Process.THREAD_PRIORITY_AUDIO) }
                vibrator.followLoop(
                    sessionId = sessionId,
                    pulses = pulses,
                    profile = profile,
                    position = { clockRef.get()?.currentPositionMs() },
                    shouldStop = { stopFlag.get() },
                )
            },
            "BloomeeHapticsScheduler-$version",
        ).apply {
            isDaemon = true
        }
        schedulerStopFlag = stopFlag
        schedulerThread = thread
        thread.start()
    }

    private fun stopSchedulerLocked() {
        schedulerStopFlag?.set(true)
        schedulerThread?.interrupt()
        schedulerStopFlag = null
        schedulerThread = null
        vibrator.cancel()
    }

    private fun buildStatusMap(): Map<String, Any> {
        val pulsesSnapshot: List<VibrationPulse>
        val profileSnapshot: VibrationProfile
        val stateSnapshot: String
        val rustFallback: Boolean
        synchronized(stateLock) {
            pulsesSnapshot = currentAnalysis.pulses
            profileSnapshot = vibrationProfile
            stateSnapshot = analysisState
            rustFallback = profileSnapshot.enabled && stateSnapshot == STATE_READY &&
                analysisBackend != AnalysisBackend.KOTLIN && resultBackend == AnalysisBackend.KOTLIN
        }
        val threshold = profileSnapshot.sensitivityThreshold()
        val active = pulsesSnapshot.filter { it.intensity >= threshold }
        val levelCount = active.map { it.level }.distinct().size
        val caps = vibrator.capabilities
        return mapOf(
            "state" to stateSnapshot,
            "pulseCount" to active.size,
            "levelCount" to levelCount,
            "isMelody" to (profileSnapshot.feelMode == HapticFeelMode.MELODY),
            "rustFallback" to rustFallback,
            "available" to caps.hasMotor,
            "adjustableStrength" to caps.adjustableStrength,
            "miHapticAvailable" to caps.miHapticAvailable,
        )
    }

    private fun readTelemetry(fallbackPositionMs: Long, knownStart: Long?, knownRevision: Long?, result: MethodChannel.Result) {
        val analysis: TrackHapticsAnalysis
        val profile: VibrationProfile
        val generation: Long
        val position: Long
        val rate: Double
        synchronized(stateLock) {
            val state = when {
                !vibrator.available -> "unavailable"
                !vibrationProfile.enabled -> "disabled"
                else -> analysisState
            }
            if (state != STATE_READY) {
                result.success(mapOf("state" to state))
                return
            }
            analysis = currentAnalysis
            profile = vibrationProfile
            generation = analysisGeneration.get()
            val clock = clockRef.get()
            val livePosition = clock?.currentPositionMs()
            position = livePosition ?: fallbackPositionMs.coerceAtLeast(0L)
            rate = if (livePosition != null) clock?.rate ?: 0.0 else 0.0
        }

        telemetryExecutor.execute {
            val frame = runCatching {
                val input = telemetryInput
                if (input == null || input.first !== analysis || input.second != profile) {
                    telemetry = HapticTelemetry(analysis, profile)
                    telemetryInput = analysis to profile
                    telemetryRevision++
                }
                checkNotNull(telemetry).frame(position, rate, telemetryRevision, knownStart, knownRevision)
            }.getOrElse { mapOf("state" to STATE_ERROR) }
            val stillCurrent = synchronized(stateLock) {
                generation == analysisGeneration.get() && profile == vibrationProfile
            }
            result.success(if (stillCurrent) frame else null)
        }
    }

    private fun isLocalUri(uriString: String): Boolean {
        val scheme = Uri.parse(uriString).scheme?.lowercase()
        return scheme == "file" || scheme == "content" || (scheme == null && uriString.startsWith("/"))
    }

    companion object {
        private const val TAG = "MusicHapticsController"
        private const val MAX_CLOCK_AGE_MS = 750L
        private const val STATE_IDLE = "idle"
        private const val STATE_ANALYZING = "analyzing"
        private const val STATE_READY = "ready"
        private const val STATE_UNSUPPORTED_SOURCE = "unsupported_source"
        private const val STATE_ERROR = "error"

        @Volatile
        private var instance: MusicHapticsController? = null

        fun getInstance(context: Context): MusicHapticsController =
            instance ?: synchronized(this) {
                instance ?: MusicHapticsController(context.applicationContext).also { instance = it }
            }
    }
}
