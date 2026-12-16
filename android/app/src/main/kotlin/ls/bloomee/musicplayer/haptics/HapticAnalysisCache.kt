package ls.bloomee.musicplayer.haptics

import android.content.Context
import android.database.Cursor
import android.net.Uri
import android.os.Build
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.system.Os
import android.system.OsConstants
import android.util.AtomicFile
import android.util.Log
import java.io.BufferedInputStream
import java.io.BufferedOutputStream
import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.File
import java.io.FileNotFoundException
import java.security.MessageDigest

/** Both the small memory cache and the disk cache belong to the analysis worker. */
internal class HapticAnalysisCache(private val context: Context) {
    private val directory by lazy { File(context.cacheDir, "music-haptics") }
    private val appVersion by lazy { readAppVersion() }
    private val memory = object : LinkedHashMap<String, TrackHapticsAnalysis>(4, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, TrackHapticsAnalysis>?): Boolean =
            size > 3
    }

    fun keyFor(uriString: String, profile: HapticAnalysisProfile, feelMode: HapticFeelMode): String? =
        runCatching {
            val stamp = sourceVersion(uriString) ?: return@runCatching null
            val band = if (profile.isAdaptive) "adaptive" else "${profile.band.lowHz}:${profile.band.highHz}"
            val input = listOf(FORMAT_VERSION, appVersion, stamp, profile.mode.name, band, feelMode.name)
                .joinToString("\u0000")
            MessageDigest.getInstance("SHA-256").digest(input.toByteArray(Charsets.UTF_8))
                .joinToString("") { (it.toInt() and 0xff).toString(16).padStart(2, '0') }
        }.getOrNull()

    fun sourceVersion(uriString: String): String? = runCatching {
        val uri = Uri.parse(uriString)
        when (uri.scheme) {
            "content" -> contentStamp(uri)
            "file" -> uri.path?.let(::fileStamp)
            null -> fileStamp(uriString)
            else -> null
        }
    }.getOrNull()

    fun read(key: String): TrackHapticsAnalysis? {
        val path = cacheFile(key)
        memory[key]?.let {
            path.setLastModified(System.currentTimeMillis())
            return it
        }
        val atomic = AtomicFile(path)
        return try {
            val analysis = atomic.openRead().use { stream ->
                require(stream.channel.size() in 1L..MAX_ENTRY_BYTES)
                DataInputStream(BufferedInputStream(stream)).use(::readAnalysis)
            }
            path.setLastModified(System.currentTimeMillis())
            memory[key] = analysis
            analysis
        } catch (_: FileNotFoundException) {
            null
        } catch (error: Exception) {
            atomic.delete()
            Log.w(TAG, "Ignoring unreadable haptic cache: ${error.javaClass.simpleName}")
            null
        }
    }

    fun remember(key: String, analysis: TrackHapticsAnalysis) {
        memory[key] = analysis
    }

    fun save(key: String, analysis: TrackHapticsAnalysis) {
        try {
            val atomic = AtomicFile(cacheFile(key))
            val stream = atomic.startWrite()
            try {
                val output = DataOutputStream(BufferedOutputStream(stream))
                writeAnalysis(output, analysis)
                output.flush()
                require(stream.channel.size() <= MAX_ENTRY_BYTES)
                atomic.finishWrite(stream)
            } catch (error: Exception) {
                atomic.failWrite(stream)
                throw error
            }
            trim()
        } catch (error: Exception) {
            Log.w(TAG, "Could not save haptic cache: ${error.javaClass.simpleName}")
        }
    }

    private fun cacheFile(key: String) = File(directory, "$key.bin")

    private fun trim() {
        val entries = directory.listFiles { file -> file.isFile && file.extension == "bin" }
            ?.sortedBy { it.lastModified() } ?: return
        var bytes = entries.sumOf { it.length() }
        var files = entries.size
        for (entry in entries) {
            if (bytes <= MAX_CACHE_BYTES && files <= MAX_FILES) break
            val size = entry.length()
            AtomicFile(entry).delete()
            if (!entry.exists()) {
                bytes -= size
                files--
            }
        }
    }

    private fun fileStamp(path: String): String? {
        val file = File(path).canonicalFile
        val stat = Os.stat(file.path)
        if (!OsConstants.S_ISREG(stat.st_mode) || stat.st_size <= 0) return null
        return "${file.path}\u0000${stat.st_size}\u0000${file.lastModified()}"
    }

    private fun contentStamp(uri: Uri): String? {
        val resolver = context.contentResolver
        val metadata = runCatching {
            resolver.query(uri, null, null, null, null)?.use { cursor ->
                if (!cursor.moveToFirst()) return@use null
                val modified = cursor.positiveLong(DocumentsContract.Document.COLUMN_LAST_MODIFIED)
                    ?: cursor.positiveLong(MediaStore.MediaColumns.DATE_MODIFIED)?.times(1_000L)
                val size = cursor.positiveLong(OpenableColumns.SIZE)
                if (modified == null) null else "${size ?: -1L}\u0000$modified"
            }
        }.getOrNull()
        if (metadata != null) return "$uri\u0000$metadata"

        // Providers may omit dates. Only reuse those entries if a file descriptor
        // exposes a real file and its modification time (not a pipe or stream).
        return resolver.openFileDescriptor(uri, "r")?.use { descriptor ->
            val stat = Os.fstat(descriptor.fileDescriptor)
            if (!OsConstants.S_ISREG(stat.st_mode) || stat.st_size <= 0 || stat.st_mtime <= 0) {
                null
            } else {
                "$uri\u0000${stat.st_size}\u0000${stat.st_mtime}"
            }
        }
    }

    private fun Cursor.positiveLong(column: String): Long? {
        val index = getColumnIndex(column)
        return if (index >= 0 && !isNull(index)) getLong(index).takeIf { it > 0L } else null
    }

    @Suppress("DEPRECATION")
    private fun readAppVersion(): String {
        val info = context.packageManager.getPackageInfo(context.packageName, 0)
        val code = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            info.longVersionCode
        } else {
            info.versionCode.toLong()
        }
        return "${info.versionName}:$code"
    }

    private fun readAnalysis(input: DataInputStream): TrackHapticsAnalysis = with(input) {
        require(readInt() == FORMAT_VERSION)
        val maxHz = readInt()
        require(maxHz in TrackSpectrum.MIN_HZ..TrackSpectrum.MAX_HZ)
        val frameBytes = readInt()
        require(frameBytes in 0..TrackSpectrum.MAX_BYTES && frameBytes % TrackSpectrum.BANDS == 0)
        val frames = ByteArray(frameBytes).also { readFully(it) }
        val pulseCount = readInt()
        require(pulseCount in 0..MAX_PULSES)
        val pulses = List(pulseCount) {
            val timeMs = readLong()
            val durationMs = readLong()
            val intensity = readFiniteFloat()
            val sharpness = readFiniteFloat()
            val attack = readFiniteFloat()
            val decay = readFiniteFloat()
            val texture = HapticTexture.entries[readUnsignedByte()]
            val level = readUnsignedByte()
            val pointCount = readInt()
            require(timeMs >= 0 && durationMs > 0 && level in 1..VibrationPulse.MAX_HAPTIC_LEVEL)
            require(pointCount in 0..MAX_CURVE_POINTS)
            val curve = List(pointCount) {
                HapticCurvePoint(readLong(), readFiniteFloat(), readFiniteFloat())
            }
            VibrationPulse(timeMs, intensity, durationMs, sharpness, attack, decay, texture, level, curve)
        }
        require(read() == -1)
        TrackHapticsAnalysis(pulses, TrackSpectrum(maxHz, frames))
    }

    private fun DataInputStream.readFiniteFloat(): Float = readFloat().also { require(it.isFinite()) }

    private fun writeAnalysis(output: DataOutputStream, value: TrackHapticsAnalysis) = with(output) {
        require(value.pulses.size <= MAX_PULSES)
        writeInt(FORMAT_VERSION)
        writeInt(value.spectrum.maxHz)
        writeInt(value.spectrum.frames.size)
        write(value.spectrum.frames)
        writeInt(value.pulses.size)
        for (pulse in value.pulses) {
            require(pulse.curvePoints.size <= MAX_CURVE_POINTS)
            writeLong(pulse.timeMs)
            writeLong(pulse.durationMs)
            writeFloat(pulse.intensity)
            writeFloat(pulse.sharpness)
            writeFloat(pulse.attackSharpness)
            writeFloat(pulse.decayRatio)
            writeByte(pulse.texture.ordinal)
            writeByte(pulse.level)
            writeInt(pulse.curvePoints.size)
            for (point in pulse.curvePoints) {
                writeLong(point.timeMs)
                writeFloat(point.intensity)
                writeFloat(point.sharpness)
            }
        }
    }

    private companion object {
        const val TAG = "HapticAnalysisCache"
        // Bump when the analyzer or the binary format needs to invalidate same-version results.
        const val FORMAT_VERSION = 1
        const val MAX_ENTRY_BYTES = 8L * 1024 * 1024
        const val MAX_CACHE_BYTES = 64L * 1024 * 1024
        const val MAX_FILES = 64
        const val MAX_PULSES = 100_000
        const val MAX_CURVE_POINTS = 512
    }
}
