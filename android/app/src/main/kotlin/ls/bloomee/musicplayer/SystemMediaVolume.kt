package ls.bloomee.musicplayer

import android.content.Context
import android.media.AudioManager
import android.os.Build
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import kotlin.math.roundToInt

internal object SystemMediaVolume {
    fun register(context: Context, messenger: BinaryMessenger) {
        val audio = context.getSystemService(AudioManager::class.java)
        MethodChannel(messenger, "ls.bloomee/system_media_volume").setMethodCallHandler { call, result ->
            val target = when (call.method) {
                "get" -> null
                "set" -> (call.arguments as? Number)?.toDouble()?.takeIf { it.isFinite() }
                    ?: return@setMethodCallHandler result.error("invalid_volume", "Expected a finite level", null)
                else -> return@setMethodCallHandler result.notImplemented()
            }
            val level = try {
                audio?.let { mediaLevel(it, target) }
            } catch (_: SecurityException) {
                // Do not bypass a system policy that blocks a volume change.
                null
            }
            result.success(level)
        }
    }

    private fun mediaLevel(audio: AudioManager, target: Double?): Double? {
        val stream = AudioManager.STREAM_MUSIC
        if (audio.isVolumeFixed) return null
        val min = if (Build.VERSION.SDK_INT >= 28) audio.getStreamMinVolume(stream) else 0
        val steps = audio.getStreamMaxVolume(stream) - min
        if (steps <= 0) return null
        if (target != null) {
            val requested = min + (target.coerceIn(0.0, 1.0) * steps).roundToInt()
            if (requested != audio.getStreamVolume(stream)) {
                audio.setStreamVolume(stream, requested, 0)
            }
        }
        return (audio.getStreamVolume(stream) - min).toDouble().div(steps).coerceIn(0.0, 1.0)
    }
}
