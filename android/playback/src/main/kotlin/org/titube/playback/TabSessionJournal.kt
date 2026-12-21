package org.titube.playback

import android.content.Context
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import org.titube.core.ResolvedMediaStream
import org.titube.core.StreamResolver
import java.util.concurrent.ConcurrentHashMap

class TabSessionJournal(context: Context) {
    private val prefs = context.applicationContext.getSharedPreferences("titube_tab_journal", Context.MODE_PRIVATE)

    fun beginRun(): String? = prefs.getString(KEY_ACTIVE_TAB, null)?.takeIf { it.isNotEmpty() }

    fun recordActiveTab(videoId: String?) {
        prefs.edit().apply {
            if (videoId.isNullOrEmpty()) remove(KEY_ACTIVE_TAB) else putString(KEY_ACTIVE_TAB, videoId)
        }.apply()
    }

    fun clear() {
        prefs.edit().remove(KEY_ACTIVE_TAB).apply()
    }

    companion object {
        private const val KEY_ACTIVE_TAB = "active_tab_id"
    }
}

class StreamPrefetcher(
    private val resolver: StreamResolver,
    private val scope: CoroutineScope,
    private val ttlMs: Long = 40L * 60L * 1000L,
) {
    private data class Entry(val stream: ResolvedMediaStream, val maxHeight: Int, val expiresAtMs: Long)

    private val cache = ConcurrentHashMap<String, Entry>()
    private val jobs = ConcurrentHashMap<String, Job>()

    fun take(videoId: String, maxHeight: Int): ResolvedMediaStream? {
        val entry = cache[videoId] ?: return null
        if (entry.expiresAtMs <= System.currentTimeMillis() || entry.maxHeight != maxHeight) {
            cache.remove(videoId)
            return null
        }
        return entry.stream
    }

    fun warm(videoIds: List<String>, maxHeight: Int) {
        val desired = videoIds.toSet()
        for ((id, job) in jobs) {
            if (id !in desired) {
                job.cancel()
                jobs.remove(id)
            }
        }
        val now = System.currentTimeMillis()
        for (id in videoIds) {
            val existing = cache[id]
            if (existing != null && existing.expiresAtMs > now && existing.maxHeight == maxHeight) continue
            if (jobs.containsKey(id)) continue
            jobs[id] = scope.launch {
                try {
                    val resolved = resolver.resolve(id, maxHeight)
                    cache[id] = Entry(resolved, maxHeight, System.currentTimeMillis() + ttlMs)
                } catch (_: Exception) {
                    // Warmup is best-effort.
                } finally {
                    jobs.remove(id)
                }
            }
        }
    }

    fun clear() {
        for (job in jobs.values) job.cancel()
        jobs.clear()
        cache.clear()
    }
}
