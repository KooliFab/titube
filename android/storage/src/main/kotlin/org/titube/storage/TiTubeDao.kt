package org.titube.storage

import androidx.room.Dao
import androidx.room.Insert
import androidx.room.OnConflictStrategy
import androidx.room.Query
import androidx.room.Transaction
import kotlinx.coroutines.flow.Flow

@Dao
interface TiTubeDao {
    @Query("SELECT * FROM followed_artists ORDER BY followedAt DESC, catalogId ASC")
    suspend fun artists(): List<FollowedArtistEntity>

    @Insert(onConflict = OnConflictStrategy.IGNORE)
    suspend fun follow(artist: FollowedArtistEntity)

    @Query("DELETE FROM followed_artists WHERE catalogId = :id")
    suspend fun unfollow(id: String)

    // Subscriptions
    @Query("SELECT * FROM subscriptions ORDER BY addedAtEpochMs DESC, channelId ASC")
    suspend fun getAllSubscriptions(): List<SubscriptionEntity>

    @Insert(onConflict = OnConflictStrategy.IGNORE)
    suspend fun insertSubscription(entity: SubscriptionEntity): Long

    @Insert(onConflict = OnConflictStrategy.IGNORE)
    suspend fun insertSubscriptions(entities: List<SubscriptionEntity>): List<Long>

    @Query("DELETE FROM subscriptions WHERE channelId = :channelId")
    suspend fun deleteSubscription(channelId: String)

    // YouTube Sync Snapshot
    @Query("SELECT * FROM youtube_subscriptions WHERE singletonId = 1 LIMIT 1")
    suspend fun getYouTubeSubscriptions(): YouTubeSubscriptionsEntity?

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun upsertYouTubeSubscriptions(entity: YouTubeSubscriptionsEntity)

    @Query("DELETE FROM youtube_subscriptions")
    suspend fun clearYouTubeSubscriptions()

    // Playback Positions
    @Query("SELECT seconds FROM playback_positions WHERE videoId = :videoId LIMIT 1")
    suspend fun getPosition(videoId: String): Double?

    @Query("SELECT seconds FROM playback_positions WHERE videoId = :videoId LIMIT 1")
    fun observePosition(videoId: String): Flow<Double?>

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun upsertPosition(entity: PlaybackPositionEntity)

    // Library Videos (Watch Later + History)
    @Query("SELECT * FROM library_videos")
    suspend fun getAllLibraryVideos(): List<LibraryVideoEntity>

    @Query("SELECT * FROM library_videos WHERE videoId = :videoId LIMIT 1")
    suspend fun getLibraryVideo(videoId: String): LibraryVideoEntity?

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun upsertLibraryVideo(entity: LibraryVideoEntity)

    @Query("DELETE FROM library_videos WHERE videoId = :videoId")
    suspend fun deleteLibraryVideo(videoId: String)

    // Music Tracks
    @Query("SELECT * FROM music_tracks")
    suspend fun getAllMusicTracks(): List<MusicTrackEntity>

    @Query("SELECT * FROM music_tracks WHERE videoId = :videoId LIMIT 1")
    suspend fun getMusicTrack(videoId: String): MusicTrackEntity?

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun upsertMusicTrack(entity: MusicTrackEntity)

    @Query("DELETE FROM music_tracks WHERE videoId = :videoId")
    suspend fun deleteMusicTrack(videoId: String)

    // Music Playlists
    @Query("SELECT * FROM music_playlists ORDER BY updatedAtEpochMs DESC")
    suspend fun getAllMusicPlaylists(): List<MusicPlaylistEntity>

    @Query("SELECT * FROM music_playlists WHERE playlistId = :playlistId LIMIT 1")
    suspend fun getMusicPlaylist(playlistId: String): MusicPlaylistEntity?

    @Query("SELECT * FROM music_playlists WHERE sourceId = :sourceId LIMIT 1")
    suspend fun getMusicPlaylistBySourceId(sourceId: String): MusicPlaylistEntity?

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun upsertMusicPlaylist(entity: MusicPlaylistEntity)

    @Query("DELETE FROM music_playlists WHERE playlistId = :playlistId")
    suspend fun deleteMusicPlaylist(playlistId: String)

    // Open Video Tabs (blocking helpers for synchronous startup/persist)
    @Query("SELECT * FROM open_tabs ORDER BY tabOrder ASC")
    fun getAllOpenTabsBlocking(): List<OpenTabEntity>

    @Query("DELETE FROM open_tabs")
    fun deleteAllOpenTabsBlocking()

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    fun insertOpenTabsBlocking(entities: List<OpenTabEntity>)

    @Transaction
    fun replaceOpenTabsBlocking(entities: List<OpenTabEntity>) {
        deleteAllOpenTabsBlocking()
        if (entities.isNotEmpty()) insertOpenTabsBlocking(entities)
    }
}
