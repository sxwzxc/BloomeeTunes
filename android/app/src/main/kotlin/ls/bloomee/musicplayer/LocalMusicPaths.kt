package ls.bloomee.musicplayer

import android.content.ContentResolver
import android.provider.BaseColumns
import android.provider.MediaStore
import java.io.File

internal object LocalMusicPaths {
    @Suppress("DEPRECATION")
    fun indexedPaths(resolver: ContentResolver, ids: List<String>): Map<String, String> {
        if (ids.isEmpty()) return emptyMap()
        val id = BaseColumns._ID
        val data = MediaStore.MediaColumns.DATA
        val placeholders = ids.joinToString(",") { "?" }
        val paths = mutableMapOf<String, String>()
        // Resolve original paths for folder rules, not photo_manager's cache copies.
        val cursor = checkNotNull(resolver.query(
            MediaStore.Audio.Media.EXTERNAL_CONTENT_URI,
            arrayOf(id, data),
            "$id IN ($placeholders)",
            ids.toTypedArray(),
            null,
        )) { "Cannot read the system audio index" }
        cursor.use {
            while (it.moveToNext()) {
                val path = it.getString(1) ?: continue
                val file = File(path)
                if (file.isAbsolute) {
                    paths[it.getString(0)] = runCatching { file.canonicalPath }.getOrDefault(path)
                }
            }
        }
        return paths
    }
}
