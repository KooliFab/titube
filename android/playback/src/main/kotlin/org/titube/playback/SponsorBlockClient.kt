package org.titube.playback

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import okhttp3.Request
import org.titube.core.SponsorBlockCategory
import org.titube.core.SponsorBlockSegment
import java.io.IOException
import java.security.MessageDigest
import java.util.concurrent.TimeUnit

class SponsorBlockClient(
    private val baseUrl: String = "https://sponsor.ajay.app",
    private val client: OkHttpClient = defaultClient(),
) {
    private val json = Json { ignoreUnknownKeys = true }

    suspend fun detailedSegments(
        videoId: String,
        categories: Set<SponsorBlockCategory> = SponsorBlockCategory.videoDefaults.toSet(),
    ): List<SponsorBlockSegment> {
        val ordered = SponsorBlockCategory.entries.filter { it in categories }
        if (ordered.isEmpty() || videoId.isEmpty()) return emptyList()

        val prefix = sha256HexPrefix(videoId)
        val url = "$baseUrl/api/skipSegments/$prefix".toHttpUrl().newBuilder().apply {
            for (cat in ordered) addQueryParameter("category", cat.rawValue)
            addQueryParameter("actionType", "skip")
        }.build()

        val request = Request.Builder().url(url).get().build()
        val bodyText = withContext(Dispatchers.IO) {
            client.newCall(request).execute().use { resp ->
                if (resp.code == 404) return@withContext null
                if (resp.code != 200) throw IOException("SponsorBlock HTTP ${resp.code}")
                resp.body?.string().orEmpty()
            }
        } ?: return emptyList()

        val videos = json.decodeFromString<List<VideoEntry>>(bodyText)
        val match = videos.firstOrNull { it.videoID == videoId } ?: return emptyList()
        val allowed = ordered.map { it.rawValue }.toSet()

        val parsed = match.segments.mapNotNull { entry ->
            if (entry.actionType != "skip" || entry.category !in allowed || entry.segment.size != 2) {
                return@mapNotNull null
            }
            val category = SponsorBlockCategory.fromRaw(entry.category) ?: return@mapNotNull null
            val start = entry.segment[0]
            val end = entry.segment[1]
            if (!start.isFinite() || !end.isFinite() || start < 0.0 || end <= start) return@mapNotNull null
            SponsorBlockSegment(category = category, startSeconds = start, endSeconds = end)
        }.sortedBy { it.startSeconds }

        val merged = ArrayList<SponsorBlockSegment>()
        for (item in parsed) {
            val last = merged.lastOrNull()
            if (last != null && item.startSeconds <= last.endSeconds) {
                merged[merged.lastIndex] = last.copy(endSeconds = maxOf(last.endSeconds, item.endSeconds))
            } else {
                merged.add(item)
            }
        }
        return merged
    }

    companion object {
        fun sha256HexPrefix(videoId: String): String {
            val digest = MessageDigest.getInstance("SHA-256").digest(videoId.toByteArray(Charsets.UTF_8))
            return "%02x%02x".format(digest[0], digest[1])
        }

        private fun defaultClient(): OkHttpClient = OkHttpClient.Builder()
            .connectTimeout(6, TimeUnit.SECONDS)
            .readTimeout(6, TimeUnit.SECONDS)
            .addInterceptor { chain ->
                val req = chain.request()
                if (!req.url.isHttps) throw IOException("SponsorBlock requires HTTPS")
                chain.proceed(req)
            }
            .build()
    }

    @Serializable
    private data class VideoEntry(
        val videoID: String,
        val segments: List<SegmentEntry> = emptyList(),
    )

    @Serializable
    private data class SegmentEntry(
        val category: String,
        val actionType: String,
        val segment: List<Double>,
    )
}
