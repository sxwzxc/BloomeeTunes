package ls.bloomee.musicplayer.haptics

import android.content.Context
import android.net.Uri
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

/** Opt-in parity path. Kotlin remains the fallback and owns Android device output. */
internal class RustHapticAnalyzer(
    context: Context,
    private val decoder: HapticTrackAnalyzer,
    private val versions: HapticAnalysisCache,
) {
    private val cache = File(context.cacheDir, "music-haptics-v2").path
    private var last: Pair<String, SharedScore>? = null

    fun analyze(uri: String, profile: HapticAnalysisProfile, feel: HapticFeelMode,
                cancelled: () -> Boolean): TrackHapticsAnalysis? {
        if (!loaded || cancelled()) return null
        return try {
            analyzeWithRust(uri, profile, feel, cancelled)
        } catch (_: Exception) {
            null
        } catch (_: LinkageError) {
            null
        }
    }

    private fun analyzeWithRust(uri: String, profile: HapticAnalysisProfile, feel: HapticFeelMode,
                                cancelled: () -> Boolean): TrackHapticsAnalysis? {
        val stamp = versions.sourceVersion(uri).orEmpty()
        val key = "$uri\u0000$stamp\u0000${profile.mode}:${profile.band}"
        if (stamp.isNotEmpty()) last?.takeIf { it.first == key }?.let { return it.second.select(feel) }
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
            var bytes = nativeFile(path, directory, uri, stamp, mode, band.lowHz, band.highHz, active)
            if (bytes == null && !cancelled()) {
                decoder.analyzeLocalTrack(uri, profile, feel, cancelled) { sampleRate, samples ->
                    if (pcm == 0L) {
                        rate = sampleRate
                        pcm = nativePcm(rate, mode, band.lowHz, band.highHz)
                    }
                    check(sampleRate == rate && pcm != 0L && nativePush(pcm, samples, active))
                }
                if (!cancelled() && pcm != 0L) {
                    val input = pcm
                    pcm = 0
                    val finalDirectory = if (versions.sourceVersion(uri) == stamp) directory else ""
                    bytes = nativeFinish(input, finalDirectory, uri, stamp)
                }
            }
            if (cancelled() || bytes == null) return null
            val score = readScore(bytes)
            if (stamp.isNotEmpty()) last = key to score
            return score.select(feel)
        } finally {
            watcher.cancel(false)
            synchronized(gate) {
                nativeFreeTask(task)
                task = 0L
            }
            if (pcm != 0L) nativeFreePcm(pcm)
        }
    }

    private data class SharedScore(val beats: List<VibrationPulse>, val melody: List<VibrationPulse>,
                                   val spectrum: TrackSpectrum) {
        fun select(feel: HapticFeelMode) = TrackHapticsAnalysis(
            if (feel == HapticFeelMode.MELODY) melody else beats, spectrum,
        )
    }

    private fun readScore(bytes: ByteArray): SharedScore {
        val data = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN)
        require(data.int == 0x50414842 && data.short.toInt() == 2 && data.short.toInt() == 1)
        // Rust validates the timeline before crossing JNI. Skip its band and duration header.
        data.position(24)
        val maxHz = data.int
        val beats = data.int
        val melody = data.int
        val frames = data.int
        fun track(count: Int): List<VibrationPulse> = List(count) {
            val time = data.int.toLong()
            val duration = data.short.toLong()
            val texture = HapticTexture.entries[data.get().toInt()]
            val level = data.get().toInt()
            val intensity = data.float
            val sharpness = data.float
            val attack = data.float
            val decay = data.float
            val points = List(data.short.toInt()) {
                HapticCurvePoint(data.short.toLong(), data.float, data.float)
            }
            VibrationPulse(time, intensity, duration, sharpness, attack, decay, texture, level, points)
        }
        val beatTrack = track(beats)
        val melodyTrack = track(melody)
        require(data.remaining() - 32 == frames * TrackSpectrum.BANDS)
        val spectrum = ByteArray(frames * TrackSpectrum.BANDS).also { data.get(it) }
        return SharedScore(beatTrack, melodyTrack, TrackSpectrum(maxHz, spectrum))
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
                                           mode: Int, low: Int, high: Int, task: Long): ByteArray?
        @JvmStatic external fun nativePcm(rate: Int, mode: Int, low: Int, high: Int): Long
        @JvmStatic external fun nativePush(pcm: Long, samples: FloatArray, task: Long): Boolean
        @JvmStatic external fun nativeFinish(pcm: Long, cache: String, key: String, version: String): ByteArray?
        @JvmStatic external fun nativeFreePcm(pcm: Long)
    }
}
