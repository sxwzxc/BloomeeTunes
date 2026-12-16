package ls.bloomee.musicplayer.haptics

import android.content.Context
import android.net.Uri
import java.io.File
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

/** Opt-in parity path. Kotlin remains the fallback and owns Android device output. */
internal class RustHapticAnalyzer(
    context: Context,
    private val decoder: HapticTrackAnalyzer,
    private val versions: HapticAnalysisCache,
) {
    private val cache = File(context.cacheDir, "music-haptics-v2").path
    private class CachedScore(val bytes: ByteArray) {
        val base by lazy { RustHapticScore.read(bytes) }
    }
    private var last: Pair<String, CachedScore>? = null

    fun analyze(uri: String, profile: HapticAnalysisProfile, vibration: VibrationProfile,
                reaccent: Boolean, enhanced: Boolean, cancelled: () -> Boolean): TrackHapticsAnalysis? {
        if (!loaded || cancelled()) return null
        return try {
            val score = analyzeWithRust(uri, profile, vibration.feelMode, enhanced && profile.isAdaptive, cancelled)
                ?: return null
            if (cancelled()) return null
            if (reaccent && vibration.feelMode == HapticFeelMode.BEAT) {
                val bytes = nativeReaccent(score.bytes, vibration.lengthPercent, vibration.sensitivityPercent,
                    vibration.strengthPercent, vibration.timingMs,
                    vibration.outputMode == HapticOutputMode.CONTINUOUS_ENVELOPE) ?: return null
                RustHapticScore.read(bytes).select(vibration.feelMode)
            } else {
                score.base.select(vibration.feelMode)
            }
        } catch (_: Exception) {
            null
        } catch (_: LinkageError) {
            null
        }
    }

    private fun analyzeWithRust(uri: String, profile: HapticAnalysisProfile, feel: HapticFeelMode, enhanced: Boolean,
                                cancelled: () -> Boolean): CachedScore? {
        val stamp = versions.sourceVersion(uri).orEmpty()
        val identity = if (enhanced) "enhanced-v1:$uri" else uri
        val key = "$identity\u0000$stamp\u0000${profile.mode}:${profile.band}"
        if (stamp.isNotEmpty()) last?.takeIf { it.first == key }?.let { return it.second }
        val gate = Any()
        var task = nativeTask()
        val active = task
        val watcher = checks.scheduleWithFixedDelay({
            synchronized(gate) { if (task != 0L && cancelled()) nativeCancel(task) }
        }, 0, 50, TimeUnit.MILLISECONDS)
        var pcm = 0L
        var rate = 0
        try {
            val parsed = Uri.parse(uri)
            val path = when (parsed.scheme) {
                "file" -> parsed.path.orEmpty()
                null -> uri
                else -> ""
            }
            val band = profile.band
            val mode = profile.mode.ordinal
            val directory = cache.takeIf { stamp.isNotEmpty() }.orEmpty()
            var bytes = nativeFile(path, directory, identity, stamp, mode, band.lowHz, band.highHz, active, enhanced)
            if (bytes == null && !cancelled()) {
                decoder.analyzeLocalTrack(uri, profile, feel, cancelled) { sampleRate, samples ->
                    if (pcm == 0L) {
                        rate = sampleRate
                        pcm = nativePcm(rate, mode, band.lowHz, band.highHz, enhanced)
                    }
                    check(sampleRate == rate && pcm != 0L && nativePush(pcm, samples, active))
                }
                if (!cancelled() && pcm != 0L) {
                    val input = pcm
                    pcm = 0
                    val finalDirectory = if (versions.sourceVersion(uri) == stamp) directory else ""
                    bytes = nativeFinish(input, finalDirectory, identity, stamp)
                }
            }
            if (cancelled() || bytes == null) return null
            val score = CachedScore(bytes)
            if (stamp.isNotEmpty()) last = key to score
            return score
        } finally {
            watcher.cancel(false)
            synchronized(gate) {
                nativeFreeTask(task)
                task = 0L
            }
            if (pcm != 0L) nativeFreePcm(pcm)
        }
    }

    private companion object {
        val loaded by lazy { runCatching { System.loadLibrary("rust_lib_Bloomee") }.isSuccess }
        val checks = Executors.newSingleThreadScheduledExecutor { runnable ->
            Thread(runnable, "BloomeeHapticsCancellation").apply { isDaemon = true }
        }
        @JvmStatic external fun nativeTask(): Long
        @JvmStatic external fun nativeCancel(task: Long)
        @JvmStatic external fun nativeFreeTask(task: Long)
        @JvmStatic external fun nativeFile(path: String, cache: String, key: String, version: String,
                                           mode: Int, low: Int, high: Int, task: Long, enhanced: Boolean): ByteArray?
        @JvmStatic external fun nativePcm(rate: Int, mode: Int, low: Int, high: Int, enhanced: Boolean): Long
        @JvmStatic external fun nativePush(pcm: Long, samples: FloatArray, task: Long): Boolean
        @JvmStatic external fun nativeFinish(pcm: Long, cache: String, key: String, version: String): ByteArray?
        @JvmStatic external fun nativeFreePcm(pcm: Long)
        @JvmStatic external fun nativeReaccent(score: ByteArray, length: Int, sensitivity: Int,
                                                strength: Int, timing: Int, continuous: Boolean): ByteArray?
    }
}
