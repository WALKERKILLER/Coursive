package io.github.walkerkiller.coursive

/** SAF providers need not support replace-on-rename. Retain the old document
 * until publication succeeds; a failed rollback leaves a recoverable backup. */
internal fun <T : Any> publishFolderDocument(
    temporary: T,
    previous: T?,
    name: String,
    backupName: String,
    rename: (T, String) -> T,
    delete: (T) -> Unit,
): T {
    val backup = previous?.let { rename(it, backupName) }
    val published = try {
        rename(temporary, name)
    } catch (failure: Exception) {
        if (backup != null) {
            try { rename(backup, name) }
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

/** Ignore incomplete uploads. Only a previously published document can be restored. */
internal fun <T : Any> recoverFolderDocument(
    entries: Map<String, T>, name: String, rename: (T, String) -> T,
): T? {
    entries[name]?.let { return it }
    val prefix = "$name.previous-"
    val previous = entries.mapNotNull { (key, document) ->
        if (!key.startsWith(prefix)) null
        else key.removePrefix(prefix).toLongOrNull()?.let { it to document }
    }.maxByOrNull { it.first }
    return previous?.let { rename(it.second, name) }
}
