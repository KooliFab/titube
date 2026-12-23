package org.titube.feature

import android.content.Context
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.merge
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import org.titube.core.BrowseEntry
import org.titube.core.BrowseIcon
import org.titube.core.MusicBrowsing
import org.titube.core.MusicCatalog
import org.titube.core.MusicHomeFeed
import org.titube.core.MusicLibraryStore
import org.titube.core.MusicSelection
import org.titube.core.MusicTrack
import org.titube.core.OfflineLibrary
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

    private val loading = Mutex()
    private var feed: Loaded<MusicHomeFeed>? = null
    private val onlineTracks = LinkedHashMap<String, Loaded<List<MusicTrack>>>()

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
        return when (id) {
            LIBRARY -> libraryRows()
            DISCOVER -> discoverRows()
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
                val similar = runCatching { catalog.radioQueue(seed.id) }.getOrDefault(emptyList())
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
        ) + library.playlists.value.map {
            BrowseEntry(
                id = LOCAL_PLAYLIST + it.id,
                title = it.title,
                subtitle = count(it.tracks),
                artworkUrl = it.effectiveArtworkUrl,
                icon = BrowseIcon.PLAYLIST,
                opensPage = true,
                group = text.playlists,
            )
        }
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
            feed.featuredPlaylists.map {
                BrowseEntry(
                    id = (if (it.isLocal) LOCAL_PLAYLIST else ONLINE_PLAYLIST) + it.id,
                    title = it.title,
                    subtitle = it.subtitle,
                    artworkUrl = it.effectiveArtworkUrl,
                    icon = BrowseIcon.PLAYLIST,
                    opensPage = true,
                    group = text.mixes,
                )
            } +
            feed.featuredAlbums.map {
                BrowseEntry(
                    id = ALBUM + it.id,
                    title = it.title,
                    subtitle = it.artist.ifEmpty { null },
                    artworkUrl = it.artworkUrl,
                    icon = BrowseIcon.ALBUM,
                    opensPage = true,
                    group = text.albums,
                )
            }
    }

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
            onlineTracks(page) { catalog.playlist(page.removePrefix(ONLINE_PLAYLIST)).tracks }
        page.startsWith(ALBUM) -> onlineTracks(page) { catalog.album(page.removePrefix(ALBUM)).tracks }
        else -> null
    }

    private suspend fun feed(): MusicHomeFeed = loading.withLock {
        feed?.takeIf { nowMs() - it.atMs < LIFETIME_MS }?.let { return it.value }
        try {
            catalog.homeFeed(null).also { feed = Loaded(it, nowMs()) }
        } catch (e: Exception) {
            // Older suggestions are still worth showing.
            feed?.value ?: throw e
        }
    }

    private suspend fun onlineTracks(page: String, load: suspend () -> List<MusicTrack>): List<MusicTrack> =
        loading.withLock {
            onlineTracks[page]?.takeIf { nowMs() - it.atMs < LIFETIME_MS }?.let { return it.value }
            load().also {
                onlineTracks.remove(page)
                onlineTracks[page] = Loaded(it, nowMs())
                if (onlineTracks.size > MAX_KEPT_PAGES) onlineTracks.remove(onlineTracks.keys.first())
            }
        }

    companion object {
        const val LIBRARY = "library"
        const val OFFLINE = "offline"
        const val DISCOVER = "discover"
        const val LIKED = "liked"
        const val RECENT = "recent"
        const val LOCAL_PLAYLIST = "playlist/local/"
        const val ONLINE_PLAYLIST = "playlist/online/"
        const val ALBUM = "album/"
        private const val PLAY = "play"
        private const val SHUFFLE = "shuffle"
        private const val RADIO = "radio"
        private const val SEPARATOR = "|"

        /** How long what came from the catalog stays as it is before a new visit refreshes it. */
        private const val LIFETIME_MS = 60L * 60L * 1000L
        private const val MAX_KEPT_PAGES = 20

        /** More than anyone browses in a car. Playing a row still queues its whole list. */
        private const val MAX_ROWS = 500
    }
}
