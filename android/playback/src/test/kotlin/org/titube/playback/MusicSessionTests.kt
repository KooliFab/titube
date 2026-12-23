package org.titube.playback

import android.app.Application
import android.content.ComponentName
import android.content.Context
import android.net.Uri
import android.os.Bundle
import android.os.Looper
import android.provider.MediaStore
import androidx.media3.common.MediaItem
import androidx.media3.common.Player
import androidx.media3.session.CommandButton
import androidx.media3.session.LibraryResult
import androidx.media3.session.MediaBrowser
import androidx.media3.session.MediaConstants
import androidx.media3.session.MediaLibraryService.LibraryParams
import androidx.media3.session.MediaLibraryService.MediaLibrarySession
import androidx.media3.session.SessionError
import androidx.test.core.app.ApplicationProvider
import com.google.common.util.concurrent.ListenableFuture
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.titube.core.*
import java.io.IOException
import java.time.Duration
import java.util.concurrent.TimeUnit

/** The menus and buttons as a car sees them, through a real connection to the session. */
@RunWith(RobolectricTestRunner::class)
class MusicSessionTests {
    private val context = ApplicationProvider.getApplicationContext<Context>()
    private val tracks = (0..4).map { MusicTrack("TiMusic000$it", "Track $it", "Artist", durationSeconds = 180.0) }
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val cache = MediaCacheManager(context)
    private val menus = Menus()
    private val library = Library()
    private val changedPages = mutableListOf<String>()
    private val foundCounts = mutableListOf<Pair<String, Int>>()
    private var downloadPath: String? = null
    private lateinit var controller: TiTubePlayerController
    private lateinit var session: MediaLibrarySession
    private lateinit var car: MediaBrowser

    @Before
    fun setUp() {
        shadowOf(context as Application)
            .declareComponentUnbindable(ComponentName(context, TiTubeMediaSessionService::class.java))
        controller = TiTubePlayerController(
            context = context,
            resolver = object : StreamResolver {
                override suspend fun resolve(videoId: String, maxHeight: Int) = throw IOException()
                // Tracks stay loading: one that fails would be skipped.
                override suspend fun resolveAudioOnly(videoId: String): ResolvedAudioStream = awaitCancellation()
            },
            mediaCache = cache,
            sponsorBlock = SponsorBlockClient(),
            settingsProvider = { PlaybackSettingsData(sponsorBlockEnabled = false) },
            saveSubtitlesPreference = {},
            offlineFilePath = { downloadPath },
            loadPosition = { null },
            savePosition = { _, _ -> },
            recordWatch = {},
            recordMusicPlay = {},
            fetchRadioQueue = { emptyList() },
        )
        val music = MusicSession(
            menus = menus,
            controller = controller,
            library = library,
            artworkUri = { if (it.startsWith("https://art/")) Uri.parse("content://art/x") else null },
            text = { MusicSessionText("Like", "Unlike", "Shuffle", "Repeat", "Cannot play", "Cannot load", "No results") },
        )
        session = MediaLibrarySession.Builder(context, SharedExoPlayerHolder.sessionPlayer!!, music.callback(context, scope))
            .build()
        music.keepUpToDate(session, scope)
        car = MediaBrowser.Builder(context, session.token)
            .setListener(object : MediaBrowser.Listener {
                override fun onChildrenChanged(browser: MediaBrowser, parentId: String, count: Int, params: LibraryParams?) {
                    changedPages += parentId
                }

                override fun onSearchResultChanged(browser: MediaBrowser, query: String, count: Int, params: LibraryParams?) {
                    foundCounts += query to count
                }
            })
            .buildAsync().result()
        idle()
    }

    @After
    fun tearDown() {
        car.release()
        session.release()
        scope.cancel()
        controller.release()
        SharedExoPlayerHolder.release()
        cache.release()
        idle()
    }

    private fun idle() = shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(50))

    private fun <T> ListenableFuture<T>.result(): T {
        val deadline = System.nanoTime() + 5_000_000_000L
        while (!isDone && System.nanoTime() < deadline) idle()
        return get(0, TimeUnit.SECONDS)
    }

    private fun rows(page: String, index: Int = 0, size: Int = 100): List<MediaItem> =
        car.getChildren(page, index, size, null).result().value!!

    private fun choose(id: String) {
        car.setMediaItem(MediaItem.Builder().setMediaId(id).build())
        car.prepare()
        car.play()
        idle()
    }

    private val queue get() = controller.state.value.queue

    @Test
    fun theRootLeadsToTheTabs() {
        val root = car.getLibraryRoot(null).result()
        assertEquals(LibraryResult.RESULT_SUCCESS, root.resultCode)
        val tabs = rows(root.value!!.mediaId)
        assertEquals(listOf("library", "discover"), tabs.map { it.mediaId })
        assertTrue(tabs.all { it.mediaMetadata.isBrowsable == true && it.mediaMetadata.isPlayable == false })
        assertEquals(
            "android.resource://${context.packageName}/drawable/ic_browse_library",
            tabs[0].mediaMetadata.artworkUri.toString(),
        )
        assertEquals(
            MediaConstants.EXTRAS_VALUE_CONTENT_STYLE_GRID_ITEM,
            tabs[1].mediaMetadata.extras!!.getInt(MediaConstants.EXTRAS_KEY_CONTENT_STYLE_BROWSABLE),
        )
    }

    @Test
    fun rowsCarryWhatACarShows() {
        val row = rows("library")[1].mediaMetadata
        assertEquals("Track 1", row.title)
        assertEquals("Artist", row.subtitle)
        assertEquals("content://art/x", row.artworkUri.toString())
        assertTrue(row.isPlayable!!)
        assertEquals("Heading", row.extras!!.getString(MediaConstants.EXTRAS_KEY_CONTENT_STYLE_GROUP_TITLE))
        assertEquals(1L, row.extras!!.getLong(MediaConstants.EXTRAS_KEY_IS_EXPLICIT))
        // Pictures from anywhere else never reach the car.
        assertEquals("android.resource", rows("library")[2].mediaMetadata.artworkUri!!.scheme)
    }

    @Test
    fun longPagesCanBeReadInParts() {
        assertEquals(listOf("play 2", "play 3"), rows("library", index = 1, size = 2).map { it.mediaId })
        assertEquals(listOf("play 4"), rows("library", index = 2, size = 2).map { it.mediaId })
        assertTrue(rows("library", index = 9, size = 2).isEmpty())
    }

    @Test
    fun aPageThatCannotLoadIsAnError() {
        assertEquals(SessionError.ERROR_IO, car.getChildren("discover", 0, 10, null).result().resultCode)
        assertEquals(SessionError.ERROR_BAD_VALUE, car.getChildren("nowhere", 0, 10, null).result().resultCode)
        assertEquals("A page that never answers", SessionError.ERROR_IO, car.getChildren("slow", 0, 10, null).result().resultCode)
    }

    @Test
    fun choosingARowPlaysItsWholeList() {
        choose("play 2")
        assertEquals(tracks, queue)
        assertEquals(2, controller.state.value.currentQueueIndex)
        assertFalse(controller.state.value.downloadedQueue)
        assertTrue(controller.wantsPlayback)
        assertEquals(PlayerPresentation.MINIMIZED, controller.state.value.presentation)
        assertEquals(5, car.mediaItemCount)
        assertEquals(tracks[2].id, car.currentMediaItem?.mediaId)
    }

    @Test
    fun shuffleKeepsEveryTrack() {
        choose("shuffle")
        assertTrue(controller.state.value.isShuffled)
        assertEquals(tracks.toSet(), queue.toSet())
        assertEquals(0, controller.state.value.currentQueueIndex)
        controller.toggleShuffle()
        assertEquals(tracks, queue)
    }

    @Test
    fun downloadsPlayFromTheChosenOneOn() {
        downloadPath = "/dev/null"
        choose("downloaded")
        assertEquals(tracks.drop(3) + tracks.take(3), queue)
        assertTrue(controller.state.value.downloadedQueue)
    }

    @Test
    fun aRowThatIsGoneChangesNothing() {
        choose("play 1")
        choose("gone")
        choose("broken")
        assertEquals(tracks[1].id, controller.state.value.currentTrack?.id)
        // The one who asked shows the queue again, and can follow it from there.
        assertEquals(5, car.mediaItemCount)
        controller.nextTrack()
        idle()
        assertEquals(tracks[2].id, car.currentMediaItem?.mediaId)
    }

    @Test
    fun buttonsFollowTheTrack() {
        assertTrue(car.mediaButtonPreferences.isEmpty())
        choose("play 1")
        fun icons() = car.mediaButtonPreferences.map { it.icon }
        fun press(index: Int) {
            car.sendCustomCommand(car.mediaButtonPreferences[index].sessionCommand!!, Bundle.EMPTY).result()
            idle()
        }
        assertEquals(
            listOf(CommandButton.ICON_HEART_UNFILLED, CommandButton.ICON_SHUFFLE_OFF, CommandButton.ICON_REPEAT_OFF),
            icons(),
        )
        press(0)
        assertEquals(listOf(tracks[1]), library.likedTracks.value)
        press(1)
        press(2)
        assertEquals(
            listOf(CommandButton.ICON_HEART_FILLED, CommandButton.ICON_SHUFFLE_ON, CommandButton.ICON_REPEAT_ALL),
            icons(),
        )
        assertTrue(controller.state.value.isShuffled)
        press(0)
        assertTrue(library.likedTracks.value.isEmpty())
    }

    @Test
    fun openPagesAreRefreshed() {
        listOf("library", "playlist/local/a", "other").forEach { car.subscribe(it, null).result() }
        idle()
        changedPages.clear()
        menus.changedPages.tryEmit(setOf("library", "playlist/local/", "closed"))
        idle()
        assertEquals(setOf("library", "playlist/local/a"), changedPages.toSet())
    }

    @Test
    fun theQueueCannotBeEditedFromOutside() = assertFalse(car.isCommandAvailable(Player.COMMAND_CHANGE_MEDIA_ITEMS))

    // MARK: - Search and voice

    private fun say(words: String, details: Bundle = Bundle.EMPTY) {
        val request = MediaItem.RequestMetadata.Builder().setSearchQuery(words).setExtras(details).build()
        car.setMediaItem(MediaItem.Builder().setRequestMetadata(request).build())
        car.play()
        idle()
    }

    @Test
    fun searchResultsAreAnnouncedThenRead() {
        assertEquals(LibraryResult.RESULT_SUCCESS, car.search("track", null).result().resultCode)
        idle()
        assertEquals(listOf("track" to 5), foundCounts)
        assertEquals(listOf("play 2", "play 3"), car.getSearchResult("track", 1, 2, null).result().value!!.map { it.mediaId })
        assertEquals("The search is not run again", listOf("track"), menus.searches)
    }

    @Test
    fun aFailedSearchFindsNothing() {
        car.search("broken", null).result()
        idle()
        assertEquals(listOf("broken" to 0), foundCounts)
        assertTrue(car.getSearchResult("broken", 0, 10, null).result().value!!.isEmpty())
    }

    @Test
    fun wordsPlayWhatTheyName() {
        val details = Bundle().apply {
            putString(MediaStore.EXTRA_MEDIA_TITLE, "Track 3")
            putString(MediaStore.EXTRA_MEDIA_ARTIST, "Artist")
        }
        say("play track 3 by artist", details)
        assertEquals(listOf(MusicRequest("play track 3 by artist", title = "Track 3", artist = "Artist")), menus.requests)
        assertEquals(tracks[3].id, controller.state.value.currentTrack?.id)
        assertTrue(controller.wantsPlayback)
        say("nothing")
        assertEquals("Finding nothing changes nothing", tracks[3].id, controller.state.value.currentTrack?.id)
        assertEquals(5, car.mediaItemCount)
    }

    @Test
    fun anyMusicCarriesOnWithTheQueue() {
        choose("play 1")
        car.pause()
        idle()
        assertFalse(controller.wantsPlayback)
        say("")
        assertTrue(controller.wantsPlayback)
        assertEquals(tracks[1].id, controller.state.value.currentTrack?.id)
        assertEquals(5, car.mediaItemCount)
        assertTrue(menus.requests.isEmpty())
    }

    @Test
    fun anyMusicStartsSomethingWithoutAQueue() {
        say("")
        assertEquals(1, menus.requests.size)
        assertEquals(tracks[3].id, controller.state.value.currentTrack?.id)
    }

    private inner class Menus : MusicBrowsing {
        override val changedPages = MutableSharedFlow<Set<String>>(extraBufferCapacity = 1)
        override val tabs = listOf(
            BrowseEntry("library", "Library", icon = BrowseIcon.LIBRARY, opensPage = true),
            BrowseEntry("discover", "Discover", icon = BrowseIcon.DISCOVER, opensPage = true, prefersPictures = true),
        )

        override suspend fun page(id: String): List<BrowseEntry>? = when (id) {
            "library" -> tracks.mapIndexed { index, track ->
                BrowseEntry(
                    id = "play $index", title = track.title, subtitle = track.artist,
                    artworkUrl = if (index == 1) "https://art/x" else "https://elsewhere/x",
                    icon = BrowseIcon.TRACK, group = "Heading", isExplicit = index == 1,
                )
            }
            "discover" -> throw IOException("No connection")
            "slow" -> awaitCancellation()
            else -> null
        }

        override suspend fun selection(id: String): MusicSelection? = when {
            id.startsWith("play ") -> MusicSelection(tracks, id.removePrefix("play ").toInt())
            id == "shuffle" -> MusicSelection(tracks, isShuffled = true)
            id == "downloaded" -> MusicSelection(tracks, 3, isDownloaded = true)
            id == "broken" -> throw IOException("No connection")
            else -> null
        }

        val searches = mutableListOf<String>()
        override suspend fun search(text: String): List<BrowseEntry> {
            searches += text
            return if (text == "broken") throw IOException("No connection") else page("library")!!
        }

        val requests = mutableListOf<MusicRequest>()
        override suspend fun selection(request: MusicRequest): MusicSelection? {
            requests += request
            return MusicSelection(tracks, 3).takeIf { request.text != "nothing" }
        }
    }

    private class Library : MusicLibraryStore {
        override val followedArtists = MutableStateFlow(emptyList<MusicArtist>())
        override val likedTracks = MutableStateFlow(emptyList<MusicTrack>())
        override val musicHistory = MutableStateFlow(emptyList<MusicTrack>())
        override val playlists = MutableStateFlow(emptyList<MusicPlaylist>())
        override fun isTrackLiked(videoId: String) = likedTracks.value.any { it.id == videoId }
        override suspend fun setFollowed(artist: MusicArtist, followed: Boolean) = Unit
        override suspend fun setLiked(liked: Boolean, track: MusicTrack) {
            likedTracks.value = likedTracks.value.filter { it.id != track.id } + listOfNotNull(track.takeIf { liked })
        }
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
}
