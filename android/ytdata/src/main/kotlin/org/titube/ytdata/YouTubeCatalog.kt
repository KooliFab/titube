package org.titube.ytdata

import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonObject
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.titube.core.Page
import org.titube.core.SearchResult
import org.titube.core.VideoCatalog
import org.titube.core.VideoCommentsPage
import org.titube.core.VideoDetails
import org.titube.core.VideoSummary
import java.util.Locale

class YouTubeCatalog(
    private val transport: CatalogTransport = DefaultCatalogHttp.createTransport(),
    private val nowEpochMs: () -> Long = { System.currentTimeMillis() },
    private val languageCode: String = Locale.getDefault().language.ifEmpty { "en" },
    private val regionCode: String = Locale.getDefault().country.ifEmpty { "US" },
) : VideoCatalog {
    private val uploads = UploadFeedCache(transport, nowEpochMs)

    override suspend fun search(query: String, token: String?): Page<SearchResult> {
        val trimmed = query.trim()
        if (trimmed.isEmpty() && token == null) return Page(emptyList())
        val params = if (token != null) mapOf("continuation" to token) else mapOf("query" to trimmed)
        val root = call("search", params)
        return CatalogParser(nowEpochMs()).search(root, continuation = token)
    }

    override suspend fun details(videoId: String): VideoDetails {
        val root = call("next", mapOf("videoId" to videoId))
        return CatalogParser(nowEpochMs()).details(root, videoId = videoId)
    }

    override suspend fun comments(token: String): VideoCommentsPage {
        val root = call("next", mapOf("continuation" to token))
        return CommentsParser().parse(root, currentToken = token)
    }

    override suspend fun channelVideos(channelId: String, token: String?): Page<VideoSummary> {
        val params = if (token != null) {
            mapOf("continuation" to token)
        } else {
            mapOf("browseId" to channelId, "params" to "EgZ2aWRlb3PyBgQKAjoA")
        }
        val root = call("browse", params)
        return CatalogParser(nowEpochMs()).channelVideos(root, channelId = channelId, continuation = token)
    }

    override suspend fun latestUploads(channelIds: List<String>): List<VideoSummary> =
        uploads.latest(channelIds)

    private suspend fun call(endpoint: String, params: Map<String, String>): JsonNode {
        val bodyJson = buildJsonObject {
            for ((k, v) in params) put(k, JsonPrimitive(v))
            putJsonObject("context") {
                putJsonObject("client") {
                    put("clientName", "WEB")
                    put("clientVersion", WEB_CLIENT_VERSION)
                    put("hl", languageCode)
                    put("gl", regionCode)
                }
            }
        }
        val request = Request.Builder()
            .url("$BASE_URL/youtubei/v1/$endpoint?prettyPrint=false")
            .post(bodyJson.toString().toRequestBody(JSON_MEDIA_TYPE))
            .header("User-Agent", USER_AGENT)
            .header("X-YouTube-Client-Name", "1")
            .header("X-YouTube-Client-Version", WEB_CLIENT_VERSION)
            .header("Origin", BASE_URL)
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
        private const val BASE_URL = "https://www.youtube.com"
        private const val WEB_CLIENT_VERSION = "2.20261119.07.00"
        private const val USER_AGENT =
            "Mozilla/5.0 (Linux; Android 15; Pixel 9) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/142.0.0.0 Mobile Safari/537.36"
        private val JSON_MEDIA_TYPE = "application/json; charset=utf-8".toMediaType()
    }
}
