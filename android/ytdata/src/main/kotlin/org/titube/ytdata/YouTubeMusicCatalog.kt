package org.titube.ytdata

import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonObject
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.titube.core.MusicAlbum
import org.titube.core.MusicArtist
import org.titube.core.MusicCatalog
import org.titube.core.MusicHomeFeed
import org.titube.core.MusicLyrics
import org.titube.core.MusicMood
import org.titube.core.MusicPlaylist
import org.titube.core.MusicSearchFilter
import org.titube.core.MusicSearchResult
import org.titube.core.MusicTrack
import org.titube.core.Page
import org.titube.core.YouTubeID
import java.util.Locale

class YouTubeMusicCatalog(
    private val transport: CatalogTransport = DefaultCatalogHttp.createTransport(),
    private val languageCode: String = Locale.getDefault().language.ifEmpty { "en" },
    private val regionCode: String = Locale.getDefault().country.ifEmpty { "US" },
) : MusicCatalog {

    override suspend fun homeFeed(mood: MusicMood?): MusicHomeFeed {
        val params = LinkedHashMap<String, JsonElement>()
        params["browseId"] = JsonPrimitive("FEmusic_home")
        if (!mood?.params.isNullOrEmpty()) {
            params["params"] = JsonPrimitive(mood!!.params!!)
        }
        val root = call("browse", params)
        var feed = MusicCatalogParser.parseHomeFeed(root)

        if (feed.quickPicks.isEmpty()) {
            if (mood != null && mood.id != MusicMood.ALL.id && mood.queryHint.isNotEmpty()) {
                val fallback = search(mood.queryHint, MusicSearchFilter.SONGS, null)
                val candidates = fallback.items.mapNotNull { (it as? MusicSearchResult.Track)?.track }
                val fullLength = candidates.filter { (it.durationSeconds ?: 180.0) >= 45.0 }
                feed = feed.copy(quickPicks = (fullLength.ifEmpty { candidates }).take(24))
            } else {
                val exploreRoot = runCatching {
                    call("browse", mapOf("browseId" to JsonPrimitive("FEmusic_explore")))
                }.getOrNull()
                if (exploreRoot != null) {
                    val exploreFeed = MusicCatalogParser.parseHomeFeed(exploreRoot)
                    val candidates = exploreFeed.quickPicks.filter { (it.durationSeconds ?: 180.0) >= 45.0 }
                    if (candidates.isNotEmpty()) {
                        feed = feed.copy(quickPicks = candidates.take(24))
                    }
                }
                if (feed.quickPicks.isEmpty()) {
                    val fallback = runCatching { search("Top hits pop", MusicSearchFilter.SONGS, null) }.getOrNull()
                    if (fallback != null) {
                        val candidates = fallback.items.mapNotNull { (it as? MusicSearchResult.Track)?.track }
                        val fullLength = candidates.filter { (it.durationSeconds ?: 180.0) >= 45.0 }
                        feed = feed.copy(quickPicks = (fullLength.ifEmpty { candidates }).take(24))
                    }
                }
            }
        }
        return feed
    }

    override suspend fun search(
        query: String,
        filter: MusicSearchFilter,
        token: String?,
    ): Page<MusicSearchResult> {
        val trimmed = query.trim()
        if (trimmed.isEmpty() && token == null) return Page(emptyList())

        val payload = LinkedHashMap<String, JsonElement>()
        if (token != null) {
            payload["continuation"] = JsonPrimitive(token)
        } else {
            payload["query"] = JsonPrimitive(trimmed)
            searchParam(filter)?.let { payload["params"] = JsonPrimitive(it) }
        }
        val root = call("search", payload)
        return MusicCatalogParser.parseSearch(root, filter)
    }

    override suspend fun radioQueue(videoId: String): List<MusicTrack> {
        if (!YouTubeID.isValidVideo(videoId)) return emptyList()
        val root = call(
            "next",
            mapOf(
                "videoId" to JsonPrimitive(videoId),
                "playlistId" to JsonPrimitive("RDAMVM$videoId"),
                "isAudioOnly" to JsonPrimitive(true),
            ),
        )
        return MusicCatalogParser.parsePlaylistPanel(root, excludingVideoId = videoId)
    }

    override suspend fun lyrics(videoId: String): MusicLyrics? {
        if (!YouTubeID.isValidVideo(videoId)) return null
        val nextRoot = call(
            "next",
            mapOf(
                "videoId" to JsonPrimitive(videoId),
                "isAudioOnly" to JsonPrimitive(true),
            ),
        )
        val browseId = MusicCatalogParser.parseLyricsBrowseId(nextRoot) ?: return null
        val lyricsRoot = call("browse", mapOf("browseId" to JsonPrimitive(browseId)))
        return MusicCatalogParser.parseLyrics(lyricsRoot)
    }

    override suspend fun related(videoId: String): List<MusicTrack> {
        if (!YouTubeID.isValidVideo(videoId)) return emptyList()
        val nextRoot = call(
            "next",
            mapOf(
                "videoId" to JsonPrimitive(videoId),
                "isAudioOnly" to JsonPrimitive(true),
            ),
        )
        val browseId = MusicCatalogParser.parseRelatedBrowseId(nextRoot)
        if (browseId != null) {
            val relatedRoot = call("browse", mapOf("browseId" to JsonPrimitive(browseId)))
            val tracks = MusicCatalogParser.parseTracks(relatedRoot).filter { it.id != videoId }
            if (tracks.isNotEmpty()) return tracks
        }
        return radioQueue(videoId)
    }

    override suspend fun playlist(id: String): MusicPlaylist {
        val browseId = if (id.startsWith("VL") || id.startsWith("FE")) id else "VL$id"
        val root = call("browse", mapOf("browseId" to JsonPrimitive(browseId)))
        return MusicCatalogParser.parsePlaylist(root, id)
    }

    override suspend fun artist(id: String): MusicArtist {
        val root = call("browse", mapOf("browseId" to JsonPrimitive(id)))
        return MusicCatalogParser.parseArtist(root, id)
    }

    override suspend fun album(id: String): MusicAlbum {
        val root = call("browse", mapOf("browseId" to JsonPrimitive(id)))
        return MusicCatalogParser.parseAlbum(root, id)
    }

    private suspend fun call(endpoint: String, params: Map<String, JsonElement>): JsonNode {
        val bodyJson = buildJsonObject {
            for ((k, v) in params) put(k, v)
            putJsonObject("context") {
                putJsonObject("client") {
                    put("clientName", "WEB_REMIX")
                    put("clientVersion", CLIENT_VERSION)
                    put("hl", languageCode)
                    put("gl", regionCode)
                }
            }
        }
        val request = Request.Builder()
            .url("$BASE_URL/youtubei/v1/$endpoint?prettyPrint=false")
            .post(bodyJson.toString().toRequestBody(JSON_MEDIA_TYPE))
            .header("User-Agent", USER_AGENT)
            .header("X-YouTube-Client-Name", "67")
            .header("X-YouTube-Client-Version", CLIENT_VERSION)
            .header("Origin", BASE_URL)
            .header("Referer", "$BASE_URL/")
            .build()

        val bytes = catalogResponse(request, transport)
        val root = JsonNode.parse(bytes.decodeToString()) ?: throw CatalogError.InvalidResponse
        if (root.element !is JsonObject) throw CatalogError.InvalidResponse
        if (root["error"].exists) {
            root["error"]["code"].int?.let { throw CatalogError.HttpStatus(it) }
            throw CatalogError.InvalidResponse
        }
        return root
    }

    companion object {
        private const val BASE_URL = "https://music.youtube.com"
        private const val CLIENT_VERSION = "1.20261119.01.00"
        private const val USER_AGENT =
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/142.0.0.0 Safari/537.36"
        private val JSON_MEDIA_TYPE = "application/json; charset=utf-8".toMediaType()

        private fun searchParam(filter: MusicSearchFilter): String? = when (filter) {
            MusicSearchFilter.ALL -> null
            MusicSearchFilter.SONGS -> "EgWKAQIIAWoKEAkQBRAKEAMQBA=="
            MusicSearchFilter.ALBUMS -> "EgWKAQIYAWoKEAkQBRAKEAMQBA=="
            MusicSearchFilter.ARTISTS -> "EgWKAQIgAWoKEAkQBRAKEAMQBA=="
            MusicSearchFilter.PLAYLISTS -> "EgWKAQIoAWoKEAkQBRAKEAMQBA=="
        }
    }
}
