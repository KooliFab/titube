package org.titube.playerui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.ClickableText
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Bookmark
import androidx.compose.material.icons.automirrored.filled.Comment
import androidx.compose.material.icons.filled.Download
import androidx.compose.material.icons.filled.Favorite
import androidx.compose.material.icons.filled.Headphones
import androidx.compose.material.icons.filled.PushPin
import androidx.compose.material.icons.filled.ThumbUp
import androidx.compose.material.icons.filled.Tv
import androidx.compose.material.icons.filled.Verified
import androidx.compose.material.icons.outlined.BookmarkBorder
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilterChip
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import coil3.compose.AsyncImage
import kotlinx.coroutines.launch
import org.titube.core.ChannelSummary
import org.titube.core.CommentSortOption
import org.titube.core.LibraryStore
import org.titube.core.OfflineLibrary
import org.titube.core.OfflineQuality
import org.titube.core.PlaybackDurationFormat
import org.titube.core.VideoCatalog
import org.titube.core.VideoComment
import org.titube.core.VideoDetails
import org.titube.core.VideoSummary
import org.titube.designsystem.ChannelAvatar
import org.titube.designsystem.LocalTiTubeColors
import org.titube.designsystem.R
import org.titube.designsystem.TiTubeRadius
import org.titube.designsystem.VideoCardActions
import org.titube.designsystem.VideoCompactRow
import org.titube.designsystem.VideoMetadataFormatter

@Composable
fun VideoDetailsColumn(
    video: VideoSummary,
    catalog: VideoCatalog,
    library: LibraryStore,
    offline: OfflineLibrary?,
    hasTvReceiver: Boolean,
    onPlayVideo: (VideoSummary) -> Unit,
    onOpenInBackgroundTab: (VideoSummary) -> Unit,
    onOpenChannel: (ChannelSummary) -> Unit,
    onSeekToTimestamp: (Double) -> Unit,
    onStreamToTv: (VideoSummary) -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = LocalTiTubeColors.current
    val scope = rememberCoroutineScope()

    var details by remember(video.id) { mutableStateOf<VideoDetails?>(null) }
    var isLoadingDetails by remember(video.id) { mutableStateOf(true) }
    var showDescriptionExpanded by remember(video.id) { mutableStateOf(false) }
    var showCommentsSheet by remember(video.id) { mutableStateOf(false) }

    val watchLaterList by library.watchLater.collectAsState()
    val subscriptions by library.subscriptions.collectAsState()
    val effectiveVideo = details?.summary ?: video
    val isSavedLater = watchLaterList.any { it.id == effectiveVideo.id }
    val isSub = effectiveVideo.channelId.isNotEmpty() && subscriptions.any { it.id == effectiveVideo.channelId }
    val isYtSub = effectiveVideo.channelId.isNotEmpty() && library.isYouTubeSubscription(effectiveVideo.channelId)
    val commentsMeta = details?.comments

    LaunchedEffect(video.id) {
        isLoadingDetails = true
        details = runCatching { catalog.details(video.id) }.getOrNull()
        isLoadingDetails = false
    }

    LazyColumn(
        modifier = modifier.fillMaxWidth(),
        contentPadding = PaddingValues(horizontal = 16.dp, vertical = 12.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        // Title & Metadata
        item(key = "header") {
            Column {
                Text(
                    text = effectiveVideo.title.ifEmpty { effectiveVideo.id },
                    style = MaterialTheme.typography.titleMedium,
                    color = MaterialTheme.colorScheme.onSurface,
                )
                val meta = VideoMetadataFormatter.metadataLine(effectiveVideo, includeChannel = false)
                if (meta.isNotEmpty()) {
                    Spacer(Modifier.height(4.dp))
                    Text(
                        text = meta,
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
            }
        }

        // Channel Row & Subscribe
        if (effectiveVideo.channelName.isNotEmpty()) {
            item(key = "channel") {
                val channel = ChannelSummary(id = effectiveVideo.channelId, name = effectiveVideo.channelName)
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clickable(enabled = channel.id.isNotEmpty()) { onOpenChannel(channel) },
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    ChannelAvatar(channel = channel, size = 38.dp)
                    Spacer(Modifier.width(10.dp))
                    Text(
                        text = channel.name,
                        style = MaterialTheme.typography.titleSmall,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f),
                    )
                    if (channel.id.isNotEmpty() && !isYtSub) {
                        OutlinedButton(
                            onClick = { scope.launch { library.toggleSubscription(channel) } },
                            contentPadding = PaddingValues(horizontal = 14.dp, vertical = 4.dp),
                        ) {
                            Text(
                                text = stringResource(if (isSub) R.string.action_subscribed else R.string.action_subscribe),
                                style = MaterialTheme.typography.labelMedium,
                            )
                        }
                    }
                }
            }
        }

        // Action Pills
        item(key = "actions") {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .horizontalScroll(rememberScrollState()),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                ActionPill(
                    icon = if (isSavedLater) Icons.Filled.Bookmark else Icons.Outlined.BookmarkBorder,
                    label = stringResource(if (isSavedLater) R.string.action_remove_watch_later else R.string.action_watch_later),
                    highlighted = isSavedLater,
                    onClick = { scope.launch { library.setWatchLater(!isSavedLater, effectiveVideo) } },
                )
                if (offline != null) {
                    ActionPill(
                        icon = Icons.Filled.Download,
                        label = stringResource(R.string.action_download_video),
                        onClick = { offline.enqueue(effectiveVideo, OfflineQuality.STANDARD) },
                    )
                    ActionPill(
                        icon = Icons.Filled.Headphones,
                        label = stringResource(R.string.action_download_audio),
                        onClick = { offline.enqueue(effectiveVideo, OfflineQuality.AUDIO_ONLY) },
                    )
                }
                if (hasTvReceiver) {
                    ActionPill(
                        icon = Icons.Filled.Tv,
                        label = stringResource(R.string.action_stream_to_tv),
                        onClick = { onStreamToTv(effectiveVideo) },
                    )
                }
            }
        }

        // Expandable Description with Clickable Timestamps
        val description = details?.description.orEmpty()
        if (description.isNotEmpty()) {
            item(key = "description") {
                Surface(
                    shape = RoundedCornerShape(TiTubeRadius.card),
                    color = colors.surface,
                    modifier = Modifier
                        .fillMaxWidth()
                        .clickable { showDescriptionExpanded = !showDescriptionExpanded },
                ) {
                    Column(modifier = Modifier.padding(12.dp)) {
                        Text(
                            text = stringResource(R.string.player_description),
                            style = MaterialTheme.typography.labelMedium,
                            color = colors.accent,
                        )
                        Spacer(Modifier.height(6.dp))
                        if (showDescriptionExpanded) {
                            TimestampClickableText(
                                text = description,
                                onTimestampClick = onSeekToTimestamp,
                            )
                        } else {
                            Text(
                                text = description,
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                                maxLines = 3,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                    }
                }
            }
        }

        // Comments Entry Card
        if (commentsMeta != null && !commentsMeta.isDisabled && commentsMeta.effectiveInitialToken != null) {
            item(key = "comments_entry") {
                Surface(
                    shape = RoundedCornerShape(TiTubeRadius.card),
                    color = colors.surface,
                    modifier = Modifier
                        .fillMaxWidth()
                        .clickable { showCommentsSheet = true },
                ) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        modifier = Modifier.padding(14.dp),
                    ) {
                        Icon(Icons.AutoMirrored.Filled.Comment, contentDescription = null, tint = colors.accent, modifier = Modifier.size(20.dp))
                        Spacer(Modifier.width(10.dp))
                        Text(
                            text = stringResource(R.string.player_comments),
                            style = MaterialTheme.typography.titleSmall,
                        )
                        commentsMeta.countText?.let { count ->
                            Spacer(Modifier.width(8.dp))
                            Text(
                                text = count,
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        }
                    }
                }
            }
        }

        // Related / Up Next Videos
        val related = details?.related.orEmpty()
        if (related.isNotEmpty()) {
            item(key = "related_header") {
                Text(
                    text = stringResource(R.string.player_related),
                    style = MaterialTheme.typography.titleSmall,
                    color = MaterialTheme.colorScheme.onSurface,
                )
            }
            items(related, key = { it.id }) { relatedVideo ->
                VideoCompactRow(
                    video = relatedVideo,
                    onClick = { onPlayVideo(relatedVideo) },
                    actions = VideoCardActions(
                        onOpenInTab = onPlayVideo,
                        onOpenInBackgroundTab = onOpenInBackgroundTab,
                        isInWatchLater = { library.isInWatchLater(it) },
                        onToggleWatchLater = { v -> scope.launch { library.setWatchLater(!library.isInWatchLater(v.id), v) } },
                        onDownloadVideo = offline?.let { lib -> { v -> lib.enqueue(v, OfflineQuality.STANDARD) } },
                        onDownloadAudio = offline?.let { lib -> { v -> lib.enqueue(v, OfflineQuality.AUDIO_ONLY) } },
                        onStreamToTv = if (hasTvReceiver) onStreamToTv else null,
                    ),
                )
            }
        } else if (isLoadingDetails) {
            item(key = "loading_details") {
                Box(modifier = Modifier.fillMaxWidth().padding(20.dp), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator(modifier = Modifier.size(28.dp), color = colors.accent)
                }
            }
        }
    }

    if (showCommentsSheet && commentsMeta != null) {
        VideoCommentsSheet(
            catalog = catalog,
            initialToken = commentsMeta.effectiveInitialToken,
            initialCountText = commentsMeta.countText,
            initialSortOptions = commentsMeta.sortOptions,
            onTimestampClick = { sec ->
                onSeekToTimestamp(sec)
                showCommentsSheet = false
            },
            onDismiss = { showCommentsSheet = false },
        )
    }
}

@Composable
private fun ActionPill(
    icon: ImageVector,
    label: String,
    highlighted: Boolean = false,
    onClick: () -> Unit,
) {
    val colors = LocalTiTubeColors.current
    Surface(
        shape = RoundedCornerShape(20.dp),
        color = if (highlighted) colors.accentTint else colors.secondarySurface,
        modifier = Modifier.clickable(onClick = onClick),
    ) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            modifier = Modifier.padding(horizontal = 12.dp, vertical = 8.dp),
        ) {
            Icon(
                imageVector = icon,
                contentDescription = null,
                tint = if (highlighted) colors.accent else MaterialTheme.colorScheme.onSurface,
                modifier = Modifier.size(16.dp),
            )
            Spacer(Modifier.width(6.dp))
            Text(
                text = label,
                style = MaterialTheme.typography.labelMedium,
                color = if (highlighted) colors.accent else MaterialTheme.colorScheme.onSurface,
            )
        }
    }
}

@Suppress("DEPRECATION")
@Composable
fun TimestampClickableText(
    text: String,
    onTimestampClick: (Double) -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = LocalTiTubeColors.current
    val baseColor = MaterialTheme.colorScheme.onSurface
    val annotated = remember(text, colors.accent, baseColor) {
        buildAnnotatedString {
            var lastEnd = 0
            for (match in TIMESTAMP_REGEX.findAll(text)) {
                val start = match.range.first
                val end = match.range.last + 1
                if (start > lastEnd) append(text.substring(lastEnd, start))
                val ts = match.value
                val seconds = PlaybackDurationFormat.parseTimestamp(ts)
                if (seconds != null) {
                    pushStringAnnotation(tag = "TS", annotation = seconds.toString())
                    withStyle(SpanStyle(color = colors.accent, fontWeight = FontWeight.SemiBold)) {
                        append(ts)
                    }
                    pop()
                } else {
                    append(ts)
                }
                lastEnd = end
            }
            if (lastEnd < text.length) append(text.substring(lastEnd))
        }
    }

    ClickableText(
        text = annotated,
        style = MaterialTheme.typography.bodySmall.copy(color = baseColor),
        modifier = modifier,
        onClick = { offset ->
            annotated.getStringAnnotations(tag = "TS", start = offset, end = offset)
                .firstOrNull()?.item?.toDoubleOrNull()?.let(onTimestampClick)
        },
    )
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun VideoCommentsSheet(
    catalog: VideoCatalog,
    initialToken: String?,
    initialCountText: String?,
    initialSortOptions: List<CommentSortOption>,
    onTimestampClick: (Double) -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = LocalTiTubeColors.current
    val scope = rememberCoroutineScope()

    var comments by remember { mutableStateOf<List<VideoComment>>(emptyList()) }
    var nextToken by remember { mutableStateOf<String?>(null) }
    var countText by remember { mutableStateOf(initialCountText) }
    var sortOptions by remember { mutableStateOf(initialSortOptions) }
    var activeSortToken by remember { mutableStateOf(initialToken) }
    var isLoading by remember { mutableStateOf(true) }
    val expandedReplies = remember { mutableStateMapOf<String, List<VideoComment>>() }
    val loadingReplies = remember { mutableStateMapOf<String, Boolean>() }

    suspend fun loadPage(token: String, append: Boolean) {
        isLoading = true
        val page = runCatching { catalog.comments(token) }.getOrNull()
        if (page != null) {
            comments = if (append) comments + page.items else page.items
            nextToken = page.nextToken
            if (page.countText != null) countText = page.countText
            if (page.sortOptions.isNotEmpty()) sortOptions = page.sortOptions
        }
        isLoading = false
    }

    LaunchedEffect(activeSortToken) {
        val tok = activeSortToken ?: return@LaunchedEffect
        expandedReplies.clear()
        loadPage(tok, append = false)
    }

    ModalBottomSheet(onDismissRequest = onDismiss, containerColor = colors.surface) {
        Column(modifier = Modifier.fillMaxWidth().padding(bottom = 20.dp)) {
            Row(
                modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    text = stringResource(R.string.player_comments),
                    style = MaterialTheme.typography.titleMedium,
                )
                countText?.let {
                    Spacer(Modifier.width(8.dp))
                    Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }

            if (sortOptions.size > 1) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .horizontalScroll(rememberScrollState())
                        .padding(horizontal = 16.dp, vertical = 4.dp),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    for (option in sortOptions) {
                        FilterChip(
                            selected = activeSortToken == option.token,
                            onClick = { activeSortToken = option.token },
                            label = { Text(option.title) },
                        )
                    }
                }
            }

            HorizontalDivider(color = colors.hairline)

            LazyColumn(
                modifier = Modifier.fillMaxWidth().height(460.dp),
                contentPadding = PaddingValues(16.dp),
                verticalArrangement = Arrangement.spacedBy(14.dp),
            ) {
                items(comments, key = { it.id }) { comment ->
                    CommentRow(
                        comment = comment,
                        replies = expandedReplies[comment.id],
                        isLoadingReplies = loadingReplies[comment.id] == true,
                        onToggleReplies = {
                            if (expandedReplies.containsKey(comment.id)) {
                                expandedReplies.remove(comment.id)
                            } else {
                                val tok = comment.repliesToken ?: return@CommentRow
                                loadingReplies[comment.id] = true
                                scope.launch {
                                    val page = runCatching { catalog.comments(tok) }.getOrNull()
                                    expandedReplies[comment.id] = page?.items.orEmpty()
                                    loadingReplies[comment.id] = false
                                }
                            }
                        },
                        onTimestampClick = onTimestampClick,
                    )
                }

                if (isLoading) {
                    item(key = "loading") {
                        Box(Modifier.fillMaxWidth().padding(16.dp), contentAlignment = Alignment.Center) {
                            CircularProgressIndicator(modifier = Modifier.size(28.dp), color = colors.accent)
                        }
                    }
                } else if (comments.isEmpty()) {
                    item(key = "empty") {
                        Text(
                            text = stringResource(R.string.player_comments_empty),
                            style = MaterialTheme.typography.bodyMedium,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }
                } else if (nextToken != null) {
                    item(key = "more") {
                        TextButton(
                            onClick = {
                                val tok = nextToken ?: return@TextButton
                                scope.launch { loadPage(tok, append = true) }
                            },
                            modifier = Modifier.fillMaxWidth(),
                        ) {
                            Text(stringResource(R.string.search_load_more))
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun CommentRow(
    comment: VideoComment,
    replies: List<VideoComment>?,
    isLoadingReplies: Boolean,
    onToggleReplies: () -> Unit,
    onTimestampClick: (Double) -> Unit,
    isReply: Boolean = false,
) {
    val colors = LocalTiTubeColors.current
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(start = if (isReply) 36.dp else 0.dp),
        verticalAlignment = Alignment.Top,
    ) {
        if (!comment.authorAvatarUrl.isNullOrEmpty()) {
            AsyncImage(
                model = comment.authorAvatarUrl,
                contentDescription = null,
                contentScale = ContentScale.Crop,
                modifier = Modifier.size(if (isReply) 26.dp else 32.dp).clip(CircleShape),
            )
            Spacer(Modifier.width(10.dp))
        }
        Column(modifier = Modifier.weight(1f)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                if (comment.isPinned) {
                    Icon(Icons.Filled.PushPin, contentDescription = null, tint = colors.accent, modifier = Modifier.size(13.dp))
                }
                Text(
                    text = comment.authorName,
                    style = MaterialTheme.typography.labelMedium,
                    fontWeight = if (comment.isAuthorCreator) FontWeight.Bold else FontWeight.Medium,
                    color = if (comment.isAuthorCreator) colors.accent else MaterialTheme.colorScheme.onSurface,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                if (comment.isAuthorVerified) {
                    Icon(Icons.Filled.Verified, contentDescription = null, tint = colors.accent, modifier = Modifier.size(13.dp))
                }
                comment.publishedTimeText?.let {
                    Text(it, style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
            Spacer(Modifier.height(3.dp))
            TimestampClickableText(text = comment.text, onTimestampClick = onTimestampClick)
            Spacer(Modifier.height(4.dp))
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                comment.likeCountText?.let { likes ->
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Icon(Icons.Filled.ThumbUp, contentDescription = null, modifier = Modifier.size(13.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
                        Spacer(Modifier.width(4.dp))
                        Text(likes, style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                }
                if (comment.isHeartedByCreator) {
                    Icon(Icons.Filled.Favorite, contentDescription = null, tint = Color(0xFFFF4D6D), modifier = Modifier.size(14.dp))
                }
                if (!isReply && comment.repliesToken != null && comment.replyCount > 0) {
                    Text(
                        text = if (replies != null) {
                            stringResource(R.string.player_hide_replies)
                        } else {
                            comment.replyCountText ?: stringResource(R.string.player_replies_count, comment.replyCount)
                        },
                        style = MaterialTheme.typography.labelSmall,
                        color = colors.accent,
                        modifier = Modifier.clickable(onClick = onToggleReplies),
                    )
                }
            }
            if (isLoadingReplies) {
                CircularProgressIndicator(modifier = Modifier.padding(top = 8.dp).size(18.dp), color = colors.accent)
            } else if (!replies.isNullOrEmpty()) {
                Spacer(Modifier.height(8.dp))
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    for (reply in replies) {
                        CommentRow(
                            comment = reply,
                            replies = null,
                            isLoadingReplies = false,
                            onToggleReplies = {},
                            onTimestampClick = onTimestampClick,
                            isReply = true,
                        )
                    }
                }
            }
        }
    }
}

private val TIMESTAMP_REGEX = Regex("\\b(?:\\d{1,2}:)?\\d{1,2}:[0-5]\\d\\b")
