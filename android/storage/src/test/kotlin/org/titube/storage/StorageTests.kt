package org.titube.storage

import androidx.test.core.app.ApplicationProvider
import kotlinx.coroutines.test.runTest
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.titube.core.ChannelSummary
import org.titube.core.ImportedMusicPlaylist
import org.titube.core.MusicTrack
import org.titube.core.VideoSummary
import org.titube.core.VideoTab
import org.titube.core.VideoTabsSnapshot

@RunWith(RobolectricTestRunner::class)
class StorageTests {
    private lateinit var db: TiTubeDatabase
    private lateinit var store: RoomLibraryStore
    private var clock = 10_000L

    @Before
    fun setup() {
        db = TiTubeDatabase.create(ApplicationProvider.getApplicationContext(), inMemory = true)
        store = RoomLibraryStore(db, nowEpochMs = { clock++ })
    }

    @After
    fun tearDown() {
        db.close()
    }

    @Test
    fun upgradesDiskLibraryAndKeepsArtistIdentity() = runTest {
        val context = ApplicationProvider.getApplicationContext<android.content.Context>()
        val name = "migration-test.db"
        fun open() = androidx.room.Room.databaseBuilder(context, TiTubeDatabase::class.java, name)
            .allowMainThreadQueries().addMigrations(TiTubeDatabase.migration1To2).build()
        suspend fun withDatabase(block: suspend (TiTubeDatabase) -> Unit) {
            val database = open()
            try { block(database) } finally { database.close() }
        }
        context.deleteDatabase(name)
        try {
            val track = MusicTrack(id = "M7lc1UVf-VE", title = "Original")
            withDatabase { first ->
                RoomLibraryStore(first, backgroundScope).setLiked(true, track)
                val sql = first.openHelper.writableDatabase
                sql.execSQL("DROP TABLE followed_artists")
                sql.version = 1
            }
            val artist = org.titube.core.MusicArtist("artistA", "Same name")
            withDatabase { migrated ->
                val library = RoomLibraryStore(migrated, backgroundScope)
                library.refreshAll()
                assertTrue(library.isTrackLiked(track.id))
                library.setFollowed(artist, true)
                library.setFollowed(artist, true)
                library.setFollowed(artist.copy(id = "artistB"), true)
            }
            withDatabase { reopened ->
                val library = RoomLibraryStore(reopened, backgroundScope)
                library.refreshAll()
                assertEquals(2, library.followedArtists.value.size)
                library.setFollowed(artist, false)
                assertEquals("artistB", library.followedArtists.value.single().id)
                assertTrue(library.isTrackLiked(track.id))
            }
        } finally {
            context.deleteDatabase(name)
        }
    }

    @Test
    fun takeoutCsvImportHandlesFrenchAndEnglishHeaders() = runTest {
        val csv = """
            ID de la chaîne,URL de la chaîne,Titre de la chaîne
            UC0000000000000000000001,https://youtube.com/channel/UC0000000000000000000001,"Lofi, Studio"
            UC0000000000000000000002,https://youtube.com/channel/UC0000000000000000000002,Nature Notes
            bad_id,https://youtube.com/bad,Ignored
        """.trimIndent().toByteArray(Charsets.UTF_8)

        val imported = store.importTakeoutCsv(csv)
        assertEquals(2, imported)
        assertTrue(store.isSubscribed("UC0000000000000000000001"))
        assertEquals(2, store.subscriptions.value.size)

        // Second import deduplicates existing subscriptions.
        assertEquals(0, store.importTakeoutCsv(csv))
    }

    @Test
    fun watchLaterHistoryAndPositionsPersistCleanly() = runTest {
        val video = VideoSummary("dQw4w9WgXcQ", title = "Demo", channelName = "Creator")
        store.setWatchLater(true, video)
        assertTrue(store.isInWatchLater("dQw4w9WgXcQ"))
        assertEquals(1, store.watchLater.value.size)

        store.recordWatch(video)
        assertEquals(1, store.watchHistory.value.size)

        store.savePosition(42.5, "dQw4w9WgXcQ")
        assertEquals(42.5, store.position("dQw4w9WgXcQ")!!, 0.01)

        // Removing from history preserves Watch Later entry.
        store.removeFromHistory(setOf("dQw4w9WgXcQ"))
        assertTrue(store.watchHistory.value.isEmpty())
        assertTrue(store.isInWatchLater("dQw4w9WgXcQ"))

        store.setWatchLater(false, video)
        assertFalse(store.isInWatchLater("dQw4w9WgXcQ"))
    }

    @Test
    fun musicLikesPlaylistsAndIncrementalImport() = runTest {
        val t1 = MusicTrack("M7lc1UVf-VE", title = "Track 1", artist = "Artist")
        val t2 = MusicTrack("9bZkp7q19f0", title = "Track 2", artist = "Artist")
        store.setLiked(true, t1)
        assertTrue(store.isTrackLiked(t1.id))

        val playlist = store.createPlaylist("Focus", listOf(t1))
        store.addTrack(t2, playlist.id)
        store.moveTrack(playlist.id, 1, 0)
        assertEquals(listOf(t2.id, t1.id), store.playlists.value.first().tracks.map { it.id })

        val result1 = store.importMusicLibrary(
            likedTracks = listOf(t1, t2),
            playlists = listOf(ImportedMusicPlaylist("PL_1", "Road Trip", listOf(t1))),
        )
        assertEquals(1, result1.likedAdded)
        assertEquals(1, result1.playlistsCreated)
        assertEquals(1, result1.tracksAdded)

        val result2 = store.importMusicLibrary(
            likedTracks = listOf(t1, t2),
            playlists = listOf(ImportedMusicPlaylist("PL_1", "Road Trip", listOf(t1, t2))),
        )
        assertEquals(0, result2.likedAdded)
        assertEquals(0, result2.playlistsCreated)
        assertEquals(1, result2.playlistsUpdated)
        assertEquals(1, result2.tracksAdded)
    }

    @Test
    fun videoTabsAndYouTubeSubscriptionsRoundTrip() = runTest {
        val v1 = VideoSummary("dQw4w9WgXcQ", title = "Tab 1")
        val snapshot = VideoTabsSnapshot(
            tabs = listOf(VideoTab(v1, addedAtEpochMs = 100L, lastActiveAtEpochMs = 200L)),
            activeId = v1.id,
        )
        db.dao().replaceOpenTabsBlocking(
            listOf(
                OpenTabEntity(
                    videoId = v1.id,
                    metadataJson = """{"id":"dQw4w9WgXcQ","title":"Tab 1"}""",
                    tabOrder = 0,
                    addedAtEpochMs = 100L,
                    lastActiveAtEpochMs = 200L,
                    watched = false,
                    isActive = true,
                )
            )
        )
        val restored = store.loadVideoTabs()
        assertEquals(snapshot.activeId, restored.activeId)
        assertEquals(1, restored.tabs.size)

        val account = ChannelSummary("UC0000000000000000000010", "My Channel")
        val sub = ChannelSummary("UC0000000000000000000011", "Synced Channel")
        store.replaceYouTubeSubscriptions(listOf(sub), account)
        assertTrue(store.isYouTubeSubscription(sub.id))
        assertEquals(account, store.youTubeChannel.value)
        store.clearYouTubeSubscriptions()
        assertFalse(store.isYouTubeSubscription(sub.id))
    }
}
