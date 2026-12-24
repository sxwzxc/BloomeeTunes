package ls.bloomee.musicplayer

import android.content.ContentResolver
import android.content.Context
import android.net.Uri
import android.os.Environment
import android.provider.BaseColumns
import android.provider.DocumentsContract
import android.provider.MediaStore
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.InputStream

internal object LocalMusicPaths {
    private const val EXTERNAL_STORAGE = "com.android.externalstorage.documents"

    @Suppress("DEPRECATION")
    fun folderPath(context: Context, tree: Uri): File? {
        if (tree.authority != EXTERNAL_STORAGE || !DocumentsContract.isTreeUri(tree)) return null
        val id = DocumentsContract.getTreeDocumentId(tree).split(':', limit = 2)
        if (id.size != 2) return null
        val root = if (id[0] == "primary") Environment.getExternalStorageDirectory() else {
            context.getExternalFilesDirs(null).filterNotNull()
                .map { File(it.absolutePath.substringBefore("/Android/data/")) }
                .firstOrNull { it.name.equals(id[0], ignoreCase = true) } ?: return null
        }
        val base = root.canonicalFile.toPath()
        val path = File(root, id[1]).canonicalFile
        return path.takeIf { it.toPath().startsWith(base) }
    }

    fun readCompanion(context: Context, id: String, artwork: Boolean, lyricFormat: String = "lrc"): ByteArray? {
        if (!artwork && lyricFormat !in listOf("ttml", "lrc")) return null
        val resolver = context.contentResolver
        val audio = indexedPaths(resolver, listOf(id))[id]?.let(::File) ?: return null
        val directory = audio.parentFile ?: return null
        val limit = if (artwork) 16 * 1024 * 1024 else 1024 * 1024
        fun matches(name: String): Boolean {
            val entry = File(name)
            return if (artwork) {
                entry.nameWithoutExtension.lowercase() in listOf("cover", "folder", "front", "album") &&
                    entry.extension.lowercase() in listOf("jpg", "jpeg", "png", "webp")
            } else entry.nameWithoutExtension == audio.nameWithoutExtension && entry.extension.equals(lyricFormat, true)
        }

        val files = runCatching { directory.listFiles { file -> matches(file.name) } }.getOrNull()
        for (file in files.orEmpty().sortedBy { it.name }) {
            if (!file.isFile || file.length() !in 1L..limit.toLong() ||
                runCatching { file.canonicalFile.parentFile != directory.canonicalFile }.getOrDefault(true)) continue
            runCatching { file.inputStream().use { readBounded(it, limit) } }.getOrNull()?.let { return it }
        }

        // Non-media files on scoped storage need a separate, user-selected tree grant.
        for (grant in resolver.persistedUriPermissions.filter { it.isReadPermission }) {
            val result = runCatching {
                val root = folderPath(context, grant.uri)?.toPath() ?: return@runCatching null
                val parent = directory.toPath()
                if (!parent.startsWith(root)) return@runCatching null
                val treeId = DocumentsContract.getTreeDocumentId(grant.uri)
                val suffix = root.relativize(parent).toString()
                val parentId = when {
                    suffix.isEmpty() -> treeId
                    treeId.endsWith(":") -> treeId + suffix
                    else -> "$treeId/$suffix"
                }
                val children = DocumentsContract.buildChildDocumentsUriUsingTree(grant.uri, parentId)
                val docId = DocumentsContract.Document.COLUMN_DOCUMENT_ID
                val name = DocumentsContract.Document.COLUMN_DISPLAY_NAME
                val mime = DocumentsContract.Document.COLUMN_MIME_TYPE
                resolver.query(children, arrayOf(docId, name, mime), null, null, "$name ASC")?.use { entries ->
                    while (entries.moveToNext()) {
                        if (entries.getString(2) == DocumentsContract.Document.MIME_TYPE_DIR ||
                            !matches(entries.getString(1) ?: continue)) continue
                        val uri = DocumentsContract.buildDocumentUriUsingTree(grant.uri, entries.getString(0))
                        resolver.openInputStream(uri)?.use { readBounded(it, limit) }
                            ?.let { return@runCatching it }
                    }
                }
                null
            }.getOrNull()
            if (result != null) return result
        }
        return null
    }

    private fun readBounded(input: InputStream, limit: Int): ByteArray? {
        val output = ByteArrayOutputStream()
        val buffer = ByteArray(8192)
        while (true) {
            val count = input.read(buffer, 0, minOf(buffer.size, limit + 1 - output.size()))
            if (count <= 0) break
            output.write(buffer, 0, count)
            if (output.size() > limit) return null
        }
        return output.takeIf { it.size() > 0 }?.toByteArray()
    }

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
