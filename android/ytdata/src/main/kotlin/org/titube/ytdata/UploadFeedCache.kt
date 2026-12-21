package org.titube.ytdata

import kotlinx.coroutines.Deferred
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.sync.withPermit
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.Request
import org.titube.core.VideoSummary
import org.xml.sax.Attributes
import org.xml.sax.helpers.DefaultHandler
import java.io.ByteArrayInputStream
import javax.xml.parsers.SAXParserFactory

class UploadFeedCache(
    private val transport: CatalogTransport,
    private val nowEpochMs: () -> Long = { System.currentTimeMillis() },
) {
    private data class CachedFeed(val videos: List<VideoSummary>, val expiresAtMs: Long)

    private val mutex = Mutex()
    private val semaphore = Semaphore(8)
    private val cache = HashMap<String, CachedFeed>()
    private val inFlight = HashMap<String, Deferred<List<VideoSummary>>>()

    suspend fun latest(channelIds: List<String>): List<VideoSummary> = coroutineScope {
        val ids = channelIds.filter { it.isNotEmpty() }.distinct()
        if (ids.isEmpty()) return@coroutineScope emptyList()
        val now = nowEpochMs()
        mutex.withLock {
            cache.entries.removeAll { it.value.expiresAtMs <= now }
        }

        val results = ids.map { id ->
            async {
                runCatching { feed(id) }
            }
        }.awaitAll()

        val uploads = ArrayList<VideoSummary>()
        var successCount = 0
        var firstError: Throwable? = null
        for (result in results) {
            result.onSuccess {
                successCount++
                uploads.addAll(it)
            }.onFailure {
                if (firstError == null) firstError = it
            }
        }
        if (successCount == 0 && firstError != null) throw firstError

        val seen = HashSet<String>()
        uploads.sortedWith(
            compareByDescending<VideoSummary> { it.publishedAtEpochMs ?: Long.MIN_VALUE }
                .thenBy { it.id }
                .thenBy { it.channelId }
        ).filter { seen.add(it.id) }
    }

    private suspend fun feed(channelId: String): List<VideoSummary> = coroutineScope {
        val existing: Deferred<List<VideoSummary>>? = mutex.withLock {
            val cached = cache[channelId]
            if (cached != null && cached.expiresAtMs > nowEpochMs()) {
                return@coroutineScope cached.videos
            }
            inFlight[channelId]
        }
        if (existing != null) return@coroutineScope existing.await()

        val created = async {
            semaphore.withPermit {
                parseAtomFeed(channelId)
            }
        }
        mutex.withLock { inFlight[channelId] = created }
        try {
            val videos = created.await()
            mutex.withLock {
                cache[channelId] = CachedFeed(videos, nowEpochMs() + TTL_MS)
            }
            videos
        } finally {
            mutex.withLock {
                if (inFlight[channelId] === created) inFlight.remove(channelId)
            }
        }
    }

    private suspend fun parseAtomFeed(channelId: String): List<VideoSummary> {
        val url = "https://www.youtube.com/feeds/videos.xml".toHttpUrl()
            .newBuilder()
            .addQueryParameter("channel_id", channelId)
            .build()
        val data = catalogResponse(Request.Builder().url(url).get().build(), transport)
        return AtomFeedParser.parse(channelId, data)
    }

    companion object {
        private const val TTL_MS = 15L * 60L * 1000L
    }
}

private object AtomFeedParser {
    private const val ATOM_NS = "http://www.w3.org/2005/Atom"
    private const val YT_NS = "http://www.youtube.com/xml/schemas/2015"
    private const val MEDIA_NS = "http://search.yahoo.com/mrss/"

    fun parse(fallbackChannelId: String, bytes: ByteArray): List<VideoSummary> {
        val factory = SAXParserFactory.newInstance().apply {
            isNamespaceAware = true
            runCatching { setFeature("http://apache.org/xml/features/disallow-doctype-decl", true) }
            runCatching { setFeature("http://xml.org/sax/features/external-general-entities", false) }
            runCatching { setFeature("http://xml.org/sax/features/external-parameter-entities", false) }
        }
        val handler = Handler(fallbackChannelId)
        try {
            factory.newSAXParser().parse(ByteArrayInputStream(bytes), handler)
        } catch (_: Exception) {
            throw CatalogError.InvalidFeed
        }
        if (!handler.hasAtomFeed) throw CatalogError.InvalidFeed
        return handler.videos
    }

    private class Handler(private val fallbackChannelId: String) : DefaultHandler() {
        var hasAtomFeed = false
        val videos = ArrayList<VideoSummary>()
        private var channelName = ""
        private val stack = ArrayDeque<String>()
        private val text = StringBuilder()

        private var inEntry = false
        private var entryId: String? = null
        private var entryTitle = ""
        private var entryChannelId: String? = null
        private var entryChannelName: String? = null
        private var entryThumb: String? = null
        private var entryPublishedMs: Long? = null
        private var entryViews: Long? = null

        override fun startElement(uri: String?, localName: String?, qName: String?, attributes: Attributes?) {
            val name = localName?.takeIf { it.isNotEmpty() } ?: qName.orEmpty().substringAfter(':')
            if (stack.isEmpty()) {
                hasAtomFeed = name == "feed" && uri == ATOM_NS
            }
            stack.addLast(name)
            text.setLength(0)

            if (uri == ATOM_NS && name == "entry") {
                inEntry = true
                entryId = null
                entryTitle = ""
                entryChannelId = null
                entryChannelName = null
                entryThumb = null
                entryPublishedMs = null
                entryViews = null
            } else if (uri == MEDIA_NS && name == "thumbnail" && inEntry) {
                catalogImageUrl(attributes?.getValue("url"))?.let { entryThumb = it }
            } else if (uri == MEDIA_NS && name == "statistics" && inEntry) {
                attributes?.getValue("views")?.toLongOrNull()?.let { entryViews = it }
            }
        }

        override fun characters(ch: CharArray, start: Int, length: Int) {
            text.append(ch, start, length)
        }

        override fun endElement(uri: String?, localName: String?, qName: String?) {
            val name = localName?.takeIf { it.isNotEmpty() } ?: qName.orEmpty().substringAfter(':')
            if (stack.isNotEmpty()) stack.removeLast()
            val parent = stack.lastOrNull()
            val value = text.toString().trim()
            text.setLength(0)

            when {
                uri == YT_NS && name == "videoId" && value.isNotEmpty() -> entryId = value
                uri == YT_NS && name == "channelId" && value.isNotEmpty() -> entryChannelId = value
                uri == ATOM_NS -> when (name) {
                    "title" -> if (inEntry && parent == "entry") entryTitle = value
                    "name" -> if (parent == "author" && value.isNotEmpty()) {
                        if (inEntry) entryChannelName = value else channelName = value
                    }
                    "published" -> if (inEntry) entryPublishedMs = CatalogParser.parseIsoDateEpochMs(value)
                    "entry" -> {
                        val id = entryId
                        if (id != null) {
                            videos.add(
                                VideoSummary(
                                    id = id,
                                    title = entryTitle,
                                    channelId = entryChannelId ?: fallbackChannelId,
                                    channelName = entryChannelName ?: channelName,
                                    thumbnailUrl = entryThumb,
                                    publishedAtEpochMs = entryPublishedMs,
                                    viewCount = entryViews,
                                )
                            )
                        }
                        inEntry = false
                    }
                }
            }
        }
    }
}
