package org.titube.core

import kotlinx.coroutines.flow.Flow

enum class BrowseIcon { LIBRARY, OFFLINE, DISCOVER, LIKED, RECENT, PLAYLIST, ALBUM, ARTIST, SHUFFLE, RADIO, TRACK }

/** One row of the music menus shown outside the app, such as in a car. */
data class BrowseEntry(
    /** Opens a page or plays something, on its own: a car can send it back after the app has restarted. */
    val id: String,
    val title: String,
    val subtitle: String? = null,
    val artworkUrl: String? = null,
    /** Shown while there is no artwork. */
    val icon: BrowseIcon,
    /** Whether the row leads to another page, rather than play. */
    val opensPage: Boolean = false,
    /** The heading shared by neighboring rows. */
    val group: String? = null,
    /** Whether the page behind this row is better shown as large pictures. */
    val prefersPictures: Boolean = false,
    val isExplicit: Boolean = false,
    val isDownloaded: Boolean = false,
)

/** What a row plays: the whole list it belongs to, starting with the chosen track. */
data class MusicSelection(
    val tracks: List<MusicTrack>,
    val index: Int = 0,
    val isShuffled: Boolean = false,
    val isDownloaded: Boolean = false,
)

/**
 * What someone asked to hear, in their own words. The other fields are what an assistant made of them, when it could.
 */
data class MusicRequest(
    val text: String = "",
    val title: String? = null,
    val artist: String? = null,
    val album: String? = null,
    val playlist: String? = null,
) {
    /** Whether any music will do. */
    val isOpen: Boolean
        get() = listOf(text, title, artist, album, playlist).all { it.isNullOrBlank() }
}

/** The music menus as another device browses them. */
interface MusicBrowsing {
    /** The pages at the top level, which all lead to other rows. */
    val tabs: List<BrowseEntry>

    /** Emits the ids of the pages whose content has changed; one ending with `/` stands for all that start with it. */
    val changedPages: Flow<Set<String>>

    /** The rows of a page, or `null` when there is no such page. Throws when they cannot be loaded. */
    suspend fun page(id: String): List<BrowseEntry>?

    /** What the row plays, or `null` when it no longer exists. Throws when it cannot be loaded. */
    suspend fun selection(id: String): MusicSelection?

    /** The rows that match what was typed or said. Throws when nothing could be looked up. */
    suspend fun search(text: String): List<BrowseEntry>

    /** The best answer to a request, or `null` when there is none. Throws when nothing could be looked up. */
    suspend fun selection(request: MusicRequest): MusicSelection?
}
