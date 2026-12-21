package org.titube.core

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.serialization.Serializable

@Serializable
data class VideoTab(
    val video: VideoSummary,
    val addedAtEpochMs: Long,
    val lastActiveAtEpochMs: Long? = null,
    val isWatched: Boolean = false,
) {
    val id: String get() = video.id
}

enum class VideoTabTier {
    ACTIVE,
    WARM,
    COLD,
}

data class VideoTabsSnapshot(
    val tabs: List<VideoTab> = emptyList(),
    val activeId: String? = null,
)

data class VideoTabsState(
    val tabs: List<VideoTab> = emptyList(),
    val activeId: String? = null,
    val autoAdvance: Boolean = true,
) {
    val activeIndex: Int?
        get() = activeId?.let { id -> tabs.indexOfFirst { it.id == id }.takeIf { it >= 0 } }

    val activeTab: VideoTab?
        get() = activeIndex?.let { tabs[it] }

    val isEmpty: Boolean get() = tabs.isEmpty()

    val nextId: String?
        get() = activeIndex?.let { idx -> if (idx + 1 < tabs.size) tabs[idx + 1].id else null }

    val previousId: String?
        get() = activeIndex?.let { idx -> if (idx > 0) tabs[idx - 1].id else null }

    val suggestsCleanup: Boolean
        get() = tabs.size > VideoTabs.CLEANUP_SUGGESTION_THRESHOLD

    fun contains(videoId: String): Boolean = tabs.any { it.id == videoId }

    fun tab(videoId: String): VideoTab? = tabs.firstOrNull { it.id == videoId }

    fun nextIdAfter(videoId: String): String? {
        val idx = tabs.indexOfFirst { it.id == videoId }
        return if (idx >= 0 && idx + 1 < tabs.size) tabs[idx + 1].id else null
    }

    fun previousIdBefore(videoId: String): String? {
        val idx = tabs.indexOfFirst { it.id == videoId }
        return if (idx > 0) tabs[idx - 1].id else null
    }

    fun nextUnwatchedIdAfter(videoId: String): String? {
        val start = tabs.indexOfFirst { it.id == videoId }
        if (start < 0) return null
        return tabs.drop(start + 1).firstOrNull { !it.isWatched }?.id
    }

    fun warmIds(limit: Int = 2): List<String> {
        val active = activeId ?: return emptyList()
        if (limit <= 0) return emptyList()
        val ids = mutableListOf<String>()
        for (candidate in listOf(nextUnwatchedIdAfter(active), nextId, previousId)) {
            if (candidate != null && candidate != active && candidate !in ids) {
                ids.add(candidate)
                if (ids.size == limit) break
            }
        }
        return ids
    }

    fun tierOf(id: String, warmLimit: Int = 2): VideoTabTier = when {
        id == activeId -> VideoTabTier.ACTIVE
        id in warmIds(warmLimit) -> VideoTabTier.WARM
        else -> VideoTabTier.COLD
    }

    fun almostFinishedIds(progress: (VideoTab) -> Double?): List<String> =
        tabs.filter { tab ->
            tab.id != activeId && (tab.isWatched || (progress(tab) ?: 0.0) >= VideoTabs.ALMOST_FINISHED_FRACTION)
        }.map { it.id }
}

/**
 * Ordered video tabs with one active tab. Tabs act as the video queue:
 * - [open] inserts a new tab right after the active one and selects it.
 * - [openInBackground] appends a tab at the end without selecting it.
 * - [replaceActive] puts another video in the active tab.
 * - Opening an already open video selects its tab instead of duplicating.
 * - Closing the active tab selects the tab to its right, or left if it was last.
 */
class VideoTabs(
    private val store: VideoTabStore? = null,
    private val now: () -> Long = { System.currentTimeMillis() },
) {
    private val _state: MutableStateFlow<VideoTabsState>
    val state: StateFlow<VideoTabsState>

    init {
        val loaded = store?.loadVideoTabs()
        val initial = if (loaded != null) {
            val seen = HashSet<String>()
            val deduped = loaded.tabs.filter { it.id.isNotEmpty() && seen.add(it.id) }
            val active = loaded.activeId?.takeIf { it in seen }
            VideoTabsState(tabs = deduped, activeId = active)
        } else {
            VideoTabsState()
        }
        _state = MutableStateFlow(initial)
        state = _state.asStateFlow()
    }

    val currentState: VideoTabsState get() = _state.value

    fun setAutoAdvance(enabled: Boolean) {
        _state.value = _state.value.copy(autoAdvance = enabled)
    }

    fun open(video: VideoSummary): VideoTab? {
        if (video.id.isEmpty()) return null
        val cur = _state.value
        val existing = cur.tabs.indexOfFirst { it.id == video.id }
        if (existing >= 0) {
            val updatedTabs = cur.tabs.toMutableList()
            updatedTabs[existing] = updatedTabs[existing].copy(
                video = mergeMetadata(updatedTabs[existing].video, video),
                lastActiveAtEpochMs = now(),
            )
            update(cur.copy(tabs = updatedTabs, activeId = video.id))
            return updatedTabs[existing]
        }
        val date = now()
        val insertAt = cur.activeIndex?.let { it + 1 } ?: cur.tabs.size
        val newTab = VideoTab(video = video, addedAtEpochMs = date, lastActiveAtEpochMs = date)
        val updatedTabs = cur.tabs.toMutableList().apply { add(insertAt, newTab) }
        update(cur.copy(tabs = updatedTabs, activeId = video.id))
        return newTab
    }

    fun openInBackground(video: VideoSummary): VideoTab? {
        if (video.id.isEmpty()) return null
        val cur = _state.value
        val existing = cur.tabs.indexOfFirst { it.id == video.id }
        if (existing >= 0) {
            val updatedTabs = cur.tabs.toMutableList()
            updatedTabs[existing] = updatedTabs[existing].copy(
                video = mergeMetadata(updatedTabs[existing].video, video),
            )
            update(cur.copy(tabs = updatedTabs))
            return updatedTabs[existing]
        }
        val newTab = VideoTab(video = video, addedAtEpochMs = now())
        update(cur.copy(tabs = cur.tabs + newTab))
        return newTab
    }

    fun replaceActive(with: VideoSummary): VideoTab? {
        if (with.id.isEmpty()) return null
        val cur = _state.value
        val activeIdx = cur.activeIndex
        if (activeIdx == null || cur.contains(with.id)) {
            return open(with)
        }
        val date = now()
        val newTab = VideoTab(video = with, addedAtEpochMs = date, lastActiveAtEpochMs = date)
        val updatedTabs = cur.tabs.toMutableList().apply { set(activeIdx, newTab) }
        update(cur.copy(tabs = updatedTabs, activeId = with.id))
        return newTab
    }

    fun select(id: String): VideoTab? {
        val cur = _state.value
        val target = cur.tabs.indexOfFirst { it.id == id }
        if (target < 0) return null
        val updatedTabs = cur.tabs.toMutableList()
        updatedTabs[target] = updatedTabs[target].copy(lastActiveAtEpochMs = now())
        update(cur.copy(tabs = updatedTabs, activeId = id))
        return updatedTabs[target]
    }

    fun close(id: String): VideoTab? {
        val cur = _state.value
        val target = cur.tabs.indexOfFirst { it.id == id }
        if (target < 0) return cur.activeTab
        val wasActive = cur.activeId == id
        val updatedTabs = cur.tabs.toMutableList().apply { removeAt(target) }
        val nextActiveId = if (wasActive) {
            if (updatedTabs.isEmpty()) {
                null
            } else {
                val successor = minOf(target, updatedTabs.lastIndex)
                updatedTabs[successor] = updatedTabs[successor].copy(lastActiveAtEpochMs = now())
                updatedTabs[successor].id
            }
        } else {
            cur.activeId
        }
        val nextState = cur.copy(tabs = updatedTabs, activeId = nextActiveId)
        update(nextState)
        return nextState.activeTab
    }

    fun closeAll() {
        if (_state.value.tabs.isEmpty()) return
        update(_state.value.copy(tabs = emptyList(), activeId = null))
    }

    fun move(fromIndex: Int, toIndex: Int) {
        val cur = _state.value
        if (fromIndex !in cur.tabs.indices || toIndex !in cur.tabs.indices || fromIndex == toIndex) return
        val updatedTabs = cur.tabs.toMutableList()
        val tab = updatedTabs.removeAt(fromIndex)
        updatedTabs.add(toIndex, tab)
        update(cur.copy(tabs = updatedTabs))
    }

    fun selectNext(): VideoTab? = _state.value.nextId?.let(::select)

    fun selectPrevious(): VideoTab? = _state.value.previousId?.let(::select)

    fun setWatched(watched: Boolean, id: String) {
        val cur = _state.value
        val target = cur.tabs.indexOfFirst { it.id == id }
        if (target < 0 || cur.tabs[target].isWatched == watched) return
        val updatedTabs = cur.tabs.toMutableList()
        updatedTabs[target] = updatedTabs[target].copy(isWatched = watched)
        update(cur.copy(tabs = updatedTabs))
    }

    fun updateMetadata(video: VideoSummary) {
        val cur = _state.value
        val target = cur.tabs.indexOfFirst { it.id == video.id }
        if (target < 0) return
        val merged = mergeMetadata(cur.tabs[target].video, video)
        if (merged == cur.tabs[target].video) return
        val updatedTabs = cur.tabs.toMutableList()
        updatedTabs[target] = updatedTabs[target].copy(video = merged)
        update(cur.copy(tabs = updatedTabs))
    }

    private fun update(next: VideoTabsState) {
        _state.value = next
        store?.saveVideoTabs(VideoTabsSnapshot(tabs = next.tabs, activeId = next.activeId))
    }

    private fun mergeMetadata(existing: VideoSummary, incoming: VideoSummary): VideoSummary =
        VideoSummary(
            id = existing.id,
            title = incoming.title.ifEmpty { existing.title },
            channelId = incoming.channelId.ifEmpty { existing.channelId },
            channelName = incoming.channelName.ifEmpty { existing.channelName },
            thumbnailUrl = incoming.thumbnailUrl ?: existing.thumbnailUrl,
            durationSeconds = incoming.durationSeconds ?: existing.durationSeconds,
            publishedAtEpochMs = incoming.publishedAtEpochMs ?: existing.publishedAtEpochMs,
            viewCount = incoming.viewCount ?: existing.viewCount,
        )

    companion object {
        const val CLEANUP_SUGGESTION_THRESHOLD: Int = 20
        const val ALMOST_FINISHED_FRACTION: Double = 0.9
    }
}
