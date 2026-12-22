package org.titube.app

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.systemBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Bookmark
import androidx.compose.material.icons.filled.Download
import androidx.compose.material.icons.filled.Headphones
import androidx.compose.material.icons.automirrored.filled.LibraryBooks
import androidx.compose.material.icons.filled.MusicNote
import androidx.compose.material.icons.filled.PlayCircle
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.filled.Tab
import androidx.compose.material.icons.filled.Tv
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.NavigationRail
import androidx.compose.material3.NavigationRailItem
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import org.titube.core.ChannelSummary
import org.titube.core.MusicTrack
import org.titube.core.OfflineQuality
import org.titube.core.PlayerPresentation
import org.titube.core.VideoSummary
import org.titube.designsystem.LocalTiTubeColors
import org.titube.designsystem.LocalTiTubeLayoutMode
import org.titube.designsystem.R
import org.titube.feature.AccountUiCallbacks
import org.titube.feature.AddToMusicPlaylistSheet
import org.titube.feature.ChannelScreen
import org.titube.feature.LibraryScreen
import org.titube.feature.MusicRootScreen
import org.titube.feature.MusicNavigation
import org.titube.feature.SearchScreen
import org.titube.feature.SettingsScreen
import org.titube.feature.SubscribedChannelsScreen
import org.titube.feature.SubscriptionsFeedScreen
import org.titube.playerui.PlayerOverlay
import org.titube.playerui.TVSessionView

private enum class MainTab { VIDEOS, MUSIC, LIBRARY, TV }

private sealed interface OverlayRoute {
    data object Search : OverlayRoute
    data object Settings : OverlayRoute
    data object MusicDownloads : OverlayRoute
    data object SubscribedChannels : OverlayRoute
    data object SubscriptionsFeed : OverlayRoute
    data class Channel(val channel: ChannelSummary) : OverlayRoute
}

private data class TvSheetPayload(
    val videos: List<VideoSummary>,
    val startSeconds: Double = 0.0,
)

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun TiTubeRootScreen(
    container: AppContainer,
    isFullscreen: Boolean,
    isInPiPMode: Boolean,
    onToggleFullscreen: () -> Unit,
    onEnterPiP: () -> Unit,
) {
    val colors = LocalTiTubeColors.current
    val layoutMode = LocalTiTubeLayoutMode.current
    val scope = rememberCoroutineScope()

    val settings by container.settingsStore.settings.collectAsState()
    val playerState by container.playerController.state.collectAsState()
    val tvState by container.remoteTV.state.collectAsState()
    val syncState by container.subscriptionSync.state.collectAsState()

    val musicNav = remember { MusicNavigation() }
    val downloads by container.offlineLibrary.state.collectAsState()
    var currentTab by remember { mutableStateOf(MainTab.VIDEOS) }
    var overlayStack by remember { mutableStateOf<List<OverlayRoute>>(emptyList()) }
    var tvSheetPayload by remember { mutableStateOf<TvSheetPayload?>(null) }
    var trackForPlaylistSheet by remember { mutableStateOf<MusicTrack?>(null) }
    var feedActionVideo by remember { mutableStateOf<VideoSummary?>(null) }
    val browserHolder = remember { YouTubeBrowserHolder() }

    val hasMiniPlayer = playerState.presentation == PlayerPresentation.MINIMIZED && playerState.current != null
    val miniBarReservedDp = if (hasMiniPlayer) 78.dp else 0.dp

    // If TV activity stops while viewing TV tab, return to Videos.
    LaunchedEffect(tvState.hasReceiverActivity) {
        if (!tvState.hasReceiverActivity && currentTab == MainTab.TV) {
            currentTab = MainTab.VIDEOS
        }
    }

    // Apply default speed setting changes to live player.
    LaunchedEffect(settings.defaultSpeed) {
        container.playerController.setSpeed(settings.defaultSpeed)
    }

    // Silent YouTube watch history reporter tick every 5s while playing.
    LaunchedEffect(playerState.current?.id, playerState.isPlaying, settings.syncYouTubeWatchHistory) {
        if (!settings.syncYouTubeWatchHistory || !playerState.isPlaying || playerState.current == null) return@LaunchedEffect
        while (isActive) {
            delay(5000L)
            val s = container.playerController.state.value
            container.watchReporter.onTick(
                videoId = s.current?.id,
                positionSeconds = s.positionSeconds,
                durationSeconds = s.durationSeconds,
                isPlaying = s.isPlaying,
                enabled = settings.syncYouTubeWatchHistory,
                webView = browserHolder.webView,
            )
        }
    }

    // Predictive & standard Back handling across Fullscreen -> Expanded Player -> Overlay Stack -> WebView.
    BackHandler(
        enabled = isFullscreen ||
            playerState.presentation == PlayerPresentation.EXPANDED ||
            overlayStack.isNotEmpty() ||
            (currentTab == MainTab.VIDEOS && browserHolder.canGoBack),
    ) {
        when {
            isFullscreen -> onToggleFullscreen()
            playerState.presentation == PlayerPresentation.EXPANDED ->
                container.playerController.setPresentation(PlayerPresentation.MINIMIZED)
            overlayStack.isNotEmpty() -> overlayStack = overlayStack.dropLast(1)
            currentTab == MainTab.VIDEOS -> browserHolder.goBack()
        }
    }

    fun pushOverlay(route: OverlayRoute) {
        overlayStack = overlayStack + route
    }

    val visibleTabs = buildList {
        add(MainTab.VIDEOS)
        add(MainTab.MUSIC)
        add(MainTab.LIBRARY)
        if (tvState.hasReceiverActivity) add(MainTab.TV)
    }

    Box(modifier = Modifier.fillMaxSize().background(colors.canvas)) {
        if (!isInPiPMode) {
            val activeOverlay = overlayStack.lastOrNull()
            if (activeOverlay != null) {
                Box(modifier = Modifier.fillMaxSize().navigationBarsPadding()) {
                    when (activeOverlay) {
                        OverlayRoute.Search -> SearchScreen(
                            catalog = container.catalog,
                            library = container.libraryStore,
                            settingsStore = container.settingsStore,
                            offline = container.offlineLibrary,
                            hasTvReceiver = true,
                            bottomPadding = miniBarReservedDp,
                            onBack = { overlayStack = overlayStack.dropLast(1) },
                            onPlayVideo = { container.playerController.play(it) },
                            onOpenInBackgroundTab = { container.playerController.openInBackgroundTab(it) },
                            onOpenChannel = { pushOverlay(OverlayRoute.Channel(it)) },
                            onStreamToTv = { v -> tvSheetPayload = TvSheetPayload(listOf(v)) },
                        )

                        OverlayRoute.MusicDownloads -> Box(Modifier.systemBarsPadding()) {
                            org.titube.feature.MusicManager(
                                container.offlineLibrary, container.settingsStore, miniBarReservedDp,
                                onBack = { overlayStack = overlayStack.dropLast(1) },
                            )
                        }
                        OverlayRoute.Settings -> SettingsScreen(
                            onOpenMusicManager = { pushOverlay(OverlayRoute.MusicDownloads) },
                            settingsStore = container.settingsStore,
                            library = container.libraryStore,
                            offline = container.offlineLibrary,
                            remoteTV = container.remoteTV,
                            videoCache = container.mediaCache,
                            accountCallbacks = AccountUiCallbacks(
                                isConfigured = syncState.isConfigured,
                                isSignedIn = syncState.isSignedIn,
                                isBusy = syncState.isBusy,
                                channelName = syncState.channel?.name,
                                errorMessage = syncState.errorMessage,
                                onConnect = { scope.launch { container.subscriptionSync.connect() } },
                                onSyncNow = { scope.launch { container.subscriptionSync.refresh() } },
                                onImportMusic = { scope.launch { runCatching { container.musicImport.importAll() } } },
                                onDisconnect = { scope.launch { container.subscriptionSync.disconnect() } },
                            ),
                            versionLabel = "${BuildConfig.VERSION_NAME} (${BuildConfig.GIT_COMMIT})",
                            onBack = { overlayStack = overlayStack.dropLast(1) },
                            onOpenTvSettings = { tvSheetPayload = TvSheetPayload(emptyList()) },
                            onOpenSubscribedChannels = { pushOverlay(OverlayRoute.SubscribedChannels) },
                            onOpenSubscriptionsFeed = { pushOverlay(OverlayRoute.SubscriptionsFeed) },
                        )

                        OverlayRoute.SubscribedChannels -> SubscribedChannelsScreen(
                            library = container.libraryStore,
                            bottomPadding = miniBarReservedDp,
                            onBack = { overlayStack = overlayStack.dropLast(1) },
                            onOpenChannel = { pushOverlay(OverlayRoute.Channel(it)) },
                        )

                        OverlayRoute.SubscriptionsFeed -> SubscriptionsFeedScreen(
                            catalog = container.catalog,
                            library = container.libraryStore,
                            offline = container.offlineLibrary,
                            hasTvReceiver = true,
                            bottomPadding = miniBarReservedDp,
                            onBack = { overlayStack = overlayStack.dropLast(1) },
                            onPlayVideo = { container.playerController.play(it) },
                            onOpenInBackgroundTab = { container.playerController.openInBackgroundTab(it) },
                            onOpenChannel = { pushOverlay(OverlayRoute.Channel(it)) },
                            onStreamToTv = { v -> tvSheetPayload = TvSheetPayload(listOf(v)) },
                        )

                        is OverlayRoute.Channel -> ChannelScreen(
                            channel = activeOverlay.channel,
                            catalog = container.catalog,
                            library = container.libraryStore,
                            offline = container.offlineLibrary,
                            hasTvReceiver = true,
                            bottomPadding = miniBarReservedDp,
                            onBack = { overlayStack = overlayStack.dropLast(1) },
                            onPlayVideo = { container.playerController.play(it) },
                            onOpenInBackgroundTab = { container.playerController.openInBackgroundTab(it) },
                            onStreamToTv = { v -> tvSheetPayload = TvSheetPayload(listOf(v)) },
                        )
                    }
                }
            } else {
                Row(modifier = Modifier.fillMaxSize()) {
                    if (layoutMode.isWide) {
                        NavigationRail(
                            containerColor = colors.surface,
                            modifier = Modifier.fillMaxHeight(),
                        ) {
                            Spacer(Modifier.height(12.dp))
                            for (tab in visibleTabs) {
                                NavigationRailItem(
                                    selected = currentTab == tab,
                                    onClick = {
                                        if (tab == MainTab.VIDEOS && currentTab == MainTab.VIDEOS) {
                                            browserHolder.goHomeOrScrollTop()
                                        }
                                        currentTab = tab
                                    },
                                    icon = { Icon(tabIcon(tab), contentDescription = null) },
                                    label = { Text(tabLabel(tab)) },
                                )
                            }
                        }
                    }

                    Scaffold(
                        containerColor = colors.canvas,
                        topBar = {
                            TopAppBar(
                                colors = TopAppBarDefaults.topAppBarColors(containerColor = colors.canvas),
                                title = { Text(tabLabel(currentTab)) },
                                actions = {
                                    IconButton(onClick = { tvSheetPayload = TvSheetPayload(emptyList()) }) {
                                        Icon(
                                            imageVector = Icons.Filled.Tv,
                                            contentDescription = stringResource(R.string.tv_title),
                                            tint = if (tvState.isReachable) colors.accent else MaterialTheme.colorScheme.onSurface,
                                        )
                                    }
                                    val searching = currentTab == MainTab.MUSIC && musicNav.searching
                                    IconButton(onClick = {
                                        when {
                                            searching -> musicNav.back()
                                            currentTab == MainTab.MUSIC -> musicNav.search()
                                            else -> pushOverlay(OverlayRoute.Search)
                                        }
                                    }) {
                                        if (searching) Icon(Icons.Filled.Close, stringResource(R.string.music_close_search))
                                        else Icon(Icons.Filled.Search, contentDescription = stringResource(R.string.nav_search))
                                    }
                                    IconButton(onClick = { pushOverlay(OverlayRoute.Settings) }) {
                                        Icon(Icons.Filled.Settings, contentDescription = stringResource(R.string.nav_settings))
                                    }
                                },
                            )
                        },
                        bottomBar = {
                            if (!layoutMode.isWide) {
                                NavigationBar(containerColor = colors.surface) {
                                    for (tab in visibleTabs) {
                                        NavigationBarItem(
                                            selected = currentTab == tab,
                                            onClick = {
                                                if (tab == MainTab.VIDEOS && currentTab == MainTab.VIDEOS) {
                                                    browserHolder.goHomeOrScrollTop()
                                                }
                                                currentTab = tab
                                            },
                                            icon = { Icon(tabIcon(tab), contentDescription = null) },
                                            label = { Text(tabLabel(tab)) },
                                        )
                                    }
                                }
                            }
                        },
                        modifier = Modifier.weight(1f),
                    ) { innerPadding ->
                        Box(modifier = Modifier.fillMaxSize().padding(innerPadding)) {
                            when (currentTab) {
                                MainTab.VIDEOS -> YouTubeHomeWebView(
                                    holder = browserHolder,
                                    isDarkMode = colors.isDark,
                                    onSelectVideo = { link -> container.openSharedVideoLink(link) },
                                    onActionVideo = { video -> feedActionVideo = video },
                                    modifier = Modifier.padding(bottom = miniBarReservedDp),
                                )

                                MainTab.MUSIC -> MusicRootScreen(
                                    navigation = musicNav,
                                    catalog = container.musicCatalog,
                                    musicLibrary = container.libraryStore,
                                    player = container.playerController,
                                    settingsStore = container.settingsStore,
                                    offline = container.offlineLibrary,
                                    hasTvReceiver = true,
                                    bottomPadding = miniBarReservedDp,
                                    onStreamToTv = { videos -> tvSheetPayload = TvSheetPayload(videos) },
                                    onAddTrackToPlaylist = { trackForPlaylistSheet = it },
                                )

                                MainTab.LIBRARY -> LibraryScreen(
                                    library = container.libraryStore,
                                    offline = container.offlineLibrary,
                                    hasTvReceiver = true,
                                    bottomPadding = miniBarReservedDp,
                                    onPlayVideo = { container.playerController.play(it) },
                                    onPlayDownload = { container.playOfflineDownload(it) },
                                    onOpenInBackgroundTab = { container.playerController.openInBackgroundTab(it) },
                                    onOpenChannel = { pushOverlay(OverlayRoute.Channel(it)) },
                                    onStreamToTv = { v -> tvSheetPayload = TvSheetPayload(listOf(v)) },
                                    onOpenDirectLink = { container.openDirectLinkText(it) },
                                )

                                MainTab.TV -> TVSessionView(
                                    caster = container.remoteTV,
                                    settings = settings,
                                    modifier = Modifier.padding(bottom = miniBarReservedDp),
                                )
                            }
                        }
                    }
                }
            }
        }

        // Unified Player Overlay (Mini-Player / Expanded Video / Music Full / PiP)
        val miniBottomPadding = if (layoutMode.isWide || overlayStack.isNotEmpty()) 12.dp else 84.dp
        fun showMusic() {
            container.playerController.setPresentation(PlayerPresentation.MINIMIZED)
            currentTab = MainTab.MUSIC
            overlayStack = emptyList()
        }
        PlayerOverlay(
            onArtist = { showMusic(); musicNav.artist(it) },
            onAlbum = { showMusic(); musicNav.album(it) },
            player = container.playerController,
            exoPlayer = container.playerController.exoPlayer,
            catalog = container.catalog,
            musicCatalog = container.musicCatalog,
            library = container.libraryStore,
            musicLibrary = container.libraryStore,
            offline = container.offlineLibrary,
            settings = settings,
            isFullscreen = isFullscreen,
            isInPiPMode = isInPiPMode,
            hasTvReceiver = true,
            miniBottomPadding = miniBottomPadding,
            onToggleFullscreen = onToggleFullscreen,
            onEnterPiP = onEnterPiP,
            onOpenChannel = { ch -> pushOverlay(OverlayRoute.Channel(ch)) },
            onStreamToTv = { videos, startSec -> tvSheetPayload = TvSheetPayload(videos, startSec) },
            onAddTrackToPlaylist = { trackForPlaylistSheet = it },
        )
        if (!isInPiPMode && (downloads.canUndoRemoval || playerState.canRestoreQueue)) {
            androidx.compose.material3.Button(
                modifier = Modifier.align(Alignment.BottomCenter).padding(bottom = miniBottomPadding + 68.dp),
                onClick = {
                    if (downloads.canUndoRemoval) container.offlineLibrary.undoMusicRemoval()
                    else container.playerController.restoreQueue()
                },
            ) {
                Text(stringResource(if (downloads.canUndoRemoval) R.string.music_undo_removal else R.string.music_restore_queue))
            }
        }
    }

    // TV Receiver Modal Bottom Sheet
    tvSheetPayload?.let { payload ->
        ModalBottomSheet(
            onDismissRequest = { tvSheetPayload = null },
            containerColor = colors.canvas,
        ) {
            Box(modifier = Modifier.fillMaxWidth().height(560.dp)) {
                TVSessionView(
                    caster = container.remoteTV,
                    settings = settings,
                    videosToSend = payload.videos,
                    startSeconds = payload.startSeconds,
                    onSentAndDismiss = { tvSheetPayload = null },
                )
            }
        }
    }

    // Add to Music Playlist Sheet
    trackForPlaylistSheet?.let { track ->
        AddToMusicPlaylistSheet(
            onView = {
                trackForPlaylistSheet = null
                container.playerController.setPresentation(PlayerPresentation.MINIMIZED)
                currentTab = MainTab.MUSIC
                overlayStack = emptyList()
                musicNav.playlist(it)
            },
            track = track,
            musicLibrary = container.libraryStore,
            onDismiss = { trackForPlaylistSheet = null },
        )
    }

    // Long-press Feed Video Actions Sheet
    feedActionVideo?.let { video ->
        ModalBottomSheet(
            onDismissRequest = { feedActionVideo = null },
            containerColor = colors.surface,
        ) {
            Column(modifier = Modifier.fillMaxWidth().padding(bottom = 24.dp)) {
                Text(
                    text = video.title,
                    style = MaterialTheme.typography.titleMedium,
                    modifier = Modifier.padding(horizontal = 20.dp, vertical = 8.dp),
                )
                HorizontalDivider(color = colors.hairline)
                FeedSheetRow(Icons.Filled.Tab, stringResource(R.string.action_open_in_tab)) {
                    container.playerController.openInTab(video)
                    feedActionVideo = null
                }
                FeedSheetRow(Icons.Filled.Tab, stringResource(R.string.action_open_in_background_tab)) {
                    container.playerController.openInBackgroundTab(video)
                    feedActionVideo = null
                }
                val saved = container.libraryStore.isInWatchLater(video.id)
                FeedSheetRow(
                    Icons.Filled.Bookmark,
                    stringResource(if (saved) R.string.action_remove_watch_later else R.string.action_watch_later),
                ) {
                    scope.launch { container.libraryStore.setWatchLater(!saved, video) }
                    feedActionVideo = null
                }
                FeedSheetRow(Icons.Filled.Download, stringResource(R.string.action_download_video)) {
                    container.offlineLibrary.enqueue(video, settings.defaultOfflineQuality)
                    feedActionVideo = null
                }
                FeedSheetRow(Icons.Filled.Headphones, stringResource(R.string.action_download_audio)) {
                    container.offlineLibrary.enqueue(video, OfflineQuality.AUDIO_ONLY)
                    feedActionVideo = null
                }
                FeedSheetRow(Icons.Filled.Tv, stringResource(R.string.action_stream_to_tv)) {
                    feedActionVideo = null
                    tvSheetPayload = TvSheetPayload(listOf(video))
                }
            }
        }
    }
}

@Composable
private fun FeedSheetRow(icon: ImageVector, label: String, onClick: () -> Unit) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onClick)
            .padding(horizontal = 20.dp, vertical = 14.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(icon, contentDescription = null)
        Spacer(Modifier.width(14.dp))
        Text(label, style = MaterialTheme.typography.bodyLarge)
    }
}

private fun tabIcon(tab: MainTab): ImageVector = when (tab) {
    MainTab.VIDEOS -> Icons.Filled.PlayCircle
    MainTab.MUSIC -> Icons.Filled.MusicNote
    MainTab.LIBRARY -> Icons.AutoMirrored.Filled.LibraryBooks
    MainTab.TV -> Icons.Filled.Tv
}

@Composable
private fun tabLabel(tab: MainTab): String = when (tab) {
    MainTab.VIDEOS -> stringResource(R.string.nav_videos)
    MainTab.MUSIC -> stringResource(R.string.nav_music)
    MainTab.LIBRARY -> stringResource(R.string.nav_library)
    MainTab.TV -> stringResource(R.string.nav_tv)
}
