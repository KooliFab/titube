package org.titube.storage

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import org.titube.core.ChannelSummary
import org.titube.core.ImportedMusicPlaylist
import org.titube.core.LibraryStore
import org.titube.core.MusicLibraryImportResult
import org.titube.core.MusicLibraryStore
import org.titube.core.MusicPlaylist
import org.titube.core.MusicArtist
import org.titube.core.MusicTrack
import org.titube.core.VideoSummary
import org.titube.core.VideoTab
import org.titube.core.VideoTabStore
import org.titube.core.VideoTabsSnapshot
import org.titube.core.YouTubeID
import org.titube.core.YouTubeSubscriptionStore
import java.util.UUID

class RoomLibraryStore(
    private val db: TiTubeDatabase,
    private val scope: CoroutineScope = CoroutineScope(SupervisorJob() + Dispatchers.IO),
    private val nowEpochMs: () -> Long = { System.currentTimeMillis() },
) : LibraryStore, YouTubeSubscriptionStore, MusicLibraryStore, VideoTabStore {

    private val dao = db.dao()
    private val json = Json { ignoreUnknownKeys = true; encodeDefaults = true }
    private val mutex = Mutex()
    private val loaded = CompletableDeferred<Unit>()

    private var localChannels: List<ChannelSummary> = emptyList()
    private var localChannelIds: Set<String> = emptySet()
    private var youtubeChannels: List<ChannelSummary> = emptyList()
    private var youtubeChannelIds: Set<String> = emptySet()

    private val _subscriptions = MutableStateFlow<List<ChannelSummary>>(emptyList())
    override val subscriptions: StateFlow<List<ChannelSummary>> = _subscriptions.asStateFlow()

    private val _youTubeChannel = MutableStateFlow<ChannelSummary?>(null)
    override val youTubeChannel: StateFlow<ChannelSummary?> = _youTubeChannel.asStateFlow()

    private val _youTubeUpdatedAt = MutableStateFlow<Long?>(null)
    override val youTubeSubscriptionsUpdatedAtEpochMs: StateFlow<Long?> = _youTubeUpdatedAt.asStateFlow()

    private val _watchHistory = MutableStateFlow<List<VideoSummary>>(emptyList())
    override val watchHistory: StateFlow<List<VideoSummary>> = _watchHistory.asStateFlow()

    private val _watchLater = MutableStateFlow<List<VideoSummary>>(emptyList())
    override val watchLater: StateFlow<List<VideoSummary>> = _watchLater.asStateFlow()
    @Volatile private var watchLaterIds: Set<String> = emptySet()

    private val artists = MutableStateFlow<List<MusicArtist>>(emptyList())
    override val followedArtists = artists.asStateFlow()

    private suspend fun loadArtists() {
        artists.value = dao.artists().map { MusicArtist(it.catalogId, it.name, it.image) }
    }

    override suspend fun setFollowed(artist: MusicArtist, followed: Boolean) = mutex.withLock {
        if (artist.id.isBlank()) return@withLock
        if (followed) dao.follow(FollowedArtistEntity(artist.id, artist.name, artist.avatarUrl, nowEpochMs()))
        else dao.unfollow(artist.id)
        loadArtists()
    }

    private val _likedTracks = MutableStateFlow<List<MusicTrack>>(emptyList())
    override val likedTracks: StateFlow<List<MusicTrack>> = _likedTracks.asStateFlow()
    @Volatile private var likedTrackIds: Set<String> = emptySet()

    private val _musicHistory = MutableStateFlow<List<MusicTrack>>(emptyList())
    override val musicHistory: StateFlow<List<MusicTrack>> = _musicHistory.asStateFlow()

    private val _playlists = MutableStateFlow<List<MusicPlaylist>>(emptyList())
    override val playlists: StateFlow<List<MusicPlaylist>> = _playlists.asStateFlow()

    init {
        scope.launch {
            try {
                refreshAll()
            } finally {
                loaded.complete(Unit)
            }
        }
    }

    override suspend fun awaitLoaded() = loaded.await()

    suspend fun refreshAll() = mutex.withLock {
        reloadSubscriptionsLocked()
        reloadYouTubeSnapshotLocked()
        reloadVideosLocked()
        loadArtists()
        reloadMusicLocked()
    }

    // MARK: - Subscriptions

    override fun isSubscribed(channelId: String): Boolean =
        channelId in youtubeChannelIds || channelId in localChannelIds

    override fun isYouTubeSubscription(channelId: String): Boolean =
        channelId in youtubeChannelIds

    override suspend fun subscribe(channel: ChannelSummary) = mutex.withLock {
        if (!YouTubeID.isValidChannel(channel.id) || channel.id in localChannelIds) return
        dao.insertSubscription(
            SubscriptionEntity(
                channelId = channel.id,
                name = channel.name,
                avatarUrl = channel.avatarUrl,
                addedAtEpochMs = nowEpochMs(),
            )
        )
        reloadSubscriptionsLocked()
    }

    override suspend fun unsubscribe(channelId: String) = mutex.withLock {
        dao.deleteSubscription(channelId)
        reloadSubscriptionsLocked()
    }

    override suspend fun importTakeoutCsv(csvBytes: ByteArray): Int = mutex.withLock {
        val incoming = TakeoutCsvParser.parseChannels(csvBytes)
        val seen = localChannelIds.toMutableSet()
        val now = nowEpochMs()
        val toInsert = incoming.filter { seen.add(it.id) }.map { ch ->
            SubscriptionEntity(
                channelId = ch.id,
                name = ch.name,
                avatarUrl = ch.avatarUrl,
                addedAtEpochMs = now,
            )
        }
        if (toInsert.isEmpty()) return 0
        dao.insertSubscriptions(toInsert)
        reloadSubscriptionsLocked()
        toInsert.size
    }

    override suspend fun replaceYouTubeSubscriptions(incoming: List<ChannelSummary>, channel: ChannelSummary) = mutex.withLock {
        val seen = HashSet<String>()
        val valid = incoming.filter { YouTubeID.isValidChannel(it.id) && seen.add(it.id) }
        val now = nowEpochMs()
        dao.upsertYouTubeSubscriptions(
            YouTubeSubscriptionsEntity(
                singletonId = 1,
                accountId = channel.id,
                channelName = channel.name,
                channelsJson = json.encodeToString(valid),
                updatedAtEpochMs = now,
            )
        )
        youtubeChannels = valid
        youtubeChannelIds = valid.map { it.id }.toSet()
        _youTubeChannel.value = channel
        _youTubeUpdatedAt.value = now
        emitMergedSubscriptionsLocked()
    }

    override suspend fun clearYouTubeSubscriptions() = mutex.withLock {
        dao.clearYouTubeSubscriptions()
        youtubeChannels = emptyList()
        youtubeChannelIds = emptySet()
        _youTubeChannel.value = null
        _youTubeUpdatedAt.value = null
        emitMergedSubscriptionsLocked()
    }

    override fun hideYouTubeSubscriptions() {
        youtubeChannels = emptyList()
        youtubeChannelIds = emptySet()
        _youTubeChannel.value = null
        _youTubeUpdatedAt.value = null
        _subscriptions.value = localChannels
    }

    // MARK: - Playback Position

    override suspend fun savePosition(seconds: Double, videoId: String) {
        if (!seconds.isFinite() || seconds < 0 || videoId.isEmpty()) return
        withContext(Dispatchers.IO) {
            dao.upsertPosition(PlaybackPositionEntity(videoId = videoId, seconds = seconds, updatedAtEpochMs = nowEpochMs()))
        }
    }

    override suspend fun position(videoId: String): Double? = withContext(Dispatchers.IO) {
        dao.getPosition(videoId)
    }

    override fun positionFlow(videoId: String): Flow<Double?> = dao.observePosition(videoId)

    // MARK: - Watch Later & Watch History

    override fun isInWatchLater(videoId: String): Boolean = videoId in watchLaterIds

    override suspend fun setWatchLater(saved: Boolean, video: VideoSummary) = mutex.withLock {
        if (video.id.isEmpty()) return
        if (!saved) {
            removeVideosLocked(setOf(video.id), clearSaved = true, clearWatched = false)
            return
        }
        val existing = dao.getLibraryVideo(video.id)
        val existingVideo = existing?.let { decodeVideo(it.metadataJson) }
        val merged = mergeVideoMetadata(video, existingVideo)
        val now = nowEpochMs()
        dao.upsertLibraryVideo(
            LibraryVideoEntity(
                videoId = video.id,
                metadataJson = json.encodeToString(merged),
                watchedAtEpochMs = existing?.watchedAtEpochMs,
                savedAtEpochMs = existing?.savedAtEpochMs ?: now,
            )
        )
        reloadVideosLocked()
    }

    override suspend fun removeFromWatchLater(videoIds: Set<String>) = mutex.withLock {
        removeVideosLocked(videoIds, clearSaved = true, clearWatched = false)
    }

    override suspend fun recordWatch(video: VideoSummary) = mutex.withLock {
        if (video.id.isEmpty()) return
        val existing = dao.getLibraryVideo(video.id)
        val existingVideo = existing?.let { decodeVideo(it.metadataJson) }
        val merged = mergeVideoMetadata(video, existingVideo)
        val now = nowEpochMs()
        dao.upsertLibraryVideo(
            LibraryVideoEntity(
                videoId = video.id,
                metadataJson = json.encodeToString(merged),
                watchedAtEpochMs = now,
                savedAtEpochMs = existing?.savedAtEpochMs,
            )
        )
        reloadVideosLocked()
    }

    override suspend fun removeFromHistory(videoIds: Set<String>) = mutex.withLock {
        removeVideosLocked(videoIds, clearSaved = false, clearWatched = true)
    }

    override suspend fun clearHistory() = mutex.withLock {
        val allIds = _watchHistory.value.map { it.id }.toSet()
        removeVideosLocked(allIds, clearSaved = false, clearWatched = true)
    }

    private suspend fun removeVideosLocked(ids: Set<String>, clearSaved: Boolean, clearWatched: Boolean) {
        if (ids.isEmpty()) return
        for (id in ids) {
            val record = dao.getLibraryVideo(id) ?: continue
            val nextSaved = if (clearSaved) null else record.savedAtEpochMs
            val nextWatched = if (clearWatched) null else record.watchedAtEpochMs
            if (nextSaved == null && nextWatched == null) {
                dao.deleteLibraryVideo(id)
            } else {
                dao.upsertLibraryVideo(record.copy(savedAtEpochMs = nextSaved, watchedAtEpochMs = nextWatched))
            }
        }
        reloadVideosLocked()
    }

    // MARK: - Music Library

    override fun isTrackLiked(videoId: String): Boolean = videoId in likedTrackIds

    override suspend fun setLiked(liked: Boolean, track: MusicTrack) = mutex.withLock {
        if (track.id.isEmpty() || liked == isTrackLiked(track.id)) return
        val existing = dao.getMusicTrack(track.id)
        val merged = mergeTrackMetadata(track, existing?.let { decodeTrack(it.metadataJson) })
        val now = nowEpochMs()
        val nextLikedAt = if (liked) now else null
        val nextPlayedAt = existing?.playedAtEpochMs
        if (nextLikedAt == null && nextPlayedAt == null) {
            dao.deleteMusicTrack(track.id)
        } else {
            dao.upsertMusicTrack(
                MusicTrackEntity(
                    videoId = track.id,
                    metadataJson = json.encodeToString(merged),
                    likedAtEpochMs = nextLikedAt,
                    playedAtEpochMs = nextPlayedAt,
                    playCount = existing?.playCount ?: 0,
                )
            )
        }
        reloadMusicLocked()
    }

    override suspend fun recordMusicPlay(track: MusicTrack) = mutex.withLock {
        if (track.id.isEmpty()) return
        val existing = dao.getMusicTrack(track.id)
        val merged = mergeTrackMetadata(track, existing?.let { decodeTrack(it.metadataJson) })
        val now = nowEpochMs()
        dao.upsertMusicTrack(
            MusicTrackEntity(
                videoId = track.id,
                metadataJson = json.encodeToString(merged),
                likedAtEpochMs = existing?.likedAtEpochMs,
                playedAtEpochMs = now,
                playCount = (existing?.playCount ?: 0) + 1,
            )
        )
        reloadMusicLocked()
    }

    override suspend fun removeFromMusicHistory(videoIds: Set<String>) = mutex.withLock {
        if (videoIds.isEmpty()) return
        for (id in videoIds) {
            val record = dao.getMusicTrack(id) ?: continue
            if (record.likedAtEpochMs == null) {
                dao.deleteMusicTrack(id)
            } else {
                dao.upsertMusicTrack(record.copy(playedAtEpochMs = null))
            }
        }
        reloadMusicLocked()
    }

    override suspend fun createPlaylist(title: String, initialTracks: List<MusicTrack>): MusicPlaylist = mutex.withLock {
        val resolvedTitle = title.trim().ifEmpty { "New Playlist" }
        val now = nowEpochMs()
        val id = UUID.randomUUID().toString()
        dao.upsertMusicPlaylist(
            MusicPlaylistEntity(
                playlistId = id,
                title = resolvedTitle,
                tracksJson = json.encodeToString(initialTracks),
                createdAtEpochMs = now,
                updatedAtEpochMs = now,
            )
        )
        reloadMusicLocked()
        MusicPlaylist(
            id = id,
            title = resolvedTitle,
            subtitle = "Local playlist",
            artworkUrl = initialTracks.firstOrNull()?.effectiveArtworkUrl,
            tracks = initialTracks,
            isLocal = true,
            updatedAtEpochMs = now,
        )
    }

    override suspend fun renamePlaylist(id: String, title: String) = mutex.withLock {
        val trimmed = title.trim()
        if (trimmed.isEmpty()) return
        val record = dao.getMusicPlaylist(id) ?: return
        dao.upsertMusicPlaylist(record.copy(title = trimmed, updatedAtEpochMs = nowEpochMs()))
        reloadMusicLocked()
    }

    override suspend fun deletePlaylist(id: String) = mutex.withLock {
        dao.deleteMusicPlaylist(id)
        reloadMusicLocked()
    }

    override suspend fun addTrack(track: MusicTrack, playlistId: String) = mutex.withLock {
        mutatePlaylistLocked(playlistId) { tracks ->
            if (tracks.none { it.id == track.id }) tracks.add(track)
        }
    }

    override suspend fun removeTrack(videoId: String, playlistId: String) = mutex.withLock {
        mutatePlaylistLocked(playlistId) { tracks ->
            tracks.removeAll { it.id == videoId }
        }
    }

    override suspend fun moveTrack(playlistId: String, fromIndex: Int, toIndex: Int) = mutex.withLock {
        mutatePlaylistLocked(playlistId) { tracks ->
            if (fromIndex in tracks.indices && toIndex in tracks.indices && fromIndex != toIndex) {
                val moved = tracks.removeAt(fromIndex)
                tracks.add(toIndex, moved)
            }
        }
    }

    override suspend fun importMusicLibrary(
        likedTracks: List<MusicTrack>,
        playlists: List<ImportedMusicPlaylist>,
    ): MusicLibraryImportResult = mutex.withLock {
        var likedAdded = 0
        var playlistsCreated = 0
        var playlistsUpdated = 0
        var tracksAdded = 0
        val now = nowEpochMs()

        val seenLikes = HashSet<String>()
        val newLikes = likedTracks.filter { it.id.isNotEmpty() && !isTrackLiked(it.id) && seenLikes.add(it.id) }
        newLikes.forEachIndexed { offset, track ->
            val likedAt = now - offset
            val existing = dao.getMusicTrack(track.id)
            val merged = mergeTrackMetadata(track, existing?.let { decodeTrack(it.metadataJson) })
            dao.upsertMusicTrack(
                MusicTrackEntity(
                    videoId = track.id,
                    metadataJson = json.encodeToString(merged),
                    likedAtEpochMs = likedAt,
                    playedAtEpochMs = existing?.playedAtEpochMs,
                    playCount = existing?.playCount ?: 0,
                )
            )
            likedAdded++
        }

        for (imported in playlists) {
            val existing = dao.getMusicPlaylistBySourceId(imported.sourceId)
            val isNew = existing == null
            val currentTracks = existing?.let { decodeTracks(it.tracksJson) }?.toMutableList() ?: mutableListOf()
            val knownIds = currentTracks.map { it.id }.toMutableSet()
            val missing = imported.tracks.filter { it.id.isNotEmpty() && knownIds.add(it.id) }
            if (missing.isEmpty() && !isNew) continue
            currentTracks.addAll(missing)
            tracksAdded += missing.size
            if (isNew) playlistsCreated++ else playlistsUpdated++

            val resolvedTitle = imported.title.trim().ifEmpty { "New Playlist" }
            dao.upsertMusicPlaylist(
                MusicPlaylistEntity(
                    playlistId = existing?.playlistId ?: UUID.randomUUID().toString(),
                    title = existing?.title ?: resolvedTitle,
                    tracksJson = json.encodeToString(currentTracks),
                    createdAtEpochMs = existing?.createdAtEpochMs ?: now,
                    updatedAtEpochMs = now,
                    sourceId = imported.sourceId,
                )
            )
        }

        reloadMusicLocked()
        MusicLibraryImportResult(
            likedAdded = likedAdded,
            playlistsCreated = playlistsCreated,
            playlistsUpdated = playlistsUpdated,
            tracksAdded = tracksAdded,
        )
    }

    private suspend fun mutatePlaylistLocked(playlistId: String, mutate: (MutableList<MusicTrack>) -> Unit) {
        val record = dao.getMusicPlaylist(playlistId) ?: return
        val tracks = decodeTracks(record.tracksJson).toMutableList()
        mutate(tracks)
        dao.upsertMusicPlaylist(record.copy(tracksJson = json.encodeToString(tracks), updatedAtEpochMs = nowEpochMs()))
        reloadMusicLocked()
    }

    // MARK: - VideoTabStore

    override fun loadVideoTabs(): VideoTabsSnapshot {
        val entities = dao.getAllOpenTabsBlocking()
        val tabs = entities.mapNotNull { entity ->
            val video = decodeVideo(entity.metadataJson) ?: return@mapNotNull null
            VideoTab(
                video = video,
                addedAtEpochMs = entity.addedAtEpochMs,
                lastActiveAtEpochMs = entity.lastActiveAtEpochMs,
                isWatched = entity.watched,
            )
        }
        val activeId = entities.firstOrNull { it.isActive }?.videoId
        return VideoTabsSnapshot(tabs = tabs, activeId = activeId)
    }

    override fun saveVideoTabs(snapshot: VideoTabsSnapshot) {
        val entities = snapshot.tabs.mapIndexed { idx, tab ->
            OpenTabEntity(
                videoId = tab.id,
                metadataJson = json.encodeToString(tab.video),
                tabOrder = idx,
                addedAtEpochMs = tab.addedAtEpochMs,
                lastActiveAtEpochMs = tab.lastActiveAtEpochMs,
                watched = tab.isWatched,
                isActive = tab.id == snapshot.activeId,
            )
        }
        scope.launch {
            dao.replaceOpenTabsBlocking(entities)
        }
    }

    // MARK: - Reload Helpers

    private suspend fun reloadSubscriptionsLocked() {
        localChannels = dao.getAllSubscriptions().map {
            ChannelSummary(id = it.channelId, name = it.name, avatarUrl = it.avatarUrl)
        }
        localChannelIds = localChannels.map { it.id }.toSet()
        emitMergedSubscriptionsLocked()
    }

    private suspend fun reloadYouTubeSnapshotLocked() {
        val snapshot = dao.getYouTubeSubscriptions() ?: return
        val saved = runCatching { json.decodeFromString<List<ChannelSummary>>(snapshot.channelsJson) }.getOrNull() ?: return
        youtubeChannels = saved
        youtubeChannelIds = saved.map { it.id }.toSet()
        _youTubeChannel.value = ChannelSummary(id = snapshot.accountId, name = snapshot.channelName)
        _youTubeUpdatedAt.value = snapshot.updatedAtEpochMs
        emitMergedSubscriptionsLocked()
    }

    private fun emitMergedSubscriptionsLocked() {
        _subscriptions.value = youtubeChannels + localChannels.filter { it.id !in youtubeChannelIds }
    }

    private suspend fun reloadVideosLocked() {
        val records = dao.getAllLibraryVideos()
        val decoded = records.mapNotNull { r -> decodeVideo(r.metadataJson)?.let { Triple(it, r.watchedAtEpochMs, r.savedAtEpochMs) } }
        _watchHistory.value = decoded.filter { it.second != null }
            .sortedByDescending { it.second }
            .map { it.first }
        val later = decoded.filter { it.third != null }
            .sortedByDescending { it.third }
            .map { it.first }
        _watchLater.value = later
        watchLaterIds = later.map { it.id }.toSet()
    }

    private suspend fun reloadMusicLocked() {
        val records = dao.getAllMusicTracks()
        val decoded = records.mapNotNull { r -> decodeTrack(r.metadataJson)?.let { Triple(it, r.likedAtEpochMs, r.playedAtEpochMs) } }
        val liked = decoded.filter { it.second != null }.sortedByDescending { it.second }.map { it.first }
        _likedTracks.value = liked
        likedTrackIds = liked.map { it.id }.toSet()
        _musicHistory.value = decoded.filter { it.third != null }.sortedByDescending { it.third }.map { it.first }

        _playlists.value = dao.getAllMusicPlaylists().map { r ->
            val tracks = decodeTracks(r.tracksJson)
            MusicPlaylist(
                id = r.playlistId,
                title = r.title,
                subtitle = "Local playlist",
                artworkUrl = tracks.firstOrNull()?.effectiveArtworkUrl,
                tracks = tracks,
                isLocal = true,
                updatedAtEpochMs = r.updatedAtEpochMs,
            )
        }
    }

    private fun decodeVideo(raw: String): VideoSummary? = runCatching { json.decodeFromString<VideoSummary>(raw) }.getOrNull()
    private fun decodeTrack(raw: String): MusicTrack? = runCatching { json.decodeFromString<MusicTrack>(raw) }.getOrNull()
    private fun decodeTracks(raw: String): List<MusicTrack> =
        runCatching { json.decodeFromString<List<MusicTrack>>(raw) }.getOrDefault(emptyList())

    private fun mergeVideoMetadata(incoming: VideoSummary, existing: VideoSummary?): VideoSummary {
        if (existing == null) return incoming
        val isFallbackTitle = incoming.title.isEmpty() ||
            incoming.title == "YouTube Video · ${incoming.id}" ||
            incoming.title == "Vidéo YouTube · ${incoming.id}"
        return VideoSummary(
            id = incoming.id,
            title = if (isFallbackTitle && existing.title.isNotEmpty()) existing.title else incoming.title,
            channelId = incoming.channelId.ifEmpty { existing.channelId },
            channelName = incoming.channelName.ifEmpty { existing.channelName },
            thumbnailUrl = incoming.thumbnailUrl ?: existing.thumbnailUrl,
            durationSeconds = incoming.durationSeconds ?: existing.durationSeconds,
            publishedAtEpochMs = incoming.publishedAtEpochMs ?: existing.publishedAtEpochMs,
            viewCount = incoming.viewCount ?: existing.viewCount,
        )
    }

    private fun mergeTrackMetadata(incoming: MusicTrack, existing: MusicTrack?): MusicTrack {
        if (existing == null) return incoming
        return MusicTrack(
            id = incoming.id,
            title = incoming.title.ifEmpty { existing.title },
            artist = incoming.artist.ifEmpty { existing.artist },
            artistId = incoming.artistId ?: existing.artistId,
            album = incoming.album ?: existing.album,
            albumId = incoming.albumId ?: existing.albumId,
            artworkUrl = incoming.artworkUrl ?: existing.artworkUrl,
            durationSeconds = incoming.durationSeconds ?: existing.durationSeconds,
            isExplicit = incoming.isExplicit || existing.isExplicit,
        )
    }
}
