package org.titube.feature

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.History
import androidx.compose.material.icons.filled.People
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.Subscriptions
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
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
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.launch
import org.titube.core.ChannelSummary
import org.titube.core.HomeLayoutStyle
import org.titube.core.LibraryStore
import org.titube.core.OfflineLibrary
import org.titube.core.OfflineQuality
import org.titube.core.PlaybackSettingsStore
import org.titube.core.SearchResult
import org.titube.core.VideoCatalog
import org.titube.core.VideoSummary
import org.titube.designsystem.ChannelAvatar
import org.titube.designsystem.EmptyStateView
import org.titube.designsystem.LocalTiTubeColors
import org.titube.designsystem.R
import org.titube.designsystem.TiTubeRadius
import org.titube.designsystem.VideoCardActions
import org.titube.designsystem.VideoCardView
import org.titube.designsystem.VideoCompactRow

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SearchScreen(
    catalog: VideoCatalog,
    library: LibraryStore,
    settingsStore: PlaybackSettingsStore,
    offline: OfflineLibrary?,
    hasTvReceiver: Boolean,
    bottomPadding: Dp,
    onBack: () -> Unit,
    onPlayVideo: (VideoSummary) -> Unit,
    onOpenInBackgroundTab: (VideoSummary) -> Unit,
    onOpenChannel: (ChannelSummary) -> Unit,
    onStreamToTv: (VideoSummary) -> Unit,
) {
    val colors = LocalTiTubeColors.current
    val settings by settingsStore.settings.collectAsState()
    val scope = rememberCoroutineScope()

    var query by remember { mutableStateOf("") }
    var submittedQuery by remember { mutableStateOf("") }
    var results by remember { mutableStateOf<List<SearchResult>>(emptyList()) }
    var nextToken by remember { mutableStateOf<String?>(null) }
    var isLoading by remember { mutableStateOf(false) }
    var errorMsg by remember { mutableStateOf<String?>(null) }

    fun executeSearch(q: String, token: String? = null) {
        val trimmed = q.trim()
        if (trimmed.isEmpty() && token == null) return
        scope.launch {
            isLoading = true
            errorMsg = null
            if (token == null) {
                submittedQuery = trimmed
                settingsStore.recordSearch(trimmed)
            }
            runCatching { catalog.search(trimmed, token) }
                .onSuccess { page ->
                    results = if (token != null) results + page.items else page.items
                    nextToken = page.nextToken
                }
                .onFailure { err ->
                    errorMsg = err.localizedMessage ?: "Search failed"
                }
            isLoading = false
        }
    }

    val cardActions = remember(library, offline, hasTvReceiver) {
        VideoCardActions(
            onOpenInTab = onPlayVideo,
            onOpenInBackgroundTab = onOpenInBackgroundTab,
            isInWatchLater = { library.isInWatchLater(it) },
            onToggleWatchLater = { v -> scope.launch { library.setWatchLater(!library.isInWatchLater(v.id), v) } },
            onDownloadVideo = offline?.let { lib -> { v -> lib.enqueue(v, settings.defaultOfflineQuality) } },
            onDownloadAudio = offline?.let { lib -> { v -> lib.enqueue(v, OfflineQuality.AUDIO_ONLY) } },
            onStreamToTv = if (hasTvReceiver) onStreamToTv else null,
        )
    }

    Column(modifier = Modifier.fillMaxSize()) {
        TopAppBar(
            colors = TopAppBarDefaults.topAppBarColors(containerColor = colors.canvas),
            navigationIcon = {
                IconButton(onClick = onBack) {
                    Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = stringResource(R.string.action_back))
                }
            },
            title = {
                OutlinedTextField(
                    value = query,
                    onValueChange = { query = it },
                    placeholder = { Text(stringResource(R.string.search_placeholder)) },
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
                    keyboardActions = KeyboardActions(onSearch = { executeSearch(query) }),
                    trailingIcon = {
                        if (query.isNotEmpty()) {
                            IconButton(onClick = { query = ""; submittedQuery = ""; results = emptyList(); nextToken = null }) {
                                Icon(Icons.Filled.Close, contentDescription = stringResource(R.string.action_clear))
                            }
                        } else {
                            IconButton(onClick = { executeSearch(query) }) {
                                Icon(Icons.Filled.Search, contentDescription = stringResource(R.string.nav_search))
                            }
                        }
                    },
                    modifier = Modifier.fillMaxWidth().padding(vertical = 4.dp),
                )
            },
        )

        if (submittedQuery.isEmpty() && results.isEmpty()) {
            if (settings.recentSearches.isNotEmpty()) {
                LazyColumn(
                    contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 8.dp, bottom = bottomPadding + 16.dp),
                    verticalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    item(key = "recent_header") {
                        Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
                            Text(
                                text = stringResource(R.string.search_recent),
                                style = MaterialTheme.typography.titleSmall,
                                modifier = Modifier.weight(1f),
                            )
                            TextButton(onClick = { scope.launch { settingsStore.clearRecentSearches() } }) {
                                Text(stringResource(R.string.action_clear))
                            }
                        }
                    }
                    items(settings.recentSearches, key = { it }) { recent ->
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable {
                                    query = recent
                                    executeSearch(recent)
                                }
                                .padding(vertical = 10.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Icon(Icons.Filled.History, contentDescription = null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
                            Spacer(Modifier.width(12.dp))
                            Text(recent, style = MaterialTheme.typography.bodyMedium, modifier = Modifier.weight(1f))
                            IconButton(onClick = { scope.launch { settingsStore.removeSearch(recent) } }) {
                                Icon(Icons.Filled.Close, contentDescription = null, modifier = Modifier.size(18.dp))
                            }
                        }
                    }
                }
            } else {
                EmptyStateView(
                    icon = Icons.Filled.Search,
                    title = stringResource(R.string.search_empty_title),
                    description = stringResource(R.string.search_empty_desc),
                    modifier = Modifier.padding(bottom = bottomPadding),
                )
            }
        } else {
            LazyColumn(
                contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 8.dp, bottom = bottomPadding + 16.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                items(results, key = { it.id }) { item ->
                    when (item) {
                        is SearchResult.Video -> {
                            if (settings.homeLayout == HomeLayoutStyle.COMPACT) {
                                VideoCompactRow(
                                    video = item.video,
                                    onClick = { onPlayVideo(item.video) },
                                    actions = cardActions,
                                )
                            } else {
                                VideoCardView(
                                    video = item.video,
                                    onClick = { onPlayVideo(item.video) },
                                    onChannelClick = if (item.video.channelId.isNotEmpty()) {
                                        { onOpenChannel(ChannelSummary(item.video.channelId, item.video.channelName)) }
                                    } else {
                                        null
                                    },
                                    actions = cardActions,
                                )
                            }
                        }
                        is SearchResult.Channel -> {
                            ChannelRowCard(
                                channel = item.channel,
                                library = library,
                                onClick = { onOpenChannel(item.channel) },
                            )
                        }
                    }
                }

                if (isLoading) {
                    item(key = "loading") {
                        Box(Modifier.fillMaxWidth().padding(20.dp), contentAlignment = Alignment.Center) {
                            CircularProgressIndicator(color = colors.accent)
                        }
                    }
                } else if (errorMsg != null) {
                    item(key = "error") {
                        Column(horizontalAlignment = Alignment.CenterHorizontally, modifier = Modifier.fillMaxWidth().padding(16.dp)) {
                            Text(errorMsg!!, color = MaterialTheme.colorScheme.error)
                            Spacer(Modifier.height(8.dp))
                            Button(onClick = { executeSearch(submittedQuery) }) {
                                Text(stringResource(R.string.action_retry))
                            }
                        }
                    }
                } else if (results.isEmpty()) {
                    item(key = "no_results") {
                        Text(
                            text = stringResource(R.string.search_no_results),
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            modifier = Modifier.padding(24.dp),
                        )
                    }
                } else if (nextToken != null) {
                    item(key = "load_more") {
                        OutlinedButton(
                            onClick = { executeSearch(submittedQuery, nextToken) },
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

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ChannelScreen(
    channel: ChannelSummary,
    catalog: VideoCatalog,
    library: LibraryStore,
    offline: OfflineLibrary?,
    hasTvReceiver: Boolean,
    bottomPadding: Dp,
    onBack: () -> Unit,
    onPlayVideo: (VideoSummary) -> Unit,
    onOpenInBackgroundTab: (VideoSummary) -> Unit,
    onStreamToTv: (VideoSummary) -> Unit,
) {
    val colors = LocalTiTubeColors.current
    val scope = rememberCoroutineScope()
    val subscriptions by library.subscriptions.collectAsState()
    val isSub = subscriptions.any { it.id == channel.id }
    val isYtSub = library.isYouTubeSubscription(channel.id)

    var videos by remember(channel.id) { mutableStateOf<List<VideoSummary>>(emptyList()) }
    var nextToken by remember(channel.id) { mutableStateOf<String?>(null) }
    var isLoading by remember(channel.id) { mutableStateOf(true) }

    fun load(token: String? = null) {
        scope.launch {
            isLoading = true
            runCatching { catalog.channelVideos(channel.id, token) }
                .onSuccess { page ->
                    videos = if (token != null) videos + page.items else page.items
                    nextToken = page.nextToken
                }
            isLoading = false
        }
    }

    LaunchedEffect(channel.id) { load(null) }

    val cardActions = remember(library, offline, hasTvReceiver) {
        VideoCardActions(
            onOpenInTab = onPlayVideo,
            onOpenInBackgroundTab = onOpenInBackgroundTab,
            isInWatchLater = { library.isInWatchLater(it) },
            onToggleWatchLater = { v -> scope.launch { library.setWatchLater(!library.isInWatchLater(v.id), v) } },
            onDownloadVideo = offline?.let { lib -> { v -> lib.enqueue(v, OfflineQuality.STANDARD) } },
            onDownloadAudio = offline?.let { lib -> { v -> lib.enqueue(v, OfflineQuality.AUDIO_ONLY) } },
            onStreamToTv = if (hasTvReceiver) onStreamToTv else null,
        )
    }

    Column(modifier = Modifier.fillMaxSize()) {
        TopAppBar(
            colors = TopAppBarDefaults.topAppBarColors(containerColor = colors.canvas),
            navigationIcon = {
                IconButton(onClick = onBack) {
                    Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = stringResource(R.string.action_back))
                }
            },
            title = {
                Text(channel.name.ifEmpty { channel.id }, maxLines = 1, overflow = TextOverflow.Ellipsis)
            },
            actions = {
                if (!isYtSub) {
                    TextButton(onClick = { scope.launch { library.toggleSubscription(channel) } }) {
                        Text(stringResource(if (isSub) R.string.action_subscribed else R.string.action_subscribe))
                    }
                }
            },
        )

        LazyColumn(
            contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 8.dp, bottom = bottomPadding + 16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            item(key = "channel_header") {
                Surface(shape = RoundedCornerShape(TiTubeRadius.card), color = colors.surface) {
                    Row(
                        modifier = Modifier.fillMaxWidth().padding(14.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        ChannelAvatar(channel = channel, size = 56.dp)
                        Spacer(Modifier.width(14.dp))
                        Column(modifier = Modifier.weight(1f)) {
                            Text(channel.name.ifEmpty { channel.id }, style = MaterialTheme.typography.titleMedium)
                            Text(channel.id, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                    }
                }
            }

            items(videos, key = { it.id }) { v ->
                VideoCardView(video = v, onClick = { onPlayVideo(v) }, actions = cardActions)
            }

            if (isLoading) {
                item(key = "loading") {
                    Box(Modifier.fillMaxWidth().padding(20.dp), contentAlignment = Alignment.Center) {
                        CircularProgressIndicator(color = colors.accent)
                    }
                }
            } else if (nextToken != null) {
                item(key = "more") {
                    OutlinedButton(onClick = { load(nextToken) }, modifier = Modifier.fillMaxWidth()) {
                        Text(stringResource(R.string.search_load_more))
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SubscriptionsFeedScreen(
    catalog: VideoCatalog,
    library: LibraryStore,
    offline: OfflineLibrary?,
    hasTvReceiver: Boolean,
    bottomPadding: Dp,
    onBack: () -> Unit,
    onPlayVideo: (VideoSummary) -> Unit,
    onOpenInBackgroundTab: (VideoSummary) -> Unit,
    onOpenChannel: (ChannelSummary) -> Unit,
    onStreamToTv: (VideoSummary) -> Unit,
) {
    val colors = LocalTiTubeColors.current
    val scope = rememberCoroutineScope()
    val subscriptions by library.subscriptions.collectAsState()
    var videos by remember { mutableStateOf<List<VideoSummary>>(emptyList()) }
    var isLoading by remember { mutableStateOf(false) }

    fun refresh() {
        val ids = subscriptions.map { it.id }
        if (ids.isEmpty()) {
            videos = emptyList()
            return
        }
        scope.launch {
            isLoading = true
            videos = runCatching { catalog.latestUploads(ids) }.getOrDefault(emptyList())
            isLoading = false
        }
    }

    LaunchedEffect(subscriptions) { refresh() }

    val cardActions = remember(library, offline, hasTvReceiver) {
        VideoCardActions(
            onOpenInTab = onPlayVideo,
            onOpenInBackgroundTab = onOpenInBackgroundTab,
            isInWatchLater = { library.isInWatchLater(it) },
            onToggleWatchLater = { v -> scope.launch { library.setWatchLater(!library.isInWatchLater(v.id), v) } },
            onDownloadVideo = offline?.let { lib -> { v -> lib.enqueue(v, OfflineQuality.STANDARD) } },
            onDownloadAudio = offline?.let { lib -> { v -> lib.enqueue(v, OfflineQuality.AUDIO_ONLY) } },
            onStreamToTv = if (hasTvReceiver) onStreamToTv else null,
        )
    }

    Column(modifier = Modifier.fillMaxSize()) {
        TopAppBar(
            colors = TopAppBarDefaults.topAppBarColors(containerColor = colors.canvas),
            navigationIcon = {
                IconButton(onClick = onBack) {
                    Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = stringResource(R.string.action_back))
                }
            },
            title = { Text(stringResource(R.string.settings_subscriptions_feed)) },
            actions = {
                IconButton(onClick = { refresh() }) {
                    Icon(Icons.Filled.Refresh, contentDescription = stringResource(R.string.action_reload))
                }
            },
        )

        if (subscriptions.isEmpty()) {
            EmptyStateView(
                icon = Icons.Filled.Subscriptions,
                title = stringResource(R.string.home_subscriptions_empty_title),
                description = stringResource(R.string.home_subscriptions_empty_desc),
            )
        } else if (isLoading && videos.isEmpty()) {
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                CircularProgressIndicator(color = colors.accent)
            }
        } else {
            LazyColumn(
                contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 8.dp, bottom = bottomPadding + 16.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                items(videos, key = { it.id }) { video ->
                    VideoCardView(
                        video = video,
                        onClick = { onPlayVideo(video) },
                        onChannelClick = if (video.channelId.isNotEmpty()) {
                            { onOpenChannel(ChannelSummary(video.channelId, video.channelName)) }
                        } else {
                            null
                        },
                        actions = cardActions,
                    )
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SubscribedChannelsScreen(
    library: LibraryStore,
    bottomPadding: Dp,
    onBack: () -> Unit,
    onOpenChannel: (ChannelSummary) -> Unit,
) {
    val colors = LocalTiTubeColors.current
    val channels by library.subscriptions.collectAsState()

    Column(modifier = Modifier.fillMaxSize()) {
        TopAppBar(
            colors = TopAppBarDefaults.topAppBarColors(containerColor = colors.canvas),
            navigationIcon = {
                IconButton(onClick = onBack) {
                    Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = stringResource(R.string.action_back))
                }
            },
            title = { Text("${stringResource(R.string.settings_subscribed_channels)} (${channels.size})") },
        )

        if (channels.isEmpty()) {
            EmptyStateView(
                icon = Icons.Filled.People,
                title = stringResource(R.string.home_subscriptions_empty_title),
                description = stringResource(R.string.home_subscriptions_empty_desc),
            )
        } else {
            LazyColumn(
                contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 8.dp, bottom = bottomPadding + 16.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                items(channels, key = { it.id }) { channel ->
                    ChannelRowCard(channel = channel, library = library, onClick = { onOpenChannel(channel) })
                }
            }
        }
    }
}

@Composable
private fun ChannelRowCard(
    channel: ChannelSummary,
    library: LibraryStore,
    onClick: () -> Unit,
) {
    val colors = LocalTiTubeColors.current
    val scope = rememberCoroutineScope()
    val subscriptions by library.subscriptions.collectAsState()
    val isSub = subscriptions.any { it.id == channel.id }
    val isYtSub = library.isYouTubeSubscription(channel.id)

    Surface(
        shape = RoundedCornerShape(TiTubeRadius.card),
        color = colors.surface,
        modifier = Modifier.fillMaxWidth().clickable(onClick = onClick),
    ) {
        Row(
            modifier = Modifier.padding(12.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            ChannelAvatar(channel = channel, size = 46.dp)
            Spacer(Modifier.width(12.dp))
            Text(
                text = channel.name.ifEmpty { channel.id },
                style = MaterialTheme.typography.titleSmall,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f),
            )
            if (!isYtSub) {
                OutlinedButton(
                    onClick = { scope.launch { library.toggleSubscription(channel) } },
                    contentPadding = PaddingValues(horizontal = 12.dp, vertical = 4.dp),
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
