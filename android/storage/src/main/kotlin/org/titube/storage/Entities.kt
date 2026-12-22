package org.titube.storage

import androidx.room.Entity
import androidx.room.PrimaryKey

@Entity(tableName = "subscriptions")
data class SubscriptionEntity(
    @PrimaryKey val channelId: String,
    val name: String,
    val avatarUrl: String?,
    val addedAtEpochMs: Long,
)

@Entity(tableName = "playback_positions")
data class PlaybackPositionEntity(
    @PrimaryKey val videoId: String,
    val seconds: Double,
    val updatedAtEpochMs: Long,
)

@Entity(tableName = "youtube_subscriptions")
data class YouTubeSubscriptionsEntity(
    @PrimaryKey val singletonId: Int = 1,
    val accountId: String,
    val channelName: String,
    val channelsJson: String,
    val updatedAtEpochMs: Long,
)

@Entity(tableName = "library_videos")
data class LibraryVideoEntity(
    @PrimaryKey val videoId: String,
    val metadataJson: String,
    val watchedAtEpochMs: Long? = null,
    val savedAtEpochMs: Long? = null,
)

@Entity(tableName = "music_tracks")
data class MusicTrackEntity(
    @PrimaryKey val videoId: String,
    val metadataJson: String,
    val likedAtEpochMs: Long? = null,
    val playedAtEpochMs: Long? = null,
    val playCount: Int = 0,
)

@Entity(tableName = "music_playlists")
data class MusicPlaylistEntity(
    @PrimaryKey val playlistId: String,
    val title: String,
    val tracksJson: String,
    val createdAtEpochMs: Long,
    val updatedAtEpochMs: Long,
    val sourceId: String? = null,
)

@Entity(tableName = "open_tabs")
data class OpenTabEntity(
    @PrimaryKey val videoId: String,
    val metadataJson: String,
    val tabOrder: Int,
    val addedAtEpochMs: Long,
    val lastActiveAtEpochMs: Long?,
    val watched: Boolean,
    val isActive: Boolean,
)

@Entity(tableName = "followed_artists")
data class FollowedArtistEntity(
    @PrimaryKey val catalogId: String,
    val name: String,
    val image: String?,
    val followedAt: Long,
)
