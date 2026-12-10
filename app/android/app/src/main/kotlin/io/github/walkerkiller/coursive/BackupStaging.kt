package io.github.walkerkiller.coursive

import java.io.File
import java.io.InputStream

/** Transfer a picked backup to Flutter after the complete stream is on disk. */
internal fun stageBackup(cache: File, open: () -> InputStream): File {
    val file = File.createTempFile("coursive-restore-", ".zip", cache)
    var complete = false
    try {
        open().use { input -> file.outputStream().use { out -> input.copyTo(out, 64 * 1024) } }
        complete = true
        return file
    } finally {
        if (!complete) file.delete()
    }
}
