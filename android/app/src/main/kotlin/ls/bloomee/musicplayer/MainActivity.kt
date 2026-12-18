package ls.bloomee.musicplayer

import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.view.WindowManager
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import ls.bloomee.musicplayer.haptics.MusicHapticsController
import java.io.File
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.ConcurrentLinkedQueue

/** Consume document URIs while their grants are valid; Flutter receives private files. */
class MainActivity : AudioServiceActivity() {
    private val downloadStorage by lazy { DownloadStorage(this) }
    private val stemExport by lazy { StemExport(this) }
    private val stemBenchmark by lazy { StemForegroundBenchmark(applicationContext) }
    private val io = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var channel: MethodChannel? = null
    private var stemDisplay: MethodChannel? = null
    private val errors = ConcurrentLinkedQueue<String>()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "ls.bloomee/download_storage")
            .setMethodCallHandler(downloadStorage::handle)
        val musicHaptics = MusicHapticsController.getInstance(applicationContext)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "ls.bloomee/music_haptics")
            .setMethodCallHandler(musicHaptics::handle)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        StemLocalSource.register(applicationContext, messenger)
        stemExport.register(messenger)
        StemProcessingService.register(applicationContext, messenger)
        stemBenchmark.register(messenger)
        stemDisplay = MethodChannel(messenger, "ls.bloomee/stem_display").apply {
            setMethodCallHandler { call, result ->
                if (call.method == "setAwake") {
                    setStemScreenAwake(call.arguments == true)
                    result.success(null)
                } else {
                    result.notImplemented()
                }
            }
        }
        MethodChannel(
            messenger,
            "ls.bloomee/local_music",
            StandardMethodCodec.INSTANCE,
            messenger.makeBackgroundTaskQueue(),
        ).setMethodCallHandler { call, result ->
            if (call.method == "indexedPaths") {
                val ids = call.argument<List<String>>("ids").orEmpty()
                runCatching { LocalMusicPaths.indexedPaths(contentResolver, ids) }
                    .onSuccess { result.success(it) }
                    .onFailure { result.error("audio_index", it.message, null) }
            } else {
                result.notImplemented()
            }
        }
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "ls.bloomee/imports")
        channel!!.setMethodCallHandler { call, result ->
            when (call.method) {
                "errors" -> {
                    val messages = mutableListOf<String>()
                    while (true) { messages.add(errors.poll() ?: break) }
                    result.success(messages)
                }
                "pending" -> {
                    val pending = cacheDir.listFiles()?.filter {
                        it.isDirectory && it.name.startsWith("bloomee_import_") && File(it, ".pending").exists()
                    }?.sortedBy { it.lastModified() }?.mapNotNull { dir ->
                        dir.listFiles()?.firstOrNull { it.name != ".pending" }?.absolutePath
                    } ?: emptyList<String>()
                    result.success(pending)
                }
                "acknowledge" -> {
                    val path = call.argument<String>("path")
                    if (path != null) {
                        val parent = File(path).canonicalFile.parentFile
                        if (parent?.parentFile == cacheDir.canonicalFile && parent.name.startsWith("bloomee_import_")) {
                            File(parent, ".pending").delete()
                        }
                    }
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        receive(intent)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        stemBenchmark.detach()
        stemDisplay?.setMethodCallHandler(null)
        stemDisplay = null
        setStemScreenAwake(false)
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onStart() {
        super.onStart()
        stemBenchmark.setVisible(true)
    }

    override fun onStop() {
        stemBenchmark.setVisible(false)
        super.onStop()
    }

    private fun setStemScreenAwake(enabled: Boolean) {
        val flag = WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
        window.setFlags(if (enabled) flag else 0, flag)
    }

    @Suppress("DEPRECATION", "OVERRIDE_DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (!stemExport.onActivityResult(requestCode, resultCode, data)) {
            super.onActivityResult(requestCode, resultCode, data)
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        receive(intent)
    }


    @Suppress("DEPRECATION")
    private fun receive(intent: Intent?) {
        if (intent == null) return
        if (intent.getBooleanExtra("ls.bloomee.imports.received", false)) return
        intent.putExtra("ls.bloomee.imports.received", true)
        val uris: List<Uri> = when (intent.action) {
            Intent.ACTION_VIEW -> listOfNotNull(intent.data)
            Intent.ACTION_SEND -> listOfNotNull(intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM))
            Intent.ACTION_SEND_MULTIPLE -> intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM) ?: emptyList()
            else -> emptyList()
        }
        for (uri in uris) {
            if (uri.scheme != "content" && uri.scheme != "file") continue
            io.execute {
                val dir = File(cacheDir, "bloomee_import_${UUID.randomUUID()}")
                try {
                    dir.mkdirs()
                    val displayName = runCatching {
                        contentResolver.query(uri, arrayOf(android.provider.OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
                            if (it.moveToFirst()) it.getString(0) else null
                        }
                    }.getOrNull() ?: uri.lastPathSegment ?: "document.json"
                    val safe = displayName.substringAfterLast('/').replace(Regex("[<>:\"/\\\\|?*\\p{Cntrl}]"), "_")
                    val file = File(dir, if (safe.isBlank() || safe == "." || safe == "..") "document.json" else safe)
                    contentResolver.openInputStream(uri)?.use { input ->
                        file.outputStream().use { output ->
                            val buffer = ByteArray(64 * 1024)
                            var total = 0L
                            while (true) {
                                val read = input.read(buffer)
                                if (read < 0) break
                                total += read
                                require(total <= 256L * 1024 * 1024) { "Document exceeds 256 MB" }
                                output.write(buffer, 0, read)
                            }
                            output.fd.sync()
                        }
                    } ?: error("Document provider did not supply a readable stream")
                    File(dir, ".pending").outputStream().use {
                        it.write(byteArrayOf(49))
                        it.fd.sync()
                    }
                    main.post { channel?.invokeMethod("available", null) }
                } catch (error: Exception) {
                    dir.deleteRecursively()
                    errors.add(error.message ?: "Could not read document")
                    main.post { channel?.invokeMethod("available", null) }
                }
            }
        }
    }
}
