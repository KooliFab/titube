package org.titube.playback

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.schabi.newpipe.extractor.NewPipe
import org.schabi.newpipe.extractor.ServiceList
import org.schabi.newpipe.extractor.downloader.Downloader
import org.schabi.newpipe.extractor.downloader.Response
import org.schabi.newpipe.extractor.exceptions.ReCaptchaException
import org.schabi.newpipe.extractor.stream.AudioStream
import org.schabi.newpipe.extractor.stream.AudioTrackType
import org.schabi.newpipe.extractor.stream.DeliveryMethod
import org.schabi.newpipe.extractor.stream.StreamExtractor
import org.schabi.newpipe.extractor.stream.VideoStream
import org.titube.core.OfflineQuality
import org.titube.core.ResolvedAudioStream
import org.titube.core.ResolvedMediaStream
import org.titube.core.ResolvedSubtitleTrack
import org.titube.core.StreamResolver
import org.titube.core.YouTubeID
import java.io.IOException
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import org.schabi.newpipe.extractor.downloader.Request as NewPipeRequest

class NewPipeStreamResolver(
    private val httpClient: OkHttpClient = defaultHttpClient(),
) : StreamResolver {

    private val innerTubeFallback = InnerTubeDirectResolver(httpClient)

    init {
        ensureNewPipeInitialized(httpClient)
    }

    override suspend fun resolve(videoId: String, maxHeight: Int): ResolvedMediaStream = withContext(Dispatchers.IO) {
        if (!YouTubeID.isValidVideo(videoId)) throw IOException("Invalid video ID: $videoId")
        runCatching { innerTubeFallback.resolve(videoId, maxHeight) }
            .recoverCatching { resolveWithNewPipe(videoId, maxHeight) }
            .getOrThrow()
    }

    override suspend fun resolveAudioOnly(videoId: String): ResolvedAudioStream = withContext(Dispatchers.IO) {
        if (!YouTubeID.isValidVideo(videoId)) throw IOException("Invalid video ID: $videoId")
        runCatching { innerTubeFallback.resolveAudioOnly(videoId) }
            .recoverCatching {
                val media = resolveWithNewPipe(videoId, 360)
                media.audioStreams.firstOrNull { it.isOriginal }
                    ?: media.audioStreams.firstOrNull()
                    ?: ResolvedAudioStream(
                        id = "muxed",
                        url = media.videoUrl,
                        title = "Default",
                        isOriginal = true,
                        mimeType = media.videoMimeType,
                    )
            }
            .getOrThrow()
    }

    suspend fun resolveOfflinePair(videoId: String, quality: OfflineQuality): OfflineResolvedPair =
        withContext(Dispatchers.IO) {
            if (quality.isAudioOnly) {
                val audio = resolveAudioOnly(videoId)
                return@withContext OfflineResolvedPair(
                    videoUrl = audio.url,
                    audioUrl = null,
                    isAudioOnly = true,
                    expectedBytes = audio.contentLength,
                )
            }
            val limit = quality.maximumHeight ?: 2160
            val resolved = resolve(videoId, limit)
            val audio = if (resolved.includesAudio) {
                null
            } else {
                resolved.audioStreams.firstOrNull { it.isOriginal } ?: resolved.audioStreams.firstOrNull()
            }
            OfflineResolvedPair(
                videoUrl = resolved.videoUrl,
                audioUrl = audio?.url,
                isAudioOnly = false,
                expectedBytes = null,
            )
        }

    private fun resolveWithNewPipe(videoId: String, maxHeight: Int): ResolvedMediaStream {
        val url = "https://www.youtube.com/watch?v=$videoId"
        val extractor: StreamExtractor = ServiceList.YouTube.getStreamExtractor(url)
        extractor.fetchPage()

        val hlsUrl = runCatching { extractor.hlsUrl }.getOrNull().orEmpty()
        if (hlsUrl.isNotEmpty() && extractor.streamType.name.contains("LIVE")) {
            return ResolvedMediaStream(
                videoId = videoId,
                videoUrl = hlsUrl,
                videoMimeType = "application/x-mpegURL",
                isLiveHls = true,
                includesAudio = true,
                durationSeconds = extractor.length.takeIf { it > 0 }?.toDouble(),
            )
        }

        val audioStreams = mapAudioStreams(extractor.audioStreams)
        val adaptiveVideos = extractor.videoOnlyStreams.filter { it.deliveryMethod == DeliveryMethod.PROGRESSIVE_HTTP && it.content.isNotEmpty() }
        val muxedVideos = extractor.videoStreams.filter { it.deliveryMethod == DeliveryMethod.PROGRESSIVE_HTTP && it.content.isNotEmpty() }

        val bestAdaptive = if (audioStreams.isNotEmpty()) pickBestVideo(adaptiveVideos, maxHeight) else null
        val bestMuxed = pickBestVideo(muxedVideos, maxHeight)

        // Prefer adaptive high-res when we have separate audio tracks (enables 1080p+ & OG/FR track switching).
        val chosenVideo = when {
            bestAdaptive != null && (bestMuxed == null || parseHeight(bestAdaptive) > parseHeight(bestMuxed) || audioStreams.size > 1) ->
                bestAdaptive to false
            bestMuxed != null ->
                bestMuxed to true
            bestAdaptive != null ->
                bestAdaptive to false
            hlsUrl.isNotEmpty() -> {
                return ResolvedMediaStream(
                    videoId = videoId,
                    videoUrl = hlsUrl,
                    videoMimeType = "application/x-mpegURL",
                    isLiveHls = true,
                    includesAudio = true,
                    durationSeconds = extractor.length.takeIf { it > 0 }?.toDouble(),
                )
            }
            else -> throw IOException("No compatible stream found for $videoId")
        }

        val subtitles = runCatching {
            extractor.subtitlesDefault.mapNotNull { sub ->
                val subUrl = sub.content.takeIf { it.isNotEmpty() } ?: return@mapNotNull null
                val mime = when (sub.format?.suffix?.lowercase()) {
                    "vtt" -> "text/vtt"
                    "ttml" -> "application/ttml+xml"
                    "srt" -> "application/x-subrip"
                    else -> "application/ttml+xml"
                }
                ResolvedSubtitleTrack(
                    languageCode = sub.languageTag.ifEmpty { "en" },
                    label = sub.displayLanguageName.ifEmpty { sub.languageTag },
                    url = subUrl,
                    mimeType = mime,
                    isAutoGenerated = sub.isAutoGenerated,
                )
            }
        }.getOrDefault(emptyList())

        val (videoStream, includesAudio) = chosenVideo
        return ResolvedMediaStream(
            videoId = videoId,
            videoUrl = videoStream.content,
            videoMimeType = videoStream.format?.mimeType,
            videoHeight = parseHeight(videoStream).takeIf { it > 0 },
            isLiveHls = false,
            includesAudio = includesAudio,
            audioStreams = audioStreams,
            subtitles = subtitles,
            durationSeconds = extractor.length.takeIf { it > 0 }?.toDouble(),
        )
    }

    private fun pickBestVideo(streams: List<VideoStream>, maxHeight: Int): VideoStream? {
        if (streams.isEmpty()) return null
        val eligible = streams.filter { parseHeight(it) in 1..maxHeight }
        val pool = eligible.ifEmpty { streams }
        return if (eligible.isNotEmpty()) {
            pool.maxWithOrNull(
                compareBy<VideoStream> { parseHeight(it) }
                    .thenBy { if (it.format?.mimeType == "video/mp4") 1 else 0 }
                    .thenBy { it.bitrate }
            )
        } else {
            pool.minWithOrNull(
                compareBy<VideoStream> { parseHeight(it).takeIf { h -> h > 0 } ?: Int.MAX_VALUE }
                    .thenBy { if (it.format?.mimeType == "video/mp4") 0 else 1 }
            )
        }
    }

    private fun mapAudioStreams(raw: List<AudioStream>): List<ResolvedAudioStream> {
        val valid = raw.filter { it.deliveryMethod == DeliveryMethod.PROGRESSIVE_HTTP && it.content.isNotEmpty() }
        if (valid.isEmpty()) return emptyList()

        // Group by track id/locale + track type so we pick the highest-bitrate stream per language/track.
        val grouped = valid.groupBy { stream ->
            val trackId = stream.audioTrackId?.takeIf { it.isNotEmpty() }
            val locale = stream.audioLocale?.toLanguageTag().orEmpty()
            val type = stream.audioTrackType?.name.orEmpty()
            trackId ?: "$locale|$type"
        }

        return grouped.map { (groupKey, candidates) ->
            val best = candidates.maxWithOrNull(
                compareBy<AudioStream> { if (it.format?.mimeType == "audio/mp4") 1 else 0 }
                    .thenBy { it.averageBitrate.takeIf { b -> b > 0 } ?: it.bitrate }
            ) ?: candidates.first()

            val isOriginal = best.audioTrackType == AudioTrackType.ORIGINAL || grouped.size == 1
            val langCode = best.audioLocale?.toLanguageTag()?.takeIf { it.isNotEmpty() }
            val displayName = best.audioTrackName?.takeIf { it.isNotEmpty() }
                ?: best.audioLocale?.displayName?.takeIf { it.isNotEmpty() }
                ?: if (isOriginal) "Original" else "Audio"
            val id = best.audioTrackId?.takeIf { it.isNotEmpty() }?.let { "yt:$it" } ?: "yt:$groupKey"

            ResolvedAudioStream(
                id = id,
                url = best.content,
                title = displayName,
                languageCode = langCode,
                isOriginal = isOriginal,
                mimeType = best.format?.mimeType,
                bitrate = best.averageBitrate.takeIf { it > 0 } ?: best.bitrate,
                contentLength = best.itagItem?.contentLength?.takeIf { it > 0 },
            )
        }.sortedWith(compareByDescending<ResolvedAudioStream> { it.isOriginal }.thenByDescending { it.bitrate })
    }

    private fun parseHeight(stream: VideoStream): Int {
        val res = stream.getResolution().orEmpty()
        val match = HEIGHT_REGEX.find(res) ?: return 0
        return match.groupValues[1].toIntOrNull() ?: 0
    }

    companion object {
        private val initialized = AtomicBoolean(false)
        private val HEIGHT_REGEX = Regex("([0-9]{3,4})p")

        fun defaultHttpClient(): OkHttpClient = OkHttpClient.Builder()
            .connectTimeout(15, TimeUnit.SECONDS)
            .readTimeout(20, TimeUnit.SECONDS)
            .addInterceptor { chain ->
                val req = chain.request()
                if (!req.url.isHttps) throw IOException("Refused non-HTTPS media extraction request")
                chain.proceed(req)
            }
            .build()

        private fun ensureNewPipeInitialized(client: OkHttpClient) {
            if (initialized.compareAndSet(false, true)) {
                NewPipe.init(OkHttpNewPipeDownloader(client))
            }
        }
    }
}

data class OfflineResolvedPair(
    val videoUrl: String,
    val audioUrl: String?,
    val isAudioOnly: Boolean,
    val expectedBytes: Long?,
)

private class OkHttpNewPipeDownloader(
    private val client: OkHttpClient,
) : Downloader() {
    override fun execute(request: NewPipeRequest): Response {
        val builder = Request.Builder().url(request.url())
        for ((key, values) in request.headers()) {
            builder.removeHeader(key)
            for (v in values) builder.addHeader(key, v)
        }
        builder.header("User-Agent", USER_AGENT)
        val bodyBytes = request.dataToSend()
        when (request.httpMethod().uppercase()) {
            "POST" -> builder.post((bodyBytes ?: ByteArray(0)).toRequestBody())
            "HEAD" -> builder.head()
            else -> builder.get()
        }
        client.newCall(builder.build()).execute().use { resp ->
            if (resp.code == 429) throw ReCaptchaException("reCaptcha Challenge requested", request.url())
            val bodyString = resp.body?.string()
            val latestUrl = resp.request.url.toString()
            return Response(resp.code, resp.message, resp.headers.toMultimap(), bodyString, latestUrl)
        }
    }

    companion object {
        private const val USER_AGENT =
            "Mozilla/5.0 (Windows NT 10.0; rv:128.0) Gecko/20100101 Firefox/128.0"
    }
}

/**
 * Pure Kotlin InnerTube `/youtubei/v1/player` resolver mirroring Apple's InnerTubeOfflineExtractor
 * (fetches VISITOR_DATA from the watch page and tries VISIONOS then ANDROID_VR clients).
 */
internal class InnerTubeDirectResolver(
    private val client: OkHttpClient,
) {
    private val json = Json { ignoreUnknownKeys = true }

    fun resolve(videoId: String, maxHeight: Int): ResolvedMediaStream {
        val response = fetchBestPlayerResponse(videoId)
        val streaming = response.streamingData ?: throw IOException("No streamingData for $videoId")
        val allFormats = streaming.formats.orEmpty() + streaming.adaptiveFormats.orEmpty()
        val usable = allFormats.filter { f ->
            f.drmFamilies.isNullOrEmpty() && !f.url.isNullOrEmpty() && f.url.startsWith("https://")
        }

        val audioFormats = usable.filter { it.mimeType.startsWith("audio/mp4") || it.mimeType.startsWith("audio/webm") }
        val audioStreams = audioFormats.groupBy { it.audioTrack?.id ?: "default" }.map { (key, list) ->
            val best = list.maxByOrNull { it.averageBitrate ?: it.bitrate ?: 0 } ?: list.first()
            val isOrig = best.audioTrack?.audioIsDefault == true ||
                best.audioTrack?.displayName?.contains("original", ignoreCase = true) == true ||
                list.size == audioFormats.size
            ResolvedAudioStream(
                id = "yt:$key",
                url = best.url!!,
                title = best.audioTrack?.displayName ?: "Original",
                isOriginal = isOrig,
                mimeType = best.mimeType.substringBefore(';'),
                bitrate = best.averageBitrate ?: best.bitrate ?: 0,
                contentLength = best.contentLength?.toLongOrNull(),
            )
        }.sortedByDescending { it.isOriginal }

        val videoFormats = usable.filter { (it.height ?: 0) > 0 && it.mimeType.startsWith("video/") }
        val eligible = videoFormats.filter { (it.height ?: 0) <= maxHeight }
        val chosen = (eligible.ifEmpty { videoFormats }).maxWithOrNull(
            compareBy<PlayerFormat> { it.height ?: 0 }
                .thenBy { if (it.mimeType.startsWith("video/mp4")) 1 else 0 }
                .thenBy { it.averageBitrate ?: it.bitrate ?: 0 }
        ) ?: throw IOException("No playable video format for $videoId")

        val hasAudioCodec = chosen.mimeType.contains("mp4a") || chosen.mimeType.contains("opus")
        return ResolvedMediaStream(
            videoId = videoId,
            videoUrl = chosen.url!!,
            videoMimeType = chosen.mimeType.substringBefore(';'),
            videoHeight = chosen.height,
            isLiveHls = false,
            includesAudio = hasAudioCodec,
            audioStreams = audioStreams,
            durationSeconds = response.videoDetails?.lengthSeconds?.toDoubleOrNull(),
        )
    }

    fun resolveAudioOnly(videoId: String): ResolvedAudioStream {
        val response = fetchBestPlayerResponse(videoId)
        val all = response.streamingData?.adaptiveFormats.orEmpty()
        val m4a = all.filter {
            it.drmFamilies.isNullOrEmpty() &&
                !it.url.isNullOrEmpty() &&
                it.url.startsWith("https://") &&
                it.mimeType.lowercase().startsWith("audio/mp4")
        }
        val orig = m4a.filter {
            it.audioTrack == null ||
                it.audioTrack.audioIsDefault == true ||
                it.audioTrack.displayName?.contains("original", ignoreCase = true) == true
        }
        val best = (orig.ifEmpty { m4a }).maxByOrNull { it.averageBitrate ?: it.bitrate ?: 0 }
            ?: throw IOException("No M4A audio stream for $videoId")
        return ResolvedAudioStream(
            id = "yt:${best.audioTrack?.id ?: "default"}",
            url = best.url!!,
            title = best.audioTrack?.displayName ?: "Original",
            isOriginal = true,
            mimeType = "audio/mp4",
            bitrate = best.averageBitrate ?: best.bitrate ?: 0,
            contentLength = best.contentLength?.toLongOrNull(),
        )
    }

    private fun fetchBestPlayerResponse(videoId: String): PlayerResponse {
        val visitorData = runCatching { fetchVisitorData(videoId) }.getOrNull()
        val profiles = listOf(
            ClientProfile(
                clientName = "VISIONOS",
                clientVersion = "1.02",
                clientId = "101",
                userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15",
                deviceMake = "Apple",
                deviceModel = "RealityDevice17,1",
                osName = "visionOS",
                osVersion = "26.5.23O471",
                androidSdkVersion = null,
            ),
            ClientProfile(
                clientName = "ANDROID_VR",
                clientVersion = "1.60.19",
                clientId = "28",
                userAgent = "com.google.android.apps.youtube.vr.oculus/1.60.19 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip",
                deviceMake = "Oculus",
                deviceModel = "Quest 3",
                osName = "Android",
                osVersion = "12L",
                androidSdkVersion = 32,
            ),
        )
        var lastError: Exception? = null
        for (profile in profiles) {
            try {
                return fetchPlayer(videoId, profile, visitorData)
            } catch (e: Exception) {
                lastError = e
            }
        }
        throw lastError ?: IOException("Unable to extract stream for $videoId")
    }

    private fun fetchVisitorData(videoId: String): String? {
        val req = Request.Builder()
            .url("https://www.youtube.com/watch?v=$videoId&bpctr=9999999999&has_verified=1")
            .header("User-Agent", "Mozilla/5.0")
            .header("Accept-Language", "en-US,en")
            .get()
            .build()
        client.newCall(req).execute().use { resp ->
            if (!resp.isSuccessful) return null
            val html = resp.body?.string().orEmpty()
            for (rx in VISITOR_REGEXES) {
                val m = rx.find(html)
                if (m != null && m.groupValues[1].isNotEmpty()) return m.groupValues[1]
            }
            return null
        }
    }

    private fun fetchPlayer(videoId: String, profile: ClientProfile, visitorData: String?): PlayerResponse {
        val payload = PlayerRequest(
            context = PlayerRequest.Context(
                client = PlayerRequest.Client(
                    clientName = profile.clientName,
                    clientVersion = profile.clientVersion,
                    deviceMake = profile.deviceMake,
                    deviceModel = profile.deviceModel,
                    osName = profile.osName,
                    osVersion = profile.osVersion,
                    androidSdkVersion = profile.androidSdkVersion,
                )
            ),
            videoId = videoId,
            playbackContext = PlayerRequest.PlaybackContext(
                contentPlaybackContext = PlayerRequest.PlaybackContext.ContentPlaybackContext("HTML5_PREF_WANTS")
            ),
            contentCheckOk = true,
            racyCheckOk = true,
        )
        val reqBuilder = Request.Builder()
            .url("https://www.youtube.com/youtubei/v1/player?prettyPrint=false")
            .post(json.encodeToString(payload).toRequestBody("application/json; charset=utf-8".toMediaType()))
            .header("User-Agent", profile.userAgent)
            .header("Accept-Language", "en-US,en")
            .header("X-YouTube-Client-Name", profile.clientId)
            .header("X-YouTube-Client-Version", profile.clientVersion)
            .header("Origin", "https://www.youtube.com")
        if (!visitorData.isNullOrEmpty()) {
            reqBuilder.header("X-Goog-Visitor-Id", visitorData)
        }
        client.newCall(reqBuilder.build()).execute().use { resp ->
            if (!resp.isSuccessful) throw IOException("InnerTube player HTTP ${resp.code}")
            val body = resp.body?.string() ?: throw IOException("Empty InnerTube player response")
            val decoded = json.decodeFromString<PlayerResponse>(body)
            if (decoded.playabilityStatus?.status != null && decoded.playabilityStatus.status != "OK") {
                throw IOException(decoded.playabilityStatus.reason ?: "Unplayable stream")
            }
            val formats = decoded.streamingData?.formats.orEmpty() + decoded.streamingData?.adaptiveFormats.orEmpty()
            if (formats.none { !it.url.isNullOrEmpty() }) {
                throw IOException("No direct stream URLs returned by ${profile.clientName}")
            }
            return decoded
        }
    }

    private data class ClientProfile(
        val clientName: String,
        val clientVersion: String,
        val clientId: String,
        val userAgent: String,
        val deviceMake: String,
        val deviceModel: String,
        val osName: String,
        val osVersion: String,
        val androidSdkVersion: Int?,
    )

    @Serializable
    private data class PlayerRequest(
        val context: Context,
        val videoId: String,
        val playbackContext: PlaybackContext,
        val contentCheckOk: Boolean,
        val racyCheckOk: Boolean,
    ) {
        @Serializable
        data class Context(val client: Client)
        @Serializable
        data class Client(
            val clientName: String,
            val clientVersion: String,
            val deviceMake: String,
            val deviceModel: String,
            val osName: String,
            val osVersion: String,
            val androidSdkVersion: Int? = null,
        )
        @Serializable
        data class PlaybackContext(val contentPlaybackContext: ContentPlaybackContext) {
            @Serializable
            data class ContentPlaybackContext(val html5Preference: String)
        }
    }

    companion object {
        private val VISITOR_REGEXES = listOf(
            Regex("\"VISITOR_DATA\"\\s*:\\s*\"([^\"]+)\""),
            Regex("\"visitorData\"\\s*:\\s*\"([^\"]+)\""),
        )
    }

    @Serializable
    private data class PlayerResponse(
        val playabilityStatus: PlayabilityStatus? = null,
        val streamingData: StreamingData? = null,
        val videoDetails: VideoDetails? = null,
    ) {
        @Serializable
        data class PlayabilityStatus(val status: String? = null, val reason: String? = null)
        @Serializable
        data class VideoDetails(val videoId: String? = null, val lengthSeconds: String? = null)
        @Serializable
        data class StreamingData(
            val formats: List<PlayerFormat>? = null,
            val adaptiveFormats: List<PlayerFormat>? = null,
        )
    }

    @Serializable
    private data class PlayerFormat(
        val url: String? = null,
        val mimeType: String = "",
        val bitrate: Int? = null,
        val averageBitrate: Int? = null,
        val height: Int? = null,
        val contentLength: String? = null,
        val drmFamilies: List<String>? = null,
        val audioTrack: AudioTrack? = null,
    ) {
        @Serializable
        data class AudioTrack(
            val displayName: String? = null,
            val id: String? = null,
            val audioIsDefault: Boolean? = null,
        )
    }
}
