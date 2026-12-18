package io.github.walkerkiller.coursive

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.util.UUID
import kotlin.concurrent.thread

/** An ephemeral read grant, independent of persistent sync-folder grants. */
class LegacyTreeBridge(private val activity: Activity) {
    private val resolver = activity.contentResolver
    private val imports = File(activity.filesDir, "legacy-imports")
    private var pending: MethodChannel.Result? = null

    fun pickLegacyLibrary(result: MethodChannel.Result) {
        if (pending != null) return result.error("busy", "Import already in progress", null)
        pending = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE)
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        try {
            activity.startActivityForResult(intent, REQUEST)
        } catch (e: Exception) {
            pending = null
            result.error("legacy", e.message, null)
        }
    }

    fun finish(tree: Uri?) {
        val result = pending ?: return
        if (tree == null) {
            pending = null
            return result.success(null)
        }
        thread(name = "legacy-tree-import") {
            val shadow = File(imports, UUID.randomUUID().toString())
            val copied = runCatching {
                require(tree.scheme == "content" && DocumentsContract.isTreeUri(tree))
                check(shadow.mkdirs())
                stream(tree, DocumentsContract.getTreeDocumentId(tree), shadow, mutableSetOf(), 0)
                shadow.absolutePath
            }
            if (copied.isFailure) shadow.deleteRecursively()
            activity.runOnUiThread {
                pending = null
                copied.fold({ result.success(it) }, { result.error("legacy", it.message, null) })
            }
        }
    }

    private fun stream(tree: Uri, id: String, dest: File, seen: MutableSet<String>, depth: Int) {
        require(depth < 128 && seen.add(id)) { "Invalid document tree" }
        val children = DocumentsContract.buildChildDocumentsUriUsingTree(tree, id)
        val fields = arrayOf(Document.COLUMN_DOCUMENT_ID, Document.COLUMN_DISPLAY_NAME,
            Document.COLUMN_MIME_TYPE, Document.COLUMN_SIZE)
        val cursor = resolver.query(children, fields, null, null, null)
            ?: throw IOException("Cannot read directory")
        cursor.use {
            while (it.moveToNext()) {
                val child = it.getString(0)
                val name = it.getString(1)
                require(name.isNotEmpty() && name != "." && name != ".." &&
                    '/' !in name && '\\' !in name && '\u0000' !in name)
                val output = File(dest, name)
                if (it.getString(2) == Document.MIME_TYPE_DIR) {
                    check(output.mkdir())
                    stream(tree, child, output, seen, depth + 1)
                } else {
                    val size = if (it.isNull(3)) -1 else it.getLong(3)
                    require(size < 0 || dest.usableSpace > size)
                    check(output.createNewFile())
                    val input = resolver.openInputStream(DocumentsContract.buildDocumentUriUsingTree(tree, child))
                        ?: throw IOException("Cannot read document")
                    val written = input.use { source ->
                        output.outputStream().use { sink -> source.copyTo(sink, 256 * 1024) }
                    }
                    require(size < 0 || written == size) { "Incomplete document" }
                }
            }
            check(!it.extras.getBoolean(DocumentsContract.EXTRA_LOADING, false))
        }
    }

    fun release(path: String?, result: MethodChannel.Result) {
        val dir = path?.let { File(it) }
        if (dir == null || dir.parentFile != imports ||
            runCatching { UUID.fromString(dir.name).toString() }.getOrNull() != dir.name) {
            return result.error("legacy", "Invalid staging path", null)
        }
        thread(name = "legacy-tree-cleanup") {
            val removed = dir.deleteRecursively()
            activity.runOnUiThread { result.success(removed) }
        }
    }

    companion object { const val REQUEST = 4131 }
}
