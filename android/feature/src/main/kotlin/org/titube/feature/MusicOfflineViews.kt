package org.titube.feature

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Download
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Shuffle
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.launch
import org.titube.core.*
import org.titube.designsystem.MusicArtwork
import org.titube.designsystem.MusicTrackRow
import org.titube.designsystem.R

@Composable
internal fun trackCount(count: Int): String =
    if (count == 1) stringResource(R.string.music_one_track)
    else stringResource(R.string.music_tracks_other, count)

internal fun PlayerControlling.startLocal(tracks: List<MusicTrack>, track: MusicTrack) {
    val index = tracks.indexOfFirst { it.id == track.id }
    if (index >= 0) playDownloadedMusic(tracks.drop(index) + tracks.take(index), shuffled = false)
}

@Composable
internal fun OfflineCard(tracks: List<MusicTrack>, player: PlayerControlling, onOpen: () -> Unit) {
    val state by player.state.collectAsState()
    val active = state.downloadedQueue && tracks.any { it.id == state.currentTrack?.id }
    val seconds = tracks.sumOf { it.durationSeconds ?: 0.0 }.toLong()
    val duration = if (seconds > 0) " · %d:%02d:%02d".format(seconds / 3600, seconds / 60 % 60, seconds % 60) else ""
    Surface(
        shape = RoundedCornerShape(20.dp),
        color = MaterialTheme.colorScheme.secondaryContainer,
        contentColor = MaterialTheme.colorScheme.onSecondaryContainer,
    ) {
        Row(Modifier.fillMaxWidth().clickable(onClick = onOpen).padding(12.dp),
            verticalAlignment = Alignment.CenterVertically) {
            when {
                tracks.isEmpty() -> Icon(Icons.Filled.Download, null, Modifier.size(46.dp))
                tracks.size == 1 -> MusicArtwork(tracks.first().effectiveArtworkUrl, size = 60.dp)
                else -> Column {
                    List(4) { tracks[it % tracks.size] }.chunked(2).forEach { pair ->
                        Row { pair.forEach { MusicArtwork(it.effectiveArtworkUrl, size = 30.dp, cornerRadius = 4.dp) } }
                    }
                }
            }
            Column(Modifier.weight(1f).padding(horizontal = 10.dp)) {
                Text(stringResource(R.string.music_offline), style = MaterialTheme.typography.titleMedium)
                Text(if (tracks.isEmpty()) stringResource(R.string.music_play_offline_hint)
                    else trackCount(tracks.size) + duration, style = MaterialTheme.typography.bodySmall)
            }
            if (tracks.isNotEmpty()) {
                IconButton(onClick = { player.playDownloadedMusic(tracks, shuffled = true) }) {
                    Icon(Icons.Filled.Shuffle, stringResource(R.string.music_shuffle))
                }
                FilledIconButton(onClick = {
                    if (active) player.togglePlay() else player.playDownloadedMusic(tracks, shuffled = false)
                }) {
                    if (active && state.isPlaying) Icon(Icons.Filled.Pause, stringResource(R.string.music_pause))
                    else Icon(Icons.Filled.PlayArrow, stringResource(R.string.music_offline_play))
                }
            }
        }
    }
}

@Composable
internal fun OfflineScreen(
    offline: OfflineLibrary, player: PlayerControlling, bottom: Dp,
    onBack: () -> Unit, onManage: () -> Unit, onDiscover: () -> Unit, onAdd: (MusicTrack) -> Unit,
) {
    val state by offline.state.collectAsState()
    val playback by player.state.collectAsState()
    val tracks = state.musicDownloads
    Column {
        Row(verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = onBack) { Icon(Icons.AutoMirrored.Filled.ArrowBack, stringResource(R.string.action_back)) }
            Text(stringResource(R.string.music_offline), Modifier.weight(1f), style = MaterialTheme.typography.titleLarge)
            TextButton(onClick = onManage) { Text(stringResource(R.string.music_manage)) }
        }
        LazyColumn(contentPadding = PaddingValues(bottom = bottom + 16.dp)) {
            item {
                Box(Modifier.padding(16.dp)) { OfflineCard(tracks, player, onManage) }
                if (tracks.isEmpty()) {
                    Button(onClick = onDiscover, modifier = Modifier.padding(horizontal = 16.dp)) {
                        Text(stringResource(R.string.music_discover))
                    }
                }
            }
            items(tracks, key = { it.id }) { track ->
                MusicTrackRow(track, { player.startLocal(tracks, track) },
                    isPlaying = playback.currentTrack?.id == track.id,
                    trailing = {
                        MusicTrackOverflow(track, offline, { player.enqueueNext(track) },
                            { player.appendToQueue(track) }, { onAdd(track) })
                    })
            }
        }
    }
}

@Composable
fun MusicManager(offline: OfflineLibrary, store: PlaybackSettingsStore, bottom: Dp, onBack: () -> Unit) {
    val scope = rememberCoroutineScope()
    val settings by store.settings.collectAsState()
    val state by offline.state.collectAsState()
    val tracks = state.musicDownloads
    val ids = tracks.map { it.id }.toSet()
    var selected by remember { mutableStateOf(emptySet<String>()) }
    val selection = selected.intersect(ids)
    Column(Modifier.fillMaxSize().padding(bottom = bottom)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = onBack) { Icon(Icons.AutoMirrored.Filled.ArrowBack, stringResource(R.string.action_back)) }
            Text(stringResource(R.string.music_manage_downloads), style = MaterialTheme.typography.titleLarge)
        }
        LazyColumn(Modifier.weight(1f)) {
            item {
                Column(Modifier.padding(horizontal = 16.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text(stringResource(R.string.music_offline_auto), Modifier.weight(1f))
                        Switch(settings.downloadLikedMusicOnWiFi, { value ->
                            scope.launch { store.update { it.copy(downloadLikedMusicOnWiFi = value) } }
                        })
                    }
                    Text(stringResource(R.string.music_offline_hint), style = MaterialTheme.typography.bodySmall)
                    if (state.removalFailed) Text(stringResource(R.string.music_offline_failed), color = MaterialTheme.colorScheme.error)
                }
            }
            items(state.jobs.filter { it.musicTrack != null }, key = { "job-" + it.id }) { job ->
                Row(Modifier.padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text(job.video.title, maxLines = 2)
                        val progress = job.state.fractionCompleted
                        if (job.state is OfflineJobState.Failed) Text((job.state as OfflineJobState.Failed).message)
                        else if (progress == null) LinearProgressIndicator()
                        else LinearProgressIndicator(progress = { progress })
                    }
                    if (job.state.canRetry) TextButton(onClick = { offline.retry(job) }) {
                        Text(stringResource(R.string.music_search_retry))
                    }
                    TextButton(onClick = { offline.cancel(job.id) }) { Text(stringResource(R.string.action_cancel)) }
                }
            }
            item {
                if (tracks.isEmpty()) Text(stringResource(R.string.music_no_downloads), Modifier.padding(16.dp))
                else TextButton(onClick = { selected = if (selection == ids) emptySet() else ids }) {
                    Text(stringResource(if (selection == ids) R.string.music_deselect_all else R.string.music_select_all))
                }
            }
            items(tracks, key = { it.id }) { track ->
                val checked = track.id in selection
                val toggle = { selected = if (checked) selection - track.id else selection + track.id }
                MusicTrackRow(track, toggle, trailing = { Checkbox(checked, { toggle() }) })
            }
        }
        if (selection.isNotEmpty()) Button(onClick = {
            offline.removeMusic(selection)
            selected = emptySet()
        }, modifier = Modifier.fillMaxWidth().padding(12.dp)) {
            Text(stringResource(R.string.music_remove_downloads) + " (" + selection.size + ")")
        }
    }
}
