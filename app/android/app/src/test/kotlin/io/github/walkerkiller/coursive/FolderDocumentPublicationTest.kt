package io.github.walkerkiller.coursive

import java.io.IOException
import org.junit.Assert.*
import org.junit.Test

class FolderDocumentPublicationTest {
    private class Documents {
        val names = linkedMapOf("old" to "abc.json", "new" to "upload.tmp")
        var failBackup = false
        var failPublish = false
        var failRestore = false
        var failCleanup = false
        fun rename(id: String, name: String): String {
            if (name.endsWith(".previous") && failBackup) throw IOException("provider refused backup")
            if (name == "abc.json" && (id == "new" && failPublish || id == "old" && failRestore)) {
                throw IOException("provider refused rename")
            }
            check(id in names)
            check(name !in names.values)
            names[id] = name
            return id
        }
        fun delete(id: String) {
            if (id == "old" && failCleanup) throw IOException("provider refused cleanup")
            names.remove(id)
        }
        fun publish() = publishFolderDocument("new", "old", "abc.json", "abc.json.previous", ::rename, ::delete)
    }

    /** A provider that renames onto a numbered sibling when the name is taken. */
    private class Suffixing(vararg entries: Pair<String, String>) {
        val names = linkedMapOf(*entries)
        fun rename(id: String, name: String): String {
            var target = name
            var n = 1
            while (names.any { it.key != id && it.value == target }) target = "$name (${n++})"
            names[id] = target
            return id
        }
    }

    @Test fun restartRecoversLatestCompleteManifestOnce() {
        val files = linkedMapOf("abc.json.previous-9" to "old", "abc.json.previous-10" to "latest",
            "abc.json.previous-invalid" to "foreign", "abc.json.20.tmp" to "partial")
        var renames = 0
        repeat(2) {
            assertEquals("latest", recoverFolderDocument(files, "abc.json") { id, name ->
                renames++
                files[name] = id
                id
            })
        }
        assertEquals(1, renames)
    }

    @Test fun publicationVerifiesTheProviderKeptTheName() {
        val docs = Suffixing("old" to "abc.json", "new" to "upload.tmp")
        publishFolderDocument("new", "old", "abc.json", "abc.json.previous", docs::rename,
            { docs.names.remove(it) }, { docs.names.getValue(it) })
        assertEquals(mapOf("new" to "abc.json"), docs.names)
    }

    @Test fun rivalWriterFailsPublicationAndBackupStaysRecoverable() {
        val docs = Suffixing("old" to "abc.json", "new" to "upload.tmp")
        val error = assertThrows(IOException::class.java) {
            publishFolderDocument("new", "old", "abc.json", "abc.json.previous", { id, name ->
                docs.rename(id, name).also { if (name == "abc.json.previous") docs.names["rival"] = "abc.json" }
            }, { docs.names.remove(it) }, { docs.names.getValue(it) })
        }
        assertEquals(mapOf("old" to "abc.json.previous", "rival" to "abc.json"), docs.names)
        assertEquals(1, error.suppressed.size)
    }

    @Test fun recoveryOntoATakenNameKeepsTheBackupName() {
        val docs = Suffixing("old" to "abc.json.previous-3", "rival" to "abc.json")
        assertThrows(IOException::class.java) {
            recoverFolderDocument(mapOf("abc.json.previous-3" to "old"), "abc.json",
                { docs.names.getValue(it) }, docs::rename)
        }
        assertEquals("abc.json.previous-3", docs.names["old"])
        docs.names.remove("rival")
        assertEquals("old", recoverFolderDocument(mapOf("abc.json.previous-3" to "old"), "abc.json",
            { docs.names.getValue(it) }, docs::rename))
        assertEquals("abc.json", docs.names["old"])
    }

    @Test fun firstPublicationNeedsNoPreviousDocument() {
        val docs = Documents().apply { names.remove("old") }
        publishFolderDocument("new", null, "abc.json", "abc.json.previous", docs::rename, docs::delete)
        assertEquals(mapOf("new" to "abc.json"), docs.names)
    }

    @Test fun publicationReturnsNewProviderIdAfterRename() {
        val docs = mutableMapOf("temp" to "upload.tmp", "old" to "live")
        val published = publishFolderDocument("temp", "old", "live", "live.previous-7", { id, name ->
            checkNotNull(docs.remove(id))
            val moved = id + "-renamed"
            docs[moved] = name
            moved
        }, { docs.remove(it) })
        assertEquals("temp-renamed", published)
        assertEquals(mapOf(published to "live"), docs)
    }

    @Test fun deniedBackupCleanupPropagatesWithPublishedDocumentIntact() {
        val docs = Documents()
        assertThrows(SecurityException::class.java) {
            publishFolderDocument("new", "old", "abc.json", "abc.json.previous", docs::rename,
                { throw SecurityException("grant revoked") })
        }
        assertEquals("abc.json", docs.names["new"])
    }

    @Test fun failedBackupLeavesOriginalDocumentInPlace() {
        val docs = Documents().apply { failBackup = true }
        assertThrows(IOException::class.java) { docs.publish() }
        assertEquals("abc.json", docs.names["old"])
        assertEquals("upload.tmp", docs.names["new"])
    }

    @Test fun failedPublishRestoresPreviousManifest() {
        val docs = Documents().apply { failPublish = true }
        assertThrows(IOException::class.java) { docs.publish() }
        assertEquals("abc.json", docs.names["old"])
        assertEquals("upload.tmp", docs.names["new"])
        docs.failPublish = false
        docs.publish()
        assertEquals(mapOf("new" to "abc.json"), docs.names)
    }

    @Test fun failedRollbackRetainsRecoverablePreviousBytes() {
        val docs = Documents().apply { failPublish = true; failRestore = true }
        val error = assertThrows(IOException::class.java) { docs.publish() }
        assertEquals("abc.json.previous", docs.names["old"])
        assertEquals(1, error.suppressed.size)
    }

    @Test fun cleanupFailureDoesNotInvalidateSuccessfulPublication() {
        val docs = Documents().apply { failCleanup = true }
        docs.publish()
        assertEquals("abc.json", docs.names["new"])
        assertEquals("abc.json.previous", docs.names["old"])
    }
}
