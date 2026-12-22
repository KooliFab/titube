package org.titube.designsystem

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Bookmark
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material.icons.filled.MusicNote
import androidx.compose.material.icons.filled.Person
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.outlined.BookmarkBorder
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import coil3.compose.AsyncImage
import org.titube.core.ChannelSummary
import org.titube.core.MusicTrack
import org.titube.core.VideoSummary

data class VideoCardActions(
    val onOpenInTab: ((VideoSummary) -> Unit)? = null,
    val onOpenInBackgroundTab: ((VideoSummary) -> Unit)? = null,
    val isInWatchLater: ((String) -> Boolean)? = null,
    val onToggleWatchLater: ((VideoSummary) -> Unit)? = null,
    val onDownloadVideo: ((VideoSummary) -> Unit)? = null,
    val onDownloadAudio: ((VideoSummary) -> Unit)? = null,
    val onStreamToTv: ((VideoSummary) -> Unit)? = null,
    val onRemoveLabel: String? = null,
    val onRemove: ((VideoSummary) -> Unit)? = null,
)

@Composable
fun VideoThumbnail(
    thumbnailUrl: String?,
    durationSeconds: Double?,
    modifier: Modifier = Modifier,
    watchFraction: Float? = null,
    cornerRadius: Dp = TiTubeRadius.thumbnail,
    badgeText: String? = null,
) {
    val colors = LocalTiTubeColors.current
    Box(
        modifier = modifier
            .clip(RoundedCornerShape(cornerRadius))
            .background(colors.secondarySurface),
    ) {
        if (thumbnailUrl != null) {
            AsyncImage(
                model = thumbnailUrl,
                contentDescription = null,
                contentScale = ContentScale.Crop,
                modifier = Modifier.fillMaxSize(),
            )
        } else {
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                Icon(
                    imageVector = Icons.Filled.PlayArrow,
                    contentDescription = null,
                    tint = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.size(32.dp),
                )
            }
        }

        if (badgeText != null) {
            Box(
                modifier = Modifier
                    .align(Alignment.TopStart)
                    .padding(6.dp)
                    .clip(RoundedCornerShape(TiTubeRadius.badge))
                    .background(Color.Black.copy(alpha = 0.72f))
                    .padding(horizontal = 6.dp, vertical = 2.dp),
            ) {
                Text(
                    text = badgeText,
                    style = MaterialTheme.typography.labelSmall,
                    color = Color.White,
                )
            }
        }

        VideoMetadataFormatter.durationText(durationSeconds)?.let { label ->
            Box(
                modifier = Modifier
                    .align(Alignment.BottomEnd)
                    .padding(6.dp)
                    .clip(RoundedCornerShape(TiTubeRadius.badge))
                    .background(Color.Black.copy(alpha = 0.78f))
                    .padding(horizontal = 6.dp, vertical = 2.dp),
            ) {
                Text(
                    text = label,
                    style = MaterialTheme.typography.labelSmall,
                    color = Color.White,
                )
            }
        }

        if (watchFraction != null && watchFraction > 0f) {
            Box(
                modifier = Modifier
                    .align(Alignment.BottomStart)
                    .fillMaxWidth()
                    .height(3.dp)
                    .background(Color.White.copy(alpha = 0.25f)),
            ) {
                Box(
                    modifier = Modifier
                        .fillMaxWidth(watchFraction.coerceIn(0f, 1f))
                        .height(3.dp)
                        .background(colors.accent),
                )
            }
        }
    }
}

@Composable
fun VideoCardView(
    video: VideoSummary,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    watchFraction: Float? = null,
    badgeText: String? = null,
    onChannelClick: (() -> Unit)? = null,
    actions: VideoCardActions = VideoCardActions(),
) {
    val colors = LocalTiTubeColors.current
    Surface(
        modifier = modifier
            .fillMaxWidth()
            .clickable(onClick = onClick),
        shape = RoundedCornerShape(TiTubeRadius.card),
        color = colors.surface,
    ) {
        Column {
            VideoThumbnail(
                thumbnailUrl = video.effectiveThumbnailUrl,
                durationSeconds = video.durationSeconds,
                watchFraction = watchFraction,
                badgeText = badgeText,
                cornerRadius = TiTubeRadius.thumbnail,
                modifier = Modifier
                    .fillMaxWidth()
                    .aspectRatio(16f / 9f),
            )
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(start = 12.dp, end = 4.dp, top = 10.dp, bottom = 12.dp),
                verticalAlignment = Alignment.Top,
            ) {
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = video.title.ifEmpty { video.id },
                        style = MaterialTheme.typography.titleSmall,
                        color = MaterialTheme.colorScheme.onSurface,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Spacer(Modifier.height(4.dp))
                    val meta = VideoMetadataFormatter.metadataLine(video, includeChannel = true)
                    if (meta.isNotEmpty()) {
                        Text(
                            text = meta,
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = if (onChannelClick != null && video.channelId.isNotEmpty()) {
                                Modifier.clickable(onClick = onChannelClick)
                            } else {
                                Modifier
                            },
                        )
                    }
                }
                VideoOverflowMenuButton(video = video, actions = actions)
            }
        }
    }
}

@Composable
fun VideoCompactRow(
    video: VideoSummary,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    watchFraction: Float? = null,
    badgeText: String? = null,
    subtitleOverride: String? = null,
    actions: VideoCardActions = VideoCardActions(),
) {
    val colors = LocalTiTubeColors.current
    Surface(
        modifier = modifier
            .fillMaxWidth()
            .clickable(onClick = onClick),
        shape = RoundedCornerShape(TiTubeRadius.card),
        color = colors.surface,
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(start = 10.dp, top = 8.dp, bottom = 8.dp, end = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            VideoThumbnail(
                thumbnailUrl = video.effectiveThumbnailUrl,
                durationSeconds = video.durationSeconds,
                watchFraction = watchFraction,
                badgeText = badgeText,
                cornerRadius = TiTubeRadius.compactThumbnail,
                modifier = Modifier
                    .width(136.dp)
                    .aspectRatio(16f / 9f),
            )
            Spacer(Modifier.width(12.dp))
            Column(modifier = Modifier.weight(1f)) {
                Text(
                    text = video.title.ifEmpty { video.id },
                    style = MaterialTheme.typography.titleSmall,
                    color = MaterialTheme.colorScheme.onSurface,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
                Spacer(Modifier.height(4.dp))
                val meta = subtitleOverride ?: VideoMetadataFormatter.metadataLine(video, includeChannel = true)
                if (meta.isNotEmpty()) {
                    Text(
                        text = meta,
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
            VideoOverflowMenuButton(video = video, actions = actions)
        }
    }
}

@Composable
fun VideoOverflowMenuButton(
    video: VideoSummary,
    actions: VideoCardActions,
) {
    val hasAny = actions.onOpenInTab != null ||
        actions.onOpenInBackgroundTab != null ||
        actions.onToggleWatchLater != null ||
        actions.onDownloadVideo != null ||
        actions.onDownloadAudio != null ||
        actions.onStreamToTv != null ||
        actions.onRemove != null
    if (!hasAny) return

    var expanded by remember { mutableStateOf(false) }
    Box {
        IconButton(onClick = { expanded = true }) {
            Icon(
                imageVector = Icons.Filled.MoreVert,
                contentDescription = null,
                tint = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
        DropdownMenu(expanded = expanded, onDismissRequest = { expanded = false }) {
            actions.onOpenInTab?.let { cb ->
                DropdownMenuItem(
                    text = { Text(stringResource(R.string.action_open_in_tab)) },
                    onClick = { expanded = false; cb(video) },
                )
            }
            actions.onOpenInBackgroundTab?.let { cb ->
                DropdownMenuItem(
                    text = { Text(stringResource(R.string.action_open_in_background_tab)) },
                    onClick = { expanded = false; cb(video) },
                )
            }
            actions.onToggleWatchLater?.let { cb ->
                val saved = actions.isInWatchLater?.invoke(video.id) == true
                DropdownMenuItem(
                    text = {
                        Text(
                            stringResource(
                                if (saved) R.string.action_remove_watch_later else R.string.action_watch_later
                            )
                        )
                    },
                    leadingIcon = {
                        Icon(
                            imageVector = if (saved) Icons.Filled.Bookmark else Icons.Outlined.BookmarkBorder,
                            contentDescription = null,
                        )
                    },
                    onClick = { expanded = false; cb(video) },
                )
            }
            actions.onDownloadVideo?.let { cb ->
                DropdownMenuItem(
                    text = { Text(stringResource(R.string.action_download_video)) },
                    onClick = { expanded = false; cb(video) },
                )
            }
            actions.onDownloadAudio?.let { cb ->
                DropdownMenuItem(
                    text = { Text(stringResource(R.string.action_download_audio)) },
                    onClick = { expanded = false; cb(video) },
                )
            }
            actions.onStreamToTv?.let { cb ->
                DropdownMenuItem(
                    text = { Text(stringResource(R.string.action_stream_to_tv)) },
                    onClick = { expanded = false; cb(video) },
                )
            }
            actions.onRemove?.let { cb ->
                DropdownMenuItem(
                    text = {
                        Text(
                            text = actions.onRemoveLabel ?: stringResource(R.string.action_delete),
                            color = MaterialTheme.colorScheme.error,
                        )
                    },
                    onClick = { expanded = false; cb(video) },
                )
            }
        }
    }
}

@Composable
fun ChannelAvatar(
    channel: ChannelSummary,
    size: Dp = 44.dp,
    modifier: Modifier = Modifier,
) {
    val colors = LocalTiTubeColors.current
    Box(
        modifier = modifier
            .size(size)
            .clip(CircleShape)
            .background(colors.secondarySurface),
        contentAlignment = Alignment.Center,
    ) {
        if (!channel.avatarUrl.isNullOrEmpty()) {
            AsyncImage(
                model = channel.avatarUrl,
                contentDescription = channel.name,
                contentScale = ContentScale.Crop,
                modifier = Modifier.fillMaxSize(),
            )
        } else {
            Icon(
                imageVector = Icons.Filled.Person,
                contentDescription = null,
                tint = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.size(size * 0.5f),
            )
        }
    }
}

@Composable
fun MusicArtwork(
    artworkUrl: String?,
    size: Dp = 52.dp,
    cornerRadius: Dp = 10.dp,
    modifier: Modifier = Modifier,
) {
    val colors = LocalTiTubeColors.current
    Box(
        modifier = modifier
            .size(size)
            .clip(RoundedCornerShape(cornerRadius))
            .background(colors.secondarySurface),
        contentAlignment = Alignment.Center,
    ) {
        if (!artworkUrl.isNullOrEmpty()) {
            AsyncImage(
                model = artworkUrl,
                error = androidx.compose.ui.graphics.vector.rememberVectorPainter(Icons.Filled.MusicNote),
                contentDescription = null,
                contentScale = ContentScale.Crop,
                modifier = Modifier.fillMaxSize(),
            )
        } else {
            Icon(
                imageVector = Icons.Filled.MusicNote,
                contentDescription = null,
                tint = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.size(size * 0.45f),
            )
        }
    }
}

@Composable
fun MusicTrackRow(
    track: MusicTrack,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    isPlaying: Boolean = false,
    trailing: (@Composable () -> Unit)? = null,
) {
    val colors = LocalTiTubeColors.current
    Row(
        modifier = modifier
            .fillMaxWidth()
            .clickable(onClick = onClick)
            .padding(horizontal = 16.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        MusicArtwork(artworkUrl = track.effectiveArtworkUrl, size = 50.dp)
        Spacer(Modifier.width(12.dp))
        Column(modifier = Modifier.weight(1f)) {
            Text(
                text = track.title,
                style = MaterialTheme.typography.titleSmall,
                fontWeight = if (isPlaying) FontWeight.Bold else FontWeight.Medium,
                color = if (isPlaying) colors.accent else MaterialTheme.colorScheme.onSurface,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            val sub = buildString {
                if (track.artist.isNotEmpty()) append(track.artist)
                val dur = VideoMetadataFormatter.durationText(track.durationSeconds)
                if (dur != null) {
                    if (isNotEmpty()) append(" · ")
                    append(dur)
                }
            }
            if (sub.isNotEmpty()) {
                Spacer(Modifier.height(2.dp))
                Text(
                    text = sub,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
        trailing?.invoke()
    }
}

@Composable
fun EmptyStateView(
    icon: ImageVector,
    title: String,
    description: String,
    modifier: Modifier = Modifier,
    action: (@Composable () -> Unit)? = null,
) {
    Column(
        modifier = modifier
            .fillMaxSize()
            .padding(32.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center,
    ) {
        Icon(
            imageVector = icon,
            contentDescription = null,
            tint = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.size(48.dp),
        )
        Spacer(Modifier.height(14.dp))
        Text(
            text = title,
            style = MaterialTheme.typography.titleMedium,
            color = MaterialTheme.colorScheme.onSurface,
            textAlign = TextAlign.Center,
        )
        Spacer(Modifier.height(6.dp))
        Text(
            text = description,
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            textAlign = TextAlign.Center,
        )
        if (action != null) {
            Spacer(Modifier.height(18.dp))
            action()
        }
    }
}
