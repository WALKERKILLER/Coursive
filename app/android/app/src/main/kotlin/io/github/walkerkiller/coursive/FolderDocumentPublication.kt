package io.github.walkerkiller.coursive

import java.io.IOException

/** SAF providers need not support replace-on-rename. Retain the old document
 * until publication succeeds; a failed rollback leaves a recoverable backup.
 * With [nameOf], a provider that renames onto a numbered sibling because
 * another writer holds [name] fails the publication instead of passing. */
internal fun <T : Any> publishFolderDocument(
    temporary: T,
    previous: T?,
    name: String,
    backupName: String,
    rename: (T, String) -> T,
    delete: (T) -> Unit,
    nameOf: ((T) -> String)? = null,
): T {
    val backup = previous?.let { rename(it, backupName) }
    val published = try {
        val moved = rename(temporary, name)
        if (nameOf != null && nameOf(moved) != name) {
            val taken = IOException("名称已被占用，请重试")
            try { delete(moved) }
            catch (denied: SecurityException) { denied.addSuppressed(taken); throw denied }
            catch (cleanup: Exception) { taken.addSuppressed(cleanup) }
            throw taken
        }
        moved
    } catch (failure: Exception) {
        if (backup != null) {
            try { restoreFolderDocument(backup, name, backupName, rename, nameOf) }
            catch (denied: SecurityException) { denied.addSuppressed(failure); throw denied }
            catch (rollback: Exception) { failure.addSuppressed(rollback) }
        }
        throw failure
    }
    // The new document is authoritative even if cleanup is temporarily denied.
    if (backup != null) {
        try { delete(backup) } catch (denied: SecurityException) { throw denied } catch (_: Exception) { }
    }
    return published
}

/** Renames a backup to [name]. If the provider picks a numbered sibling, the
 * document takes its backup name back so it stays recoverable, and the
 * restore fails. */
internal fun <T : Any> restoreFolderDocument(
    backup: T,
    name: String,
    backupName: String,
    rename: (T, String) -> T,
    nameOf: ((T) -> String)? = null,
): T {
    val restored = rename(backup, name)
    if (nameOf == null || nameOf(restored) == name) return restored
    val taken = IOException("名称已被占用，请重试")
    try { rename(restored, backupName) }
    catch (denied: SecurityException) { denied.addSuppressed(taken); throw denied }
    catch (failure: Exception) { taken.addSuppressed(failure) }
    throw taken
}

/** Ignore incomplete uploads. Only a previously published document can be restored. */
internal fun <T : Any> recoverFolderDocument(
    entries: Map<String, T>,
    name: String,
    nameOf: ((T) -> String)? = null,
    rename: (T, String) -> T,
): T? {
    entries[name]?.let { return it }
    val prefix = "$name.previous-"
    val previous = entries.mapNotNull { (key, document) ->
        if (!key.startsWith(prefix)) null
        else key.removePrefix(prefix).toLongOrNull()?.let { Triple(it, key, document) }
    }.maxByOrNull { it.first }
    return previous?.let { (_, key, document) -> restoreFolderDocument(document, name, key, rename, nameOf) }
}
