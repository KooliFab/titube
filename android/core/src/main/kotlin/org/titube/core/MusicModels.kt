package org.titube.core

import kotlinx.serialization.Serializable

@Serializable
enum class PlaybackMode {
    VIDEO,
    MUSIC,
}

@Serializable
enum class MusicVisualMode {
    SONG,
    VIDEO,
}

@Serializable
enum class RepeatMode {
    OFF,
    ALL,
    ONE;

    val next: RepeatMode
        get() = when (this) {
            OFF -> ALL
            ALL -> ONE
            ONE -> OFF
        }
}

enum class SleepTimerOption(val minutes: Int) {
    OFF(0),
    FIFTEEN(15),
    THIRTY(30),
    FORTY_FIVE(45),
    SIXTY(60);

    val durationMillis: Long?
        get() = if (minutes > 0) minutes * 60_000L else null
}

@Serializable
data class MusicMood(
    val id: String,
    val title: String,
    val params: String? = null,
    val queryHint: String = "",
    val accentHue: Double = 0.46,
) {
    companion object {
        val ALL = MusicMood(
            id = "all",
            title = "All",
            params = null,
            queryHint = "top music hits",
            accentHue = 0.46,
        )

        val DEFAULTS: List<MusicMood> = listOf(
            ALL,
            MusicMood("focus", "Focus", "ggMPOg1uX044Z2o5WERLckpU", "lofi beats study focus music", 0.55),
            MusicMood("relax", "Relax", "ggMPOg1uX1JOQWZFeDByc2Jm", "chill acoustic relax music", 0.72),
            MusicMood("energize", "Energize", "ggMPOg1uXzVuc0dnZlhpV3Ba", "energetic pop electronic workout music", 0.08),
            MusicMood("commute", "Commute", "ggMPOg1uX0ozQ2Z3a1Z0R2E4", "road trip driving synthwave indie music", 0.90),
            MusicMood("workout", "Workout", "ggMPOg1uX09LWkhnR051NUpV", "workout cardio motivation music", 0.03),
            MusicMood("sleep", "Sleep", "ggMPOg1uX1MxaFQ3Z050b3E0", "ambient piano sleep calm music", 0.63),
        )
    }
}

@Serializable
data class MusicTrack(
    val id: String,
    val title: String,
    val artist: String = "",
    val artistId: String? = null,
    val album: String? = null,
    val albumId: String? = null,
    val artworkUrl: String? = null,
    val durationSeconds: Double? = null,
    val isExplicit: Boolean = false,
) {
    val effectiveArtworkUrl: String?
        get() = artworkUrl ?: YouTubeID.defaultThumbnailUrl(id)

    fun toVideoSummary(): VideoSummary = VideoSummary(
        id = id,
        title = title,
        channelId = artistId.orEmpty(),
        channelName = artist,
        thumbnailUrl = effectiveArtworkUrl,
        durationSeconds = durationSeconds,
    )

    companion object {
        fun fromVideo(video: VideoSummary, album: String? = null): MusicTrack = MusicTrack(
            id = video.id,
            title = video.title,
            artist = video.channelName,
            artistId = video.channelId.ifEmpty { null },
            album = album,
            artworkUrl = video.effectiveThumbnailUrl,
            durationSeconds = video.durationSeconds,
        )
    }
}

@Serializable
data class MusicAlbum(
    val id: String,
    val title: String,
    val artist: String = "",
    val artistId: String? = null,
    val year: String? = null,
    val artworkUrl: String? = null,
    val tracks: List<MusicTrack> = emptyList(),
    val otherVersions: List<MusicAlbum> = emptyList(),
)

@Serializable
data class MusicArtist(
    val id: String,
    val name: String,
    val avatarUrl: String? = null,
    val subtitle: String? = null,
    val topTracks: List<MusicTrack> = emptyList(),
    val albums: List<MusicAlbum> = emptyList(),
    val similarArtists: List<MusicArtist> = emptyList(),
)

@Serializable
data class MusicPlaylist(
    val id: String,
    val title: String,
    val subtitle: String? = null,
    val artworkUrl: String? = null,
    val tracks: List<MusicTrack> = emptyList(),
    val isLocal: Boolean = false,
    val updatedAtEpochMs: Long = System.currentTimeMillis(),
) {
    val effectiveArtworkUrl: String?
        get() = artworkUrl ?: tracks.firstOrNull()?.effectiveArtworkUrl
}

data class MusicHomeFeed(
    val moods: List<MusicMood> = MusicMood.DEFAULTS,
    val quickPicks: List<MusicTrack> = emptyList(),
    val featuredPlaylists: List<MusicPlaylist> = emptyList(),
    val featuredArtists: List<MusicArtist> = emptyList(),
    val featuredAlbums: List<MusicAlbum> = emptyList(),
)

enum class MusicSearchFilter {
    ALL,
    SONGS,
    ALBUMS,
    ARTISTS,
    PLAYLISTS,
}

sealed interface MusicSearchResult {
    val id: String

    data class Track(val track: MusicTrack) : MusicSearchResult {
        override val id: String get() = "track.${track.id}"
    }

    data class Album(val album: MusicAlbum) : MusicSearchResult {
        override val id: String get() = "album.${album.id}"
    }

    data class Artist(val artist: MusicArtist) : MusicSearchResult {
        override val id: String get() = "artist.${artist.id}"
    }

    data class Playlist(val playlist: MusicPlaylist) : MusicSearchResult {
        override val id: String get() = "playlist.${playlist.id}"
    }
}

data class MusicLyrics(
    val text: String,
    val source: String? = null,
)

data class ImportedMusicPlaylist(
    val sourceId: String,
    val title: String,
    val tracks: List<MusicTrack>,
)

data class MusicLibraryImportResult(
    val likedAdded: Int = 0,
    val playlistsCreated: Int = 0,
    val playlistsUpdated: Int = 0,
    val tracksAdded: Int = 0,
)
