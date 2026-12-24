package org.titube.playback

import android.app.Application
import android.content.ComponentName
import android.content.Context
import android.os.Looper
import androidx.media3.common.Player
import androidx.test.core.app.ApplicationProvider
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import okhttp3.OkHttpClient
import okhttp3.mockwebserver.Dispatcher
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.RecordedRequest
import okhttp3.mockwebserver.SocketPolicy
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.titube.core.*
import java.io.File
import java.io.IOException
import java.time.Duration

/** Music playing with nobody looking at the app: in the car, or with the device locked. */
@RunWith(RobolectricTestRunner::class)
class UnattendedMusicTests {
    private val context = ApplicationProvider.getApplicationContext<Context>()
    private val tracks = (0..4).map { MusicTrack("TiMusic000$it", "Track $it", "Artist", durationSeconds = 180.0) }
    private val players = mutableListOf<TiTubePlayerController>()
    private var cache = MediaCacheManager(context)

    /** Finds a stream for every track, except the ones marked as failing. The streams themselves are never read. */
    private class PartialResolver(var failing: Set<String> = emptySet()) : StreamResolver {
        val calls = mutableListOf<String>()
        override suspend fun resolve(videoId: String, maxHeight: Int) = throw IOException("Not a video test")
        override suspend fun resolveAudioOnly(videoId: String): ResolvedAudioStream {
            calls += videoId
            if (videoId in failing) throw IOException("Unavailable")
            return ResolvedAudioStream(id = "a", url = "https://titube.invalid/$videoId.m4a", title = "Audio")
        }
    }

    private fun store() = MusicQueueStore(context, CoroutineScope(Dispatchers.Unconfined))

    private fun player(
        resolver: StreamResolver,
        store: MusicQueueStore? = store(),
        radio: List<MusicTrack> = emptyList(),
        offline: (String) -> String? = { null },
    ) = TiTubePlayerController(
        context = context,
        resolver = resolver,
        mediaCache = cache,
        sponsorBlock = SponsorBlockClient(),
        settingsProvider = { PlaybackSettingsData(sponsorBlockEnabled = false) },
        saveSubtitlesPreference = {},
        offlineFilePath = offline,
        loadPosition = { null },
        savePosition = { _, _ -> },
        recordWatch = {},
        recordMusicPlay = {},
        fetchRadioQueue = { radio },
        queueStore = store,
        musicErrorMessage = { "Cannot play" },
    ).also { players += it }

    private val TiTubePlayerController.trackId get() = state.value.currentTrack?.id

    /** Ends the app's run: the next controller gets a new player, and finds only what was saved. */
    private fun relaunch() {
        players.forEach { it.release() }
        players.clear()
        SharedExoPlayerHolder.release()
        cache.release()
        cache = MediaCacheManager(context)
    }

    private fun waitUntil(condition: () -> Boolean) {
        val deadline = System.nanoTime() + 5_000_000_000L
        while (!condition() && System.nanoTime() < deadline) {
            // The player's own thread waits on the simulated clock.
            shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(20))
            Thread.sleep(10)
        }
        assertTrue(condition())
    }

    /** Gives each request for a track its own link, the first [refused] of which the server turns down. */
    private fun withServer(refused: Int, test: (MutableList<String>, StreamResolver) -> Unit) {
        val server = MockWebServer()
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse =
                if (request.requestUrl!!.queryParameter("link")!!.toInt() <= refused) MockResponse().setResponseCode(403)
                else MockResponse().setSocketPolicy(SocketPolicy.NO_RESPONSE)
        }
        server.start()
        cache = MediaCacheManager(context, OkHttpClient())
        val calls = mutableListOf<String>()
        try {
            test(calls, object : StreamResolver {
                override suspend fun resolve(videoId: String, maxHeight: Int) = throw IOException()
                override suspend fun resolveAudioOnly(videoId: String): ResolvedAudioStream {
                    calls += videoId
                    val url = server.url("/$videoId?link=${calls.count { it == videoId }}").toString()
                    return ResolvedAudioStream(id = "a", url = url, title = "Audio")
                }
            })
        } finally {
            relaunch()
            server.shutdown()
        }
    }

    @Before
    fun setUp() {
        // The simulated system cannot connect to the media service.
        shadowOf(context as Application)
            .declareComponentUnbindable(ComponentName(context, TiTubeMediaSessionService::class.java))
    }

    @After
    fun tearDown() = relaunch()

    @Test
    fun aTrackThatCannotPlayIsSkipped() {
        val resolver = PartialResolver(failing = setOf(tracks[0].id))
        val player = player(resolver)
        player.playMusic(tracks[0], tracks)
        assertEquals(tracks[1].id, player.trackId)
        assertNull(player.state.value.playbackError)
        assertEquals(tracks[1].id, player.exoPlayer.currentMediaItem?.mediaId)
        assertTrue(player.exoPlayer.playWhenReady)
    }

    @Test
    fun repeatedFailuresComeBackToTheFirstTrackAndPlayTriesAgain() {
        val resolver = PartialResolver(failing = tracks.map { it.id }.toSet())
        val player = player(resolver)
        player.playMusic(tracks[1], tracks)
        assertEquals(tracks.subList(1, 4).map { it.id }, resolver.calls)
        assertEquals(tracks[1].id, player.trackId)
        assertEquals("Cannot play", player.state.value.playbackError)
        assertFalse(player.state.value.isLoading)
        assertFalse(player.wantsPlayback)

        resolver.failing = emptySet()
        player.togglePlay()
        assertEquals(tracks[1].id, player.exoPlayer.currentMediaItem?.mediaId)
        assertNull(player.state.value.playbackError)
        assertTrue(player.exoPlayer.playWhenReady)
    }

    @Test
    fun aRepeatedTrackThatFailsIsNotLeft() {
        val player = player(PartialResolver(failing = setOf(tracks[0].id)))
        player.setRepeatMode(RepeatMode.ONE)
        player.playMusic(tracks[0], tracks)
        assertEquals(tracks[0].id, player.trackId)
        assertEquals("Cannot play", player.state.value.playbackError)
    }

    @Test
    fun anUnreadableFileIsSkippedWithoutTheWebPlayer() {
        val broken = File(context.cacheDir, "broken.m4a").apply { writeText("not audio") }
        val player = player(PartialResolver(), offline = { if (it == tracks[0].id) broken.path else null })
        player.playMusic(tracks[0], tracks)
        waitUntil { player.trackId != tracks[0].id }
        assertEquals(tracks[1].id, player.trackId)
        assertFalse(player.state.value.usingFallback)
    }

    @Test
    fun aRefusedLinkIsReplacedRatherThanTheTrackSkipped() = withServer(refused = 1) { calls, resolver ->
        val player = player(resolver)
        player.playMusic(tracks[0], tracks)
        waitUntil { calls.size == 2 }
        assertEquals(listOf(tracks[0].id, tracks[0].id), calls)
        assertEquals(tracks[0].id, player.trackId)
        assertNull(player.state.value.playbackError)
        assertTrue(player.exoPlayer.playWhenReady)
    }

    @Test
    fun aTrackWhoseLinksAreAllRefusedIsSkipped() = withServer(refused = 3) { calls, resolver ->
        val player = player(resolver)
        player.playMusic(tracks[0], tracks)
        waitUntil { player.trackId == tracks[1].id }
        assertEquals(List(3) { tracks[0].id } + tracks[1].id, calls)
    }

    @Test
    fun theQueueComesBackPausedAndLoadsOnlyWhenPlayed() {
        val first = player(PartialResolver())
        first.playMusic(tracks[0], tracks)
        first.playQueueIndex(2)
        first.cycleRepeatMode()
        store().savePosition(42.0, tracks[2].id)
        relaunch()

        val resolver = PartialResolver()
        val player = player(resolver)
        player.restoreLastSession()
        val state = player.state.value
        assertEquals(PlaybackMode.MUSIC, state.mode)
        assertEquals(PlayerPresentation.MINIMIZED, state.presentation)
        assertEquals(tracks, state.queue)
        assertEquals(tracks[2].id, player.trackId)
        assertEquals(RepeatMode.ALL, state.repeatMode)
        assertEquals(42.0, state.positionSeconds, 0.01)
        assertFalse(state.isPlaying || state.isLoading)
        assertTrue(resolver.calls.isEmpty())
        assertEquals(0, player.exoPlayer.mediaItemCount)

        player.seekTo(60.0)
        player.togglePlay()
        assertEquals(listOf(tracks[2].id), resolver.calls)
        assertEquals(60_000L, player.exoPlayer.currentPosition)
        assertTrue(player.exoPlayer.playWhenReady)
    }

    @Test
    fun aTrackThatHadEndedStartsOver() {
        player(PartialResolver()).playMusic(tracks[0], tracks)
        store().savePosition(179.0, tracks[0].id)
        relaunch()
        val player = player(PartialResolver())
        player.restoreLastSession()
        assertEquals(0.0, player.state.value.positionSeconds, 0.0)
    }

    @Test
    fun aDownloadedQueueComesBackWithoutTheFilesRemovedSince() {
        val file = File(context.cacheDir, "local.m4a").apply { writeText("audio") }.path
        val first = player(PartialResolver(), offline = { file })
        first.playDownloadedMusic(tracks, shuffled = false)
        first.playQueueIndex(2)
        relaunch()
        val player = player(PartialResolver(), offline = { if (it == tracks[0].id) null else file })
        player.restoreLastSession()
        assertTrue(player.state.value.downloadedQueue)
        assertEquals(tracks.drop(1), player.state.value.queue)
        assertEquals(tracks[2].id, player.trackId)
    }

    @Test
    fun closingThePlayerOrStartingAVideoForgetsTheQueue() {
        val player = player(PartialResolver())
        player.playMusic(tracks[0], tracks)
        assertNotNull(store().load())
        player.play(tracks[1].toVideoSummary())
        assertNull(store().load())
        player.playMusic(tracks[0], tracks)
        assertNotNull(store().load())
        player.close()
        assertNull(store().load())
    }

    @Test
    fun pausingWhileATrackLoadsKeepsItPaused() {
        val gate = kotlinx.coroutines.CompletableDeferred<Unit>()
        val player = player(object : StreamResolver {
            override suspend fun resolve(videoId: String, maxHeight: Int) = throw IOException()
            override suspend fun resolveAudioOnly(videoId: String): ResolvedAudioStream {
                gate.await()
                return ResolvedAudioStream(id = "a", url = "https://titube.invalid/a.m4a", title = "Audio")
            }
        })
        player.playMusic(tracks[0], tracks)
        assertTrue(player.state.value.isLoading)
        player.togglePlay()
        gate.complete(Unit)
        shadowOf(Looper.getMainLooper()).idle()
        assertEquals(1, player.exoPlayer.mediaItemCount)
        assertFalse(player.exoPlayer.playWhenReady)
    }

    @Test
    fun theRadioCarriesOnPastTheLastTrack() {
        val player = player(PartialResolver(), radio = listOf(tracks[4]))
        player.setAutoRadioEnabled(false)
        player.playMusic(tracks[0], tracks.take(1))
        assertFalse(player.state.value.canPlayNextMusic)
        player.setAutoRadioEnabled(true)
        assertTrue(player.state.value.canPlayNextMusic)
        player.nextTrack()
        assertEquals(tracks[4].id, player.trackId)
    }

    @Test
    fun goingBackFromTheFirstTrackStartsItOver() {
        val player = player(PartialResolver())
        player.playMusic(tracks[0], tracks)
        player.seekTo(2.0)
        player.previousTrack()
        assertEquals(tracks[0].id, player.trackId)
        assertEquals(0L, player.exoPlayer.currentPosition)
        assertEquals(Player.STATE_BUFFERING, player.exoPlayer.playbackState)
    }

    // MARK: - What the system sees

    /** Reads the session player as the system would, once pending changes are delivered. */
    private val session: Player
        get() {
            shadowOf(Looper.getMainLooper()).idle()
            return SharedExoPlayerHolder.sessionPlayer!!
        }

    @Test
    fun theSystemSeesTheWholeQueue() {
        val player = player(PartialResolver())
        player.playMusic(tracks[1], tracks)
        assertEquals(tracks.map { it.id }, (0 until session.mediaItemCount).map { session.getMediaItemAt(it).mediaId })
        assertEquals(1, session.currentMediaItemIndex)
        assertEquals("Track 1", session.mediaMetadata.title)
        assertEquals(180_000L, session.duration)
        assertTrue(session.playWhenReady)
        assertEquals(Player.STATE_BUFFERING, session.playbackState)
        assertFalse(session.isCommandAvailable(Player.COMMAND_CHANGE_MEDIA_ITEMS))
    }

    @Test
    fun theSystemButtonsMoveThroughTheQueue() {
        val player = player(PartialResolver())
        player.playMusic(tracks[0], tracks)
        session.seekToNext()
        assertEquals(tracks[1].id, player.trackId)
        session.seekToPrevious()
        assertEquals(tracks[0].id, player.trackId)
        session.seekToDefaultPosition(3)
        assertEquals(tracks[3].id, player.trackId)
        assertEquals(3, session.currentMediaItemIndex)
        session.seekTo(30_000)
        assertEquals(30_000L, player.exoPlayer.currentPosition)
        session.pause()
        assertFalse(player.exoPlayer.playWhenReady)
        session.play()
        assertTrue(player.exoPlayer.playWhenReady)
    }

    @Test
    fun theSystemNextButtonStartsTheRadioAfterTheLastTrack() {
        val player = player(PartialResolver(), radio = listOf(tracks[4]))
        player.setAutoRadioEnabled(false)
        player.playMusic(tracks[0], tracks.take(1))
        player.setAutoRadioEnabled(true)
        session.seekToNext()
        assertEquals(tracks[4].id, player.trackId)
        assertEquals(2, session.mediaItemCount)
    }

    @Test
    fun theSystemFollowsAndChangesShuffleAndRepeat() {
        val player = player(PartialResolver())
        player.playMusic(tracks[0], tracks)
        session.shuffleModeEnabled = true
        session.repeatMode = Player.REPEAT_MODE_ONE
        assertTrue(player.state.value.isShuffled)
        assertEquals(RepeatMode.ONE, player.state.value.repeatMode)
        session.shuffleModeEnabled = false
        assertEquals(tracks, player.state.value.queue)
        player.cycleRepeatMode()
        assertEquals(Player.REPEAT_MODE_OFF, session.repeatMode)
    }

    @Test
    fun aRestoredQueueIsShownPausedAndCanBeResumed() {
        player(PartialResolver()).playMusic(tracks[2], tracks)
        store().savePosition(42.0, tracks[2].id)
        relaunch()
        val player = player(PartialResolver())
        player.restoreLastSession()
        assertEquals(Player.STATE_READY, session.playbackState)
        assertFalse(session.playWhenReady)
        assertEquals(2, session.currentMediaItemIndex)
        assertEquals(42_000L, session.currentPosition)
        player.seekTo(50.0)
        assertEquals(50_000L, session.currentPosition)
        session.seekTo(42_000)
        session.play()
        assertEquals(tracks[2].id, player.exoPlayer.currentMediaItem?.mediaId)
        assertEquals(42_000L, player.exoPlayer.currentPosition)
        assertTrue(session.playWhenReady)
    }

    @Test
    fun aFailureIsReportedAndPlayTriesAgain() {
        val resolver = PartialResolver(failing = tracks.map { it.id }.toSet())
        val player = player(resolver)
        player.playMusic(tracks[0], tracks)
        assertEquals("Cannot play", session.playerError?.message)
        assertEquals(Player.STATE_IDLE, session.playbackState)
        resolver.failing = emptySet()
        session.prepare()
        session.play()
        assertNull(session.playerError)
        assertEquals(tracks[0].id, player.exoPlayer.currentMediaItem?.mediaId)
    }

    @Test
    fun theSameTrackCanBeQueuedTwice() {
        val player = player(PartialResolver())
        player.playMusic(tracks[0], tracks.take(2))
        player.appendToQueue(tracks[0])
        assertEquals(3, session.mediaItemCount)
        session.seekToDefaultPosition(2)
        assertEquals(2, player.state.value.currentQueueIndex)
        assertEquals(2, session.currentMediaItemIndex)
    }

    @Test
    fun aVideoIsStillASingleItem() {
        val player = player(PartialResolver())
        player.playMusic(tracks[0], tracks)
        player.play(tracks[1].toVideoSummary())
        assertEquals(player.exoPlayer.mediaItemCount, session.mediaItemCount)
        assertTrue(session.mediaItemCount <= 1)
    }
}
