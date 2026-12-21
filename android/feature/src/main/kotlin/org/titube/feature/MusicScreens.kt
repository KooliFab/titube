package org.titube.feature

import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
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
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.PlaylistPlay
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Album
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Download
import androidx.compose.material.icons.filled.Favorite
import androidx.compose.material.icons.filled.History
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material.icons.filled.MusicNote
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.Shuffle
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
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
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import coil3.compose.AsyncImage
import kotlinx.coroutines.launch
import org.titube.core.MusicAlbum
import org.titube.core.MusicArtist
import org.titube.core.MusicCatalog
import org.titube.core.MusicHomeFeed
import org.titube.core.MusicLibraryStore
import org.titube.core.MusicMood
import org.titube.core.MusicPlaylist
import org.titube.core.MusicSearchFilter
import org.titube.core.MusicSearchResult
import org.titube.core.MusicTrack
import org.titube.core.OfflineLibrary
import org.titube.core.OfflineQuality
import org.titube.core.PlaybackSettingsStore
import org.titube.core.PlayerControlling
import org.titube.core.VideoSummary
import org.titube.designsystem.EmptyStateView
import org.titube.designsystem.LocalTiTubeColors
import org.titube.designsystem.MusicArtwork
import org.titube.designsystem.MusicTrackRow
import org.titube.designsystem.R
import org.titube.designsystem.TiTubeRadius

enum class MusicTabSection { LIBRARY, DISCOVER }

private sealed interface MusicSubDestination {
    data object Search : MusicSubDestination
    data object Liked : MusicSubDestination
    data object Recent : MusicSubDestination
    data object Downloads : MusicSubDestination
    data class Playlist(val playlist: MusicPlaylist) : MusicSubDestination
    data class Artist(val artist: MusicArtist) : MusicSubDestination
    data class Album(val album: MusicAlbum) : MusicSubDestination
}

@Composable
fun MusicRootScreen(
    catalog: MusicCatalog,
    musicLibrary: MusicLibraryStore,
    player: PlayerControlling,
    settingsStore: PlaybackSettingsStore,
    offline: OfflineLibrary?,
    hasTvReceiver: Boolean,
    bottomPadding: Dp,
    onStreamToTv: (List<VideoSummary>) -> Unit,
    onAddTrackToPlaylist: (MusicTrack) -> Unit,
) {
    val colors = LocalTiTubeColors.current
    val scope = rememberCoroutineScope()
    val playerState by player.state.collectAsState()
    val likedTracks by musicLibrary.likedTracks.collectAsState()
    val recentTracks by musicLibrary.musicHistory.collectAsState()
    val localPlaylists by musicLibrary.playlists.collectAsState()
    val offlineState = offline?.state?.collectAsState()?.value

    var section by remember { mutableStateOf(MusicTabSection.LIBRARY) }
    var subDestination by remember { mutableStateOf<MusicSubDestination?>(null) }
    var showNewPlaylistDialog by remember { mutableStateOf(false) }
    var newPlaylistName by remember { mutableStateOf("") }

    when (val dest = subDestination) {
        is MusicSubDestination.Search -> {
            MusicSearchScreen(
                catalog = catalog,
                settingsStore = settingsStore,
                player = player,
                offline = offline,
                bottomPadding = bottomPadding,
                onBack = { subDestination = null },
                onOpenPlaylist = { subDestination = MusicSubDestination.Playlist(it) },
                onOpenArtist = { subDestination = MusicSubDestination.Artist(it) },
                onOpenAlbum = { subDestination = MusicSubDestination.Album(it) },
                onAddTrackToPlaylist = onAddTrackToPlaylist,
            )
            return
        }
        is MusicSubDestination.Liked -> {
            MusicTrackListSubScreen(
                title = stringResource(R.string.music_liked_songs),
                tracks = likedTracks,
                playingTrackId = playerState.currentTrack?.id,
                offline = offline,
                bottomPadding = bottomPadding,
                onBack = { subDestination = null },
                onPlay = { t -> player.playMusic(t, likedTracks, startExpanded = false) },
                onShuffle = {
                    val shuffled = likedTracks.shuffled()
                    if (shuffled.isNotEmpty()) player.playMusic(shuffled.first(), shuffled, startExpanded = true)
                },
                onEnqueueNext = player::enqueueNext,
                onAppendQueue = player::appendToQueue,
                onAddToPlaylist = onAddTrackToPlaylist,
            )
            return
        }
        is MusicSubDestination.Recent -> {
            MusicTrackListSubScreen(
                title = stringResource(R.string.music_recent_plays),
                tracks = recentTracks,
                playingTrackId = playerState.currentTrack?.id,
                offline = offline,
                bottomPadding = bottomPadding,
                onBack = { subDestination = null },
                onPlay = { t -> player.playMusic(t, recentTracks, startExpanded = false) },
                onShuffle = {
                    val shuffled = recentTracks.shuffled()
                    if (shuffled.isNotEmpty()) player.playMusic(shuffled.first(), shuffled, startExpanded = true)
                },
                onEnqueueNext = player::enqueueNext,
                onAppendQueue = player::appendToQueue,
                onAddToPlaylist = onAddTrackToPlaylist,
            )
            return
        }
        is MusicSubDestination.Downloads -> {
            val audioDownloads = offlineState?.savedVideos.orEmpty()
                .filter { it.quality.isAudioOnly }
                .map { MusicTrack.fromVideo(it.video) }
            MusicTrackListSubScreen(
                title = stringResource(R.string.music_downloads),
                tracks = audioDownloads,
                playingTrackId = playerState.currentTrack?.id,
                offline = offline,
                bottomPadding = bottomPadding,
                onBack = { subDestination = null },
                onPlay = { t ->
                    val idx = audioDownloads.indexOfFirst { it.id == t.id }.coerceAtLeast(0)
                    val ordered = audioDownloads.drop(idx) + audioDownloads.take(idx)
                    player.playDownloadedMusic(ordered, shuffled = false)
                },
                onShuffle = { player.playDownloadedMusic(audioDownloads, shuffled = true) },
                onEnqueueNext = player::enqueueNext,
                onAppendQueue = player::appendToQueue,
                onAddToPlaylist = onAddTrackToPlaylist,
            )
            return
        }
        is MusicSubDestination.Playlist -> {
            val liveLocal = localPlaylists.firstOrNull { it.id == dest.playlist.id }
            MusicPlaylistDetailScreen(
                playlist = liveLocal ?: dest.playlist,
                catalog = catalog,
                musicLibrary = musicLibrary,
                player = player,
                offline = offline,
                hasTvReceiver = hasTvReceiver,
                bottomPadding = bottomPadding,
                onBack = { subDestination = null },
                onStreamToTv = onStreamToTv,
                onAddToPlaylist = onAddTrackToPlaylist,
            )
            return
        }
        is MusicSubDestination.Artist -> {
            MusicArtistDetailScreen(
                artist = dest.artist,
                catalog = catalog,
                player = player,
                offline = offline,
                bottomPadding = bottomPadding,
                onBack = { subDestination = null },
                onOpenAlbum = { subDestination = MusicSubDestination.Album(it) },
                onAddToPlaylist = onAddTrackToPlaylist,
            )
            return
        }
        is MusicSubDestination.Album -> {
            MusicAlbumDetailScreen(
                album = dest.album,
                catalog = catalog,
                player = player,
                offline = offline,
                bottomPadding = bottomPadding,
                onBack = { subDestination = null },
                onAddToPlaylist = onAddTrackToPlaylist,
            )
            return
        }
        null -> Unit
    }

    Column(modifier = Modifier.fillMaxSize()) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp, vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            SingleChoiceSegmentedButtonRow(modifier = Modifier.weight(1f)) {
                SegmentedButton(
                    selected = section == MusicTabSection.LIBRARY,
                    onClick = { section = MusicTabSection.LIBRARY },
                    shape = SegmentedButtonDefaults.itemShape(0, 2),
                ) {
                    Text(stringResource(R.string.music_library))
                }
                SegmentedButton(
                    selected = section == MusicTabSection.DISCOVER,
                    onClick = { section = MusicTabSection.DISCOVER },
                    shape = SegmentedButtonDefaults.itemShape(1, 2),
                ) {
                    Text(stringResource(R.string.music_discover))
                }
            }
            Spacer(Modifier.width(8.dp))
            IconButton(onClick = { subDestination = MusicSubDestination.Search }) {
                Icon(Icons.Filled.Search, contentDescription = stringResource(R.string.nav_search))
            }
        }

        if (section == MusicTabSection.LIBRARY) {
            val audioDownloadsCount = offlineState?.savedVideos.orEmpty().count { it.quality.isAudioOnly }
            LazyColumn(
                contentPadding = PaddingValues(start = 16.dp, end = 16.dp, bottom = bottomPadding + 16.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                item(key = "library_shortcuts") {
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        MusicShortcutRow(
                            icon = Icons.Filled.Favorite,
                            tint = Color(0xFFFF4D6D),
                            title = stringResource(R.string.music_liked_songs),
                            count = likedTracks.size,
                            onClick = { subDestination = MusicSubDestination.Liked },
                        )
                        MusicShortcutRow(
                            icon = Icons.Filled.History,
                            tint = colors.accent,
                            title = stringResource(R.string.music_recent_plays),
                            count = recentTracks.size,
                            onClick = { subDestination = MusicSubDestination.Recent },
                        )
                        if (offline != null) {
                            MusicShortcutRow(
                                icon = Icons.Filled.Download,
                                tint = Color(0xFF4C9AFF),
                                title = stringResource(R.string.music_downloads),
                                count = audioDownloadsCount,
                                onClick = { subDestination = MusicSubDestination.Downloads },
                            )
                        }
                    }
                }

                item(key = "playlists_header") {
                    Row(
                        modifier = Modifier.fillMaxWidth().padding(top = 8.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(
                            text = stringResource(R.string.music_playlists),
                            style = MaterialTheme.typography.titleMedium,
                            modifier = Modifier.weight(1f),
                        )
                        TextButton(onClick = { newPlaylistName = ""; showNewPlaylistDialog = true }) {
                            Icon(Icons.Filled.Add, contentDescription = null, modifier = Modifier.size(18.dp))
                            Spacer(Modifier.width(4.dp))
                            Text(stringResource(R.string.music_new_playlist))
                        }
                    }
                }

                if (localPlaylists.isEmpty()) {
                    item(key = "no_playlists") {
                        Text(
                            text = stringResource(R.string.music_new_playlist),
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }
                } else {
                    items(localPlaylists, key = { it.id }) { pl ->
                        Surface(
                            shape = RoundedCornerShape(TiTubeRadius.card),
                            color = colors.surface,
                            modifier = Modifier.fillMaxWidth().clickable { subDestination = MusicSubDestination.Playlist(pl) },
                        ) {
                            Row(
                                modifier = Modifier.padding(12.dp),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                MusicArtwork(artworkUrl = pl.effectiveArtworkUrl, size = 50.dp)
                                Spacer(Modifier.width(12.dp))
                                Column(modifier = Modifier.weight(1f)) {
                                    Text(pl.title, style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                    Text("${pl.tracks.size} tracks", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                                }
                                IconButton(onClick = { scope.launch { musicLibrary.deletePlaylist(pl.id) } }) {
                                    Icon(Icons.Filled.Delete, contentDescription = stringResource(R.string.action_delete))
                                }
                            }
                        }
                    }
                }
            }
        } else {
            MusicDiscoverSection(
                catalog = catalog,
                player = player,
                offline = offline,
                bottomPadding = bottomPadding,
                onOpenPlaylist = { subDestination = MusicSubDestination.Playlist(it) },
                onOpenArtist = { subDestination = MusicSubDestination.Artist(it) },
                onAddToPlaylist = onAddTrackToPlaylist,
            )
        }
    }

    if (showNewPlaylistDialog) {
        AlertDialog(
            onDismissRequest = { showNewPlaylistDialog = false },
            title = { Text(stringResource(R.string.music_new_playlist)) },
            text = {
                OutlinedTextField(
                    value = newPlaylistName,
                    onValueChange = { newPlaylistName = it },
                    placeholder = { Text(stringResource(R.string.music_playlist_name_hint)) },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth(),
                )
            },
            confirmButton = {
                TextButton(onClick = {
                    val title = newPlaylistName
                    showNewPlaylistDialog = false
                    scope.launch { musicLibrary.createPlaylist(title) }
                }) {
                    Text(stringResource(R.string.action_save))
                }
            },
            dismissButton = {
                TextButton(onClick = { showNewPlaylistDialog = false }) {
                    Text(stringResource(R.string.action_cancel))
                }
            },
        )
    }
}

@Composable
private fun MusicShortcutRow(
    icon: ImageVector,
    tint: Color,
    title: String,
    count: Int,
    onClick: () -> Unit,
) {
    val colors = LocalTiTubeColors.current
    Surface(
        shape = RoundedCornerShape(TiTubeRadius.card),
        color = colors.surface,
        modifier = Modifier.fillMaxWidth().clickable(onClick = onClick),
    ) {
        Row(
            modifier = Modifier.padding(14.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Icon(icon, contentDescription = null, tint = tint, modifier = Modifier.size(24.dp))
            Spacer(Modifier.width(14.dp))
            Text(title, style = MaterialTheme.typography.titleSmall, modifier = Modifier.weight(1f))
            Text("$count", style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

@Composable
private fun MusicDiscoverSection(
    catalog: MusicCatalog,
    player: PlayerControlling,
    offline: OfflineLibrary?,
    bottomPadding: Dp,
    onOpenPlaylist: (MusicPlaylist) -> Unit,
    onOpenArtist: (MusicArtist) -> Unit,
    onAddToPlaylist: (MusicTrack) -> Unit,
) {
    val colors = LocalTiTubeColors.current
    val playerState by player.state.collectAsState()
    var selectedMood by remember { mutableStateOf(MusicMood.ALL) }
    var feed by remember { mutableStateOf(MusicHomeFeed()) }
    var isLoading by remember { mutableStateOf(true) }

    LaunchedEffect(selectedMood.id) {
        isLoading = true
        runCatching { catalog.homeFeed(selectedMood) }
            .onSuccess { feed = it }
        isLoading = false
    }

    LazyColumn(
        contentPadding = PaddingValues(bottom = bottomPadding + 16.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        item(key = "moods") {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .horizontalScroll(rememberScrollState())
                    .padding(horizontal = 16.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                for (mood in feed.moods) {
                    FilterChip(
                        selected = mood.id == selectedMood.id,
                        onClick = { selectedMood = mood },
                        label = { Text(mood.title) },
                    )
                }
            }
        }

        if (isLoading && feed.quickPicks.isEmpty()) {
            item(key = "loading") {
                Box(Modifier.fillMaxWidth().padding(40.dp), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator(color = colors.accent)
                }
            }
        } else {
            if (feed.quickPicks.isNotEmpty()) {
                item(key = "qp_header") {
                    Text(
                        text = stringResource(R.string.music_quick_picks),
                        style = MaterialTheme.typography.titleMedium,
                        modifier = Modifier.padding(horizontal = 16.dp),
                    )
                }
                items(feed.quickPicks.take(15), key = { "qp_${it.id}" }) { track ->
                    MusicTrackRow(
                        track = track,
                        isPlaying = playerState.currentTrack?.id == track.id,
                        onClick = { player.playMusic(track, feed.quickPicks, startExpanded = false) },
                        trailing = {
                            MusicTrackOverflow(
                                track = track,
                                offline = offline,
                                onPlayNext = { player.enqueueNext(track) },
                                onAddQueue = { player.appendToQueue(track) },
                                onAddToPlaylist = { onAddToPlaylist(track) },
                            )
                        },
                    )
                }
            }

            if (feed.featuredPlaylists.isNotEmpty()) {
                item(key = "pl_header") {
                    Text(
                        text = stringResource(R.string.music_featured_playlists),
                        style = MaterialTheme.typography.titleMedium,
                        modifier = Modifier.padding(horizontal = 16.dp),
                    )
                }
                item(key = "pl_row") {
                    LazyRow(
                        contentPadding = PaddingValues(horizontal = 16.dp),
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        items(feed.featuredPlaylists, key = { it.id }) { pl ->
                            Column(
                                modifier = Modifier.width(140.dp).clickable { onOpenPlaylist(pl) },
                            ) {
                                MusicArtwork(artworkUrl = pl.effectiveArtworkUrl, size = 140.dp, cornerRadius = 14.dp)
                                Spacer(Modifier.height(6.dp))
                                Text(pl.title, style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                pl.subtitle?.let {
                                    Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                }
                            }
                        }
                    }
                }
            }

            if (feed.featuredArtists.isNotEmpty()) {
                item(key = "ar_header") {
                    Text(
                        text = stringResource(R.string.music_featured_artists),
                        style = MaterialTheme.typography.titleMedium,
                        modifier = Modifier.padding(horizontal = 16.dp),
                    )
                }
                item(key = "ar_row") {
                    LazyRow(
                        contentPadding = PaddingValues(horizontal = 16.dp),
                        horizontalArrangement = Arrangement.spacedBy(14.dp),
                    ) {
                        items(feed.featuredArtists, key = { it.id }) { artist ->
                            Column(
                                horizontalAlignment = Alignment.CenterHorizontally,
                                modifier = Modifier.width(104.dp).clickable { onOpenArtist(artist) },
                            ) {
                                if (!artist.avatarUrl.isNullOrEmpty()) {
                                    AsyncImage(
                                        model = artist.avatarUrl,
                                        contentDescription = artist.name,
                                        contentScale = ContentScale.Crop,
                                        modifier = Modifier.size(92.dp).clip(CircleShape),
                                    )
                                } else {
                                    MusicArtwork(artworkUrl = null, size = 92.dp, cornerRadius = 46.dp)
                                }
                                Spacer(Modifier.height(6.dp))
                                Text(artist.name, style = MaterialTheme.typography.labelMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            }
                        }
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun MusicSearchScreen(
    catalog: MusicCatalog,
    settingsStore: PlaybackSettingsStore,
    player: PlayerControlling,
    offline: OfflineLibrary?,
    bottomPadding: Dp,
    onBack: () -> Unit,
    onOpenPlaylist: (MusicPlaylist) -> Unit,
    onOpenArtist: (MusicArtist) -> Unit,
    onOpenAlbum: (MusicAlbum) -> Unit,
    onAddTrackToPlaylist: (MusicTrack) -> Unit,
) {
    val colors = LocalTiTubeColors.current
    val scope = rememberCoroutineScope()
    val settings by settingsStore.settings.collectAsState()

    var query by remember { mutableStateOf("") }
    var filter by remember { mutableStateOf(MusicSearchFilter.ALL) }
    var results by remember { mutableStateOf<List<MusicSearchResult>>(emptyList()) }
    var isLoading by remember { mutableStateOf(false) }

    fun runSearch(q: String, f: MusicSearchFilter) {
        val trimmed = q.trim()
        if (trimmed.isEmpty()) return
        scope.launch {
            isLoading = true
            settingsStore.recordMusicSearch(trimmed)
            results = runCatching { catalog.search(trimmed, f, null).items }.getOrDefault(emptyList())
            isLoading = false
        }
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
                    placeholder = { Text(stringResource(R.string.music_search_placeholder)) },
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
                    keyboardActions = KeyboardActions(onSearch = { runSearch(query, filter) }),
                    trailingIcon = {
                        if (query.isNotEmpty()) {
                            IconButton(onClick = { query = ""; results = emptyList() }) {
                                Icon(Icons.Filled.Close, contentDescription = null)
                            }
                        }
                    },
                    modifier = Modifier.fillMaxWidth().padding(vertical = 4.dp),
                )
            },
        )

        Row(
            modifier = Modifier
                .fillMaxWidth()
                .horizontalScroll(rememberScrollState())
                .padding(horizontal = 16.dp, vertical = 4.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            for (f in MusicSearchFilter.entries) {
                FilterChip(
                    selected = filter == f,
                    onClick = {
                        filter = f
                        if (query.isNotBlank()) runSearch(query, f)
                    },
                    label = {
                        Text(
                            stringResource(
                                when (f) {
                                    MusicSearchFilter.ALL -> R.string.music_filter_all
                                    MusicSearchFilter.SONGS -> R.string.music_filter_songs
                                    MusicSearchFilter.ALBUMS -> R.string.music_filter_albums
                                    MusicSearchFilter.ARTISTS -> R.string.music_filter_artists
                                    MusicSearchFilter.PLAYLISTS -> R.string.music_filter_playlists
                                }
                            )
                        )
                    },
                )
            }
        }

        if (isLoading) {
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                CircularProgressIndicator(color = colors.accent)
            }
        } else if (results.isEmpty() && settings.recentMusicSearches.isNotEmpty() && query.isEmpty()) {
            LazyColumn(contentPadding = PaddingValues(start = 16.dp, end = 16.dp, bottom = bottomPadding + 16.dp)) {
                items(settings.recentMusicSearches, key = { it }) { recent ->
                    Row(
                        modifier = Modifier.fillMaxWidth().clickable { query = recent; runSearch(recent, filter) }.padding(vertical = 10.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Icon(Icons.Filled.History, contentDescription = null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
                        Spacer(Modifier.width(12.dp))
                        Text(recent, modifier = Modifier.weight(1f))
                    }
                }
            }
        } else {
            val tracksOnly = results.mapNotNull { (it as? MusicSearchResult.Track)?.track }
            LazyColumn(contentPadding = PaddingValues(bottom = bottomPadding + 16.dp)) {
                items(results, key = { it.id }) { res ->
                    when (res) {
                        is MusicSearchResult.Track -> MusicTrackRow(
                            track = res.track,
                            onClick = { player.playMusic(res.track, tracksOnly, startExpanded = false) },
                            trailing = {
                                MusicTrackOverflow(
                                    track = res.track,
                                    offline = offline,
                                    onPlayNext = { player.enqueueNext(res.track) },
                                    onAddQueue = { player.appendToQueue(res.track) },
                                    onAddToPlaylist = { onAddTrackToPlaylist(res.track) },
                                )
                            },
                        )
                        is MusicSearchResult.Album -> Row(
                            modifier = Modifier.fillMaxWidth().clickable { onOpenAlbum(res.album) }.padding(horizontal = 16.dp, vertical = 10.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            MusicArtwork(artworkUrl = res.album.artworkUrl, size = 50.dp)
                            Spacer(Modifier.width(12.dp))
                            Column {
                                Text(res.album.title, style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                Text(res.album.artist, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                            }
                        }
                        is MusicSearchResult.Artist -> Row(
                            modifier = Modifier.fillMaxWidth().clickable { onOpenArtist(res.artist) }.padding(horizontal = 16.dp, vertical = 10.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            MusicArtwork(artworkUrl = res.artist.avatarUrl, size = 50.dp, cornerRadius = 25.dp)
                            Spacer(Modifier.width(12.dp))
                            Text(res.artist.name, style = MaterialTheme.typography.titleSmall)
                        }
                        is MusicSearchResult.Playlist -> Row(
                            modifier = Modifier.fillMaxWidth().clickable { onOpenPlaylist(res.playlist) }.padding(horizontal = 16.dp, vertical = 10.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            MusicArtwork(artworkUrl = res.playlist.effectiveArtworkUrl, size = 50.dp)
                            Spacer(Modifier.width(12.dp))
                            Column {
                                Text(res.playlist.title, style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                res.playlist.subtitle?.let {
                                    Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun MusicTrackListSubScreen(
    title: String,
    tracks: List<MusicTrack>,
    playingTrackId: String?,
    offline: OfflineLibrary?,
    bottomPadding: Dp,
    onBack: () -> Unit,
    onPlay: (MusicTrack) -> Unit,
    onShuffle: () -> Unit,
    onEnqueueNext: (MusicTrack) -> Unit,
    onAppendQueue: (MusicTrack) -> Unit,
    onAddToPlaylist: (MusicTrack) -> Unit,
) {
    val colors = LocalTiTubeColors.current
    Column(modifier = Modifier.fillMaxSize()) {
        TopAppBar(
            colors = TopAppBarDefaults.topAppBarColors(containerColor = colors.canvas),
            navigationIcon = {
                IconButton(onClick = onBack) {
                    Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = stringResource(R.string.action_back))
                }
            },
            title = { Text(title) },
            actions = {
                if (tracks.isNotEmpty()) {
                    IconButton(onClick = onShuffle) {
                        Icon(Icons.Filled.Shuffle, contentDescription = stringResource(R.string.action_shuffle))
                    }
                }
            },
        )
        if (tracks.isEmpty()) {
            EmptyStateView(
                icon = Icons.Filled.MusicNote,
                title = title,
                description = "",
            )
        } else {
            LazyColumn(contentPadding = PaddingValues(bottom = bottomPadding + 16.dp)) {
                itemsIndexed(tracks, key = { idx, t -> "${idx}_${t.id}" }) { _, track ->
                    MusicTrackRow(
                        track = track,
                        isPlaying = track.id == playingTrackId,
                        onClick = { onPlay(track) },
                        trailing = {
                            MusicTrackOverflow(
                                track = track,
                                offline = offline,
                                onPlayNext = { onEnqueueNext(track) },
                                onAddQueue = { onAppendQueue(track) },
                                onAddToPlaylist = { onAddToPlaylist(track) },
                            )
                        },
                    )
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun MusicPlaylistDetailScreen(
    playlist: MusicPlaylist,
    catalog: MusicCatalog,
    musicLibrary: MusicLibraryStore,
    player: PlayerControlling,
    offline: OfflineLibrary?,
    hasTvReceiver: Boolean,
    bottomPadding: Dp,
    onBack: () -> Unit,
    onStreamToTv: (List<VideoSummary>) -> Unit,
    onAddToPlaylist: (MusicTrack) -> Unit,
) {
    val colors = LocalTiTubeColors.current
    val scope = rememberCoroutineScope()
    var loaded by remember(playlist.id, playlist.tracks.size) { mutableStateOf(playlist) }
    var isLoading by remember(playlist.id) { mutableStateOf(!playlist.isLocal && playlist.tracks.isEmpty()) }

    LaunchedEffect(playlist.id) {
        if (!playlist.isLocal && playlist.tracks.isEmpty()) {
            isLoading = true
            runCatching { catalog.playlist(playlist.id) }.onSuccess { loaded = it }
            isLoading = false
        }
    }

    Column(modifier = Modifier.fillMaxSize()) {
        TopAppBar(
            colors = TopAppBarDefaults.topAppBarColors(containerColor = colors.canvas),
            navigationIcon = {
                IconButton(onClick = onBack) {
                    Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = stringResource(R.string.action_back))
                }
            },
            title = { Text(loaded.title, maxLines = 1, overflow = TextOverflow.Ellipsis) },
        )

        if (isLoading) {
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                CircularProgressIndicator(color = colors.accent)
            }
        } else {
            LazyColumn(contentPadding = PaddingValues(bottom = bottomPadding + 16.dp)) {
                item(key = "pl_actions") {
                    Row(
                        modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 10.dp),
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        Button(
                            enabled = loaded.tracks.isNotEmpty(),
                            onClick = { player.playMusic(loaded.tracks.first(), loaded.tracks, startExpanded = true) },
                            modifier = Modifier.weight(1f),
                        ) {
                            Icon(Icons.Filled.PlayArrow, contentDescription = null)
                            Spacer(Modifier.width(6.dp))
                            Text(stringResource(R.string.action_play))
                        }
                        OutlinedButton(
                            enabled = loaded.tracks.isNotEmpty(),
                            onClick = {
                                val shuffled = loaded.tracks.shuffled()
                                player.playMusic(shuffled.first(), shuffled, startExpanded = true)
                            },
                            modifier = Modifier.weight(1f),
                        ) {
                            Icon(Icons.Filled.Shuffle, contentDescription = null)
                            Spacer(Modifier.width(6.dp))
                            Text(stringResource(R.string.action_shuffle))
                        }
                    }
                    if (hasTvReceiver && loaded.tracks.isNotEmpty()) {
                        OutlinedButton(
                            onClick = { onStreamToTv(loaded.tracks.map { it.toVideoSummary() }) },
                            modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp),
                        ) {
                            Text(stringResource(R.string.action_stream_to_tv))
                        }
                    }
                }
                itemsIndexed(loaded.tracks, key = { idx, t -> "${idx}_${t.id}" }) { _, track ->
                    MusicTrackRow(
                        track = track,
                        onClick = { player.playMusic(track, loaded.tracks, startExpanded = false) },
                        trailing = {
                            if (loaded.isLocal) {
                                IconButton(onClick = { scope.launch { musicLibrary.removeTrack(track.id, loaded.id) } }) {
                                    Icon(Icons.Filled.Delete, contentDescription = stringResource(R.string.action_delete))
                                }
                            } else {
                                MusicTrackOverflow(
                                    track = track,
                                    offline = offline,
                                    onPlayNext = { player.enqueueNext(track) },
                                    onAddQueue = { player.appendToQueue(track) },
                                    onAddToPlaylist = { onAddToPlaylist(track) },
                                )
                            }
                        },
                    )
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun MusicArtistDetailScreen(
    artist: MusicArtist,
    catalog: MusicCatalog,
    player: PlayerControlling,
    offline: OfflineLibrary?,
    bottomPadding: Dp,
    onBack: () -> Unit,
    onOpenAlbum: (MusicAlbum) -> Unit,
    onAddToPlaylist: (MusicTrack) -> Unit,
) {
    val colors = LocalTiTubeColors.current
    var loaded by remember(artist.id) { mutableStateOf(artist) }
    var isLoading by remember(artist.id) { mutableStateOf(true) }

    LaunchedEffect(artist.id) {
        isLoading = true
        runCatching { catalog.artist(artist.id) }.onSuccess { loaded = it }
        isLoading = false
    }

    Column(modifier = Modifier.fillMaxSize()) {
        TopAppBar(
            colors = TopAppBarDefaults.topAppBarColors(containerColor = colors.canvas),
            navigationIcon = {
                IconButton(onClick = onBack) {
                    Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = stringResource(R.string.action_back))
                }
            },
            title = { Text(loaded.name, maxLines = 1, overflow = TextOverflow.Ellipsis) },
        )
        if (isLoading && loaded.topTracks.isEmpty()) {
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                CircularProgressIndicator(color = colors.accent)
            }
        } else {
            LazyColumn(contentPadding = PaddingValues(bottom = bottomPadding + 16.dp)) {
                items(loaded.topTracks, key = { it.id }) { track ->
                    MusicTrackRow(
                        track = track,
                        onClick = { player.playMusic(track, loaded.topTracks, startExpanded = false) },
                        trailing = {
                            MusicTrackOverflow(
                                track = track,
                                offline = offline,
                                onPlayNext = { player.enqueueNext(track) },
                                onAddQueue = { player.appendToQueue(track) },
                                onAddToPlaylist = { onAddToPlaylist(track) },
                            )
                        },
                    )
                }
                if (loaded.albums.isNotEmpty()) {
                    item(key = "albums_row") {
                        Spacer(Modifier.height(14.dp))
                        LazyRow(contentPadding = PaddingValues(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                            items(loaded.albums, key = { it.id }) { alb ->
                                Column(modifier = Modifier.width(136.dp).clickable { onOpenAlbum(alb) }) {
                                    MusicArtwork(artworkUrl = alb.artworkUrl, size = 136.dp, cornerRadius = 12.dp)
                                    Spacer(Modifier.height(6.dp))
                                    Text(alb.title, style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun MusicAlbumDetailScreen(
    album: MusicAlbum,
    catalog: MusicCatalog,
    player: PlayerControlling,
    offline: OfflineLibrary?,
    bottomPadding: Dp,
    onBack: () -> Unit,
    onAddToPlaylist: (MusicTrack) -> Unit,
) {
    val colors = LocalTiTubeColors.current
    var loaded by remember(album.id) { mutableStateOf(album) }
    var isLoading by remember(album.id) { mutableStateOf(true) }

    LaunchedEffect(album.id) {
        isLoading = true
        runCatching { catalog.album(album.id) }.onSuccess { loaded = it }
        isLoading = false
    }

    Column(modifier = Modifier.fillMaxSize()) {
        TopAppBar(
            colors = TopAppBarDefaults.topAppBarColors(containerColor = colors.canvas),
            navigationIcon = {
                IconButton(onClick = onBack) {
                    Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = stringResource(R.string.action_back))
                }
            },
            title = { Text(loaded.title, maxLines = 1, overflow = TextOverflow.Ellipsis) },
        )
        if (isLoading && loaded.tracks.isEmpty()) {
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                CircularProgressIndicator(color = colors.accent)
            }
        } else {
            LazyColumn(contentPadding = PaddingValues(bottom = bottomPadding + 16.dp)) {
                itemsIndexed(loaded.tracks, key = { idx, t -> "${idx}_${t.id}" }) { _, track ->
                    MusicTrackRow(
                        track = track,
                        onClick = { player.playMusic(track, loaded.tracks, startExpanded = false) },
                        trailing = {
                            MusicTrackOverflow(
                                track = track,
                                offline = offline,
                                onPlayNext = { player.enqueueNext(track) },
                                onAddQueue = { player.appendToQueue(track) },
                                onAddToPlaylist = { onAddToPlaylist(track) },
                            )
                        },
                    )
                }
            }
        }
    }
}

@Composable
private fun MusicTrackOverflow(
    track: MusicTrack,
    offline: OfflineLibrary?,
    onPlayNext: () -> Unit,
    onAddQueue: () -> Unit,
    onAddToPlaylist: () -> Unit,
) {
    var expanded by remember { mutableStateOf(false) }
    Box {
        IconButton(onClick = { expanded = true }) {
            Icon(Icons.Filled.MoreVert, contentDescription = null)
        }
        DropdownMenu(expanded = expanded, onDismissRequest = { expanded = false }) {
            DropdownMenuItem(
                text = { Text(stringResource(R.string.music_play_next)) },
                onClick = { expanded = false; onPlayNext() },
            )
            DropdownMenuItem(
                text = { Text(stringResource(R.string.music_add_to_queue)) },
                onClick = { expanded = false; onAddQueue() },
            )
            DropdownMenuItem(
                text = { Text(stringResource(R.string.music_add_to_playlist)) },
                onClick = { expanded = false; onAddToPlaylist() },
            )
            if (offline != null) {
                DropdownMenuItem(
                    text = { Text(stringResource(R.string.action_download_audio)) },
                    onClick = {
                        expanded = false
                        offline.enqueue(track.toVideoSummary(), OfflineQuality.AUDIO_ONLY)
                    },
                )
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun AddToMusicPlaylistSheet(
    track: MusicTrack,
    musicLibrary: MusicLibraryStore,
    onDismiss: () -> Unit,
) {
    val colors = LocalTiTubeColors.current
    val scope = rememberCoroutineScope()
    val playlists by musicLibrary.playlists.collectAsState()
    var newTitle by remember { mutableStateOf("") }

    ModalBottomSheet(onDismissRequest = onDismiss, containerColor = colors.surface) {
        Column(modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp)) {
            Text(stringResource(R.string.music_add_to_playlist), style = MaterialTheme.typography.titleMedium)
            Spacer(Modifier.height(10.dp))
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedTextField(
                    value = newTitle,
                    onValueChange = { newTitle = it },
                    placeholder = { Text(stringResource(R.string.music_playlist_name_hint)) },
                    singleLine = true,
                    modifier = Modifier.weight(1f),
                )
                Button(onClick = {
                    val title = newTitle
                    scope.launch {
                        musicLibrary.createPlaylist(title, listOf(track))
                        onDismiss()
                    }
                }) {
                    Text(stringResource(R.string.action_add))
                }
            }
            Spacer(Modifier.height(12.dp))
            for (pl in playlists) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clickable {
                            scope.launch {
                                musicLibrary.addTrack(track, pl.id)
                                onDismiss()
                            }
                        }
                        .padding(vertical = 10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Icon(Icons.AutoMirrored.Filled.PlaylistPlay, contentDescription = null, tint = colors.accent)
                    Spacer(Modifier.width(12.dp))
                    Text(pl.title, style = MaterialTheme.typography.titleSmall, modifier = Modifier.weight(1f))
                    Text("${pl.tracks.size}", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
            Spacer(Modifier.height(24.dp))
        }
    }
}
