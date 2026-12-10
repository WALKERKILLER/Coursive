package io.github.walkerkiller.coursive

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.InputStream
import java.util.UUID
import java.util.concurrent.Executors

/** Short-lived access to documents explicitly selected in the Android picker. */
internal class CanvasMaterialPicker(private val activity: Activity) {
    private val worker = Executors.newSingleThreadExecutor()
    private class Material(val uri: Uri, var stream: InputStream? = null)
    // Only accessed on the worker; file I/O never runs on the platform thread.
    private val selected = mutableMapOf<String, Material>()
    private var picking: MethodChannel.Result? = null

    private var pickingBackup = false
    private var disposed = false

    fun pick(call: MethodCall, result: MethodChannel.Result, backup: Boolean = false) {
        if (picking != null) {
            result.error("busy", "请选择已打开窗口中的文件", null)
            return
        }
        val types = if (backup) {
            listOf("application/zip", "application/x-zip-compressed")
        } else {
            call.argument<List<String>>("extensions").orEmpty()
                .map { MimeTypeMap.getSingleton().getMimeTypeFromExtension(it) ?: "application/octet-stream" }
                .distinct()
        }
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "*/*"
            putExtra(Intent.EXTRA_ALLOW_MULTIPLE, call.argument<Boolean>("multiple") == true)
            if (types.isNotEmpty()) putExtra(Intent.EXTRA_MIME_TYPES, types.toTypedArray())
        }
        picking = result
        pickingBackup = backup
        try {
            activity.startActivityForResult(intent, REQUEST)
        } catch (e: Exception) {
            picking = null
            result.error("picker", e.message, null)
        }
    }

    fun finish(ok: Boolean, data: Intent?) {
        val result = picking ?: return
        picking = null
        val uris = linkedSetOf<Uri>()
        if (ok && data != null) {
            data.data?.let { uris.add(it) }
            data.clipData?.let { clips ->
                for (i in 0 until clips.itemCount) clips.getItemAt(i).uri?.let { uris.add(it) }
            }
        }
        if (pickingBackup) {
            val uri = uris.singleOrNull()
            if (uri == null) { result.success(null); return }
            worker.execute {
                try {
                    val local = stageBackup(activity.cacheDir) {
                        require(uri.scheme == "content") { "无法访问这个文件" }
                        activity.contentResolver.openInputStream(uri) ?: error("无法读取备份")
                    }
                    activity.runOnUiThread {
                        if (disposed) local.delete() else result.success(local.absolutePath)
                    }
                } catch (failure: Exception) {
                    activity.runOnUiThread { if (!disposed) result.error("backup", failure.message, null) }
                }
            }
            return
        }
        worker.execute {
            val materials = mutableMapOf<String, Material>()
            try {
                val rows = uris.map { uri ->
                    require(uri.scheme == "content") { "无法访问这个文件" }
                    var name = uri.lastPathSegment?.substringAfterLast('/') ?: ""
                    var length: Long? = null
                    val cols = arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE)
                    activity.contentResolver.query(uri, cols, null, null, null)?.use { cursor ->
                        if (cursor.moveToFirst()) {
                            val title = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                            val size = cursor.getColumnIndex(OpenableColumns.SIZE)
                            if (title >= 0 && !cursor.isNull(title)) name = cursor.getString(title)
                            if (size >= 0 && !cursor.isNull(size)) length = cursor.getLong(size)
                        }
                    }
                    val id = UUID.randomUUID().toString()
                    materials[id] = Material(uri)
                    mapOf("id" to id, "name" to name, "length" to length)
                }
                selected.putAll(materials)
                result.success(rows)
            } catch (e: Exception) { result.error("picker", e.message, null) }
        }
    }

    fun next(id: String, result: MethodChannel.Result) = worker.execute {
        try {
            val item = selected[id] ?: error("请重新选择文件")
            val input = item.stream ?: activity.contentResolver.openInputStream(item.uri)
                ?.also { item.stream = it } ?: error("无法读取文件")
            val chunk = ByteArray(256 * 1024)
            val count = input.read(chunk)
            when {
                count < 0 -> { release(id); result.success(null) }
                count == chunk.size -> result.success(chunk)
                else -> result.success(chunk.copyOf(count))
            }
        } catch (e: Exception) {
            release(id)
            result.error("read", e.message, null)
        }
    }

    private fun release(id: String) {
        selected.remove(id)?.stream?.let { runCatching { it.close() } }
    }

    fun release(ids: List<String>, result: MethodChannel.Result) = worker.execute {
        ids.forEach(::release)
        result.success(null)
    }

    fun dispose() {
        disposed = true
        picking?.success(if (pickingBackup) null else emptyList<Any>())
        picking = null
        worker.execute { selected.keys.toList().forEach(::release) }
        worker.shutdown()
    }

    companion object { const val REQUEST = 4103 }
}
