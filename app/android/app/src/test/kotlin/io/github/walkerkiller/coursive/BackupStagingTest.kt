package io.github.walkerkiller.coursive

import java.io.IOException
import java.io.InputStream
import java.nio.file.Files
import org.junit.Assert.*
import org.junit.Test

class BackupStagingTest {
    @Test fun largeBackupUsesBoundedReadsAndUniqueFiles() {
        val dir = Files.createTempDirectory("backup-staging").toFile()
        val length = 112 * 1024 * 1024
        var left = length
        var closed = false
        try {
            val staged = stageBackup(dir) {
                object : InputStream() {
                    override fun read(): Int = error("expected buffered read")
                    override fun read(bytes: ByteArray, offset: Int, len: Int): Int {
                        check(bytes.size <= 64 * 1024 && len <= bytes.size)
                        if (left == 0) return -1
                        return minOf(left, len).also { left -= it }
                    }
                    override fun close() { closed = true }
                }
            }
            assertTrue(closed)
            assertEquals(length.toLong(), staged.length())
            val next = stageBackup(dir) { byteArrayOf(1, 2, 3).inputStream() }
            assertNotEquals(next, staged)
            assertArrayEquals(byteArrayOf(1, 2, 3), next.readBytes())
        } finally { dir.deleteRecursively() }
    }

    @Test fun streamAndOpenFailuresRemovePartialFiles() {
        val dir = Files.createTempDirectory("backup-staging").toFile()
        try {
            assertThrows(SecurityException::class.java) {
                stageBackup(dir) { throw SecurityException("fixture denied") }
            }
            assertThrows(IOException::class.java) {
                stageBackup(dir) {
                    object : InputStream() {
                        override fun read(): Int = throw IOException("fixture interrupted")
                    }
                }
            }
            assertTrue(dir.listFiles()!!.isEmpty())
        } finally { dir.deleteRecursively() }
    }
}
