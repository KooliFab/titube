package org.titube.playerui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.SkipNext
import androidx.compose.material.icons.filled.Tv
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.media3.common.Player
import org.titube.core.ChannelSummary
import org.titube.core.LibraryStore
import org.titube.core.MusicCatalog
import org.titube.core.MusicLibraryStore
import org.titube.core.MusicTrack
import org.titube.core.OfflineLibrary
import org.titube.core.PlaybackMode
import org.titube.core.PlaybackSettingsData
import org.titube.core.PlaybackState
import org.titube.core.PlayerControlling
import org.titube.core.PlayerPresentation
import org.titube.core.VideoCatalog
import org.titube.core.VideoSummary
import org.titube.designsystem.LocalTiTubeColors
import org.titube.designsystem.MusicArtwork
import org.titube.designsystem.R
import org.titube.designsystem.TiTubeRadius
import org.titube.designsystem.VideoThumbnail

@Composable
fun PlayerOverlay(
    onArtist: (MusicTrack) -> Unit,
    onAlbum: (MusicTrack) -> Unit,
    player: PlayerControlling,
    exoPlayer: Player?,
    catalog: VideoCatalog,
    musicCatalog: MusicCatalog,
    library: LibraryStore,
    musicLibrary: MusicLibraryStore,
    offline: OfflineLibrary?,
    settings: PlaybackSettingsData,
    isFullscreen: Boolean,
    isInPiPMode: Boolean,
    hasTvReceiver: Boolean,
    miniBottomPadding: Dp,
    onToggleFullscreen: () -> Unit,
    onEnterPiP: () -> Unit,
    onOpenChannel: (ChannelSummary) -> Unit,
    onStreamToTv: (List<VideoSummary>, Double) -> Unit,
    onAddTrackToPlaylist: (MusicTrack) -> Unit,
    modifier: Modifier = Modifier,
) {
    val state by player.state.collectAsState()
    val tabsState = player.videoTabs?.state?.collectAsState()?.value

    if (state.presentation == PlayerPresentation.HIDDEN || state.current == null) return

    var zoomToFill by remember { mutableStateOf(false) }
    var showTabsSheet by remember { mutableStateOf(false) }

    // Picture-in-Picture mode renders only the clean borderless video surface.
    if (isInPiPMode) {
        Box(modifier = Modifier.fillMaxSize().background(Color.Black)) {
            ExoPlayerVideoSurface(
                player = exoPlayer,
                zoomToFill = zoomToFill,
                keepScreenOn = state.isPlaying,
                modifier = Modifier.fillMaxSize(),
            )
        }
        return
    }

    when (state.presentation) {
        PlayerPresentation.MINIMIZED -> {
            Box(
                modifier = modifier
                    .fillMaxSize()
                    .navigationBarsPadding()
                    .padding(start = 10.dp, end = 10.dp, bottom = miniBottomPadding + 8.dp),
                contentAlignment = Alignment.BottomCenter,
            ) {
                MiniPlayerBar(
                    state = state,
                    onExpand = { player.expandCurrentPlayback() },
                    onTogglePlay = { player.togglePlay() },
                    onNext = { player.nextTrack() },
                    onClose = { player.close() },
                )
            }
        }

        PlayerPresentation.EXPANDED -> {
            if (state.mode == PlaybackMode.MUSIC) {
                MusicFullPlayerView(
                    onArtist = onArtist,
                    onAlbum = onAlbum,
                    offline = offline,
                    player = player,
                    exoPlayer = exoPlayer,
                    state = state,
                    musicCatalog = musicCatalog,
                    musicLibrary = musicLibrary,
                    hasTvReceiver = hasTvReceiver,
                    onAddTrackToPlaylist = onAddTrackToPlaylist,
                    onStreamToTv = {
                        state.current?.let { onStreamToTv(listOf(it), state.positionSeconds) }
                    },
                    modifier = modifier,
                )
            } else {
                val colors = LocalTiTubeColors.current
                val expandedVideo = state.expandedVideo ?: state.current!!
                Column(
                    modifier = modifier
                        .fillMaxSize()
                        .background(if (isFullscreen) Color.Black else colors.canvas)
                        .then(if (isFullscreen) Modifier else Modifier.statusBarsPadding()),
                ) {
                    // Video viewport
                    Box(
                        modifier = if (isFullscreen) {
                            Modifier.fillMaxSize().background(Color.Black)
                        } else {
                            Modifier
                                .fillMaxWidth()
                                .aspectRatio(16f / 9f)
                                .background(Color.Black)
                        },
                    ) {
                        if (state.usingFallback && state.standbyTab == null) {
                            WebFallbackPlayerSurface(
                                videoId = state.current!!.id,
                                startSeconds = state.positionSeconds.toInt(),
                                modifier = Modifier.fillMaxSize(),
                            )
                            // Keep a non-blocking top bar for collapse & TV casting while letting taps reach WebView.
                            Row(
                                modifier = Modifier
                                    .align(Alignment.TopCenter)
                                    .fillMaxWidth()
                                    .background(org.titube.designsystem.TiTubePalette.VideoTopScrim)
                                    .padding(horizontal = 4.dp, vertical = 2.dp),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                IconButton(onClick = {
                                    if (isFullscreen) onToggleFullscreen()
                                    else player.setPresentation(PlayerPresentation.MINIMIZED)
                                }) {
                                    Icon(
                                        imageVector = androidx.compose.material.icons.Icons.Filled.KeyboardArrowDown,
                                        contentDescription = stringResource(R.string.action_close),
                                        tint = Color.White,
                                    )
                                }
                                Spacer(Modifier.weight(1f))
                                if (hasTvReceiver) {
                                    IconButton(onClick = { onStreamToTv(listOf(expandedVideo), state.positionSeconds) }) {
                                        Icon(
                                            imageVector = androidx.compose.material.icons.Icons.Filled.Tv,
                                            contentDescription = stringResource(R.string.tv_title),
                                            tint = Color.White,
                                        )
                                    }
                                }
                            }
                        } else {
                            ExoPlayerVideoSurface(
                                player = exoPlayer,
                                zoomToFill = zoomToFill,
                                keepScreenOn = state.isPlaying,
                                modifier = Modifier.fillMaxSize(),
                            )

                            VideoHUDOverlay(
                                player = player,
                                state = state,
                                seekInterval = settings.seekInterval,
                                isFullscreen = isFullscreen,
                                zoomToFill = zoomToFill,
                                showPiPButton = true,
                                hasTvReceiver = hasTvReceiver,
                                onToggleFullscreen = onToggleFullscreen,
                                onToggleZoom = { zoomToFill = !zoomToFill },
                                onEnterPiP = onEnterPiP,
                                onOpenTvSheet = { onStreamToTv(listOf(expandedVideo), state.positionSeconds) },
                                modifier = Modifier.fillMaxSize(),
                            )
                        }
                    }

                    if (!isFullscreen) {
                        if (tabsState != null) {
                            VideoTabStrip(
                                tabsState = tabsState,
                                playingVideoId = state.current?.id,
                                onSelectTab = player::selectTab,
                                onCloseTab = player::closeTab,
                                onOpenAllTabs = { showTabsSheet = true },
                            )
                        }

                        VideoDetailsColumn(
                            video = expandedVideo,
                            catalog = catalog,
                            library = library,
                            offline = offline,
                            hasTvReceiver = hasTvReceiver,
                            onPlayVideo = { player.play(it) },
                            onOpenInBackgroundTab = { player.openInBackgroundTab(it) },
                            onOpenChannel = { ch ->
                                player.setPresentation(PlayerPresentation.MINIMIZED)
                                onOpenChannel(ch)
                            },
                            onSeekToTimestamp = { sec ->
                                if (state.standbyTab != null) player.playSelectedTab(sec) else player.seekTo(sec)
                            },
                            onStreamToTv = { v -> onStreamToTv(listOf(v), if (v.id == state.current?.id) state.positionSeconds else 0.0) },
                            modifier = Modifier.weight(1f),
                        )
                    }
                }

                if (showTabsSheet && tabsState != null) {
                    VideoTabsSheet(
                        tabsState = tabsState,
                        playingVideoId = state.current?.id,
                        onSelectTab = player::selectTab,
                        onCloseTab = player::closeTab,
                        onMoveTab = player::moveTab,
                        onCloseAllTabs = player::closeAllTabs,
                        onDismiss = { showTabsSheet = false },
                    )
                }
            }
        }

        PlayerPresentation.HIDDEN -> Unit
    }
}

@Composable
private fun MiniPlayerBar(
    state: PlaybackState,
    onExpand: () -> Unit,
    onTogglePlay: () -> Unit,
    onNext: () -> Unit,
    onClose: () -> Unit,
) {
    val colors = LocalTiTubeColors.current
    val video = state.current ?: return
    val progress = if (state.durationSeconds > 0.0) {
        (state.positionSeconds / state.durationSeconds).toFloat().coerceIn(0f, 1f)
    } else {
        0f
    }

    Surface(
        shape = RoundedCornerShape(TiTubeRadius.miniPlayer),
        color = colors.surface,
        tonalElevation = 6.dp,
        shadowElevation = 8.dp,
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(TiTubeRadius.miniPlayer))
            .clickable(onClick = onExpand),
    ) {
        Column {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(start = 10.dp, top = 8.dp, bottom = 8.dp, end = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                if (state.mode == PlaybackMode.MUSIC) {
                    MusicArtwork(artworkUrl = video.effectiveThumbnailUrl, size = 44.dp, cornerRadius = 8.dp)
                } else {
                    VideoThumbnail(
                        thumbnailUrl = video.effectiveThumbnailUrl,
                        durationSeconds = null,
                        cornerRadius = TiTubeRadius.miniThumbnail,
                        modifier = Modifier.width(72.dp).aspectRatio(16f / 9f),
                    )
                }
                Spacer(Modifier.width(10.dp))
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = video.title.ifEmpty { video.id },
                        style = MaterialTheme.typography.titleSmall,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    if (video.channelName.isNotEmpty()) {
                        Text(
                            text = video.channelName,
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
                IconButton(onClick = onTogglePlay) {
                    Icon(
                        imageVector = if (state.isPlaying) Icons.Filled.Pause else Icons.Filled.PlayArrow,
                        contentDescription = stringResource(if (state.isPlaying) R.string.action_pause else R.string.action_play),
                    )
                }
                if (state.mode == PlaybackMode.MUSIC && state.canPlayNextMusic) {
                    IconButton(onClick = onNext) {
                        Icon(Icons.Filled.SkipNext, contentDescription = null)
                    }
                }
                IconButton(onClick = onClose) {
                    Icon(Icons.Filled.Close, contentDescription = stringResource(R.string.action_close))
                }
            }
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(2.5.dp)
                    .background(colors.secondarySurface),
            ) {
                Box(
                    modifier = Modifier
                        .fillMaxWidth(progress)
                        .height(2.5.dp)
                        .background(colors.accent),
                )
            }
        }
    }
}
