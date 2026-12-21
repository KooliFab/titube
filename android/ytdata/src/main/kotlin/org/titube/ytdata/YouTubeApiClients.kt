package org.titube.ytdata

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.serialization.Serializable
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.Request
import org.titube.core.ChannelSummary
import org.titube.core.ImportedMusicPlaylist
import org.titube.core.MusicLibraryImportResult
import org.titube.core.MusicLibraryStore
import org.titube.core.MusicTrack
import org.titube.core.YouTubeAccountPlaylist
import org.titube.core.YouTubeID
import org.titube.core.YouTubeMusicLibraryFetching
import org.titube.core.YouTubeOAuthBackend
import org.titube.core.YouTubeOAuthSession
import org.titube.core.YouTubeSubscriptionStore
import org.titube.core.YouTubeSubscriptionsFetching

class YouTubeSubscriptionsClient(
    private val transport: CatalogTransport = DefaultCatalogHttp.createTransport(),
) : YouTubeSubscriptionsFetching {

    override suspend fun authorizedChannel(accessToken: String): ChannelSummary? {
        val page = fetch<ChannelPage>("channels", emptyList(), accessToken)
        if (page.items.isEmpty()) return null
        if (page.items.size != 1 || page.nextPageToken != null) throw CatalogError.InvalidResponse
        val item = page.items.first()
        if (item.id.isEmpty()) throw CatalogError.InvalidResponse
        return ChannelSummary(
            id = item.id,
            name = item.snippet.title,
            avatarUrl = item.snippet.thumbnails.preferredUrl(),
        )
    }

    override suspend fun subscriptions(accessToken: String, channelId: String): List<ChannelSummary> {
        val channels = ArrayList<ChannelSummary>()
        val seenIds = HashSet<String>()
        val seenTokens = HashSet<String>()
        var token: String? = null
        do {
            val page = fetch<SubscriptionPage>("subscriptions", emptyList(), accessToken, token)
            for (item in page.items) {
                val snippet = item.snippet
                if (snippet.channelId != channelId) throw CatalogError.InvalidResponse
                val id = snippet.resourceId.channelId
                if (id.isNotEmpty() && seenIds.add(id)) {
                    channels.add(
                        ChannelSummary(
                            id = id,
                            name = snippet.title,
                            avatarUrl = snippet.thumbnails.preferredUrl(),
                        )
                    )
                }
            }
            token = page.nextPageToken
            if (token != null && (token.isEmpty() || !seenTokens.add(token))) {
                throw CatalogError.InvalidResponse
            }
        } while (token != null)
        return channels
    }

    private suspend inline fun <reified T> fetch(
        resource: String,
        extraParams: List<Pair<String, String>>,
        accessToken: String,
        token: String? = null,
    ): T {
        val url = "https://www.googleapis.com/youtube/v3/$resource".toHttpUrl().newBuilder().apply {
            addQueryParameter("part", "snippet")
            addQueryParameter("mine", "true")
            addQueryParameter("maxResults", "50")
            for ((k, v) in extraParams) addQueryParameter(k, v)
            if (token != null) addQueryParameter("pageToken", token)
        }.build()
        val request = Request.Builder()
            .url(url)
            .header("Authorization", "Bearer $accessToken")
            .get()
            .build()
        val data = catalogResponse(request, transport)
        return JsonNode.json.decodeFromString(data.decodeToString())
    }

    companion object {
        const val SCOPE = "https://www.googleapis.com/auth/youtube.readonly"
    }

    @Serializable
    private data class ChannelPage(val nextPageToken: String? = null, val items: List<Item> = emptyList()) {
        @Serializable
        data class Item(val id: String, val snippet: Snippet)
        @Serializable
        data class Snippet(val title: String, val thumbnails: Map<String, ApiThumbnail>? = null)
    }

    @Serializable
    private data class SubscriptionPage(val nextPageToken: String? = null, val items: List<Item> = emptyList()) {
        @Serializable
        data class Item(val snippet: Snippet)
        @Serializable
        data class Snippet(
            val title: String,
            val channelId: String,
            val resourceId: Resource,
            val thumbnails: Map<String, ApiThumbnail>? = null,
        )
        @Serializable
        data class Resource(val channelId: String)
    }
}

class YouTubeMusicLibraryClient(
    private val transport: CatalogTransport = DefaultCatalogHttp.createTransport(),
) : YouTubeMusicLibraryFetching {

    override suspend fun playlists(accessToken: String): List<YouTubeAccountPlaylist> {
        val pages = fetchPages<PlaylistPage>(
            "playlists",
            listOf("part" to "snippet,contentDetails", "mine" to "true"),
            accessToken,
        )
        val seen = HashSet<String>()
        return pages.flatMap { it.items }.mapNotNull { item ->
            if (item.id.isEmpty() || !seen.add(item.id)) return@mapNotNull null
            YouTubeAccountPlaylist(
                id = item.id,
                title = item.snippet.title,
                itemCount = item.contentDetails?.itemCount ?: 0,
            )
        }
    }

    override suspend fun tracks(accessToken: String, playlistId: String): List<MusicTrack> {
        val pages = fetchPages<PlaylistItemPage>(
            "playlistItems",
            listOf("part" to "snippet", "playlistId" to playlistId),
            accessToken,
        )
        val seen = HashSet<String>()
        return pages.flatMap { it.items }.mapNotNull { item ->
            val snippet = item.snippet
            val id = snippet.resourceId.videoId ?: return@mapNotNull null
            val owner = snippet.videoOwnerChannelTitle?.takeIf { it.isNotEmpty() } ?: return@mapNotNull null
            if (!YouTubeID.isValidVideo(id) || !seen.add(id)) return@mapNotNull null
            buildTrack(id, snippet.title, owner, snippet.videoOwnerChannelId, snippet.thumbnails, null)
        }
    }

    override suspend fun likedMusic(accessToken: String): List<MusicTrack> {
        val pages = fetchPages<VideoPage>(
            "videos",
            listOf("part" to "snippet,contentDetails", "myRating" to "like"),
            accessToken,
        )
        val seen = HashSet<String>()
        return pages.flatMap { it.items }.mapNotNull { item ->
            if (item.snippet.categoryId != MUSIC_CATEGORY_ID || !YouTubeID.isValidVideo(item.id) || !seen.add(item.id)) {
                return@mapNotNull null
            }
            buildTrack(
                id = item.id,
                title = item.snippet.title,
                channel = item.snippet.channelTitle,
                channelId = item.snippet.channelId,
                thumbnails = item.snippet.thumbnails,
                duration = parseIso8601Seconds(item.contentDetails?.duration),
            )
        }
    }

    private suspend inline fun <reified T : PagedApiResponse> fetchPages(
        resource: String,
        params: List<Pair<String, String>>,
        accessToken: String,
    ): List<T> {
        val pages = ArrayList<T>()
        val seenTokens = HashSet<String>()
        var token: String? = null
        do {
            if (pages.size >= MAX_PAGES) break
            val url = "https://www.googleapis.com/youtube/v3/$resource".toHttpUrl().newBuilder().apply {
                for ((k, v) in params) addQueryParameter(k, v)
                addQueryParameter("maxResults", "50")
                if (token != null) addQueryParameter("pageToken", token)
            }.build()
            val req = Request.Builder()
                .url(url)
                .header("Authorization", "Bearer $accessToken")
                .get()
                .build()
            val body = catalogResponse(req, transport)
            val page = JsonNode.json.decodeFromString<T>(body.decodeToString())
            pages.add(page)
            token = page.nextPageToken
            if (token != null && (token.isEmpty() || !seenTokens.add(token))) {
                throw CatalogError.InvalidResponse
            }
        } while (token != null)
        return pages
    }

    private fun buildTrack(
        id: String,
        title: String,
        channel: String,
        channelId: String?,
        thumbnails: Map<String, ApiThumbnail>?,
        duration: Double?,
    ): MusicTrack {
        val topicSuffix = " - Topic"
        val isTopic = channel.endsWith(topicSuffix)
        return MusicTrack(
            id = id,
            title = title,
            artist = if (isTopic) channel.removeSuffix(topicSuffix) else channel,
            artistId = if (isTopic) channelId else null,
            artworkUrl = thumbnails.preferredUrl(preferHigh = true),
            durationSeconds = duration,
        )
    }

    companion object {
        const val MUSIC_CATEGORY_ID = "10"
        const val MAX_PAGES = 100

        fun parseIso8601Seconds(text: String?): Double? {
            if (text == null || !text.startsWith("P")) return null
            var total = 0.0
            val number = StringBuilder()
            var inTime = false
            for (ch in text.drop(1)) {
                if (ch.isDigit() || ch == '.') {
                    number.append(ch)
                    continue
                }
                if (ch == 'T') {
                    inTime = true
                    continue
                }
                val value = number.toString().toDoubleOrNull() ?: return null
                number.setLength(0)
                when {
                    ch == 'D' && !inTime -> total += value * 86_400.0
                    ch == 'H' && inTime -> total += value * 3_600.0
                    ch == 'M' && inTime -> total += value * 60.0
                    ch == 'S' && inTime -> total += value
                    else -> return null
                }
            }
            return if (number.isEmpty() && total > 0.0) total else null
        }
    }

    private interface PagedApiResponse {
        val nextPageToken: String?
    }

    @Serializable
    private data class PlaylistPage(
        override val nextPageToken: String? = null,
        val items: List<Item> = emptyList(),
    ) : PagedApiResponse {
        @Serializable
        data class Item(val id: String, val snippet: Snippet, val contentDetails: Details? = null)
        @Serializable
        data class Snippet(val title: String, val thumbnails: Map<String, ApiThumbnail>? = null)
        @Serializable
        data class Details(val itemCount: Int? = null)
    }

    @Serializable
    private data class PlaylistItemPage(
        override val nextPageToken: String? = null,
        val items: List<Item> = emptyList(),
    ) : PagedApiResponse {
        @Serializable
        data class Item(val snippet: Snippet)
        @Serializable
        data class Snippet(
            val title: String,
            val videoOwnerChannelTitle: String? = null,
            val videoOwnerChannelId: String? = null,
            val thumbnails: Map<String, ApiThumbnail>? = null,
            val resourceId: Resource,
        )
        @Serializable
        data class Resource(val videoId: String? = null)
    }

    @Serializable
    private data class VideoPage(
        override val nextPageToken: String? = null,
        val items: List<Item> = emptyList(),
    ) : PagedApiResponse {
        @Serializable
        data class Item(val id: String, val snippet: Snippet, val contentDetails: Details? = null)
        @Serializable
        data class Snippet(
            val title: String,
            val channelTitle: String,
            val channelId: String? = null,
            val categoryId: String? = null,
            val thumbnails: Map<String, ApiThumbnail>? = null,
        )
        @Serializable
        data class Details(val duration: String? = null)
    }
}

@Serializable
private data class ApiThumbnail(val url: String? = null)

private fun Map<String, ApiThumbnail>?.preferredUrl(preferHigh: Boolean = false): String? {
    if (this == null) return null
    return if (preferHigh) {
        this["high"]?.url ?: this["medium"]?.url ?: this["default"]?.url
    } else {
        this["medium"]?.url ?: this["default"]?.url
    }
}

data class YouTubeSyncState(
    val isConfigured: Boolean = false,
    val isSignedIn: Boolean = false,
    val isBusy: Boolean = false,
    val channel: ChannelSummary? = null,
    val lastSyncedEpochMs: Long? = null,
    val errorMessage: String? = null,
)

class YouTubeSubscriptionSync(
    private val store: YouTubeSubscriptionStore,
    private val auth: YouTubeOAuthBackend,
    private val client: YouTubeSubscriptionsFetching = YouTubeSubscriptionsClient(),
) {
    private var session: YouTubeOAuthSession? = null
    private val _state = MutableStateFlow(YouTubeSyncState(isConfigured = auth.isConfigured))
    val state: StateFlow<YouTubeSyncState> = _state.asStateFlow()

    init {
        val saved = auth.loadSaved()
        if (saved != null && saved.second.isAuthorized) {
            session = saved.second
            _state.value = YouTubeSyncState(
                isConfigured = auth.isConfigured,
                isSignedIn = true,
                channel = store.youTubeChannel.value,
                lastSyncedEpochMs = store.youTubeSubscriptionsUpdatedAtEpochMs.value,
            )
        }
    }

    suspend fun freshAccessToken(): String? = session?.freshAccessToken()

    suspend fun connect(): ChannelSummary? {
        if (!auth.isConfigured || _state.value.isBusy) return null
        _state.value = _state.value.copy(isBusy = true, errorMessage = null)
        return try {
            val authorized = auth.authorize()
            val token = authorized.freshAccessToken()
            val channel = client.authorizedChannel(token)
                ?: throw IllegalStateException("No YouTube channel is associated with this Google account.")
            val subs = client.subscriptions(token, channel.id)
            auth.save(authorized, channel.id)
            store.replaceYouTubeSubscriptions(subs, channel)
            session = authorized
            _state.value = YouTubeSyncState(
                isConfigured = true,
                isSignedIn = true,
                isBusy = false,
                channel = channel,
                lastSyncedEpochMs = System.currentTimeMillis(),
            )
            channel
        } catch (e: Exception) {
            _state.value = _state.value.copy(isBusy = false, errorMessage = e.message)
            null
        }
    }

    suspend fun refresh() {
        val activeSession = session ?: return
        if (_state.value.isBusy) return
        _state.value = _state.value.copy(isBusy = true, errorMessage = null)
        try {
            val token = activeSession.freshAccessToken()
            val channel = client.authorizedChannel(token) ?: store.youTubeChannel.value ?: return
            val subs = client.subscriptions(token, channel.id)
            store.replaceYouTubeSubscriptions(subs, channel)
            _state.value = _state.value.copy(
                isSignedIn = true,
                isBusy = false,
                channel = channel,
                lastSyncedEpochMs = System.currentTimeMillis(),
            )
        } catch (e: Exception) {
            _state.value = _state.value.copy(isBusy = false, errorMessage = e.message)
        }
    }

    suspend fun disconnect() {
        session = null
        runCatching { auth.removeSaved() }
        store.clearYouTubeSubscriptions()
        _state.value = YouTubeSyncState(isConfigured = auth.isConfigured)
    }
}

class YouTubeMusicImport(
    private val sync: YouTubeSubscriptionSync,
    private val musicLibrary: MusicLibraryStore,
    private val client: YouTubeMusicLibraryFetching = YouTubeMusicLibraryClient(),
) {
    suspend fun importAll(): MusicLibraryImportResult {
        val token = sync.freshAccessToken()
            ?: throw IllegalStateException("Connect a Google account first to import YouTube Music.")
        val liked = client.likedMusic(token)
        val remotePlaylists = client.playlists(token)
        val importedPlaylists = remotePlaylists.map { pl ->
            ImportedMusicPlaylist(
                sourceId = pl.id,
                title = pl.title,
                tracks = client.tracks(token, pl.id),
            )
        }
        return musicLibrary.importMusicLibrary(likedTracks = liked, playlists = importedPlaylists)
    }
}
