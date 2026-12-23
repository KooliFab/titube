package org.titube.playerui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.material.icons.filled.Download
import androidx.compose.material.icons.filled.DownloadDone
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.ArrowDownward
import androidx.compose.material.icons.filled.ArrowUpward
import androidx.compose.material.icons.filled.Bedtime
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Favorite
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.automirrored.filled.PlaylistAdd
import androidx.compose.material.icons.filled.Repeat
import androidx.compose.material.icons.filled.RepeatOne
import androidx.compose.material.icons.filled.Shuffle
import androidx.compose.material.icons.filled.SkipNext
import androidx.compose.material.icons.filled.SkipPrevious
import androidx.compose.material.icons.filled.Tv
import androidx.compose.material.icons.outlined.FavoriteBorder
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Tab
import androidx.compose.material3.TabRow
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.media3.common.Player
import kotlinx.coroutines.launch
import org.titube.core.MusicCatalog
import org.titube.core.MusicLibraryStore
import org.titube.core.MusicLyrics
import org.titube.core.MusicTrack
import org.titube.core.MusicVisualMode
import org.titube.core.PlaybackDurationFormat
import org.titube.core.PlaybackState
import org.titube.core.PlayerControlling
import org.titube.core.PlayerPresentation
import org.titube.core.RepeatMode
import org.titube.core.SleepTimerOption
import org.titube.designsystem.LocalTiTubeColors
import org.titube.designsystem.MusicArtwork
import org.titube.designsystem.MusicTrackRow
import org.titube.designsystem.R
import org.titube.designsystem.TiTubeRadius

@Composable
fun MusicFullPlayerView(
    offline: org.titube.core.OfflineLibrary?,
    onArtist: (MusicTrack) -> Unit,
    onAlbum: (MusicTrack) -> Unit,
    player: PlayerControlling,
    exoPlayer: Player?,
    state: PlaybackState,
    musicCatalog: MusicCatalog,
    musicLibrary: MusicLibraryStore,
    hasTvReceiver: Boolean,
    onAddTrackToPlaylist: (MusicTrack) -> Unit,
    onStreamToTv: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = LocalTiTubeColors.current
    val scope = rememberCoroutineScope()
    val track = state.currentTrack ?: return
    val likedTracks by musicLibrary.likedTracks.collectAsState()
    val isLiked = likedTracks.any { it.id == track.id }

    var selectedBottomTab by remember { mutableIntStateOf(0) } // 0=Queue, 1=Lyrics, 2=Related
    var lyrics by remember(track.id) { mutableStateOf<MusicLyrics?>(null) }
    var lyricsLoaded by remember(track.id) { mutableStateOf(false) }
    var relatedTracks by remember(track.id) { mutableStateOf<List<MusicTrack>>(emptyList()) }
    var relatedLoaded by remember(track.id) { mutableStateOf(false) }
    var showSleepMenu by remember { mutableStateOf(false) }

    LaunchedEffect(track.id, selectedBottomTab) {
        if (selectedBottomTab == 1 && !lyricsLoaded) {
            lyrics = runCatching { musicCatalog.lyrics(track.id) }.getOrNull()
            lyricsLoaded = true
        } else if (selectedBottomTab == 2 && !relatedLoaded) {
            relatedTracks = runCatching { musicCatalog.related(track.id) }.getOrDefault(emptyList())
            relatedLoaded = true
        }
    }

    val compact = androidx.compose.ui.platform.LocalConfiguration.current.run { screenHeightDp < 750 || fontScale > 1.2f }
    androidx.compose.material3.Surface(modifier = modifier.fillMaxSize(), color = colors.canvas,
        contentColor = MaterialTheme.colorScheme.onSurface) {
        Column(
            modifier = Modifier.fillMaxSize().statusBarsPadding().navigationBarsPadding(),
        ) {
            // Top Header with collapse, Song/Video toggle, Sleep Timer, TV
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 10.dp, vertical = 6.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                IconButton(onClick = { player.setPresentation(PlayerPresentation.MINIMIZED) }) {
                    Icon(Icons.Filled.KeyboardArrowDown, contentDescription = stringResource(R.string.action_close))
                }

                if (state.downloadedQueue) {
                    Text(stringResource(R.string.music_offline), Modifier.weight(1f))
                } else SingleChoiceSegmentedButtonRow(modifier = Modifier.weight(1f).padding(horizontal = 8.dp)) {
                    SegmentedButton(
                        selected = state.musicVisualMode == MusicVisualMode.SONG,
                        onClick = { player.setMusicVisualMode(MusicVisualMode.SONG) },
                        shape = SegmentedButtonDefaults.itemShape(0, 2),
                    ) {
                        Text(stringResource(R.string.music_mode_song), maxLines = 1)
                    }
                    SegmentedButton(
                        selected = state.musicVisualMode == MusicVisualMode.VIDEO,
                        onClick = { player.setMusicVisualMode(MusicVisualMode.VIDEO) },
                        shape = SegmentedButtonDefaults.itemShape(1, 2),
                    ) {
                        Text(stringResource(R.string.music_mode_video), maxLines = 1)
                    }
                }

                Box {
                    IconButton(onClick = { showSleepMenu = true }) {
                        Icon(
                            imageVector = Icons.Filled.Bedtime,
                            contentDescription = stringResource(R.string.music_sleep_timer),
                            tint = if (state.activeSleepTimer != SleepTimerOption.OFF) colors.accent else MaterialTheme.colorScheme.onSurface,
                        )
                    }
                    DropdownMenu(expanded = showSleepMenu, onDismissRequest = { showSleepMenu = false }) {
                        for (option in SleepTimerOption.entries) {
                            DropdownMenuItem(
                                text = {
                                    Text(
                                        text = sleepTimerLabel(option),
                                        color = if (state.activeSleepTimer == option) colors.accent else MaterialTheme.colorScheme.onSurface,
                                        fontWeight = if (state.activeSleepTimer == option) FontWeight.Bold else FontWeight.Normal,
                                    )
                                },
                                onClick = {
                                    player.setSleepTimer(option)
                                    showSleepMenu = false
                                },
                            )
                        }
                    }
                }

                if (hasTvReceiver) {
                    IconButton(onClick = onStreamToTv) {
                        Icon(Icons.Filled.Tv, contentDescription = stringResource(R.string.tv_title))
                    }
                }
            }

            // Visual Area (Artwork or Video)
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 24.dp, vertical = 6.dp),
                contentAlignment = Alignment.Center,
            ) {
                if (state.musicVisualMode == MusicVisualMode.VIDEO) {
                    Box(
                        modifier = Modifier
                            .fillMaxWidth()
                            .aspectRatio(16f / 9f)
                            .clip(RoundedCornerShape(TiTubeRadius.card))
                            .background(Color.Black),
                    ) {
                        ExoPlayerVideoSurface(
                            player = exoPlayer,
                            zoomToFill = false,
                            keepScreenOn = state.isPlaying,
                            modifier = Modifier.fillMaxSize(),
                        )
                    }
                } else {
                    MusicArtwork(
                        artworkUrl = track.effectiveArtworkUrl,
                        size = if (compact) 100.dp else 176.dp,
                        cornerRadius = 18.dp,
                    )
                }
            }

            // Title, Artist, Like & Add to Playlist
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 24.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = track.title,
                        style = MaterialTheme.typography.titleLarge,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    if (track.artist.isNotEmpty()) {
                        Text(
                            text = track.artist,
                            modifier = Modifier.clickable { onArtist(track) },
                            style = MaterialTheme.typography.bodyMedium,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                    track.album?.takeIf { it.isNotBlank() }?.let {
                        Text(it, Modifier.clickable { onAlbum(track) }, style = MaterialTheme.typography.bodySmall,
                            color = colors.accent, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                    state.playbackError?.let {
                        Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error)
                    }
                    state.sleepTimerRemainingSeconds?.let { rem ->
                        Text(
                            text = "${stringResource(R.string.music_sleep_timer)} · ${PlaybackDurationFormat.clock(rem)}",
                            style = MaterialTheme.typography.labelSmall,
                            color = colors.accent,
                        )
                    }
                }
                if (offline != null) {
                    val saved = offline.state.collectAsState().value.musicDownloads.any { it.id == track.id }
                    IconButton(onClick = { if (saved) offline.removeMusic(setOf(track.id)) else offline.enqueueMusic(track) }) {
                        if (saved) Icon(Icons.Filled.DownloadDone, stringResource(R.string.music_remove_local), tint = colors.accent)
                        else Icon(Icons.Filled.Download, stringResource(R.string.music_download_action))
                    }
                }
                IconButton(onClick = { scope.launch { musicLibrary.toggleLike(track) } }) {
                    Icon(
                        imageVector = if (isLiked) Icons.Filled.Favorite else Icons.Outlined.FavoriteBorder,
                        contentDescription = stringResource(if (isLiked) R.string.music_unlike else R.string.music_like),
                        tint = if (isLiked) Color(0xFFFF4D6D) else MaterialTheme.colorScheme.onSurface,
                    )
                }
                IconButton(onClick = { onAddTrackToPlaylist(track) }) {
                    Icon(Icons.AutoMirrored.Filled.PlaylistAdd, contentDescription = stringResource(R.string.music_add_to_playlist))
                }
            }

            // Scrubber
            Column(modifier = Modifier.fillMaxWidth().padding(horizontal = 22.dp)) {
                val dur = state.durationSeconds.coerceAtLeast(0.0)
                var dragOverride by remember { mutableStateOf<Float?>(null) }
                val value = dragOverride ?: if (dur > 0.0) (state.positionSeconds / dur).toFloat().coerceIn(0f, 1f) else 0f
                Slider(
                    value = value,
                    onValueChange = { f ->
                        if (dragOverride == null) player.beginScrubPreview()
                        dragOverride = f
                        if (dur > 0.0) player.updateScrubPreview(f * dur)
                    },
                    onValueChangeFinished = {
                        val commit = dragOverride?.let { it * dur }
                        dragOverride = null
                        player.endScrubPreview(commit)
                    },
                    colors = SliderDefaults.colors(thumbColor = colors.accent, activeTrackColor = colors.accent),
                )
                Row(modifier = Modifier.fillMaxWidth()) {
                    val pos = dragOverride?.let { it * dur } ?: state.positionSeconds
                    Text(PlaybackDurationFormat.clock(pos), style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    Spacer(Modifier.weight(1f))
                    Text(PlaybackDurationFormat.clock(dur), style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }

            // Transport Row
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 16.dp, vertical = 4.dp),
                horizontalArrangement = Arrangement.SpaceEvenly,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                IconButton(onClick = { player.toggleShuffle() }) {
                    Icon(
                        imageVector = Icons.Filled.Shuffle,
                        contentDescription = stringResource(R.string.action_shuffle),
                        tint = if (state.isShuffled) colors.accent else MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
                IconButton(onClick = { player.previousTrack() }, enabled = state.canPlayPreviousMusic) {
                    Icon(Icons.Filled.SkipPrevious, contentDescription = null, modifier = Modifier.size(44.dp))
                }
                Surface(
                    shape = CircleShape,
                    color = colors.accent,
                    modifier = Modifier.size(58.dp).clickable { player.togglePlay() },
                ) {
                    Box(contentAlignment = Alignment.Center) {
                        if (state.isLoading || state.isBuffering) {
                            CircularProgressIndicator(color = Color.Black, strokeWidth = 2.5.dp, modifier = Modifier.size(26.dp))
                        } else {
                            Icon(
                                imageVector = if (state.isPlaying) Icons.Filled.Pause else Icons.Filled.PlayArrow,
                                contentDescription = null,
                                tint = Color(0xFF04241E),
                                modifier = Modifier.size(44.dp),
                            )
                        }
                    }
                }
                IconButton(onClick = { player.nextTrack() }, enabled = state.canPlayNextMusic) {
                    Icon(Icons.Filled.SkipNext, contentDescription = null, modifier = Modifier.size(44.dp))
                }
                IconButton(onClick = { player.cycleRepeatMode() }) {
                    Icon(
                        imageVector = if (state.repeatMode == RepeatMode.ONE) Icons.Filled.RepeatOne else Icons.Filled.Repeat,
                        contentDescription = null,
                        tint = if (state.repeatMode != RepeatMode.OFF) colors.accent else MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
            }

            // Bottom Tabs: Queue / Lyrics / Related
            TabRow(selectedTabIndex = selectedBottomTab, containerColor = colors.canvas) {
                Tab(selected = selectedBottomTab == 0, onClick = { selectedBottomTab = 0 }, text = { Text(stringResource(R.string.music_queue)) })
                Tab(selected = selectedBottomTab == 1, onClick = { selectedBottomTab = 1 }, text = { Text(stringResource(R.string.music_lyrics)) })
                Tab(selected = selectedBottomTab == 2, onClick = { selectedBottomTab = 2 }, text = { Text(stringResource(R.string.music_related)) })
            }

            Box(modifier = Modifier.weight(1f).fillMaxWidth()) {
                when (selectedBottomTab) {
                    0 -> {
                        LazyColumn(
                            contentPadding = PaddingValues(bottom = 24.dp),
                            modifier = Modifier.fillMaxSize(),
                        ) {
                            item(key = "auto_radio") {
                                Row(
                                    modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                ) {
                                    if (state.downloadedQueue) Text(stringResource(R.string.music_offline))
                                    else {
                                        Column(Modifier.weight(1f)) {
                                            Text(stringResource(R.string.music_source), style = MaterialTheme.typography.bodySmall)
                                            Text(stringResource(R.string.music_auto_radio), style = MaterialTheme.typography.titleSmall)
                                        }
                                        Switch(checked = state.autoRadioEnabled, onCheckedChange = player::setAutoRadioEnabled)
                                    }
                                }
                            }
                            itemsIndexed(state.queue, key = { idx, item -> "${idx}_${item.id}" }) { index, item ->
                                if (index == state.radioStartIndex) Text(stringResource(R.string.music_radio_label), Modifier.padding(16.dp))
                                val isCurrent = index == state.currentQueueIndex
                                MusicTrackRow(
                                    track = item,
                                    isPlaying = isCurrent,
                                    onClick = { player.playQueueIndex(index) },
                                    trailing = {
                                        Row {
                                            if (index > 0) {
                                                IconButton(onClick = { player.moveQueueItem(index, index - 1) }, modifier = Modifier.size(44.dp)) {
                                                    Icon(Icons.Filled.ArrowUpward, contentDescription = stringResource(R.string.music_move_up), modifier = Modifier.size(16.dp))
                                                }
                                            }
                                            if (index < state.queue.lastIndex) {
                                                IconButton(onClick = { player.moveQueueItem(index, index + 1) }, modifier = Modifier.size(44.dp)) {
                                                    Icon(Icons.Filled.ArrowDownward, contentDescription = stringResource(R.string.music_move_down), modifier = Modifier.size(16.dp))
                                                }
                                            }
                                            IconButton(onClick = { player.removeQueueItem(index) }, modifier = Modifier.size(44.dp)) {
                                                Icon(Icons.Filled.Close, contentDescription = stringResource(R.string.action_delete), modifier = Modifier.size(16.dp))
                                            }
                                        }
                                    },
                                )
                            }
                        }
                    }
                    1 -> {
                        if (!lyricsLoaded) {
                            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                                CircularProgressIndicator(color = colors.accent)
                            }
                        } else if (lyrics == null) {
                            Box(Modifier.fillMaxSize().padding(24.dp), contentAlignment = Alignment.Center) {
                                Text(stringResource(R.string.music_no_lyrics), color = MaterialTheme.colorScheme.onSurfaceVariant)
                            }
                        } else {
                            Column(
                                modifier = Modifier
                                    .fillMaxSize()
                                    .verticalScroll(rememberScrollState())
                                    .padding(20.dp),
                            ) {
                                Text(lyrics!!.text, style = MaterialTheme.typography.bodyLarge)
                                lyrics!!.source?.let { src ->
                                    Spacer(Modifier.height(14.dp))
                                    Text(src, style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                                }
                            }
                        }
                    }
                    else -> {
                        if (!relatedLoaded) {
                            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                                CircularProgressIndicator(color = colors.accent)
                            }
                        } else if (relatedTracks.isEmpty()) {
                            Text(stringResource(R.string.music_no_results), Modifier.padding(20.dp))
                        } else {
                            LazyColumn(modifier = Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 24.dp)) {
                                itemsIndexed(relatedTracks, key = { idx, t -> "rel_${idx}_${t.id}" }) { _, rel ->
                                    MusicTrackRow(
                                        track = rel,
                                        trailing = {
                                            var menu by remember { mutableStateOf(false) }
                                            Box {
                                                IconButton(onClick = { menu = true }) {
                                                    Icon(Icons.Filled.MoreVert, stringResource(R.string.music_related))
                                                }
                                                DropdownMenu(menu, { menu = false }) {
                                                    DropdownMenuItem({ Text(stringResource(R.string.music_play_next)) }, { menu = false; player.enqueueNext(rel) })
                                                    DropdownMenuItem({ Text(stringResource(R.string.music_add_to_queue)) }, { menu = false; player.appendToQueue(rel) })
                                                    DropdownMenuItem({ Text(stringResource(R.string.music_add_to_playlist)) }, { menu = false; onAddTrackToPlaylist(rel) })
                                                }
                                            }
                                        },
                                        onClick = { player.playMusic(rel, relatedTracks, startExpanded = true) },
                                    )
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun sleepTimerLabel(option: SleepTimerOption): String = when (option) {
    SleepTimerOption.OFF -> stringResource(R.string.music_sleep_off)
    SleepTimerOption.FIFTEEN -> stringResource(R.string.music_sleep_15)
    SleepTimerOption.THIRTY -> stringResource(R.string.music_sleep_30)
    SleepTimerOption.FORTY_FIVE -> stringResource(R.string.music_sleep_45)
    SleepTimerOption.SIXTY -> stringResource(R.string.music_sleep_60)
}
