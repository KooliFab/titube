package org.titube.feature

import android.content.Context
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.merge
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withTimeout
import org.titube.core.BrowseEntry
import org.titube.core.BrowseIcon
import org.titube.core.MusicAlbum
import org.titube.core.MusicArtist
import org.titube.core.MusicBrowsing
import org.titube.core.MusicCatalog
import org.titube.core.MusicHomeFeed
import org.titube.core.MusicLibraryStore
import org.titube.core.MusicPlaylist
import org.titube.core.MusicRequest
import org.titube.core.MusicSearchFilter
import org.titube.core.MusicSearchResult
import org.titube.core.MusicSelection
import org.titube.core.MusicTrack
import org.titube.core.OfflineLibrary
import org.titube.core.foldedForSearch
import org.titube.designsystem.R

/** The words of the car's menus, apart from Android's resources so that the menus can be tested. */
data class CarMusicText(
    val library: String,
    val offline: String,
    val discover: String,
    val liked: String,
    val recent: String,
    val playlists: String,
    val shuffle: String,
    val startRadio: String,
    val quickPicks: String,
    val mixes: String,
    val songs: String,
    val artists: String,
    val albums: String,
    val basedOn: (String) -> String,
    val trackCount: (Int) -> String,
) {
    companion object {
        fun from(context: Context) = CarMusicText(
            library = context.getString(R.string.music_library),
            offline = context.getString(R.string.music_offline),
            discover = context.getString(R.string.music_discover),
            liked = context.getString(R.string.music_liked_songs),
            recent = context.getString(R.string.music_recent_plays),
            playlists = context.getString(R.string.music_playlists),
            shuffle = context.getString(R.string.action_shuffle),
            startRadio = context.getString(R.string.music_start_radio),
            quickPicks = context.getString(R.string.music_quick_picks),
            mixes = context.getString(R.string.music_featured_playlists),
            songs = context.getString(R.string.music_filter_songs),
            artists = context.getString(R.string.music_filter_artists),
            albums = context.getString(R.string.music_filter_albums),
            basedOn = { context.getString(R.string.music_based_on, it) },
            trackCount = {
                if (it == 1) context.getString(R.string.music_one_track) else context.getString(R.string.music_tracks_other, it)
            },
        )
    }
}

/**
 * The music menus shown in the car: the library, what is on this device, and suggestions.
 *
 * Every id says all there is to know about its row, page included, so that it still works after a restart.
 */
class CarMusicMenu(
    private val library: MusicLibraryStore,
    private val offline: OfflineLibrary,
    private val catalog: MusicCatalog,
    private val currentTrack: () -> MusicTrack?,
    private val text: () -> CarMusicText,
    private val nowMs: () -> Long = { System.currentTimeMillis() },
) : MusicBrowsing {
    private class Loaded<T>(val value: T, val atMs: Long)

    /** Keeps the last things loaded, so that going back and forth, or playing a row, does not load them again. */
    private inner class Kept<T> {
        private val entries = LinkedHashMap<String, Loaded<T>>()

        suspend fun get(key: String, load: suspend () -> T): T = loading.withLock {
            entries[key]?.takeIf { nowMs() - it.atMs < LIFETIME_MS }?.let { return it.value }
            load().also {
                entries.remove(key)
                entries[key] = Loaded(it, nowMs())
                if (entries.size > MAX_KEPT) entries.remove(entries.keys.first())
            }
        }
    }

    private val loading = Mutex()
    private var feed: Loaded<MusicHomeFeed>? = null
    private val onlineTracks = Kept<List<MusicTrack>>()
    private val artists = Kept<MusicArtist>()
    private val searches = Kept<List<MusicSearchResult>>()

    override val tabs: List<BrowseEntry>
        get() = text().let {
            listOf(
                BrowseEntry(LIBRARY, it.library, icon = BrowseIcon.LIBRARY, opensPage = true),
                BrowseEntry(OFFLINE, it.offline, icon = BrowseIcon.OFFLINE, opensPage = true),
                BrowseEntry(DISCOVER, it.discover, icon = BrowseIcon.DISCOVER, opensPage = true, prefersPictures = true),
            )
        }

    override val changedPages: Flow<Set<String>> = merge(
        library.likedTracks.drop(1).map { setOf(LIBRARY, LIKED) },
        library.musicHistory.drop(1).map { setOf(LIBRARY, RECENT) },
        library.playlists.drop(1).map { setOf(LIBRARY, LOCAL_PLAYLIST) },
        // The state also follows the progress of each download.
        offline.state.map { it.musicDownloads }.distinctUntilChanged().drop(1).map { setOf(OFFLINE) },
    )

    override suspend fun page(id: String): List<BrowseEntry>? {
        library.awaitLoaded()
        return when {
            id == LIBRARY -> libraryRows()
            id == DISCOVER -> discoverRows()
            id.startsWith(SEARCH) -> search(id.removePrefix(SEARCH))
            id.startsWith(ARTIST) -> artistRows(id)
            else -> tracks(id)?.let { trackRows(it, id) }
        }?.take(MAX_ROWS)
    }

    override suspend fun selection(id: String): MusicSelection? {
        library.awaitLoaded()
        val action = id.substringBefore(SEPARATOR)
        val target = id.substringAfter(SEPARATOR, "")
        return when (action) {
            PLAY -> {
                val page = target.substringAfter(SEPARATOR, "")
                val tracks = tracks(page) ?: return null
                val index = tracks.indexOfFirst { it.id == target.substringBefore(SEPARATOR) }
                if (index < 0) null else MusicSelection(tracks, index, isDownloaded = page == OFFLINE)
            }
            SHUFFLE -> tracks(target)?.takeIf { it.isNotEmpty() }
                ?.let { MusicSelection(it, isShuffled = true, isDownloaded = target == OFFLINE) }
            RADIO -> {
                val seed = knownTrack(target) ?: return null
                // Without a connection to find similar tracks, the seed may still be on this device.
                val similar = runCatching { withTimeout(ONLINE_REQUEST_MS) { catalog.radioQueue(seed.id) } }
                    .getOrDefault(emptyList())
                MusicSelection(listOf(seed) + similar.filter { it.id != seed.id })
            }
            else -> null
        }
    }

    private fun knownTrack(id: String): MusicTrack? =
        currentTrack()?.takeIf { it.id == id }
            ?: library.musicHistory.value.firstOrNull { it.id == id }
            ?: library.likedTracks.value.firstOrNull { it.id == id }

    // MARK: - Rows

    private fun libraryRows(): List<BrowseEntry> {
        val text = text()
        fun count(tracks: List<MusicTrack>) = tracks.size.takeIf { it > 0 }?.let(text.trackCount)
        return listOf(
            BrowseEntry(LIKED, text.liked, count(library.likedTracks.value), icon = BrowseIcon.LIKED, opensPage = true),
            BrowseEntry(RECENT, text.recent, count(library.musicHistory.value), icon = BrowseIcon.RECENT, opensPage = true),
        ) + library.playlists.value.map { playlistRow(it, text.playlists) }
    }

    private suspend fun discoverRows(): List<BrowseEntry> {
        val text = text()
        val feed = feed()
        val seed = currentTrack() ?: library.musicHistory.value.firstOrNull()
        val radio = seed?.let {
            BrowseEntry(RADIO + SEPARATOR + it.id, text.startRadio, text.basedOn(it.title), icon = BrowseIcon.RADIO)
        }
        return listOfNotNull(radio) +
            feed.quickPicks.map { trackRow(it, DISCOVER, text.quickPicks) } +
            feed.featuredPlaylists.map { playlistRow(it, text.mixes) } +
            feed.featuredAlbums.map { albumRow(it, text.albums) }
    }

    private suspend fun artistRows(page: String): List<BrowseEntry> {
        val artist = artist(page)
        return trackRows(artist.topTracks, page) + artist.albums.map { albumRow(it, text().albums) }
    }

    private fun playlistRow(playlist: MusicPlaylist, group: String) = BrowseEntry(
        id = (if (playlist.isLocal) LOCAL_PLAYLIST else ONLINE_PLAYLIST) + playlist.id,
        title = playlist.title,
        subtitle = playlist.subtitle.takeIf { !playlist.isLocal }
            ?: playlist.tracks.size.takeIf { it > 0 }?.let(text().trackCount),
        artworkUrl = playlist.effectiveArtworkUrl,
        icon = BrowseIcon.PLAYLIST,
        opensPage = true,
        group = group,
    )

    private fun albumRow(album: MusicAlbum, group: String) = BrowseEntry(
        id = ALBUM + album.id,
        title = album.title,
        subtitle = album.artist.ifEmpty { null },
        artworkUrl = album.artworkUrl,
        icon = BrowseIcon.ALBUM,
        opensPage = true,
        group = group,
    )

    private fun trackRows(tracks: List<MusicTrack>, page: String): List<BrowseEntry> {
        val shuffle = BrowseEntry(SHUFFLE + SEPARATOR + page, text().shuffle, icon = BrowseIcon.SHUFFLE)
        return listOfNotNull(shuffle.takeIf { tracks.size > 1 }) + tracks.map { trackRow(it, page) }
    }

    private fun trackRow(track: MusicTrack, page: String, group: String? = null) = BrowseEntry(
        id = PLAY + SEPARATOR + track.id + SEPARATOR + page,
        title = track.title,
        subtitle = track.artist.ifEmpty { null },
        artworkUrl = track.effectiveArtworkUrl,
        icon = BrowseIcon.TRACK,
        group = group,
        isExplicit = track.isExplicit,
        isDownloaded = offline.localFilePath(track.id) != null,
    )

    // MARK: - Tracks

    private suspend fun tracks(page: String): List<MusicTrack>? = when {
        page == LIKED -> library.likedTracks.value
        page == RECENT -> library.musicHistory.value
        page == OFFLINE -> offline.state.value.musicDownloads
        page == DISCOVER -> feed().quickPicks
        page.startsWith(LOCAL_PLAYLIST) ->
            library.playlists.value.firstOrNull { it.id == page.removePrefix(LOCAL_PLAYLIST) }?.tracks
        page.startsWith(ONLINE_PLAYLIST) ->
            onlineTracks.get(page) { catalog.playlist(page.removePrefix(ONLINE_PLAYLIST)).tracks }
        page.startsWith(ALBUM) -> onlineTracks.get(page) { catalog.album(page.removePrefix(ALBUM)).tracks }
        page.startsWith(ARTIST) -> artist(page).topTracks
        page.startsWith(SEARCH) -> foundTracks(page.removePrefix(SEARCH))
        else -> null
    }

    private suspend fun feed(): MusicHomeFeed = loading.withLock {
        feed?.takeIf { nowMs() - it.atMs < LIFETIME_MS }?.let { return it.value }
        try {
            withTimeout(ONLINE_REQUEST_MS) { catalog.homeFeed(null) }.also { feed = Loaded(it, nowMs()) }
        } catch (e: Exception) {
            currentCoroutineContext().ensureActive()
            // Older suggestions are still worth showing.
            feed?.value ?: throw e
        }
    }

    private suspend fun artist(page: String): MusicArtist =
        artists.get(page) { catalog.artist(page.removePrefix(ARTIST)) }

    /** What can be found without a connection, starting with what can also be played without one. */
    private val ownTracks: List<MusicTrack>
        get() = (offline.state.value.musicDownloads + library.likedTracks.value + library.musicHistory.value +
            library.playlists.value.flatMap { it.tracks }).distinctBy { it.id }

    private fun ownTracks(text: String): List<MusicTrack> = ownTracks.filter {
        hasWords(listOfNotNull(it.title, it.artist, it.album).joinToString(" "), text)
    }

    private fun hasWords(value: String, text: String): Boolean {
        val words = value.words()
        val wanted = text.words()
        return wanted.isNotEmpty() && wanted.all { word -> words.any { it.startsWith(word) } }
    }

    // MARK: - Search

    override suspend fun search(text: String): List<BrowseEntry> {
        library.awaitLoaded()
        if (text.isBlank()) return emptyList()
        val words = text()
        val playlists = library.playlists.value.filter { hasWords(it.title, text) }.map { playlistRow(it, words.playlists) }
        val page = SEARCH + text
        val found = try {
            results(text)
        } catch (e: Exception) {
            currentCoroutineContext().ensureActive()
            val own = playlists + ownTracks(text).map { trackRow(it, page, words.songs) }
            return own.ifEmpty { throw e }.take(MAX_ROWS)
        }
        val rows = playlists + found.map {
            when (it) {
                is MusicSearchResult.Track -> trackRow(it.track, page, words.songs)
                is MusicSearchResult.Album -> albumRow(it.album, words.albums)
                is MusicSearchResult.Playlist -> playlistRow(it.playlist, words.playlists)
                is MusicSearchResult.Artist -> BrowseEntry(
                    id = ARTIST + it.artist.id,
                    title = it.artist.name,
                    artworkUrl = it.artist.avatarUrl,
                    icon = BrowseIcon.ARTIST,
                    opensPage = true,
                    group = words.artists,
                )
            }
        }
        // Rows only share a heading with their neighbors. The best result's kind comes first.
        return rows.groupBy { it.group }.values.flatten().distinctBy { it.id }
    }

    private suspend fun results(text: String, filter: MusicSearchFilter = MusicSearchFilter.ALL): List<MusicSearchResult> =
        searches.get("$filter ${text.trim()}") {
            withTimeout(ONLINE_REQUEST_MS) { catalog.search(text.trim(), filter).items }
        }

    private suspend fun foundTracks(text: String): List<MusicTrack> = try {
        results(text).mapNotNull { (it as? MusicSearchResult.Track)?.track }
    } catch (e: Exception) {
        currentCoroutineContext().ensureActive()
        ownTracks(text).ifEmpty { throw e }
    }

    // MARK: - Requests

    override suspend fun selection(request: MusicRequest): MusicSelection? {
        library.awaitLoaded()
        if (request.isOpen) return anything()
        ownList(request.playlist ?: request.text)?.let { return it }
        var failure: Exception? = null
        val answer = try {
            withTimeout(ONLINE_REQUEST_MS) { onlineAnswer(request) }
        } catch (e: Exception) {
            currentCoroutineContext().ensureActive()
            failure = e
            null
        }
        return answer ?: ownAnswer(request) ?: failure?.let { throw it }
    }

    private suspend fun anything(): MusicSelection? {
        for (page in listOf(LIKED, RECENT, OFFLINE)) list(page)?.let { return it.copy(isShuffled = true) }
        return feed().quickPicks.takeIf { it.isNotEmpty() }?.let { MusicSelection(it) }
    }

    private suspend fun list(page: String): MusicSelection? =
        tracks(page)?.takeIf { it.isNotEmpty() }?.let { MusicSelection(it, isDownloaded = page == OFFLINE) }

    /** A list of the library, asked for by its name. */
    private suspend fun ownList(name: String): MusicSelection? {
        val text = text()
        val names = library.playlists.value.map { it.title to LOCAL_PLAYLIST + it.id } +
            listOf(text.liked to LIKED, text.recent to RECENT, text.offline to OFFLINE)
        val wanted = name.words()
        return names.firstOrNull { it.first.words() == wanted && wanted.isNotEmpty() }?.let { list(it.second) }
    }

    private suspend fun onlineAnswer(request: MusicRequest): MusicSelection? {
        fun String?.known() = this?.takeIf { it.isNotBlank() }
        val artist = request.artist.known()
        val (text, filter) = request.title.known()?.let { listOfNotNull(it, artist).joinToString(" ") to MusicSearchFilter.SONGS }
            ?: request.album.known()?.let { listOfNotNull(it, artist).joinToString(" ") to MusicSearchFilter.ALBUMS }
            ?: request.playlist.known()?.let { it to MusicSearchFilter.PLAYLISTS }
            ?: artist?.let { it to MusicSearchFilter.ARTISTS }
            ?: (request.text to MusicSearchFilter.ALL)
        return firstPlayable(results(text, filter))
            ?: request.text.known()?.takeIf { filter != MusicSearchFilter.ALL }?.let { firstPlayable(results(it)) }
    }

    private suspend fun firstPlayable(results: List<MusicSearchResult>): MusicSelection? {
        for (result in results.take(MAX_TRIED_RESULTS)) {
            val tracks = when (result) {
                // The player carries on with similar tracks.
                is MusicSearchResult.Track -> listOf(result.track)
                is MusicSearchResult.Album -> tracks(ALBUM + result.album.id)
                is MusicSearchResult.Artist -> tracks(ARTIST + result.artist.id)
                is MusicSearchResult.Playlist -> tracks(ONLINE_PLAYLIST + result.playlist.id)
            }
            if (!tracks.isNullOrEmpty()) return MusicSelection(tracks)
        }
        return null
    }

    private fun ownAnswer(request: MusicRequest): MusicSelection? {
        val details = listOfNotNull(request.title, request.artist, request.album).joinToString(" ")
        val found = ownTracks(details.ifBlank { request.playlist ?: request.text })
        val downloaded = found.filter { offline.localFilePath(it.id) != null }
        return when {
            downloaded.isNotEmpty() -> MusicSelection(downloaded, isDownloaded = true)
            found.isNotEmpty() -> MusicSelection(found)
            else -> null
        }
    }

    private fun String.words(): List<String> = foldedForSearch().split(NOT_IN_WORDS).filter { it.isNotEmpty() }

    companion object {
        const val LIBRARY = "library"
        const val OFFLINE = "offline"
        const val DISCOVER = "discover"
        const val LIKED = "liked"
        const val RECENT = "recent"
        const val LOCAL_PLAYLIST = "playlist/local/"
        const val ONLINE_PLAYLIST = "playlist/online/"
        const val ALBUM = "album/"
        const val ARTIST = "artist/"
        const val SEARCH = "search/"
        private const val PLAY = "play"
        private const val SHUFFLE = "shuffle"
        private const val RADIO = "radio"
        private const val SEPARATOR = "|"

        /** How long what came from the catalog stays as it is before a new visit refreshes it. */
        private const val LIFETIME_MS = 60L * 60L * 1000L
        private const val MAX_KEPT = 20

        /** A car waits ten seconds at most, and there should be time left to look on this device. */
        private const val ONLINE_REQUEST_MS = 7_000L
        private const val MAX_TRIED_RESULTS = 3
        private val NOT_IN_WORDS = Regex("[^\\p{L}\\p{N}]+")

        /** More than anyone browses in a car. Playing a row still queues its whole list. */
        private const val MAX_ROWS = 500
    }
}
