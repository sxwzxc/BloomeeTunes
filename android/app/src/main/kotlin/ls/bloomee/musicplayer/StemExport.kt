package ls.bloomee.musicplayer

import android.app.Activity
import android.content.Intent
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

internal class StemExport(private val activity: Activity) {
    private data class Export(val source: File, val result: MethodChannel.Result)

    private var pending: Export? = null
    private var writing = false

    fun register(messenger: BinaryMessenger) {
        MethodChannel(messenger, "ls.bloomee/stem_export").setMethodCallHandler(::handle)
    }

    @Suppress("DEPRECATION")
    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "save" && call.method != "saveEffect") {
            result.notImplemented()
            return
        }
        if (pending != null || writing) {
            result.error("stem_export_busy", null, null)
            return
        }
        try {
            val source = File(requireNotNull(call.argument<String>("path"))).canonicalFile
            val name = requireNotNull(call.argument<String>("name"))
            require(source.isFile && '/' !in name && '\\' !in name)
            val mime = if (call.method == "saveEffect") {
                val stage = requireNotNull(source.parentFile)
                require(stage.parentFile == activity.cacheDir.canonicalFile &&
                    stage.name.startsWith("bloomee_effect_export_") &&
                    name == source.name && name.endsWith(".wav"))
                "audio/wav"
            } else {
                val root = File(activity.filesDir, "stem_store/v1").canonicalFile
                val relative = source.relativeToOrNull(root)?.invariantSeparatorsPath.orEmpty()
                require(stemPath.matches(relative) && name.endsWith(".flac"))
                "audio/flac"
            }
            val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = mime
                putExtra(Intent.EXTRA_TITLE, name)
            }
            pending = Export(source, result)
            activity.startActivityForResult(intent, requestCode)
        } catch (error: Exception) {
            pending = null
            result.error("stem_export_failed", error.message, null)
        }
    }

    fun onActivityResult(code: Int, resultCode: Int, data: Intent?): Boolean {
        if (code != requestCode) return false
        val export = pending ?: return false
        pending = null
        if (resultCode != Activity.RESULT_OK) {
            export.result.success(false)
            return true
        }
        val target = data?.data
        if (target == null || target.scheme != "content") {
            export.result.error("stem_export_failed", "No writable document", null)
            return true
        }
        val resolver = activity.contentResolver
        writing = true
        io.execute {
            val saved = runCatching {
                val copied = export.source.inputStream().use { input ->
                    checkNotNull(resolver.openOutputStream(target, "w")).use { output ->
                        input.copyTo(output, 128 * 1024)
                    }
                }
                check(copied > 0L && copied == export.source.length()) { "Incomplete audio export" }
            }
            activity.runOnUiThread {
                writing = false
                saved.onSuccess { export.result.success(true) }
                    .onFailure { export.result.error("stem_export_failed", it.message, null) }
            }
        }
        return true
    }

    private companion object {
        const val requestCode = 0x42E3
        val stemPath = Regex("[0-9a-f]{64}/objects/[0-9a-f]{32}/(vocals|instrumental)\\.flac")
        val io = Executors.newSingleThreadExecutor()
    }
}
