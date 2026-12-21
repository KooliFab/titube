package org.titube.ytdata

import org.titube.core.ChannelSummary
import org.titube.core.Page
import org.titube.core.SearchResult
import org.titube.core.VideoDetails
import org.titube.core.VideoSummary
import org.titube.core.YouTubeID
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneOffset
import java.time.format.DateTimeFormatter
import java.time.temporal.ChronoUnit
import java.util.Locale
import kotlin.math.roundToLong

class CatalogParser(
    private val nowEpochMs: Long = System.currentTimeMillis(),
) {
    fun search(root: JsonNode, continuation: String?): Page<SearchResult> {
        val column = root["contents"]["twoColumnSearchResultsRenderer"]["primaryContents"]
        val initial = if (column.exists) column else root["contents"]
        val (items, nextToken) = page(root, initial, continuation)
        val seenVideos = HashSet<String>()
        val seenChannels = HashSet<String>()
        val results = rows(items).mapNotNull { row ->
            video(row)?.let { v ->
                if (seenVideos.add(v.id)) return@mapNotNull SearchResult.Video(v)
            }
            val channel = row["channelRenderer"]
            val channelId = channel["channelId"].string
            if (channelId != null && seenChannels.add(channelId)) {
                return@mapNotNull SearchResult.Channel(
                    ChannelSummary(
                        id = channelId,
                        name = channel["title"].text.orEmpty(),
                        avatarUrl = thumbnail(channel["thumbnail"]),
                    )
                )
            }
            null
        }
        return Page(items = results, nextToken = nextToken)
    }

    fun channelVideos(root: JsonNode, channelId: String, continuation: String?): Page<VideoSummary> {
        val column = root["contents"]["twoColumnBrowseResultsRenderer"]
        val contents = if (column.exists) column else root["contents"]
        val tabs = contents["tabs"].array.map { it["tabRenderer"] }.filter { it["content"].exists }
        val tab = tabs.firstOrNull { t ->
            val url = t["endpoint"]["commandMetadata"]["webCommandMetadata"]["url"].string.orEmpty()
            val label = t["title"].text?.lowercase()
            t["tabIdentifier"].string == "videos" ||
                url.substringBefore('?').trimEnd('/').endsWith("/videos") ||
                label == "vidéos" ||
                label == "videos"
        } ?: tabs.firstOrNull {
            it["selected"].bool == true && !it["endpoint"].exists && !it["title"].exists
        }
        val initial = tab?.get("content") ?: contents
        val channelName = root["metadata"]["channelMetadataRenderer"]["title"].text.orEmpty()
        val (items, nextToken) = page(root, initial, continuation)
        val videos = distinctVideos(items, channelId = channelId, channelName = channelName)
        return Page(items = videos, nextToken = nextToken)
    }

    fun details(root: JsonNode, videoId: String): VideoDetails {
        val column = root["contents"]["twoColumnWatchNextResults"]
        val info = column["results"]["results"]["contents"].array
        val primary = firstRenderer("videoPrimaryInfoRenderer", info)
        val secondary = firstRenderer("videoSecondaryInfoRenderer", info)
        val owner = secondary["owner"]["videoOwnerRenderer"]
        val microformat = root["microformat"]["microformatDataRenderer"]
        val overlay = root["playerOverlays"]["playerOverlayRenderer"]["videoDetails"]["playerOverlayVideoDetailsRenderer"]
        val descriptionItems = root["engagementPanels"].array.flatMap {
            it["engagementPanelSectionListRenderer"]["content"]["structuredDescriptionContentRenderer"]["items"].array
        }
        val header = firstRenderer("videoDescriptionHeaderRenderer", descriptionItems)
        val body = firstRenderer("expandableVideoDescriptionBodyRenderer", descriptionItems)
        val viewCountNode = primary["viewCount"]["videoViewCountRenderer"]

        val summary = VideoSummary(
            id = videoId,
            title = primary["title"].text
                ?: header["title"].text
                ?: overlay["title"].text
                ?: microformat["title"].text
                ?: "",
            channelId = browseId(owner["navigationEndpoint"])
                ?: browseId(header["channelNavigationEndpoint"])
                ?: channelIdInText(owner["title"])
                ?: "",
            channelName = owner["title"].text ?: header["channel"].text ?: "",
            thumbnailUrl = thumbnail(primary["thumbnail"])
                ?: thumbnail(microformat["thumbnail"])
                ?: YouTubeID.defaultThumbnailUrl(videoId),
            durationSeconds = parseDuration(primary["lengthText"].text)
                ?: microformat["lengthSeconds"].int?.toDouble(),
            publishedAtEpochMs = releaseDateEpochMs(header["publishDate"].text ?: primary["dateText"].text)
                ?: releaseDateEpochMs(primary["relativeDateText"].text),
            viewCount = viewCountNode["originalViewCount"].long
                ?: parseCount(viewCountNode["viewCount"].text ?: header["views"].text),
        )
        val description = secondary["attributedDescription"].text
            ?: secondary["description"].text
            ?: body["attributedDescriptionBodyText"].text
            ?: body["descriptionBodyText"].text
            ?: microformat["description"].text
            ?: ""
        val related = distinctVideos(column["secondaryResults"]["secondaryResults"]["results"].array)
            .filter { it.id != videoId }
        val comments = CommentsParser().metadata(root)
        return VideoDetails(summary = summary, description = description, related = related, comments = comments)
    }

    private fun firstRenderer(name: String, nodes: List<JsonNode>): JsonNode =
        nodes.asSequence().map { it[name] }.firstOrNull { it.exists } ?: JsonNode.EMPTY

    private fun page(root: JsonNode, initial: JsonNode, continuation: String?): Pair<List<JsonNode>, String?> {
        val items: List<JsonNode>
        var token: String? = null
        if (continuation != null) {
            val responses = listOf(
                "onResponseReceivedCommands",
                "onResponseReceivedActions",
                "onResponseReceivedEndpoints",
            ).flatMap { root[it].array }
            items = responses.flatMap { response ->
                listOf("appendContinuationItemsAction", "reloadContinuationItemsCommand")
                    .flatMap { response[it]["continuationItems"].array }
            }
            if (items.isEmpty()) {
                val contents = root["continuationContents"]
                val containers = listOf(
                    "itemSectionContinuation",
                    "sectionListContinuation",
                    "gridContinuation",
                    "richGridContinuation",
                ).map { contents[it] }
                val fallback = containers.flatMap(::listItems)
                token = nextToken(fallback) ?: containers.firstNotNullOfOrNull(::listToken)
                return fallback to token?.takeIf { it != continuation }
            }
        } else {
            val containers = listOf(
                initial["sectionListRenderer"],
                initial["richGridRenderer"],
                initial["gridRenderer"],
                initial,
            )
            items = containers.flatMap(::listItems)
            token = containers.firstNotNullOfOrNull(::listToken)
        }
        token = nextToken(items) ?: token
        return items to token?.takeIf { it != continuation }
    }

    private fun listItems(node: JsonNode): List<JsonNode> =
        node["contents"].array + node["items"].array

    private fun listToken(node: JsonNode): String? =
        node["continuations"].array.firstNotNullOfOrNull { it["nextContinuationData"]["continuation"].string }

    private fun nextToken(nodes: List<JsonNode>): String? {
        for (node in nodes) {
            val cont = node["continuationItemRenderer"]
            val token = cont["continuationEndpoint"]["continuationCommand"]["token"].string
                ?: cont["button"]["buttonRenderer"]["command"]["continuationCommand"]["token"].string
            if (token != null) return token
        }
        for (node in nodes) {
            val section = node["itemSectionRenderer"]
            if (section.exists) {
                val found = nextToken(listItems(section)) ?: listToken(section)
                if (found != null) return found
            }
        }
        return null
    }

    private fun rows(nodes: List<JsonNode>): List<JsonNode> = nodes.flatMap { node ->
        when {
            node["itemSectionRenderer"].exists -> rows(listItems(node["itemSectionRenderer"]))
            node["richItemRenderer"].exists -> listOf(node["richItemRenderer"]["content"])
            node["shelfRenderer"]["content"].exists -> {
                val shelf = node["shelfRenderer"]["content"]
                rows(listItems(shelf["verticalListRenderer"]) + listItems(shelf["horizontalListRenderer"]))
            }
            else -> listOf(node)
        }
    }

    private fun distinctVideos(
        items: List<JsonNode>,
        channelId: String = "",
        channelName: String = "",
    ): List<VideoSummary> {
        val seen = HashSet<String>()
        return rows(items).mapNotNull { node ->
            val v = video(node, fallbackId = channelId, fallbackName = channelName) ?: return@mapNotNull null
            if (seen.add(v.id)) v else null
        }
    }

    private fun video(node: JsonNode, fallbackId: String = "", fallbackName: String = ""): VideoSummary? {
        val legacy = listOf("videoRenderer", "compactVideoRenderer", "gridVideoRenderer")
            .asSequence()
            .map { node[it] }
            .firstOrNull { it["videoId"].string != null }
        if (legacy != null) {
            val id = legacy["videoId"].string ?: return null
            val bylines = listOf("ownerText", "shortBylineText", "longBylineText", "byline").map { legacy[it] }
            val overlays = legacy["thumbnailOverlays"].array.map { it["thumbnailOverlayTimeStatusRenderer"] }
            val isLive = overlays.any { it["style"].string == "LIVE" } ||
                legacy["badges"].array.any { it["metadataBadgeRenderer"]["style"].string == "BADGE_STYLE_TYPE_LIVE_NOW" }
            return VideoSummary(
                id = id,
                title = legacy["title"].text.orEmpty(),
                channelId = bylines.firstNotNullOfOrNull(::channelIdInText) ?: fallbackId,
                channelName = bylines.firstNotNullOfOrNull { it.text } ?: fallbackName,
                thumbnailUrl = thumbnail(legacy["thumbnail"]),
                durationSeconds = if (isLive) null else parseDuration(
                    legacy["lengthText"].text ?: overlays.firstNotNullOfOrNull { it["text"].text }
                ),
                publishedAtEpochMs = releaseDateEpochMs(legacy["publishedTimeText"].text),
                viewCount = parseCount(legacy["viewCountText"].text ?: legacy["shortViewCountText"].text),
            )
        }

        val lockup = node["lockupViewModel"]
        if (lockup["contentType"].string != "LOCKUP_CONTENT_TYPE_VIDEO") return null
        val id = lockup["contentId"].string ?: return null
        val metadata = lockup["metadata"]["lockupMetadataViewModel"]
        val parts = metadata["metadata"]["contentMetadataViewModel"]["metadataRows"].array
            .flatMap { it["metadataParts"].array }
        val labels = parts.flatMap { listOfNotNull(it["accessibilityLabel"].text, it["text"].text) }
        val byline = parts.map { it["text"] }.firstOrNull { channelIdInText(it) != null }
        val avatar = metadata["image"]["decoratedAvatarViewModel"]
        val avatarId = browseId(avatar["rendererContext"]["commandContext"]["onTap"]["innertubeCommand"])
        val image = lockup["contentImage"]["thumbnailViewModel"]
        val badges = image["overlays"].array.flatMap { overlay ->
            overlay["thumbnailBottomOverlayViewModel"]["badges"].array.map { it["thumbnailBadgeViewModel"] }
        }
        val isLive = badges.any { it["badgeStyle"].string?.contains("LIVE") == true }
        val name = byline?.text ?: if (avatarId != null || fallbackId.isEmpty()) parts.firstOrNull()?.get("text")?.text else null
        return VideoSummary(
            id = id,
            title = metadata["title"].text.orEmpty(),
            channelId = byline?.let(::channelIdInText) ?: avatarId ?: fallbackId,
            channelName = name ?: fallbackName,
            thumbnailUrl = thumbnail(image["image"]) ?: thumbnail(lockup["thumbnail"]),
            durationSeconds = if (isLive) null else badges.firstNotNullOfOrNull { parseDuration(it["text"].text) },
            publishedAtEpochMs = labels.firstNotNullOfOrNull(::releaseDateEpochMs),
            viewCount = labels.filter(::isViewCount).firstNotNullOfOrNull(::parseCount),
        )
    }

    private fun browseId(endpoint: JsonNode): String? =
        endpoint["browseEndpoint"]["browseId"].string?.takeIf { it.startsWith("UC") }

    private fun channelIdInText(text: JsonNode): String? {
        val runs = text["runs"].array.map { it["navigationEndpoint"] }
        val commands = text["commandRuns"].array.map { it["onTap"]["innertubeCommand"] }
        return runs.firstNotNullOfOrNull(::browseId) ?: commands.firstNotNullOfOrNull(::browseId)
    }

    private fun thumbnail(node: JsonNode): String? {
        val candidates = node["thumbnails"].array + node["sources"].array
        return candidates.mapNotNull { item ->
            val url = catalogImageUrl(item["url"].string) ?: return@mapNotNull null
            (item["width"].int ?: 0) to url
        }.maxByOrNull { it.first }?.second
    }

    private fun parseDuration(text: String?): Double? {
        if (text == null || !DURATION_REGEX.matches(text)) return null
        val seconds = text.split(':').mapNotNull { it.toDoubleOrNull() }.fold(0.0) { acc, part -> acc * 60.0 + part }
        return seconds.takeIf { it.isFinite() }
    }

    private fun isViewCount(text: String): Boolean {
        val lower = text.lowercase()
        return lower.contains("vue") || lower.contains("view")
    }

    private fun parseCount(text: String?): Long? {
        if (text == null) return null
        val compact = text.lowercase().replace('\u00a0', ' ').replace('\u202f', ' ')
        SHORT_COUNT_REGEX.find(compact)?.let { match ->
            val number = match.groupValues[1].replace(',', '.').toDoubleOrNull() ?: return null
            val units = when (match.groupValues[2]) {
                "k", "thousand", "mille" -> 1_000.0
                "b", "billion", "milliard" -> 1_000_000_000.0
                else -> 1_000_000.0
            }
            val result = (number * units).roundToLong()
            return result.takeIf { it >= 0 }
        }
        val plain = PLAIN_NUMBER_REGEX.find(compact)?.groupValues?.get(1) ?: return null
        val digits = plain.filter { it in '0'..'9' }
        return digits.toLongOrNull()
    }

    private fun releaseDateEpochMs(text: String?): Long? {
        if (text.isNullOrBlank()) return null
        val normalized = text.lowercase().replace('\u00a0', ' ').replace('\u202f', ' ')
        RELATIVE_DATE_REGEX.find(normalized)?.let { match ->
            val rawValue = match.groupValues[1].ifEmpty { match.groupValues[3] }
            val value = rawValue.toLongOrNull() ?: return null
            if (value >= 100_000) return null
            val unit = match.groupValues[2].ifEmpty { match.groupValues[4] }
            val nowInstant = Instant.ofEpochMilli(nowEpochMs)
            val shifted = when (unit) {
                "s", "semaine", "semaines", "week", "weeks" -> nowInstant.minus(value * 7, ChronoUnit.DAYS)
                "j", "jour", "jours", "day", "days" -> nowInstant.minus(value, ChronoUnit.DAYS)
                "h", "heure", "heures", "hour", "hours" -> nowInstant.minus(value, ChronoUnit.HOURS)
                "min", "minute", "minutes" -> nowInstant.minus(value, ChronoUnit.MINUTES)
                "mois", "month", "months" -> nowInstant.minus(value * 30, ChronoUnit.DAYS)
                "an", "ans", "année", "années", "year", "years" -> nowInstant.minus(value * 365, ChronoUnit.DAYS)
                else -> return null
            }
            return shifted.toEpochMilli()
        }
        parseIsoDateEpochMs(text)?.let { return it }
        EN_DATE_REGEX.find(normalized)?.let { match ->
            parseLocalizedDate(match.groupValues[1])?.let { return it }
        }
        FR_DATE_REGEX.find(normalized)?.let { match ->
            parseLocalizedDate(match.groupValues[1])?.let { return it }
        }
        return null
    }

    companion object {
        private val DURATION_REGEX = Regex("^[0-9]+(?::[0-5][0-9]){1,2}$")
        private val SHORT_COUNT_REGEX = Regex(
            "^\\s*([0-9]+(?:[.,][0-9]+)?)\\s*(k|m|b|thousand|mille|million|billion|milliard)(?:[s\\s]|$)"
        )
        private val PLAIN_NUMBER_REGEX = Regex("^\\s*([0-9][0-9 ,.]*)")
        private val RELATIVE_DATE_REGEX = Regex("il y a ([0-9]+)\\s+([a-zé]+)|([0-9]+)\\s+([a-z]+)\\s+ago")
        private val EN_DATE_REGEX = Regex("([a-z]+\\.? [0-9]{1,2}, [0-9]{4})")
        private val FR_DATE_REGEX = Regex("([0-9]{1,2} [a-zéû.]+ [0-9]{4})")

        private val LOCALIZED_FORMATTERS: List<DateTimeFormatter> = listOf(
            DateTimeFormatter.ofPattern("MMM d, yyyy", Locale.US),
            DateTimeFormatter.ofPattern("MMMM d, yyyy", Locale.US),
            DateTimeFormatter.ofPattern("d MMM yyyy", Locale.US),
            DateTimeFormatter.ofPattern("d MMMM yyyy", Locale.US),
            DateTimeFormatter.ofPattern("d MMM yyyy", Locale.CANADA_FRENCH),
            DateTimeFormatter.ofPattern("d MMMM yyyy", Locale.CANADA_FRENCH),
            DateTimeFormatter.ofPattern("d MMM yyyy", Locale.FRANCE),
            DateTimeFormatter.ofPattern("d MMMM yyyy", Locale.FRANCE),
        )

        internal fun parseIsoDateEpochMs(raw: String): Long? =
            runCatching { Instant.parse(raw.trim()).toEpochMilli() }.getOrNull()

        private fun parseLocalizedDate(raw: String): Long? {
            val cleaned = raw.trim().replace(".", "")
            val variants = listOf(raw.trim(), cleaned, cleaned.replaceFirstChar { it.uppercase(Locale.US) })
            for (variant in variants) {
                for (formatter in LOCALIZED_FORMATTERS) {
                    val parsed = runCatching {
                        LocalDate.parse(variant, formatter).atStartOfDay().toInstant(ZoneOffset.UTC).toEpochMilli()
                    }.getOrNull()
                    if (parsed != null) return parsed
                }
            }
            return null
        }
    }
}
