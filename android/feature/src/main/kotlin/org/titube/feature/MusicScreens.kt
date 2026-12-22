package org.titube.feature

import androidx.compose.foundation.clickable
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.ui.semantics.clearAndSetSemantics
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
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.platform.LocalFocusManager
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import org.titube.core.PlaybackSettingsStore
import org.titube.core.PlayerControlling
import org.titube.core.VideoSummary
import org.titube.designsystem.EmptyStateView
import org.titube.designsystem.LocalTiTubeColors
import org.titube.designsystem.MusicArtwork
import org.titube.designsystem.MusicTrackRow
import org.titube.designsystem.R
import org.titube.designsystem.TiTubeRadius

internal enum class MusicTabSection { DISCOVER, LIBRARY }

class MusicNavigation {
    val searching get() = destination is MusicSubDestination.Search
    internal var section by mutableStateOf(MusicTabSection.DISCOVER)
    internal val stack = mutableStateListOf<MusicSubDestination>()
    internal val libraryList = LazyListState()
    internal val discoverList = LazyListState()
    internal var mood by mutableStateOf(MusicMood.ALL)
    internal var home by mutableStateOf(MusicHomeFeed())
    internal var loadedMood by mutableStateOf<String?>(null)

    internal var destination: MusicSubDestination?
        get() = stack.lastOrNull()
        set(value) {
            if (value == null) back() else stack.add(value)
        }

    fun back() { if (stack.isNotEmpty()) stack.removeAt(stack.lastIndex) }
    fun search() {
        if (destination !is MusicSubDestination.Search) destination = MusicSubDestination.Search()
    }
    fun manage() { destination = MusicSubDestination.Manage }
    fun playlist(item: MusicPlaylist) { destination = MusicSubDestination.Playlist(item) }
    fun artist(track: MusicTrack) {
        destination = track.artistId?.takeIf { it.isNotBlank() }?.let {
            MusicSubDestination.Artist(MusicArtist(it, track.artist))
        } ?: MusicSubDestination.Search(track.artist, MusicSearchFilter.ARTISTS)
    }
    fun album(track: MusicTrack) {
        destination = track.albumId?.takeIf { it.isNotBlank() }?.let {
            MusicSubDestination.Album(MusicAlbum(it, track.album.orEmpty(), track.artist, track.artistId))
        } ?: MusicSubDestination.Search(track.album.orEmpty(), MusicSearchFilter.ALBUMS)
    }
}

internal sealed interface MusicSubDestination {
    class Search(initial: String = "", category: MusicSearchFilter = MusicSearchFilter.ALL) : MusicSubDestination {
        var query by mutableStateOf(initial)
        var filter by mutableStateOf(category)
        var results by mutableStateOf(emptyList<MusicSearchResult>())
        var completed: Pair<String, MusicSearchFilter>? = null
        var focus = initial.isEmpty()
        val list = LazyListState()
    }
    data object Manage : MusicSubDestination
    data object Liked : MusicSubDestination
    data object Recent : MusicSubDestination
    data object Downloads : MusicSubDestination
    data class Playlist(val playlist: MusicPlaylist) : MusicSubDestination
    class Artist(val artist: MusicArtist) : MusicSubDestination {
        var resolved by mutableStateOf<MusicArtist?>(null)
        val list = LazyListState()
    }
    class Album(val album: MusicAlbum) : MusicSubDestination {
        var resolved by mutableStateOf<MusicAlbum?>(null)
        val list = LazyListState()
    }
}

@Composable
fun MusicRootScreen(
    navigation: MusicNavigation,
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
    val playerState by player.state.collectAsState()
    val current = navigation.destination
    androidx.activity.compose.BackHandler(current != null && playerState.presentation != org.titube.core.PlayerPresentation.EXPANDED) {
        navigation.back()
    }
    val search = current as? MusicSubDestination.Search
    Box(Modifier.fillMaxSize()) {
        val shown = if (search != null) navigation.stack.dropLast(1).lastOrNull() else current
        Box(if (search != null) Modifier.clearAndSetSemantics {} else Modifier) {
            MusicPage(shown, navigation, catalog, musicLibrary, player, settingsStore, offline,
                hasTvReceiver, bottomPadding, onStreamToTv, onAddTrackToPlaylist)
        }
        if (current is MusicSubDestination.Search) {
            Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.32f)).clickable { navigation.back() })

            Surface(Modifier.fillMaxSize().padding(top = 18.dp),
                color = colors.canvas, shape = RoundedCornerShape(topStart = 20.dp, topEnd = 20.dp),
                tonalElevation = 8.dp) {
                MusicSearchScreen(
                    session = current,
                    catalog = catalog,
                    settingsStore = settingsStore,
                    player = player,
                    offline = offline,
                    bottomPadding = bottomPadding,
                    onOpenPlaylist = { navigation.destination = MusicSubDestination.Playlist(it) },
                    onOpenArtist = { navigation.destination = MusicSubDestination.Artist(it) },
                    onOpenAlbum = { navigation.destination = MusicSubDestination.Album(it) },
                    onAddTrackToPlaylist = onAddTrackToPlaylist,
                )
            }
        }
    }
}


@Composable
private fun MusicPage(
    current: MusicSubDestination?,
    navigation: MusicNavigation,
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

    val followed by musicLibrary.followedArtists.collectAsState()
    var section by navigation::section
    var deleting by remember { mutableStateOf<MusicPlaylist?>(null) }
    var showNewPlaylistDialog by remember { mutableStateOf(false) }
    var newPlaylistName by remember { mutableStateOf("") }

    when (val dest = current) {
        MusicSubDestination.Manage -> {
            if (offline != null) MusicManager(offline, settingsStore, bottomPadding, navigation::back)
            return
        }
        is MusicSubDestination.Search -> Unit
        is MusicSubDestination.Liked -> {
            MusicTrackListSubScreen(
                title = stringResource(R.string.music_liked_songs),
                tracks = likedTracks,
                playingTrackId = playerState.currentTrack?.id,
                offline = offline,
                bottomPadding = bottomPadding,
                onBack = { navigation.back() },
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
                onBack = { navigation.back() },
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
            if (offline != null) OfflineScreen(offline, player, bottomPadding, navigation::back, navigation::manage,
                { navigation.stack.clear(); section = MusicTabSection.DISCOVER }, onAddTrackToPlaylist)
            return
        }
        is MusicSubDestination.Playlist -> {
            val liveLocal = localPlaylists.firstOrNull { it.id == dest.playlist.id }
            MusicPlaylistDetailScreen(
                playlist = liveLocal ?: dest.playlist,
                onSearch = navigation::search,
                catalog = catalog,
                musicLibrary = musicLibrary,
                player = player,
                offline = offline,
                hasTvReceiver = hasTvReceiver,
                bottomPadding = bottomPadding,
                onBack = { navigation.back() },
                onStreamToTv = onStreamToTv,
                onAddToPlaylist = onAddTrackToPlaylist,
            )
            return
        }
        is MusicSubDestination.Artist -> {
            MusicArtistDetailScreen(
                onRelated = { navigation.destination = MusicSubDestination.Artist(it) },
                entry = dest,
                musicLibrary = musicLibrary,
                catalog = catalog,
                player = player,
                offline = offline,
                bottomPadding = bottomPadding,
                onBack = { navigation.back() },
                onOpenAlbum = { navigation.destination = MusicSubDestination.Album(it) },
                onAddToPlaylist = onAddTrackToPlaylist,
            )
            return
        }
        is MusicSubDestination.Album -> {
            MusicAlbumDetailScreen(
                onRelated = { navigation.destination = MusicSubDestination.Album(it) },
                entry = dest,
                onArtist = { navigation.artist(it) },
                catalog = catalog,
                player = player,
                offline = offline,
                bottomPadding = bottomPadding,
                onBack = { navigation.back() },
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
                MusicTabSection.entries.forEachIndexed { index, tab ->
                    SegmentedButton(
                        selected = section == tab,
                        onClick = { section = tab },
                        shape = SegmentedButtonDefaults.itemShape(index, 2),
                    ) {
                        Text(stringResource(if (tab == MusicTabSection.DISCOVER) R.string.music_discover else R.string.music_my))
                    }
                }
            }
        }

        if (section == MusicTabSection.LIBRARY) {
            LazyColumn(
                state = navigation.libraryList,
                contentPadding = PaddingValues(start = 16.dp, end = 16.dp, bottom = bottomPadding + 16.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                if (offlineState != null) item(key = "offline") {
                    OfflineCard(offlineState.musicDownloads, player) { navigation.destination = MusicSubDestination.Downloads }
                }
                item(key = "library_shortcuts") {
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        MusicShortcutRow(
                            icon = Icons.Filled.Favorite,
                            tint = Color(0xFFFF4D6D),
                            title = stringResource(R.string.music_liked_songs),
                            count = likedTracks.size,
                            onClick = { navigation.destination = MusicSubDestination.Liked },
                        )
                        MusicShortcutRow(
                            icon = Icons.Filled.History,
                            tint = colors.accent,
                            title = stringResource(R.string.music_recent_plays),
                            count = recentTracks.size,
                            onClick = { navigation.destination = MusicSubDestination.Recent },
                        )
                    }
                }

                if (followed.isNotEmpty()) item(key = "following") {
                    Text(stringResource(R.string.music_artists_followed), style = MaterialTheme.typography.titleMedium)
                    LazyRow(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        items(followed, key = { it.id }) { artist ->
                            Column(Modifier.width(104.dp).clickable { navigation.destination = MusicSubDestination.Artist(artist) },
                                horizontalAlignment = Alignment.CenterHorizontally) {
                                MusicArtwork(artist.avatarUrl, 88.dp, 44.dp)
                                Text(artist.name, maxLines = 2, overflow = TextOverflow.Ellipsis)
                            }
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

                if (localPlaylists.isNotEmpty()) {
                    items(localPlaylists, key = { it.id }) { pl ->
                        Surface(
                            shape = RoundedCornerShape(TiTubeRadius.card),
                            color = colors.surface,
                            modifier = Modifier.fillMaxWidth().clickable { navigation.destination = MusicSubDestination.Playlist(pl) },
                        ) {
                            Row(
                                modifier = Modifier.padding(12.dp),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                MusicArtwork(artworkUrl = pl.effectiveArtworkUrl, size = 50.dp)
                                Spacer(Modifier.width(12.dp))
                                Column(modifier = Modifier.weight(1f)) {
                                    Text(pl.title, style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                    Text(trackCount(pl.tracks.size), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                                }
                                IconButton(onClick = { deleting = pl }) {
                                    Icon(Icons.Filled.Delete, contentDescription = stringResource(R.string.action_delete))
                                }
                            }
                        }
                    }
                }
            }
        } else {
            MusicDiscoverSection(
                navigation = navigation,
                recent = recentTracks.firstOrNull(),
                catalog = catalog,
                player = player,
                offline = offline,
                bottomPadding = bottomPadding,
                onOpenPlaylist = { navigation.destination = MusicSubDestination.Playlist(it) },
                onOpenArtist = { navigation.destination = MusicSubDestination.Artist(it) },
                onAddToPlaylist = onAddTrackToPlaylist,
            )
        }
    }

    deleting?.let { playlist ->
        AlertDialog(
            onDismissRequest = { deleting = null },
            title = { Text(stringResource(R.string.action_delete) + " · " + playlist.title) },
            confirmButton = {
                TextButton(onClick = { deleting = null; scope.launch { musicLibrary.deletePlaylist(playlist.id) } }) {
                    Text(stringResource(R.string.action_delete))
                }
            },
            dismissButton = {
                TextButton(onClick = { deleting = null }) { Text(stringResource(R.string.action_cancel)) }
            },
        )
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
                TextButton(enabled = newPlaylistName.isNotBlank(), onClick = {
                    val title = newPlaylistName.trim()
                    showNewPlaylistDialog = false
                    scope.launch { navigation.playlist(musicLibrary.createPlaylist(title)) }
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
    navigation: MusicNavigation,
    recent: MusicTrack?,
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
    var selectedMood by navigation::mood
    var feed by navigation::home
    var isLoading by remember { mutableStateOf(navigation.loadedMood != selectedMood.id) }
    var retry by remember { mutableStateOf(0) }
    var related by remember { mutableStateOf(emptyList<MusicTrack>()) }
    LaunchedEffect(recent?.id) {
        if (recent != null) related = runCatching { catalog.related(recent.id) }.getOrDefault(emptyList())
    }
    LaunchedEffect(selectedMood.id, retry) {
        if (navigation.loadedMood == selectedMood.id && retry == 0) return@LaunchedEffect
        isLoading = true
        val result = runCatching { catalog.homeFeed(selectedMood) }
        ensureActive()
        feed = result.getOrElse { MusicHomeFeed() }
        navigation.loadedMood = selectedMood.id.takeIf { result.isSuccess }
        isLoading = false
    }

    LazyColumn(
        state = navigation.discoverList,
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
            if (feed.quickPicks.isEmpty() && feed.featuredAlbums.isEmpty() &&
                feed.featuredPlaylists.isEmpty() && feed.featuredArtists.isEmpty()) item {
                Column(Modifier.padding(horizontal = 16.dp)) {
                    Text(stringResource(R.string.music_reconnect))
                    Row {
                        TextButton(onClick = { retry++ }) { Text(stringResource(R.string.music_search_retry)) }
                        TextButton(onClick = { navigation.destination = MusicSubDestination.Downloads }) {
                            Text(stringResource(R.string.music_offline))
                        }
                    }
                }
            }
            if (recent != null && selectedMood == MusicMood.ALL) item(key = "recent") {
                Text(stringResource(R.string.music_recent_plays), Modifier.padding(horizontal = 16.dp), style = MaterialTheme.typography.titleMedium)
                MusicTrackRow(recent, { player.playMusic(recent, listOf(recent), false) })
                if (related.isNotEmpty()) {
                    Text(stringResource(R.string.music_similar_to), Modifier.padding(horizontal = 16.dp), style = MaterialTheme.typography.titleMedium)
                    related.take(3).forEach { track ->
                        MusicTrackRow(track, { player.playMusic(track, related, false) }, trailing = {
                            MusicTrackOverflow(track, offline, { player.enqueueNext(track) },
                                { player.appendToQueue(track) }, { onAddToPlaylist(track) })
                        })
                    }
                }
            }
            if (feed.featuredAlbums.isNotEmpty()) item(key = "albums") {
                Text(stringResource(R.string.music_albums_featured), Modifier.padding(horizontal = 16.dp), style = MaterialTheme.typography.titleMedium)
                LazyRow(contentPadding = PaddingValues(16.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    items(feed.featuredAlbums, key = { it.id }) { album ->
                        Column(Modifier.width(128.dp).clickable { navigation.destination = MusicSubDestination.Album(album) }) {
                            MusicArtwork(album.artworkUrl, 128.dp)
                            Text(album.title, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            Text(album.artist, maxLines = 1, style = MaterialTheme.typography.bodySmall)
                        }
                    }
                }
            }
            if (feed.quickPicks.isNotEmpty()) {
                item(key = "qp_header") {
                    Text(
                        text = stringResource(R.string.music_quick_picks),
                        style = MaterialTheme.typography.titleMedium,
                        modifier = Modifier.padding(horizontal = 16.dp),
                    )
                }
                items(feed.quickPicks.take(5), key = { "qp_${it.id}" }) { track ->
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
    session: MusicSubDestination.Search,
    catalog: MusicCatalog,
    settingsStore: PlaybackSettingsStore,
    player: PlayerControlling,
    offline: OfflineLibrary?,
    bottomPadding: Dp,
    onOpenPlaylist: (MusicPlaylist) -> Unit,
    onOpenArtist: (MusicArtist) -> Unit,
    onOpenAlbum: (MusicAlbum) -> Unit,
    onAddTrackToPlaylist: (MusicTrack) -> Unit,
) {
    val colors = LocalTiTubeColors.current
    val scope = rememberCoroutineScope()
    val settings by settingsStore.settings.collectAsState()

    var query by session::query
    var filter by session::filter
    var results by session::results
    var isLoading by remember(session) { mutableStateOf(false) }
    var failed by remember(session) { mutableStateOf(false) }
    var retry by remember(session) { mutableStateOf(0) }
    val requester = remember { FocusRequester() }
    val focus = LocalFocusManager.current
    val downloads = offline?.state?.collectAsState()?.value?.musicDownloads.orEmpty()
    LaunchedEffect(session) {
        if (session.focus) { requester.requestFocus(); session.focus = false }
    }
    LaunchedEffect(session, query.trim(), filter, retry) {
        val request = query.trim() to filter
        if (session.completed == request && retry == 0) return@LaunchedEffect
        if (session.list.firstVisibleItemIndex > 0) session.list.scrollToItem(0)
        session.completed = null
        results = emptyList()
        failed = false
        isLoading = request.first.isNotEmpty()
        if (!isLoading) return@LaunchedEffect
        delay(280)
        val response = runCatching { catalog.search(request.first, request.second, null).items }
        ensureActive()
        failed = response.isFailure
        results = response.getOrDefault(emptyList()).distinctBy { it.id }
        if (!failed) session.completed = request
        isLoading = false
    }
    fun submit(text: String) {
        focus.clearFocus()
        if (text.isNotBlank()) scope.launch { settingsStore.recordMusicSearch(text.trim()) }
    }

    Column(modifier = Modifier.fillMaxSize()) {
        TopAppBar(
            windowInsets = WindowInsets(0, 0, 0, 0),
            colors = TopAppBarDefaults.topAppBarColors(containerColor = colors.canvas),
            title = {
                OutlinedTextField(
                    value = query,
                    leadingIcon = { Icon(Icons.Filled.Search, null) },
                    onValueChange = { query = it },
                    placeholder = { Text(stringResource(R.string.music_search_placeholder)) },
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
                    keyboardActions = KeyboardActions(onSearch = { submit(query) }),
                    trailingIcon = {
                        if (query.isNotEmpty()) {
                            IconButton(onClick = { query = ""; results = emptyList() }) {
                                Icon(Icons.Filled.Close, contentDescription = stringResource(R.string.action_delete))
                            }
                        }
                    },
                    modifier = Modifier.fillMaxWidth().focusRequester(requester).padding(vertical = 4.dp),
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
                        focus.clearFocus()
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
        } else if (results.isEmpty() && query.isNotBlank()) {
            val matches = downloads.filter { it.title.contains(query.trim(), true) || it.artist.contains(query.trim(), true) }
            LazyColumn(contentPadding = PaddingValues(16.dp)) {
                item {
                    Text(stringResource(if (failed) R.string.music_search_error else R.string.music_no_results))
                    if (failed) TextButton(onClick = { retry++ }) { Text(stringResource(R.string.music_search_retry)) }
                    if (matches.isNotEmpty()) Text(stringResource(R.string.music_on_device))
                }
                items(matches, key = { it.id }) { track ->
                    MusicTrackRow(track, { player.startLocal(matches, track) })
                }
            }
        } else if (results.isEmpty() && settings.recentMusicSearches.isNotEmpty() && query.isEmpty()) {
            LazyColumn(contentPadding = PaddingValues(start = 16.dp, end = 16.dp, bottom = bottomPadding + 16.dp)) {
                items(settings.recentMusicSearches, key = { it }) { recent ->
                    Row(
                        modifier = Modifier.fillMaxWidth().clickable { query = recent; submit(recent) }.padding(vertical = 10.dp),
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
            LazyColumn(state = session.list, contentPadding = PaddingValues(bottom = bottomPadding + 16.dp)) {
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
            windowInsets = WindowInsets(0, 0, 0, 0),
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
    onSearch: () -> Unit,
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
    var rename by remember(playlist.id) { mutableStateOf<String?>(null) }
    rename?.let { name ->
        AlertDialog(
            onDismissRequest = { rename = null },
            title = { Text(stringResource(R.string.action_rename)) },
            text = { OutlinedTextField(name, { rename = it }, singleLine = true) },
            confirmButton = {
                TextButton(enabled = name.isNotBlank(), onClick = {
                    rename = null
                    scope.launch { musicLibrary.renamePlaylist(playlist.id, name.trim()) }
                }) { Text(stringResource(R.string.action_save)) }
            },
            dismissButton = { TextButton(onClick = { rename = null }) { Text(stringResource(R.string.action_cancel)) } },
        )
    }
    var removed by remember(playlist.id) { mutableStateOf<Pair<Int, MusicTrack>?>(null) }
    LaunchedEffect(removed) { if (removed != null) { delay(5000); removed = null } }
    var loaded by remember(playlist) { mutableStateOf(playlist) }
    var isLoading by remember(playlist.id) { mutableStateOf(!playlist.isLocal && playlist.tracks.isEmpty()) }

    var failed by remember(playlist.id) { mutableStateOf(false) }
    var retry by remember(playlist.id) { mutableStateOf(0) }
    LaunchedEffect(playlist.id, retry) {
        failed = false
        if (!playlist.isLocal && playlist.tracks.isEmpty()) {
            isLoading = true
            runCatching { catalog.playlist(playlist.id) }.onSuccess { loaded = it }.onFailure { failed = true }
            isLoading = false
        }
    }

    Column(modifier = Modifier.fillMaxSize()) {
        TopAppBar(
            windowInsets = WindowInsets(0, 0, 0, 0),
            colors = TopAppBarDefaults.topAppBarColors(containerColor = colors.canvas),
            navigationIcon = {
                IconButton(onClick = onBack) {
                    Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = stringResource(R.string.action_back))
                }
            },
            title = { Text(loaded.title, maxLines = 1, overflow = TextOverflow.Ellipsis) },
        )

        removed?.let { (index, track) ->
            TextButton(onClick = {
                removed = null
                scope.launch {
                    musicLibrary.addTrack(track, loaded.id)
                    val end = musicLibrary.playlists.value.firstOrNull { it.id == loaded.id }?.tracks?.lastIndex ?: return@launch
                    if (index in 0 until end) musicLibrary.moveTrack(loaded.id, end, index)
                }
            }) { Text(stringResource(R.string.music_undo_removal) + " · " + track.title, maxLines = 1) }
        }
        if (failed) {
            TextButton(onClick = { retry++ }) {
                Text(stringResource(R.string.music_search_error) + " · " + stringResource(R.string.music_search_retry))
            }
        }
        if (isLoading) {
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                CircularProgressIndicator(color = colors.accent)
            }
        } else {
            LazyColumn(contentPadding = PaddingValues(bottom = bottomPadding + 16.dp)) {
                item(key = "pl_actions") {
                    if (loaded.isLocal) {
                        Row {
                            TextButton(onClick = onSearch) { Text(stringResource(R.string.music_add_tracks)) }
                            TextButton(onClick = { rename = loaded.title }) { Text(stringResource(R.string.action_rename)) }
                        }
                    }
                    if (offline != null && loaded.tracks.isNotEmpty()) {
                        TextButton(onClick = { loaded.tracks.forEach { offline.enqueueMusic(it) } }) {
                            Text(stringResource(R.string.music_download_action) + " · " + trackCount(loaded.tracks.size))
                        }
                    }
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
                            val index = loaded.tracks.indexOf(track)
                            MusicTrackOverflow(
                                track, offline, { player.enqueueNext(track) }, { player.appendToQueue(track) },
                                { onAddToPlaylist(track) },
                                onMoveUp = if (loaded.isLocal && index > 0) ({
                                    scope.launch { musicLibrary.moveTrack(loaded.id, index, index - 1) }
                                }) else null,
                                onMoveDown = if (loaded.isLocal && index < loaded.tracks.lastIndex) ({
                                    scope.launch { musicLibrary.moveTrack(loaded.id, index, index + 1) }
                                }) else null,
                                onRemove = if (loaded.isLocal) ({
                                    scope.launch {
                                        musicLibrary.removeTrack(track.id, loaded.id)
                                        removed = index to track
                                    }
                                }) else null,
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
private fun MusicArtistDetailScreen(
    onRelated: (MusicArtist) -> Unit,
    musicLibrary: MusicLibraryStore,
    entry: MusicSubDestination.Artist,
    catalog: MusicCatalog,
    player: PlayerControlling,
    offline: OfflineLibrary?,
    bottomPadding: Dp,
    onBack: () -> Unit,
    onOpenAlbum: (MusicAlbum) -> Unit,
    onAddToPlaylist: (MusicTrack) -> Unit,
) {
    val colors = LocalTiTubeColors.current
    val followed by musicLibrary.followedArtists.collectAsState()
    val following = followed.any { it.id == entry.artist.id }
    val scope = rememberCoroutineScope()
    val artist = entry.artist
    val loaded = entry.resolved ?: artist
    var isLoading by remember(entry) { mutableStateOf(entry.resolved == null) }

    var failed by remember(artist.id) { mutableStateOf(false) }
    var retry by remember(artist.id) { mutableStateOf(0) }
    LaunchedEffect(entry, retry) {
        if (entry.resolved != null) return@LaunchedEffect
        failed = false
        isLoading = true
        runCatching { catalog.artist(artist.id) }.onSuccess { entry.resolved = it }.onFailure { failed = true }
        isLoading = false
    }

    Column(modifier = Modifier.fillMaxSize()) {
        TopAppBar(
            windowInsets = WindowInsets(0, 0, 0, 0),
            colors = TopAppBarDefaults.topAppBarColors(containerColor = colors.canvas),
            navigationIcon = {
                IconButton(onClick = onBack) {
                    Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = stringResource(R.string.action_back))
                }
            },
            title = { Text(loaded.name, maxLines = 1, overflow = TextOverflow.Ellipsis) },
        )
        if (failed) {
            TextButton(onClick = { retry++ }) {
                Text(stringResource(R.string.music_search_error) + " · " + stringResource(R.string.music_search_retry))
            }
        }
        if (isLoading && loaded.topTracks.isEmpty()) {
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                CircularProgressIndicator(color = colors.accent)
            }
        } else {
            LazyColumn(state = entry.list, contentPadding = PaddingValues(bottom = bottomPadding + 16.dp)) {
                item {
                    Row(Modifier.padding(16.dp), verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                        MusicArtwork(loaded.avatarUrl, 88.dp, 44.dp)
                        Column {
                            loaded.subtitle?.let { Text(it, style = MaterialTheme.typography.bodySmall) }
                            Button(onClick = { scope.launch { musicLibrary.setFollowed(loaded, !following) } }) {
                                Text(stringResource(if (following) R.string.music_following else R.string.music_follow))
                            }
                        }
                    }
                    if (loaded.topTracks.isNotEmpty()) Text(stringResource(R.string.music_top_tracks),
                        Modifier.padding(horizontal = 16.dp), style = MaterialTheme.typography.titleMedium)
                }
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
                if (loaded.similarArtists.isNotEmpty()) {
                    item { Text(stringResource(R.string.music_similar_artists), Modifier.padding(16.dp),
                        style = MaterialTheme.typography.titleMedium) }
                    items(loaded.similarArtists, key = { "related-" + it.id }) { link ->
                        Row(Modifier.fillMaxWidth().clickable { onRelated(link) }.padding(horizontal = 16.dp, vertical = 6.dp),
                            verticalAlignment = Alignment.CenterVertically) {
                            MusicArtwork(link.avatarUrl, 44.dp, 22.dp)
                            Text(link.name, Modifier.padding(start = 12.dp), maxLines = 2)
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
    onRelated: (MusicAlbum) -> Unit,
    onArtist: (MusicTrack) -> Unit,
    entry: MusicSubDestination.Album,
    catalog: MusicCatalog,
    player: PlayerControlling,
    offline: OfflineLibrary?,
    bottomPadding: Dp,
    onBack: () -> Unit,
    onAddToPlaylist: (MusicTrack) -> Unit,
) {
    val colors = LocalTiTubeColors.current
    val album = entry.album
    val loaded = entry.resolved ?: album
    var isLoading by remember(entry) { mutableStateOf(entry.resolved == null) }

    var failed by remember(album.id) { mutableStateOf(false) }
    var retry by remember(album.id) { mutableStateOf(0) }
    LaunchedEffect(entry, retry) {
        if (entry.resolved != null) return@LaunchedEffect
        failed = false
        isLoading = true
        runCatching { catalog.album(album.id) }.onSuccess { entry.resolved = it }.onFailure { failed = true }
        isLoading = false
    }

    Column(modifier = Modifier.fillMaxSize()) {
        TopAppBar(
            windowInsets = WindowInsets(0, 0, 0, 0),
            colors = TopAppBarDefaults.topAppBarColors(containerColor = colors.canvas),
            navigationIcon = {
                IconButton(onClick = onBack) {
                    Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = stringResource(R.string.action_back))
                }
            },
            title = { Text(loaded.title, maxLines = 1, overflow = TextOverflow.Ellipsis) },
        )
        if (failed) {
            TextButton(onClick = { retry++ }) {
                Text(stringResource(R.string.music_search_error) + " · " + stringResource(R.string.music_search_retry))
            }
        }
        if (isLoading && loaded.tracks.isEmpty()) {
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                CircularProgressIndicator(color = colors.accent)
            }
        } else {
            LazyColumn(state = entry.list, contentPadding = PaddingValues(bottom = bottomPadding + 16.dp)) {
                item {
                    Column(Modifier.fillMaxWidth().padding(16.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                        MusicArtwork(loaded.artworkUrl, 156.dp)
                        if (loaded.artist.isNotBlank()) TextButton(onClick = {
                            onArtist(MusicTrack(id = "", title = "", artist = loaded.artist, artistId = loaded.artistId))
                        }) { Text(loaded.artist) }
                        Text(listOfNotNull(loaded.year, trackCount(loaded.tracks.size)).joinToString(" · "))
                        if (loaded.tracks.isNotEmpty()) Row(verticalAlignment = Alignment.CenterVertically) {
                            Button(onClick = { player.playMusic(loaded.tracks.first(), loaded.tracks, false) }) {
                                Text(stringResource(R.string.music_play))
                            }
                            IconButton(onClick = {
                                val shuffled = loaded.tracks.shuffled()
                                player.playMusic(shuffled.first(), shuffled, false)
                            }) { Icon(Icons.Filled.Shuffle, stringResource(R.string.music_shuffle)) }
                            if (offline != null) IconButton(onClick = { loaded.tracks.forEach { offline.enqueueMusic(it) } }) {
                                Icon(Icons.Filled.Download, stringResource(R.string.music_download_action))
                            }
                        }
                    }
                }
                itemsIndexed(loaded.tracks, key = { idx, t -> "${idx}_${t.id}" }) { number, track ->
                    MusicTrackRow(
                        track = track.copy(title = (number + 1).toString() + " · " + track.title),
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
                if (loaded.otherVersions.isNotEmpty()) {
                    item { Text(stringResource(R.string.music_other_versions), Modifier.padding(16.dp),
                        style = MaterialTheme.typography.titleMedium) }
                    items(loaded.otherVersions, key = { "related-" + it.id }) { link ->
                        Row(Modifier.fillMaxWidth().clickable { onRelated(link) }.padding(horizontal = 16.dp, vertical = 6.dp),
                            verticalAlignment = Alignment.CenterVertically) {
                            MusicArtwork(link.artworkUrl, 44.dp, 8.dp)
                            Text(link.title, Modifier.padding(start = 12.dp), maxLines = 2)
                        }
                    }
                }
            }
        }
    }
}

@Composable
internal fun MusicTrackOverflow(
    track: MusicTrack,
    offline: OfflineLibrary?,
    onPlayNext: () -> Unit,
    onAddQueue: () -> Unit,
    onAddToPlaylist: () -> Unit,
    onMoveUp: (() -> Unit)? = null,
    onMoveDown: (() -> Unit)? = null,
    onRemove: (() -> Unit)? = null,
) {
    var expanded by remember { mutableStateOf(false) }
    Box {
        IconButton(onClick = { expanded = true }) {
            Icon(Icons.Filled.MoreVert, contentDescription = stringResource(R.string.music_more))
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
            if (onMoveUp != null) DropdownMenuItem(
                text = { Text(stringResource(R.string.music_move_up)) },
                onClick = { expanded = false; onMoveUp() },
            )
            if (onMoveDown != null) DropdownMenuItem(
                text = { Text(stringResource(R.string.music_move_down)) },
                onClick = { expanded = false; onMoveDown() },
            )
            if (onRemove != null) DropdownMenuItem(
                text = { Text(stringResource(R.string.music_remove_from_playlist)) },
                onClick = { expanded = false; onRemove() },
            )
            if (offline != null) {
                val saved = offline.state.collectAsState().value.musicDownloads.any { it.id == track.id }
                DropdownMenuItem(
                    text = { Text(stringResource(if (saved) R.string.music_remove_local else R.string.music_download_action)) },
                    onClick = {
                        expanded = false
                        if (saved) offline.removeMusic(setOf(track.id)) else offline.enqueueMusic(track)
                    },
                )
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun AddToMusicPlaylistSheet(
    onView: (MusicPlaylist) -> Unit,
    track: MusicTrack,
    musicLibrary: MusicLibraryStore,
    onDismiss: () -> Unit,
) {
    val colors = LocalTiTubeColors.current
    val scope = rememberCoroutineScope()
    val playlists by musicLibrary.playlists.collectAsState()
    var added by remember { mutableStateOf<MusicPlaylist?>(null) }
    var newTitle by remember { mutableStateOf("") }

    ModalBottomSheet(onDismissRequest = onDismiss, containerColor = colors.surface) {
        Column(modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp)) {
            added?.let { playlist ->
                Button(onClick = { onView(playlist) }) {
                    Text(stringResource(R.string.music_view_playlist) + " · " + playlist.title)
                }
                TextButton(onClick = onDismiss) { Text(stringResource(R.string.action_close)) }
                return@Column
            }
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
                Button(enabled = newTitle.isNotBlank(), onClick = {
                    val title = newTitle
                    scope.launch {
                        added = musicLibrary.createPlaylist(title.trim(), listOf(track))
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
                                added = pl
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
