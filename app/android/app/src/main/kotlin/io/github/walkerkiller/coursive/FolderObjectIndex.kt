package io.github.walkerkiller.coursive

import java.io.FileNotFoundException

/** One SAF tree, accessed under its bridge's request lock. Only immutable object
 * names are indexed. Backups are recovery candidates until successfully renamed. */
internal class FolderObjectIndex(
    private val directory: (create: Boolean) -> String?,
    private val children: (String) -> Map<String, String>,
    private val restore: (String, String) -> String,
    private val now: () -> Long = { System.nanoTime() / 1_000_000 },
) {
    private var objectsDirectoryId: String? = null
    private val objects = mutableMapOf<String, String>()
    private val backups = mutableMapOf<String, Pair<Long, String>>()
    private var scannedAt = 0L
    private var scannedSize = 0
    private var lastMiss: String? = null
    private var missSize = 0
    private var missedAt = 0L

    fun clear() {
        objectsDirectoryId = null
        objects.clear()
        backups.clear()
        lastMiss = null
    }

    private fun scan(create: Boolean) {
        clear()
        val parent = directory(create) ?: throw FileNotFoundException("objects")
        for ((name, id) in children(parent)) {
            if (OBJECT_NAME.matches(name)) {
                objects[name] = id
            } else {
                val match = BACKUP_NAME.matchEntire(name) ?: continue
                val hash = match.groupValues[1]
                val stamp = match.groupValues[2].toLongOrNull() ?: continue
                if (stamp > (backups[hash]?.first ?: -1)) backups[hash] = stamp to id
            }
        }
        scannedAt = now()
        scannedSize = objects.size
        objectsDirectoryId = parent
    }

    private fun lookup(name: String, writing: Boolean, conditional: Boolean = false): String? {
        // Conditional writes require a live existence check, even after a GET miss.
        if (objectsDirectoryId == null || conditional) scan(writing)
        objects[name]?.let { return it }
        val expired = now() - scannedAt >= 2_000
        // During a growing upload, space out full scans geometrically. Repeated
        // reads of a missing name and idle directories still refresh after expiry.
        val pairedPut = writing && lastMiss == name
        val refreshAfterMiss = if (pairedPut) {
            now() - missedAt >= 2_000 && objects.size == scannedSize
        } else {
            objects.size == missSize || lastMiss == name
        }
        if (expired && (refreshAfterMiss || objects.size >= maxOf(1L, 2L * scannedSize))) {
            scan(writing)
            objects[name]?.let { return it }
        }
        backups[name]?.let { (_, backup) ->
            val id = try { restore(backup, name) } catch (failure: Exception) {
                clear()
                throw failure
            }
            backups.remove(name)
            objects[name] = id
            return id
        }
        lastMiss = name
        missedAt = now()
        missSize = objects.size
        return null
    }

    fun <T> open(name: String, openDocument: (String) -> T): T {
        try {
            val id = lookup(name, false) ?: throw FileNotFoundException(name)
            return try {
                openDocument(id)
            } catch (_: FileNotFoundException) {
                clear()
                val fresh = lookup(name, false) ?: throw FileNotFoundException(name)
                try { openDocument(fresh) } catch (missing: FileNotFoundException) {
                    clear()
                    throw missing
                }
            }
        } catch (denied: SecurityException) {
            clear()
            throw denied
        }
    }

    /** False means the create-only precondition failed. The caller publishes
     * once and supplies the final ID returned by the provider. */
    fun put(name: String, conditional: Boolean, publish: (String, String?) -> String): Boolean {
        try {
            val previous = lookup(name, true, conditional)
            if (conditional && previous != null) return false
            objects[name] = publish(checkNotNull(objectsDirectoryId), previous)
            lastMiss = null
            return true
        } catch (failure: Exception) {
            clear()
            throw failure
        }
    }

    companion object {
        val OBJECT_NAME = Regex("[a-f0-9]{64}")
        private val BACKUP_NAME = Regex("([a-f0-9]{64})[.]previous-([0-9]+)")
    }
}
