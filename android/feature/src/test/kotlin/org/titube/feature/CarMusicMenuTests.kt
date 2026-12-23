package org.titube.feature

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.currentTime
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.*
import org.junit.Test
import org.titube.core.*
import java.io.IOException

@OptIn(ExperimentalCoroutinesApi::class)
class CarMusicMenuTests {
    private val tracks = (0..4).map { MusicTrack("TiMusic000$it", "Track $it", "Artist $it") }
    private val library = Library()
    private val downloads = Downloads()
    private val catalog = Catalog()
    private var current: MusicTrack? = null
    private var now = 0L

    private val text = CarMusicText(
        library = "Library", offline = "Offline", discover = "Discover", liked = "Liked", recent = "Recent",
        playlists = "Playlists", shuffle = "Shuffle", startRadio = "Start radio", quickPicks = "Quick Picks",
        mixes = "Mixes", songs = "Songs", artists = "Artists", albums = "Albums", basedOn = { "Based on $it" }, trackCount = { "$it tracks" },
    )

    private fun menu() = CarMusicMenu(library, downloads, catalog, { current }, { text }, { now })

    private suspend fun rows(menu: CarMusicMenu, page: String) = menu.page(page)!!

    @Test
    fun topLevelHasAtMostFourPagesThatAllOpen() = runTest {
        val menu = menu()
        assertEquals(listOf("library", "offline", "discover"), menu.tabs.map { it.id })
        assertTrue(menu.tabs.all { it.opensPage })
        menu.tabs.forEach { assertNotNull(menu.page(it.id)) }
    }

    @Test
    fun libraryLeadsToLikedRecentAndPlaylists() = runTest {
        library.likedTracks.value = tracks.take(2)
        library.playlists.value = listOf(MusicPlaylist("p1", "Road", tracks = tracks, isLocal = true))
        val rows = rows(menu(), "library")
        assertEquals(listOf("Liked" to "2 tracks", "Recent" to null, "Road" to "5 tracks"), rows.map { it.title to it.subtitle })
        assertEquals(listOf(null, null, "Playlists"), rows.map { it.group })
        assertEquals(tracks.map { it.title }, rows(menu(), rows.last().id).drop(1).map { it.title })
    }

    @Test
    fun playingATrackQueuesItsWholeList() = runTest {
        library.likedTracks.value = tracks
        val rows = rows(menu(), "liked")
        assertEquals("Shuffle", rows.first().title)
        // A new menu, as when the car comes back to an app that was stopped since.
        assertEquals(MusicSelection(tracks, 2), menu().selection(rows[3].id))
        assertEquals(MusicSelection(tracks, isShuffled = true), menu().selection(rows[0].id))
        library.likedTracks.value = tracks.take(1)
        assertNull(menu().selection(rows[3].id))
        assertEquals("One track needs no shuffle", 1, rows(menu(), "liked").size)
    }

    @Test
    fun aLongListIsCutShortButPlaysInFull() = runTest {
        library.likedTracks.value = List(2_000) { MusicTrack("id$it", "Track $it") }
        val rows = rows(menu(), "liked")
        assertEquals(500, rows.size)
        assertEquals(2_000, menu().selection(rows.last().id)?.tracks?.size)
    }

    @Test
    fun offlinePlaysDownloadsAsDownloads() = runTest {
        downloads.save(tracks.take(3))
        val rows = rows(menu(), "offline")
        assertTrue(rows.drop(1).all { it.isDownloaded })
        assertEquals(MusicSelection(tracks.take(3), 1, isDownloaded = true), menu().selection(rows[2].id))
        assertEquals(MusicSelection(tracks.take(3), isShuffled = true, isDownloaded = true), menu().selection(rows[0].id))
    }

    @Test
    fun discoverOffersRadioAndSuggestions() = runTest {
        library.musicHistory.value = listOf(tracks[4])
        val menu = menu()
        val rows = rows(menu, "discover")
        assertEquals("Based on Track 4", rows.first().subtitle)
        assertEquals(listOf(null, "Quick Picks", "Quick Picks", "Mixes", "Albums"), rows.map { it.group })
        assertEquals(MusicSelection(tracks.take(2), 1), menu.selection(rows[2].id))
        assertEquals(listOf(tracks[4], tracks[0], tracks[1]), menu.selection(rows[0].id)?.tracks)
        assertEquals(listOf("Shuffle", "Track 2", "Track 3"), rows(menu, rows[3].id).map { it.title })
        assertEquals(MusicSelection(tracks.subList(2, 4), 1), menu.selection(rows(menu, rows[4].id)[2].id))

        current = tracks[3]
        assertEquals("Based on Track 3", rows(menu, "discover").first().subtitle)
    }

    @Test
    fun suggestionsAreKeptForAnHourAndWhenTheConnectionIsLost() = runTest {
        val menu = menu()
        rows(menu, "discover")
        rows(menu, "discover")
        assertEquals(1, catalog.feedCalls)
        now += 61 * 60 * 1000L
        catalog.isOnline = false
        assertTrue(rows(menu, "discover").isNotEmpty())
        assertEquals(2, catalog.feedCalls)
    }

    @Test
    fun aFailedLoadIsReportedAndCanBeRetried() = runTest {
        catalog.isOnline = false
        val menu = menu()
        for (page in listOf("discover", "album/a1", "playlist/online/m1")) {
            assertTrue(runCatching { menu.page(page) }.exceptionOrNull() is IOException)
        }
        catalog.isOnline = true
        assertTrue(rows(menu, "album/a1").isNotEmpty())
    }

    @Test
    fun radioWithoutConnectionStillPlaysItsSeed() = runTest {
        current = tracks[0]
        val menu = menu()
        val radio = rows(menu, "discover").first()
        catalog.isOnline = false
        assertEquals(MusicSelection(listOf(tracks[0])), menu.selection(radio.id))
    }

    @Test
    fun unknownIdsLeadNowhere() = runTest {
        for (id in listOf("", "play", "play|x", "play|x|nowhere", "shuffle|", "radio|x", "liked", "playlist/local/gone")) {
            assertNull(id, menu().selection(id))
        }
        assertNull(menu().page("nowhere"))
        assertNull(menu().page("playlist/local/gone"))
    }

    @Test
    fun pagesWaitForTheLibraryToBeRead() = runTest(UnconfinedTestDispatcher()) {
        library.loaded = CompletableDeferred()
        val page = async { menu().page("liked") }
        assertFalse(page.isCompleted)
        library.likedTracks.value = tracks
        library.loaded.complete(Unit)
        assertEquals(6, page.await()?.size)
    }

    @Test
    fun changesNameThePagesToRefresh() = runTest(UnconfinedTestDispatcher()) {
        val changes = mutableListOf<Set<String>>()
        backgroundScope.launch { menu().changedPages.collect { changes += it } }
        library.likedTracks.value = tracks
        downloads.state.value = downloads.state.value.copy(canUndoRemoval = true)
        downloads.save(tracks.take(1))
        runCurrent()
        assertEquals(listOf(setOf("library", "liked"), setOf("offline")), changes)
    }

    // MARK: - Search and voice

    private val track = MusicSearchResult.Track(tracks[1])
    private val otherTrack = MusicSearchResult.Track(tracks[2])
    private val album = MusicSearchResult.Album(MusicAlbum("a1", "Album"))
    private val artist = MusicSearchResult.Artist(MusicArtist("r1", "Artist"))
    private val playlist = MusicSearchResult.Playlist(MusicPlaylist("m1", "Mix"))

    @Test
    fun searchGroupsResultsByKind() = runTest {
        library.playlists.value = listOf(MusicPlaylist("p1", "Été 2024", tracks = tracks, isLocal = true))
        catalog.results = { listOf(artist, track, album, otherTrack, playlist) }
        val menu = menu()
        val rows = menu.search("ete")
        assertEquals(
            listOf("Playlists", "Playlists", "Artists", "Songs", "Songs", "Albums"),
            rows.map { it.group },
        )
        // A song plays among the songs found, even once the app has restarted, and pages open.
        assertEquals(MusicSelection(listOf(tracks[1], tracks[2]), 1), menu().selection(rows[4].id))
        for (row in rows.filter { it.opensPage }) assertTrue(row.title, rows(menu, row.id).isNotEmpty())
        val artistRows = rows(menu, rows[2].id)
        assertEquals(listOf("Shuffle", "Track 0", "Track 1", "Track 2", "Album"), artistRows.map { it.title })
        assertEquals(MusicSelection(tracks.take(3), 2), menu.selection(artistRows[3].id))
        assertTrue(menu.search("  ").isEmpty())
    }

    @Test
    fun searchWithoutConnectionLooksOnThisDevice() = runTest {
        catalog.isOnline = false
        library.likedTracks.value = tracks
        downloads.save(listOf(tracks[3]))
        val menu = menu()
        assertEquals("Downloads come first", listOf("Track 3", "Track 0"), menu.search("track").take(2).map { it.title })
        val rows = menu.search("track 2 artist")
        assertEquals(listOf("Track 2"), rows.map { it.title })
        assertEquals(tracks[2], menu.selection(rows[0].id)?.tracks?.single())
        assertTrue(runCatching { menu.search("nothing like it") }.exceptionOrNull() is IOException)
    }

    @Test
    fun aSilentServerDoesNotHoldBackTheAnswer() = runTest {
        catalog.isSilent = true
        library.likedTracks.value = tracks
        assertEquals("Track 4", menu().search("track 4").single().title)
        assertEquals(tracks[4], menu().selection(MusicRequest("track 4"))?.tracks?.single())
        assertTrue("Within the time a car waits", currentTime < 2 * 8_000)
        assertEquals(listOf(tracks[4]), menu().selection("radio|" + tracks[4].id)?.tracks)

        catalog.isSilent = false
        val menu = menu()
        val rows = rows(menu, "discover")
        now += 61 * 60 * 1000L
        catalog.isSilent = true
        assertEquals("Older suggestions remain", rows, rows(menu, "discover"))
    }

    @Test
    fun voiceFindsTheListsOfTheLibraryByName() = runTest {
        library.playlists.value = listOf(MusicPlaylist("p1", "Été à la mer!", tracks = tracks.take(2), isLocal = true))
        library.likedTracks.value = tracks
        downloads.save(tracks.take(1))
        val menu = menu()
        assertEquals(MusicSelection(tracks.take(2)), menu.selection(MusicRequest("ete a la mer")))
        assertEquals(MusicSelection(tracks.take(2)), menu.selection(MusicRequest("my summer list", playlist = "Été à la mer")))
        assertEquals(MusicSelection(tracks), menu.selection(MusicRequest("Liked")))
        assertEquals(MusicSelection(tracks.take(1), isDownloaded = true), menu.selection(MusicRequest("offline")))
        assertTrue(catalog.searches.isEmpty())
    }

    @Test
    fun voicePlaysTheBestResult() = runTest {
        catalog.results = { filter ->
            when (filter) {
                MusicSearchFilter.ALL -> listOf(track, album)
                MusicSearchFilter.SONGS -> listOf(otherTrack)
                MusicSearchFilter.ALBUMS -> listOf(album)
                MusicSearchFilter.ARTISTS -> listOf(artist)
                MusicSearchFilter.PLAYLISTS -> emptyList()
            }
        }
        val menu = menu()
        assertEquals("Similar tracks follow", listOf(tracks[1]), menu.selection(MusicRequest("anything"))?.tracks)
        assertEquals(listOf(tracks[2]), menu.selection(MusicRequest("x", title = "Song", artist = "Someone"))?.tracks)
        assertEquals(tracks.subList(2, 4), menu.selection(MusicRequest("x", album = "Record", artist = "Someone"))?.tracks)
        assertEquals(tracks.take(3), menu.selection(MusicRequest("x", artist = "Someone"))?.tracks)
        assertEquals("Falls back to the words", listOf(tracks[1]), menu.selection(MusicRequest("words", playlist = "Gone"))?.tracks)
        assertEquals(
            listOf(
                "anything" to MusicSearchFilter.ALL,
                "Song Someone" to MusicSearchFilter.SONGS,
                "Record Someone" to MusicSearchFilter.ALBUMS,
                "Someone" to MusicSearchFilter.ARTISTS,
                "Gone" to MusicSearchFilter.PLAYLISTS,
                "words" to MusicSearchFilter.ALL,
            ),
            catalog.searches,
        )
        catalog.results = { emptyList() }
        assertNull(menu.selection(MusicRequest("nothing at all")))
    }

    @Test
    fun voiceWithoutConnectionPrefersDownloads() = runTest {
        catalog.isOnline = false
        library.likedTracks.value = tracks
        downloads.save(listOf(tracks[3]))
        val menu = menu()
        assertEquals(MusicSelection(listOf(tracks[3]), isDownloaded = true), menu.selection(MusicRequest("track")))
        assertEquals(listOf(tracks[1]), menu.selection(MusicRequest("x", title = "Track 1", artist = "Artist 1"))?.tracks)
        assertTrue(runCatching { menu.selection(MusicRequest("unknown")) }.exceptionOrNull() is IOException)
    }

    @Test
    fun anyMusicWillDo() = runTest {
        val menu = menu()
        assertEquals(MusicSelection(tracks.take(2)), menu.selection(MusicRequest()))
        downloads.save(tracks.take(1))
        assertEquals(MusicSelection(tracks.take(1), isShuffled = true, isDownloaded = true), menu.selection(MusicRequest(" ")))
        library.likedTracks.value = tracks
        assertEquals(MusicSelection(tracks, isShuffled = true), menu.selection(MusicRequest()))
    }

    private class Library : MusicLibraryStore {
        var loaded = CompletableDeferred(Unit)
        override suspend fun awaitLoaded() = loaded.await()
        override val followedArtists = MutableStateFlow(emptyList<MusicArtist>())
        override val likedTracks = MutableStateFlow(emptyList<MusicTrack>())
        override val musicHistory = MutableStateFlow(emptyList<MusicTrack>())
        override val playlists = MutableStateFlow(emptyList<MusicPlaylist>())
        override fun isTrackLiked(videoId: String) = likedTracks.value.any { it.id == videoId }
        override suspend fun setFollowed(artist: MusicArtist, followed: Boolean) = Unit
        override suspend fun setLiked(liked: Boolean, track: MusicTrack) = Unit
        override suspend fun recordMusicPlay(track: MusicTrack) = Unit
        override suspend fun removeFromMusicHistory(videoIds: Set<String>) = Unit
        override suspend fun createPlaylist(title: String, initialTracks: List<MusicTrack>) = throw NotImplementedError()
        override suspend fun renamePlaylist(id: String, title: String) = Unit
        override suspend fun deletePlaylist(id: String) = Unit
        override suspend fun addTrack(track: MusicTrack, playlistId: String) = Unit
        override suspend fun removeTrack(videoId: String, playlistId: String) = Unit
        override suspend fun moveTrack(playlistId: String, fromIndex: Int, toIndex: Int) = Unit
        override suspend fun importMusicLibrary(likedTracks: List<MusicTrack>, playlists: List<ImportedMusicPlaylist>) =
            MusicLibraryImportResult()
    }

    private class Downloads : OfflineLibrary {
        override val state = MutableStateFlow(OfflineState())
        fun save(tracks: List<MusicTrack>) {
            state.value = state.value.copy(
                savedVideos = tracks.map { OfflineVideo(it.toVideoSummary(), OfflineQuality.AUDIO_ONLY, 1, 0, it) }
            )
        }
        override fun localFilePath(videoId: String) = videoId.takeIf { id -> state.value.savedVideos.any { it.id == id } }
        override fun enqueue(video: VideoSummary, quality: OfflineQuality, wifiOnly: Boolean) = Unit
        override fun replace(video: VideoSummary, quality: OfflineQuality) = Unit
        override fun cancel(videoId: String) = Unit
        override fun enqueueMusic(track: MusicTrack, automatic: Boolean) = Unit
        override fun remove(videoId: String) = Unit
        override fun removeMusic(ids: Set<String>) = Unit
        override fun undoMusicRemoval() = Unit
    }

    /** Fails like a phone without a connection while `isOnline` is off. */
    private inner class Catalog : MusicCatalog {
        var isOnline = true
        var isSilent = false
        var feedCalls = 0
        private suspend fun <T> answer(value: T): T {
            if (isSilent) awaitCancellation()
            return if (isOnline) value else throw IOException("No connection")
        }
        override suspend fun homeFeed(mood: MusicMood?): MusicHomeFeed {
            feedCalls++
            return answer(
                MusicHomeFeed(
                    quickPicks = tracks.take(2),
                    featuredPlaylists = listOf(MusicPlaylist("m1", "Mix")),
                    featuredAlbums = listOf(MusicAlbum("a1", "Album")),
                )
            )
        }
        override suspend fun radioQueue(videoId: String) = answer(tracks.take(2))
        override suspend fun playlist(id: String) = answer(MusicPlaylist(id, "Mix", tracks = tracks.subList(2, 4)))
        override suspend fun album(id: String) = answer(MusicAlbum(id, "Album", tracks = tracks.subList(2, 4)))
        override suspend fun artist(id: String) =
            answer(MusicArtist(id, "Artist", topTracks = tracks.take(3), albums = listOf(MusicAlbum("a1", "Album"))))
        override suspend fun lyrics(videoId: String): MusicLyrics? = null
        override suspend fun related(videoId: String) = emptyList<MusicTrack>()
        val searches = mutableListOf<Pair<String, MusicSearchFilter>>()
        var results: (MusicSearchFilter) -> List<MusicSearchResult> = { emptyList() }
        override suspend fun search(query: String, filter: MusicSearchFilter, token: String?): Page<MusicSearchResult> {
            searches += query to filter
            return answer(Page(results(filter)))
        }
    }
}
