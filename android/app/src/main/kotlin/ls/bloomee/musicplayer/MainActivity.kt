package ls.bloomee.musicplayer

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.view.WindowInsets
import android.view.WindowInsetsController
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
    private val musicFolderRequest = 46317
    private var musicFolderResult: MethodChannel.Result? = null
    private val downloadStorage by lazy { DownloadStorage(this) }
    private val stemExport by lazy { StemExport(this) }
    private val stemBenchmark by lazy { StemForegroundBenchmark(applicationContext) }
    private val io = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var channel: MethodChannel? = null
    private var stemDisplay: MethodChannel? = null
    private var stageDisplay: MethodChannel? = null
    private var previousBarsBehavior: Int? = null
    private var restoreBars = 0
    private val errors = ConcurrentLinkedQueue<String>()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "ls.bloomee/download_storage")
            .setMethodCallHandler(downloadStorage::handle)
        val musicHaptics = MusicHapticsController.getInstance(applicationContext)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "ls.bloomee/music_haptics")
            .setMethodCallHandler(musicHaptics::handle)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        SystemMediaVolume.register(applicationContext, messenger)
        StemLocalSource.register(applicationContext, messenger)
        stemExport.register(messenger)
        StemProcessingService.register(applicationContext, messenger)
        stemBenchmark.register(messenger)
        stageDisplay = MethodChannel(messenger, "ls.bloomee/visualizer").apply {
            setMethodCallHandler { call, result ->
                if (call.method == "fullscreen") {
                    result.success(setStageFullscreen(call.arguments == true))
                } else {
                    result.notImplemented()
                }
            }
        }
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
            val response = runCatching {
                when (call.method) {
                    "indexedPaths" -> LocalMusicPaths.indexedPaths(contentResolver,
                        call.argument<List<String>>("ids").orEmpty())
                    "readSidecarLyrics", "readAlbumArtwork" -> LocalMusicPaths.readCompanion(applicationContext,
                        requireNotNull(call.argument<String>("id")), artwork = call.method == "readAlbumArtwork",
                        lyricFormat = call.argument<String>("format") ?: "lrc")
                    "releaseFolder" -> {
                        val path = requireNotNull(call.argument<String>("path"))
                        contentResolver.persistedUriPermissions.filter { it.isReadPermission }.forEach { grant ->
                            if (LocalMusicPaths.folderPath(this, grant.uri)?.path == path) {
                                contentResolver.releasePersistableUriPermission(grant.uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            }
                        }
                        null
                    }
                    else -> return@setMethodCallHandler result.notImplemented()
                }
            }
            response.onSuccess { result.success(it) }.onFailure { result.error("audio_index", it.message, null) }
        }
        MethodChannel(messenger, "ls.bloomee/local_music_folders").setMethodCallHandler { call, result ->
            if (call.method == "pick") pickMusicFolder(result) else result.notImplemented()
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
        stageDisplay?.setMethodCallHandler(null)
        stageDisplay = null
        setStageFullscreen(false)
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

    private fun setStageFullscreen(enabled: Boolean): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return false
        val controller = window.insetsController ?: return false
        if (enabled) {
            if (previousBarsBehavior == null) {
                previousBarsBehavior = controller.systemBarsBehavior
                val insets = window.decorView.rootWindowInsets
                restoreBars = 0
                for (type in intArrayOf(WindowInsets.Type.statusBars(), WindowInsets.Type.navigationBars())) {
                    if (insets?.isVisible(type) != false) restoreBars = restoreBars or type
                }
            }
            controller.systemBarsBehavior = WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
            controller.hide(WindowInsets.Type.statusBars() or WindowInsets.Type.navigationBars())
        } else {
            val previous = previousBarsBehavior ?: return true
            controller.systemBarsBehavior = previous
            if (restoreBars != 0) controller.show(restoreBars)
            previousBarsBehavior = null
        }
        return true
    }

    private fun setStemScreenAwake(enabled: Boolean) {
        val flag = WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
        window.setFlags(if (enabled) flag else 0, flag)
    }

    @Suppress("DEPRECATION", "OVERRIDE_DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == musicFolderRequest) {
            val result = musicFolderResult ?: return
            musicFolderResult = null
            val tree = data?.data
            if (resultCode != Activity.RESULT_OK || tree == null) {
                result.success(null)
                return
            }
            runCatching {
                val folder = checkNotNull(LocalMusicPaths.folderPath(this, tree)) { "Choose a folder on local storage" }
                contentResolver.takePersistableUriPermission(tree, Intent.FLAG_GRANT_READ_URI_PERMISSION)
                folder.path
            }.onSuccess { result.success(it) }.onFailure { result.error("music_folder", it.message, null) }
            return
        }
        if (!stemExport.onActivityResult(requestCode, resultCode, data)) {
            super.onActivityResult(requestCode, resultCode, data)
        }
    }

    @Suppress("DEPRECATION")
    private fun pickMusicFolder(result: MethodChannel.Result) {
        if (musicFolderResult != null) {
            result.error("music_folder_busy", "Folder picker is already open", null)
            return
        }
        musicFolderResult = result
        val picker = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).addFlags(
            Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION,
        )
        runCatching { startActivityForResult(picker, musicFolderRequest) }.onFailure {
            musicFolderResult = null
            result.error("music_folder", it.message, null)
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
