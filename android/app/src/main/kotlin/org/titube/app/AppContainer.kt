package org.titube.app

import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.net.Uri
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import org.titube.core.MusicTrack
import org.titube.core.OfflineVideo
import org.titube.core.PlayerPresentation
import org.titube.core.SharedVideoLink
import org.titube.core.VideoSummary
import org.titube.core.VideoTabs
import org.titube.core.YouTubeID
import org.titube.designsystem.ArtworkProvider
import org.titube.designsystem.R
import org.titube.feature.CarMusicMenu
import org.titube.feature.CarMusicText
import org.titube.playback.LikedMusicOfflineSync
import org.titube.playback.MediaCacheManager
import org.titube.playback.MusicQueueStore
import org.titube.playback.MusicSession
import org.titube.playback.MusicSessionText
import org.titube.playback.NewPipeStreamResolver
import org.titube.playback.RemoteTVClient
import org.titube.playback.SharedExoPlayerHolder
import org.titube.playback.SponsorBlockClient
import org.titube.playback.TabSessionJournal
import org.titube.playback.TiTubePlayerController
import org.titube.playback.WorkManagerOfflineLibrary
import org.titube.storage.DataStorePlaybackSettings
import org.titube.storage.RoomLibraryStore
import org.titube.storage.TiTubeDatabase
import org.titube.ytdata.YouTubeCatalog
import org.titube.ytdata.YouTubeMusicCatalog
import org.titube.ytdata.YouTubeMusicImport
import org.titube.ytdata.YouTubeSubscriptionSync

/**
 * Application composition root wiring concrete storage, catalog, playback, offline, TV, and OAuth services.
 */
class AppContainer(context: Context) {
    private val appContext = context.applicationContext
    val appScope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    val database = TiTubeDatabase.create(appContext)
    val libraryStore = RoomLibraryStore(database)
    val settingsStore = DataStorePlaybackSettings(appContext)

    val catalog = YouTubeCatalog()
    val musicCatalog = YouTubeMusicCatalog()

    val streamResolver = NewPipeStreamResolver()
    val mediaCache = MediaCacheManager(appContext)
    val sponsorBlock = SponsorBlockClient()
    val offlineLibrary = WorkManagerOfflineLibrary(appContext)
    val videoTabs = VideoTabs(store = libraryStore)
    val tabJournal = TabSessionJournal(appContext)

    val remoteTV = RemoteTVClient(appContext)
    val oauthBackend = AppAuthYouTubeBackend(appContext)
    val subscriptionSync = YouTubeSubscriptionSync(store = libraryStore, auth = oauthBackend)
    val musicImport = YouTubeMusicImport(sync = subscriptionSync, musicLibrary = libraryStore)
    val watchReporter = YouTubeWatchReporter()

    @Suppress("unused")
    val likedMusicSync = LikedMusicOfflineSync(
        musicLibrary = libraryStore,
        offlineLibrary = offlineLibrary,
        settingsStore = settingsStore,
    )

    val playerController: TiTubePlayerController
    val musicSession: MusicSession

    init {
        SharedExoPlayerHolder.sessionActivityIntent = {
            val intent = Intent(appContext, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            }
            PendingIntent.getActivity(
                appContext,
                0,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        }

        playerController = TiTubePlayerController(
            context = appContext,
            resolver = streamResolver,
            mediaCache = mediaCache,
            sponsorBlock = sponsorBlock,
            settingsProvider = { settingsStore.settings.value },
            saveSubtitlesPreference = { enabled ->
                appScope.launch { settingsStore.update { it.copy(subtitlesEnabled = enabled) } }
            },
            offlineFilePath = { videoId -> offlineLibrary.localFilePath(videoId) },
            loadPosition = { videoId -> libraryStore.position(videoId) },
            savePosition = { seconds, videoId -> libraryStore.savePosition(seconds, videoId) },
            recordWatch = { video -> libraryStore.recordWatch(video) },
            recordMusicPlay = { track -> libraryStore.recordMusicPlay(track) },
            fetchRadioQueue = { videoId -> musicCatalog.radioQueue(videoId) },
            videoTabs = videoTabs,
            journal = tabJournal,
            queueStore = MusicQueueStore(appContext),
            musicErrorMessage = { appContext.getString(R.string.music_playback_error) },
            artworkUri = { ArtworkProvider.contentUri(appContext, it) ?: Uri.parse(it) },
        )
        musicSession = MusicSession(
            menus = CarMusicMenu(
                library = libraryStore,
                offline = offlineLibrary,
                catalog = musicCatalog,
                currentTrack = { playerController.state.value.currentTrack },
                text = { CarMusicText.from(appContext) },
            ),
            controller = playerController,
            library = libraryStore,
            artworkUri = { ArtworkProvider.contentUri(appContext, it) },
            text = {
                MusicSessionText(
                    like = appContext.getString(R.string.music_like),
                    unlike = appContext.getString(R.string.music_unlike),
                    shuffle = appContext.getString(R.string.action_shuffle),
                    repeat = appContext.getString(R.string.music_repeat),
                    playbackError = appContext.getString(R.string.music_playback_error),
                    loadingError = appContext.getString(R.string.music_reconnect),
                    noResults = appContext.getString(R.string.music_no_results),
                )
            },
        )

        SharedExoPlayerHolder.musicSession = musicSession

        offlineLibrary.playingId = { playerController.occupiedFileId }
        playerController.onFileReleased = { appScope.launch(Dispatchers.IO) { offlineLibrary.finishRemovals() } }
        playerController.restoreLastSession()
    }

    fun openSharedVideoLink(link: SharedVideoLink) {
        appScope.launch {
            val current = playerController.state.value.current
            val video = if (current != null && current.id == link.videoId) {
                current
            } else {
                val details = runCatching { catalog.details(link.videoId) }.getOrNull()
                val base = details?.summary ?: VideoSummary(id = link.videoId)
                base.copy(
                    title = base.title.ifEmpty { "YouTube Video · ${link.videoId}" },
                    thumbnailUrl = base.thumbnailUrl ?: YouTubeID.defaultThumbnailUrl(link.videoId),
                )
            }
            playerController.openInTab(video)
            link.startSeconds?.let { playerController.seekTo(it) }
        }
    }

    fun openDirectLinkText(raw: String): Boolean {
        val link = SharedVideoLink.parseSharedText(raw) ?: return false
        openSharedVideoLink(link)
        return true
    }

    fun playOfflineDownload(saved: OfflineVideo) {
        if (saved.quality.isAudioOnly) {
            playerController.playDownloadedMusic(listOf(MusicTrack.fromVideo(saved.video)), shuffled = false)
            playerController.setPresentation(PlayerPresentation.EXPANDED)
        } else {
            playerController.play(saved.video)
        }
    }
}
