package ls.bloomee.musicplayer

import android.content.Context
import android.net.Uri
import android.os.Build
import android.os.CancellationSignal
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.os.Process
import android.os.SystemClock
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document
import android.provider.MediaStore
import io.flutter.FlutterInjector
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors

internal object StemLocalSource {
    private val jobs = ConcurrentHashMap<String, CancellationSignal>()
    private val copyIo = Executors.newSingleThreadExecutor()
    private val inspectIo = Executors.newSingleThreadExecutor()
    private val cancelIo = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    fun register(context: Context, messenger: BinaryMessenger) {
        val channel = MethodChannel(messenger, "ls.bloomee/stem_source")
        channel.setMethodCallHandler { call, result ->
            val uri = call.argument<String>("uri")?.let(Uri::parse)
            val job = call.argument<String>("jobId")
            when (call.method) {
                "inspect" -> inspectIo.execute {
                    runCatching { uri?.let { inspect(context, it) } }
                        .onSuccess { result.success(it) }
                        .onFailure { result.error("source", it.message, null) }
                }
                "copy", "copyModel" -> {
                    val target = call.argument<String>("target")
                    val bytes = call.argument<Number>("bytes")?.toLong()
                    val asset = call.argument<String>("asset")
                    val model = call.method == "copyModel"
                    val signal = CancellationSignal()
                    if (job == null || !job.matches(Regex("[0-9a-f]{32}")) ||
                        (if (model) asset != modelAsset else uri == null) ||
                        target == null || bytes == null || bytes <= 0 || jobs.putIfAbsent(job, signal) != null) {
                        result.error("source", "Invalid or duplicate stem copy request", null)
                    } else copyIo.execute {
                        Process.setThreadPriority(Process.THREAD_PRIORITY_BACKGROUND)
                        try {
                            if (model) {
                                copyModel(context, job, target, bytes, signal)
                            } else {
                                copy(context, checkNotNull(uri), job, target, bytes, signal) { done ->
                                    main.post { channel.invokeMethod("copyProgress", mapOf(
                                        "jobId" to job, "bytes" to done, "total" to bytes,
                                    )) }
                                }
                            }
                            result.success(null)
                        } catch (error: Exception) {
                            val code = when (error) {
                                is SourceChanged -> "changed"
                                is InsufficientSpace -> "storage"
                                else -> "source"
                            }
                            result.error(code, error.message, null)
                        } finally {
                            jobs.remove(job, signal)
                        }
                    }
                }
                "cancelCopy" -> {
                    // CancellationSignal can call into the provider; avoid blocking the UI.
                    if (job != null) interrupt(job)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    fun interrupt(id: String) {
        val signal = jobs[id] ?: return
        cancelIo.execute { signal.cancel() }
    }

    private fun inspect(context: Context, uri: Uri): Map<String, Any>? {
        if (uri.scheme != "content" || uri.encodedQuery != null || uri.encodedFragment != null) return null
        val resolver = context.contentResolver
        if (uri.authority == MediaStore.AUTHORITY) {
            val path = uri.pathSegments
            if (path.size != 4 || path[1] != "audio" || path[2] != "media" ||
                path[3].toLongOrNull() == null) return null
            val columns = mutableListOf("_size", "date_modified", "mime_type")
            if (Build.VERSION.SDK_INT >= 29) columns += "is_pending"
            if (Build.VERSION.SDK_INT >= 30) {
                columns += listOf("is_trashed", "generation_modified", "volume_name")
            }
            return resolver.query(uri, columns.toTypedArray(), null, null, null)?.use {
                if (!it.moveToFirst() || !isAudio(it.getString(2))) return@use null
                if (Build.VERSION.SDK_INT >= 29 && it.getInt(3) != 0) return@use null
                if (Build.VERSION.SDK_INT >= 30 && it.getInt(4) != 0) return@use null
                val version = if (Build.VERSION.SDK_INT >= 30) {
                    val store = runCatching { MediaStore.getVersion(context, it.getString(6)) }.getOrNull()
                    "$store:${it.getString(6)}:${it.getLong(5)}"
                } else "legacy"
                val bytes = it.getLong(0)
                if (bytes <= 0) null else mapOf("bytes" to bytes, "version" to "$version:${it.getLong(1)}:$bytes")
            }
        }

        // Only these OS document providers are known to address local storage.
        if (uri.authority !in setOf("com.android.externalstorage.documents", "com.android.providers.media.documents") ||
            !DocumentsContract.isDocumentUri(context, uri) || !isAudio(resolver.getType(uri))) return null
        return resolver.query(uri, arrayOf(Document.COLUMN_SIZE, Document.COLUMN_LAST_MODIFIED, Document.COLUMN_FLAGS),
            null, null, null)?.use {
            if (!it.moveToFirst() || (it.getInt(2) and Document.FLAG_VIRTUAL_DOCUMENT) != 0) return@use null
            val bytes = it.getLong(0)
            if (bytes <= 0) null else mapOf("bytes" to bytes, "version" to "${it.getLong(1)}:$bytes")
        }
    }

    private fun isAudio(mime: String?) = mime?.startsWith("audio/") == true || mime == "application/ogg"

    private const val modelAsset = "assets/models/mdx/UVR-MDX-NET-Inst_HQ_4.onnx"

    private fun copyModel(context: Context, job: String, path: String, bytes: Long,
                          signal: CancellationSignal) {
        val jobDir = File(context.filesDir, "stem_store/v1/.work/$job").canonicalFile
        val dest = File(path).canonicalFile
        require(bytes == 59074342L && dest.parentFile == jobDir && dest.name == "model.onnx" && !dest.exists())
        if (jobDir.usableSpace < bytes + 32L * 1024 * 1024) throw InsufficientSpace()
        val key = FlutterInjector.instance().flutterLoader().getLookupKeyForAsset(modelAsset)
        try {
            context.assets.open(key).use { input ->
                dest.outputStream().use { output ->
                    val buffer = ByteArray(256 * 1024)
                    var count = 0L
                    while (true) {
                        signal.throwIfCanceled()
                        val n = input.read(buffer)
                        if (n < 0) break
                        count += n
                        if (count > bytes) throw IOException("Unexpected embedded model size")
                        output.write(buffer, 0, n)
                    }
                    check(count == bytes) { "Incomplete embedded model" }
                    output.fd.sync()
                }
            }
        } catch (error: Exception) {
            dest.delete()
            throw error
        }
    }

    private fun copy(context: Context, uri: Uri, job: String, path: String, bytes: Long,
                     signal: CancellationSignal, progress: (Long) -> Unit) {
        val before = inspect(context, uri) ?: throw IOException("Not a local audio document")
        if (before["bytes"] != bytes) throw SourceChanged()
        val jobDir = File(context.filesDir, "stem_store/v1/.work/$job").canonicalFile
        val destination = File(path).canonicalFile
        require(destination.parentFile == jobDir && destination.name == "source.audio" && !destination.exists())
        if (jobDir.usableSpace < bytes + 32L * 1024 * 1024) throw InsufficientSpace()

        try {
            val descriptor = context.contentResolver.openFileDescriptor(uri, "r", signal)
                ?: throw IOException("Unable to open registered audio")
            ParcelFileDescriptor.AutoCloseInputStream(descriptor).use { input ->
                destination.outputStream().use { output ->
                    val buffer = ByteArray(128 * 1024)
                    var count = 0L
                    var last = 0L
                    while (true) {
                        signal.throwIfCanceled()
                        val read = input.read(buffer)
                        if (read < 0) break
                        count += read
                        if (count > bytes) throw SourceChanged()
                        output.write(buffer, 0, read)
                        val now = SystemClock.elapsedRealtime()
                        if (now - last >= 200 || count == bytes) {
                            last = now
                            progress(count)
                        }
                    }
                    if (count != bytes || inspect(context, uri) != before) throw SourceChanged()
                    signal.throwIfCanceled()
                    output.fd.sync()
                }
            }
        } catch (error: Exception) {
            destination.delete()
            if (error is IOException && jobDir.usableSpace < 1024 * 1024) throw InsufficientSpace()
            throw error
        }
    }

    private class SourceChanged : IOException("Audio changed while being copied")
    private class InsufficientSpace : IOException("Not enough private storage for the audio copy")
}
