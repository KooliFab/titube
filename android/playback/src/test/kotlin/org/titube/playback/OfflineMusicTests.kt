package org.titube.playback

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import androidx.work.WorkManager
import androidx.work.testing.WorkManagerTestInitHelper
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.titube.core.*
import java.io.File

@RunWith(RobolectricTestRunner::class)
class OfflineMusicTests {
    private val first = MusicTrack("TiMusic0000", "First")
    private val second = MusicTrack("TiMusic0001", "Second")
    private val third = MusicTrack("TiMusic0002", "Archive")

    @Test
    fun onlyMatchingMusicFilesAppearOnce() {
        val file = OfflineVideo(first.toVideoSummary(), OfflineQuality.AUDIO_ONLY, 12, musicTrack = first)
        val files = listOf(file, file, file.copy(musicTrack = null),
            file.copy(video = second.toVideoSummary(), musicTrack = third),
            file.copy(quality = OfflineQuality.STANDARD, video = third.toVideoSummary(), musicTrack = third))
        assertEquals(listOf(first), OfflineState(files).musicDownloads)
    }

    @Test
    fun localQueueSkipsMissingFilesAndStopsWhenExhausted() {
        val state = PlaybackState(queue = listOf(first, second, third), currentQueueIndex = 0, downloadedQueue = true)
        assertEquals(2, state.nextLocalIndex { it == third.id })
        assertNull(state.nextLocalIndex { it == first.id })
        val last = state.copy(currentQueueIndex = 2, repeatMode = RepeatMode.ALL)
        assertEquals(0, last.nextLocalIndex { it == first.id })
        assertEquals(0, last.nextLocalIndex(backward = true) { it == first.id })
        assertNull(last.nextLocalIndex { false })
    }

    @Test
    fun legacyOptInBulkUndoDeferredDeletionAndDurableExclusion() = runTest {
        val context = ApplicationProvider.getApplicationContext<Context>()
        WorkManagerTestInitHelper.initializeTestWorkManager(context)
        val root = WorkManagerOfflineLibrary.offlineRootDir(context)
        fun seed(track: MusicTrack, legacy: Boolean): File {
            val folder = File(root, track.id).apply { mkdirs() }
            val file = OfflineVideo(track.toVideoSummary(), OfflineQuality.AUDIO_ONLY, 3,
                musicTrack = track.takeUnless { legacy })
            val raw = Json.encodeToString(file)
            val metadata = if (track == second) {
                val fields = Json.parseToJsonElement(raw) as kotlinx.serialization.json.JsonObject
                kotlinx.serialization.json.JsonObject(fields - "savedAtEpochMs").toString()
            } else raw
            File(folder, "video.json").writeText(metadata)
            return File(folder, "video.m4a").apply { writeBytes(byteArrayOf(1, 2, 3)) }
        }
        val active = seed(first, false)
        val other = seed(second, false)
        val legacy = seed(third, true)
        var now = 10_000L
        fun open() = WorkManagerOfflineLibrary(context, WorkManager.getInstance(context), { now }, backgroundScope)
        val store = open()
        assertEquals(2, store.state.value.musicDownloads.size)
        store.enqueueMusic(third, automatic = true)
        assertEquals(2, store.state.value.musicDownloads.size)
        store.enqueueMusic(third)
        assertEquals(3, store.state.value.musicDownloads.size)
        assertTrue(legacy.exists())
        store.playingId = { first.id }
        val ids = setOf(first.id, second.id)
        store.removeMusic(ids)
        assertTrue(store.state.value.canUndoRemoval)
        assertEquals(listOf(third), store.state.value.musicDownloads)
        store.undoMusicRemoval()
        assertEquals(3, store.state.value.musicDownloads.size)
        store.removeMusic(ids)
        now += 5001
        store.finishRemovals()
        assertFalse(store.state.value.canUndoRemoval)
        assertTrue(active.exists())
        assertNull(store.localFilePath(first.id))
        assertFalse(other.exists())
        store.playingId = { null }
        store.finishRemovals()
        assertFalse(active.exists())
        val restarted = open()
        restarted.enqueueMusic(first, automatic = true)
        restarted.enqueueMusic(second, automatic = true)
        assertTrue(restarted.state.value.jobs.isEmpty())
        assertEquals(listOf(third), restarted.state.value.musicDownloads)
    }
}
