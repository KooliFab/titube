package org.titube.feature

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Bookmark
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Download
import androidx.compose.material.icons.filled.History
import androidx.compose.material.icons.filled.Link
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.launch
import org.titube.core.ChannelSummary
import org.titube.core.LibraryStore
import org.titube.core.OfflineJob
import org.titube.core.OfflineJobState
import org.titube.core.OfflineLibrary
import org.titube.core.OfflineQuality
import org.titube.core.OfflineVideo
import org.titube.core.PlaybackDurationFormat
import org.titube.core.VideoSummary
import org.titube.designsystem.EmptyStateView
import org.titube.designsystem.LocalTiTubeColors
import org.titube.designsystem.R
import org.titube.designsystem.TiTubeRadius
import org.titube.designsystem.VideoCardActions
import org.titube.designsystem.VideoCompactRow

enum class LibrarySegment { DOWNLOADS, WATCH_LATER, HISTORY }

@Composable
fun LibraryScreen(
    library: LibraryStore,
    offline: OfflineLibrary?,
    hasTvReceiver: Boolean,
    bottomPadding: Dp,
    onPlayVideo: (VideoSummary) -> Unit,
    onPlayDownload: (OfflineVideo) -> Unit,
    onOpenInBackgroundTab: (VideoSummary) -> Unit,
    onOpenChannel: (ChannelSummary) -> Unit,
    onStreamToTv: (VideoSummary) -> Unit,
    onOpenDirectLink: (String) -> Boolean,
) {
    val colors = LocalTiTubeColors.current
    val scope = rememberCoroutineScope()

    val history by library.watchHistory.collectAsState()
    val watchLater by library.watchLater.collectAsState()
    val offlineState = offline?.state?.collectAsState()?.value

    var segment by remember { mutableStateOf(if (offline != null) LibrarySegment.DOWNLOADS else LibrarySegment.WATCH_LATER) }
    var showClearHistoryDialog by remember { mutableStateOf(false) }
    var showDirectLinkDialog by remember { mutableStateOf(false) }
    var directLinkInput by remember { mutableStateOf("") }
    var showInvalidLinkAlert by remember { mutableStateOf(false) }

    Column(modifier = Modifier.fillMaxSize()) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp, vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            SingleChoiceSegmentedButtonRow(modifier = Modifier.weight(1f)) {
                val segments = if (offline != null) LibrarySegment.entries else listOf(LibrarySegment.WATCH_LATER, LibrarySegment.HISTORY)
                segments.forEachIndexed { idx, item ->
                    SegmentedButton(
                        selected = segment == item,
                        onClick = { segment = item },
                        shape = SegmentedButtonDefaults.itemShape(idx, segments.size),
                    ) {
                        val labelRes = when (item) {
                            LibrarySegment.DOWNLOADS -> R.string.library_downloads
                            LibrarySegment.WATCH_LATER -> R.string.library_watch_later
                            LibrarySegment.HISTORY -> R.string.library_history
                        }
                        Text(stringResource(labelRes), maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                }
            }
            Spacer(Modifier.width(6.dp))
            IconButton(onClick = { directLinkInput = ""; showDirectLinkDialog = true }) {
                Icon(Icons.Filled.Link, contentDescription = stringResource(R.string.action_open_link))
            }
            if (segment == LibrarySegment.HISTORY && history.isNotEmpty()) {
                IconButton(onClick = { showClearHistoryDialog = true }) {
                    Icon(Icons.Filled.Delete, contentDescription = stringResource(R.string.action_clear))
                }
            }
        }

        when (segment) {
            LibrarySegment.DOWNLOADS -> {
                val jobs = offlineState?.jobs.orEmpty()
                val saved = offlineState?.savedVideos.orEmpty()
                if (jobs.isEmpty() && saved.isEmpty()) {
                    EmptyStateView(
                        icon = Icons.Filled.Download,
                        title = stringResource(R.string.library_no_downloads_title),
                        description = stringResource(R.string.library_no_downloads_desc),
                        modifier = Modifier.padding(bottom = bottomPadding),
                    )
                } else {
                    LazyColumn(
                        contentPadding = PaddingValues(start = 16.dp, end = 16.dp, bottom = bottomPadding + 16.dp),
                        verticalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        if (jobs.isNotEmpty() && offline != null) {
                            items(jobs, key = { "job_${it.id}" }) { job ->
                                OfflineJobCard(
                                    job = job,
                                    onCancel = { offline.cancel(job.id) },
                                    onRetry = { offline.retry(job) },
                                )
                            }
                        }
                        items(saved, key = { "saved_${it.id}" }) { item ->
                            val sizeText = PlaybackDurationFormat.formatBytes(item.byteCount)
                            VideoCompactRow(
                                video = item.video,
                                onClick = { onPlayDownload(item) },
                                badgeText = item.quality.shortLabel,
                                subtitleOverride = "${item.video.channelName} · $sizeText".trim(' ', '·'),
                                actions = VideoCardActions(
                                    onOpenInTab = { onPlayDownload(item) },
                                    onOpenInBackgroundTab = onOpenInBackgroundTab,
                                    onDownloadVideo = if (item.quality.isAudioOnly && offline != null) {
                                        { offline.replace(item.video, OfflineQuality.STANDARD) }
                                    } else {
                                        null
                                    },
                                    onDownloadAudio = if (!item.quality.isAudioOnly && offline != null) {
                                        { offline.replace(item.video, OfflineQuality.AUDIO_ONLY) }
                                    } else {
                                        null
                                    },
                                    onStreamToTv = if (hasTvReceiver) onStreamToTv else null,
                                    onRemoveLabel = stringResource(R.string.action_delete),
                                    onRemove = { offline?.remove(item.id) },
                                ),
                            )
                            if (offline != null && item.quality.isAudioOnly && item.musicTrack == null) {
                                androidx.compose.material3.TextButton(onClick = {
                                    offline.enqueueMusic(org.titube.core.MusicTrack.fromVideo(item.video))
                                }) { Text(stringResource(R.string.music_add_legacy)) }
                            }
                        }
                    }
                }
            }

            LibrarySegment.WATCH_LATER -> {
                if (watchLater.isEmpty()) {
                    EmptyStateView(
                        icon = Icons.Filled.Bookmark,
                        title = stringResource(R.string.library_no_watch_later_title),
                        description = stringResource(R.string.library_no_watch_later_desc),
                        modifier = Modifier.padding(bottom = bottomPadding),
                    )
                } else {
                    LazyColumn(
                        contentPadding = PaddingValues(start = 16.dp, end = 16.dp, bottom = bottomPadding + 16.dp),
                        verticalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        item(key = "wl_count") {
                            Text(
                                text = if (watchLater.size == 1) {
                                    stringResource(R.string.library_video_count_one)
                                } else {
                                    stringResource(R.string.library_video_count_many, watchLater.size)
                                },
                                style = MaterialTheme.typography.labelMedium,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        }
                        items(watchLater, key = { it.id }) { video ->
                            VideoCompactRow(
                                video = video,
                                onClick = { onPlayVideo(video) },
                                actions = VideoCardActions(
                                    onOpenInTab = onPlayVideo,
                                    onOpenInBackgroundTab = onOpenInBackgroundTab,
                                    onDownloadVideo = offline?.let { lib -> { v -> lib.enqueue(v, OfflineQuality.STANDARD) } },
                                    onDownloadAudio = offline?.let { lib -> { v -> lib.enqueue(v, OfflineQuality.AUDIO_ONLY) } },
                                    onStreamToTv = if (hasTvReceiver) onStreamToTv else null,
                                    onRemoveLabel = stringResource(R.string.action_remove_watch_later),
                                    onRemove = { v -> scope.launch { library.removeFromWatchLater(setOf(v.id)) } },
                                ),
                            )
                        }
                    }
                }
            }

            LibrarySegment.HISTORY -> {
                if (history.isEmpty()) {
                    EmptyStateView(
                        icon = Icons.Filled.History,
                        title = stringResource(R.string.library_no_history_title),
                        description = stringResource(R.string.library_no_history_desc),
                        modifier = Modifier.padding(bottom = bottomPadding),
                    )
                } else {
                    LazyColumn(
                        contentPadding = PaddingValues(start = 16.dp, end = 16.dp, bottom = bottomPadding + 16.dp),
                        verticalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        item(key = "hist_count") {
                            Text(
                                text = if (history.size == 1) {
                                    stringResource(R.string.library_video_count_one)
                                } else {
                                    stringResource(R.string.library_video_count_many, history.size)
                                },
                                style = MaterialTheme.typography.labelMedium,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        }
                        items(history, key = { it.id }) { video ->
                            VideoCompactRow(
                                video = video,
                                onClick = { onPlayVideo(video) },
                                actions = VideoCardActions(
                                    onOpenInTab = onPlayVideo,
                                    onOpenInBackgroundTab = onOpenInBackgroundTab,
                                    isInWatchLater = { library.isInWatchLater(it) },
                                    onToggleWatchLater = { v -> scope.launch { library.setWatchLater(!library.isInWatchLater(v.id), v) } },
                                    onDownloadVideo = offline?.let { lib -> { v -> lib.enqueue(v, OfflineQuality.STANDARD) } },
                                    onDownloadAudio = offline?.let { lib -> { v -> lib.enqueue(v, OfflineQuality.AUDIO_ONLY) } },
                                    onStreamToTv = if (hasTvReceiver) onStreamToTv else null,
                                    onRemoveLabel = stringResource(R.string.library_remove_from_history),
                                    onRemove = { v -> scope.launch { library.removeFromHistory(setOf(v.id)) } },
                                ),
                            )
                        }
                    }
                }
            }
        }
    }

    if (showClearHistoryDialog) {
        AlertDialog(
            onDismissRequest = { showClearHistoryDialog = false },
            title = { Text(stringResource(R.string.library_clear_history_confirm)) },
            text = { Text(stringResource(R.string.library_clear_history_desc)) },
            confirmButton = {
                TextButton(onClick = {
                    scope.launch { library.clearHistory() }
                    showClearHistoryDialog = false
                }) {
                    Text(stringResource(R.string.action_clear), color = MaterialTheme.colorScheme.error)
                }
            },
            dismissButton = {
                TextButton(onClick = { showClearHistoryDialog = false }) {
                    Text(stringResource(R.string.action_cancel))
                }
            },
        )
    }

    if (showDirectLinkDialog) {
        AlertDialog(
            onDismissRequest = { showDirectLinkDialog = false },
            title = { Text(stringResource(R.string.link_prompt_title)) },
            text = {
                Column {
                    Text(stringResource(R.string.link_prompt_message), style = MaterialTheme.typography.bodySmall)
                    Spacer(Modifier.height(10.dp))
                    OutlinedTextField(
                        value = directLinkInput,
                        onValueChange = { directLinkInput = it },
                        placeholder = { Text(stringResource(R.string.link_prompt_placeholder)) },
                        singleLine = true,
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
            },
            confirmButton = {
                TextButton(onClick = {
                    showDirectLinkDialog = false
                    if (!onOpenDirectLink(directLinkInput)) {
                        showInvalidLinkAlert = true
                    }
                }) {
                    Text(stringResource(R.string.action_open))
                }
            },
            dismissButton = {
                TextButton(onClick = { showDirectLinkDialog = false }) {
                    Text(stringResource(R.string.action_cancel))
                }
            },
        )
    }

    if (showInvalidLinkAlert) {
        AlertDialog(
            onDismissRequest = { showInvalidLinkAlert = false },
            title = { Text(stringResource(R.string.link_invalid_title)) },
            text = { Text(stringResource(R.string.link_invalid_message)) },
            confirmButton = {
                TextButton(onClick = { showInvalidLinkAlert = false }) {
                    Text(stringResource(R.string.action_ok))
                }
            },
        )
    }
}

@Composable
private fun OfflineJobCard(
    job: OfflineJob,
    onCancel: () -> Unit,
    onRetry: () -> Unit,
) {
    val colors = LocalTiTubeColors.current
    Surface(shape = RoundedCornerShape(TiTubeRadius.card), color = colors.surface) {
        Column(modifier = Modifier.fillMaxWidth().padding(12.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = job.video.title.ifEmpty { job.video.id },
                        style = MaterialTheme.typography.titleSmall,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    val statusText = when (val st = job.state) {
                        OfflineJobState.Queued -> stringResource(R.string.offline_queued)
                        is OfflineJobState.Downloading -> if (st.percent != null) {
                            stringResource(R.string.offline_downloading_pct, st.percent!!)
                        } else {
                            stringResource(R.string.offline_downloading)
                        }
                        OfflineJobState.AwaitingPreparation, OfflineJobState.Compressing ->
                            stringResource(R.string.offline_compressing)
                        is OfflineJobState.Failed -> st.message
                    }
                    Text(
                        text = "${job.quality.shortLabel} · $statusText",
                        style = MaterialTheme.typography.bodySmall,
                        color = if (job.state is OfflineJobState.Failed) MaterialTheme.colorScheme.error else colors.accent,
                    )
                }
                if (job.state.canRetry) {
                    IconButton(onClick = onRetry) {
                        Icon(Icons.Filled.Refresh, contentDescription = stringResource(R.string.action_retry))
                    }
                }
                IconButton(onClick = onCancel) {
                    Icon(Icons.Filled.Close, contentDescription = stringResource(R.string.action_cancel))
                }
            }
            val frac = job.state.fractionCompleted
            if (frac != null) {
                Spacer(Modifier.height(6.dp))
                LinearProgressIndicator(
                    progress = { frac },
                    color = colors.accent,
                    modifier = Modifier.fillMaxWidth(),
                )
            } else if (job.state is OfflineJobState.Downloading || job.state is OfflineJobState.Compressing) {
                Spacer(Modifier.height(6.dp))
                LinearProgressIndicator(color = colors.accent, modifier = Modifier.fillMaxWidth())
            }
        }
    }
}
