package ls.bloomee.musicplayer

import android.content.Context
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/** Accesses SAF files that were saved by older versions of the app. */
class DownloadStorage(context: Context) {
    private val io = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val resolver = context.applicationContext.contentResolver

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "exists" && call.method != "delete") {
            result.notImplemented()
            return
        }
        io.execute {
            try {
                val uri = Uri.parse(requireNotNull(call.argument<String>("uri")))
                require(uri.scheme == "content") { "Expected a document URI" }
                val value: Any? = if (call.method == "exists") {
                    runCatching { resolver.openFileDescriptor(uri, "r")?.use { true } ?: false }
                        .getOrDefault(false)
                } else {
                    check(DocumentsContract.deleteDocument(resolver, uri)) {
                        "Document provider could not delete the file"
                    }
                    null
                }
                main.post { result.success(value) }
            } catch (e: Exception) {
                main.post { result.error("download_storage", e.message, null) }
            }
        }
    }
}
