package org.titube.ytdata

import org.titube.core.CommentSortOption
import org.titube.core.VideoComment
import org.titube.core.VideoCommentsMetadata
import org.titube.core.VideoCommentsPage
import kotlin.math.roundToInt

class CommentsParser {

    fun metadata(root: JsonNode): VideoCommentsMetadata {
        var countText: String? = null
        var sortOptions: List<CommentSortOption> = emptyList()
        var panelToken: String? = null

        for (panel in root["engagementPanels"].array) {
            val renderer = panel["engagementPanelSectionListRenderer"]
            if (renderer["panelIdentifier"].string != "engagement-panel-comments-section") continue
            val header = renderer["header"]["engagementPanelTitleHeaderRenderer"]
            if (countText == null) {
                countText = trimmedNonEmpty(header["contextualInfo"].text)
            }
            if (sortOptions.isEmpty()) {
                sortOptions = parseSortOptions(header["menu"]["sortFilterSubMenuRenderer"]["subMenuItems"].array)
            }
            if (panelToken == null) {
                val sections = renderer["content"]["sectionListRenderer"]["contents"].array
                panelToken = continuationTokenIn(sections)
            }
        }

        val results = root["contents"]["twoColumnWatchNextResults"]["results"]["results"]["contents"].array
        var sectionToken: String? = null
        var hasDisabledMessage = false

        for (node in results) {
            val section = node["itemSectionRenderer"]
            if (!section.exists) continue
            val contents = section["contents"].array

            if (countText == null) {
                for (item in contents) {
                    val entry = item["commentsEntryPointHeaderRenderer"]
                    val entryCount = trimmedNonEmpty(entry["commentCount"].text)
                    if (entryCount != null) {
                        countText = entryCount
                        break
                    }
                }
            }

            val isCommentSection = section["sectionIdentifier"].string == "comment-item-section" ||
                section["targetId"].string == "comments-section"
            if (!isCommentSection) continue

            if (sectionToken == null) {
                sectionToken = continuationTokenIn(contents)
            }
            if (contents.any { it["messageRenderer"].exists }) {
                hasDisabledMessage = true
            }
        }

        val initialToken = panelToken ?: sectionToken
        val isDisabled = initialToken == null && sortOptions.isEmpty() && hasDisabledMessage

        return VideoCommentsMetadata(
            countText = countText,
            initialToken = initialToken,
            sortOptions = sortOptions,
            isDisabled = isDisabled,
        )
    }

    fun parse(root: JsonNode, currentToken: String? = null): VideoCommentsPage {
        val entities = EntityLookup(root)
        val (items, fallbackToken) = continuationItems(root)

        var countText: String? = null
        var sortOptions: List<CommentSortOption> = emptyList()
        val comments = ArrayList<VideoComment>()
        val seenIds = HashSet<String>()
        var nextToken: String? = null

        for (item in items) {
            val header = item["commentsHeaderRenderer"]
            if (header.exists) {
                if (countText == null) {
                    countText = trimmedNonEmpty(header["countText"].text ?: header["commentsCount"].text)
                }
                if (sortOptions.isEmpty()) {
                    sortOptions = parseSortOptions(header["sortMenu"]["sortFilterSubMenuRenderer"]["subMenuItems"].array)
                }
                continue
            }

            val thread = item["commentThreadRenderer"]
            if (thread.exists) {
                val replies = thread["replies"]["commentRepliesRenderer"]
                val repliesToken = if (replies.exists) continuationTokenIn(replies["contents"].array) else null
                val replyCountText = trimmedNonEmpty(
                    replies["viewReplies"]["buttonRenderer"]["text"].text
                        ?: replies["viewReplies"]["buttonViewModel"]["title"].text
                )
                val parsed = when {
                    thread["commentViewModel"].exists -> modernComment(
                        vm = unwrapCommentViewModel(thread["commentViewModel"]),
                        entities = entities,
                        repliesToken = repliesToken,
                        replyCountText = replyCountText,
                    )
                    thread["comment"]["commentRenderer"].exists -> legacyComment(
                        renderer = thread["comment"]["commentRenderer"],
                        repliesToken = repliesToken,
                        replyCountText = replyCountText,
                    )
                    else -> null
                }
                if (parsed != null && seenIds.add(parsed.id)) {
                    comments.add(parsed)
                }
                continue
            }

            if (item["commentViewModel"].exists) {
                val parsed = modernComment(
                    vm = unwrapCommentViewModel(item["commentViewModel"]),
                    entities = entities,
                    repliesToken = null,
                    replyCountText = null,
                )
                if (parsed != null && seenIds.add(parsed.id)) comments.add(parsed)
                continue
            }

            if (item["commentRenderer"].exists) {
                val parsed = legacyComment(item["commentRenderer"], null, null)
                if (parsed != null && seenIds.add(parsed.id)) comments.add(parsed)
                continue
            }

            if (nextToken == null && item["continuationItemRenderer"].exists) {
                nextToken = continuationTokenFrom(item["continuationItemRenderer"])
            }
        }

        val resolvedNext = nextToken ?: fallbackToken
        return VideoCommentsPage(
            items = comments,
            nextToken = resolvedNext?.takeIf { it != currentToken },
            countText = countText,
            sortOptions = sortOptions,
        )
    }

    private fun unwrapCommentViewModel(node: JsonNode): JsonNode =
        if (node["commentViewModel"].exists) node["commentViewModel"] else node

    private fun modernComment(
        vm: JsonNode,
        entities: EntityLookup,
        repliesToken: String?,
        replyCountText: String?,
    ): VideoComment? {
        val commentKey = vm["commentKey"].string
        val vmCommentId = vm["commentId"].string
        val entity = entities.comment(commentKey, vmCommentId)
        if (!entity.exists) return null

        val properties = entity["properties"]
        val id = (properties["commentId"].string ?: vmCommentId)?.takeIf { it.isNotEmpty() } ?: return null

        val surface = entities.surface(vm["commentSurfaceKey"].string)
        val toolbarStateKey = vm["toolbarStateKey"].string ?: properties["toolbarStateKey"].string
        val toolbarState = entities.toolbarState(toolbarStateKey)

        val text = (properties["content"]["content"].string ?: properties["content"].text ?: "").trim()
        val imageAttachmentUrl = largestImageUrl(
            surface["imageAttachmentViewModel"]["commentImageAttachmentViewModel"]["image"]
        )
        if (text.isEmpty() && imageAttachmentUrl == null) return null

        val author = entity["author"]
        val authorName = trimmedNonEmpty(author["displayName"].string).orEmpty()
        val authorChannelId = author["channelId"].string
            ?: browseId(author["channelCommand"]["innertubeCommand"])
            ?: browseId(surface["avatar"]["avatarViewModel"]["endpoint"]["innertubeCommand"])
        val authorAvatarUrl = catalogImageUrl(author["avatarThumbnailUrl"].string)
            ?: largestImageUrl(surface["avatar"]["avatarViewModel"]["image"])
        val isAuthorCreator = author["isCreator"].bool ?: false
        val isAuthorVerified = (author["isVerified"].bool ?: false) || (author["isArtist"].bool ?: false)

        val isPinned = trimmedNonEmpty(vm["pinnedText"].text) != null
        val isHeartedByCreator = toolbarState["heartState"].string == "TOOLBAR_HEART_STATE_HEARTED"
        val publishedTimeText = trimmedNonEmpty(properties["publishedTime"].string)

        val toolbar = entity["toolbar"]
        val likeCountText = normalizedLikeCount(toolbar["likeCountNotliked"].string)
        val replyCount = parseReplyCount(toolbar["replyCount"].string, replyCountText)

        return VideoComment(
            id = id,
            authorName = authorName,
            authorChannelId = authorChannelId,
            authorAvatarUrl = authorAvatarUrl,
            isAuthorCreator = isAuthorCreator,
            isAuthorVerified = isAuthorVerified,
            isPinned = isPinned,
            isHeartedByCreator = isHeartedByCreator,
            publishedTimeText = publishedTimeText,
            text = text,
            likeCountText = likeCountText,
            replyCount = replyCount,
            replyCountText = replyCountText,
            repliesToken = repliesToken,
            imageAttachmentUrl = imageAttachmentUrl,
        )
    }

    private fun legacyComment(
        renderer: JsonNode,
        repliesToken: String?,
        replyCountText: String?,
    ): VideoComment? {
        val id = renderer["commentId"].string?.takeIf { it.isNotEmpty() } ?: return null
        val text = renderer["contentText"].text.orEmpty().trim()
        if (text.isEmpty()) return null

        val authorName = trimmedNonEmpty(renderer["authorText"].text).orEmpty()
        val authorChannelId = browseId(renderer["authorEndpoint"])
        val authorAvatarUrl = largestImageUrl(renderer["authorThumbnail"])
        val isAuthorCreator = renderer["authorIsChannelOwner"].bool ?: false
        val isAuthorVerified = renderer["authorCommentBadge"]["authorCommentBadgeRenderer"]["icon"]["iconType"].string != null
        val isPinned = renderer["pinnedCommentBadge"].exists
        val creatorHeart = renderer["actionButtons"]["commentActionButtonsRenderer"]["creatorHeart"]["creatorHeartRenderer"]
        val isHeartedByCreator = creatorHeart["isHearted"].bool ?: false
        val publishedTimeText = trimmedNonEmpty(renderer["publishedTimeText"].text)
        val likeCountText = normalizedLikeCount(renderer["voteCount"].text ?: renderer["likeCount"].int?.toString())
        val replyCount = renderer["replyCount"].int ?: parseReplyCount(null, replyCountText)

        return VideoComment(
            id = id,
            authorName = authorName,
            authorChannelId = authorChannelId,
            authorAvatarUrl = authorAvatarUrl,
            isAuthorCreator = isAuthorCreator,
            isAuthorVerified = isAuthorVerified,
            isPinned = isPinned,
            isHeartedByCreator = isHeartedByCreator,
            publishedTimeText = publishedTimeText,
            text = text,
            likeCountText = likeCountText,
            replyCount = replyCount,
            replyCountText = replyCountText,
            repliesToken = repliesToken,
            imageAttachmentUrl = null,
        )
    }

    private fun continuationItems(root: JsonNode): Pair<List<JsonNode>, String?> {
        val responses = listOf(
            "onResponseReceivedEndpoints",
            "onResponseReceivedActions",
            "onResponseReceivedCommands",
        ).flatMap { root[it].array }
        val modernItems = responses.flatMap { response ->
            listOf("reloadContinuationItemsCommand", "appendContinuationItemsAction")
                .flatMap { response[it]["continuationItems"].array }
        }
        if (modernItems.isNotEmpty()) return modernItems to null

        val cc = root["continuationContents"]
        val containers = listOf(
            cc["itemSectionContinuation"],
            cc["commentRepliesContinuation"],
            cc["sectionListContinuation"],
        )
        val legacyItems = containers.flatMap { it["contents"].array + it["items"].array }
        val fallbackToken = containers.firstNotNullOfOrNull { container ->
            container["continuations"].array.firstNotNullOfOrNull {
                it["nextContinuationData"]["continuation"].string
            }
        }
        return legacyItems to fallbackToken
    }

    private fun parseSortOptions(items: List<JsonNode>): List<CommentSortOption> {
        val seen = HashSet<String>()
        return items.mapNotNull { item ->
            val title = trimmedNonEmpty(item["title"].text) ?: return@mapNotNull null
            val token = item["serviceEndpoint"]["continuationCommand"]["token"].string
                ?: item["continuation"]["reloadContinuationData"]["continuation"].string
                ?: return@mapNotNull null
            if (!seen.add(token)) return@mapNotNull null
            CommentSortOption(title = title, token = token, isSelected = item["selected"].bool ?: false)
        }
    }

    private fun continuationTokenIn(nodes: List<JsonNode>): String? {
        for (node in nodes) {
            continuationTokenFrom(node["continuationItemRenderer"])?.let { return it }
            val section = node["itemSectionRenderer"]
            if (section.exists) {
                continuationTokenIn(section["contents"].array)?.let { return it }
            }
        }
        return null
    }

    private fun continuationTokenFrom(renderer: JsonNode): String? {
        if (!renderer.exists) return null
        return renderer["continuationEndpoint"]["continuationCommand"]["token"].string
            ?: renderer["button"]["buttonRenderer"]["command"]["continuationCommand"]["token"].string
            ?: renderer["button"]["buttonRenderer"]["navigationEndpoint"]["continuationCommand"]["token"].string
            ?: renderer["button"]["buttonViewModel"]["onTap"]["innertubeCommand"]["continuationCommand"]["token"].string
    }

    private fun browseId(endpoint: JsonNode): String? =
        endpoint["browseEndpoint"]["browseId"].string?.takeIf { it.startsWith("UC") }

    private fun largestImageUrl(node: JsonNode): String? {
        val candidates = node["thumbnails"].array + node["sources"].array
        return candidates.mapNotNull { item ->
            val url = catalogImageUrl(item["url"].string) ?: return@mapNotNull null
            (item["width"].int ?: 0) to url
        }.maxByOrNull { it.first }?.second
    }

    private fun trimmedNonEmpty(text: String?): String? = text?.trim()?.takeIf { it.isNotEmpty() }

    private fun normalizedLikeCount(text: String?): String? =
        trimmedNonEmpty(text)?.takeIf { it != "0" }

    private fun parseReplyCount(raw: String?, fallbackText: String?): Int {
        trimmedNonEmpty(raw)?.let(::parseShortCount)?.let { return it }
        trimmedNonEmpty(fallbackText)?.let(::parseShortCount)?.let { return it }
        return 0
    }

    private fun parseShortCount(text: String): Int? {
        val compact = text.lowercase().replace('\u00a0', ' ').replace('\u202f', ' ')
        SHORT_REGEX.find(compact)?.let { match ->
            val number = match.groupValues[1].replace(',', '.').toDoubleOrNull() ?: return null
            val mult = when (match.groupValues[2]) {
                "k" -> 1_000.0
                "b" -> 1_000_000_000.0
                else -> 1_000_000.0
            }
            return (number * mult).roundToInt()
        }
        val plain = PLAIN_REGEX.find(compact)?.groupValues?.get(1) ?: return null
        return plain.filter { it in '0'..'9' }.toIntOrNull()
    }

    private class EntityLookup(root: JsonNode) {
        private val commentsByKey = HashMap<String, JsonNode>()
        private val commentsById = HashMap<String, JsonNode>()
        private val surfacesByKey = HashMap<String, JsonNode>()
        private val toolbarStatesByKey = HashMap<String, JsonNode>()

        init {
            for (mutation in root["frameworkUpdates"]["entityBatchUpdate"]["mutations"].array) {
                val entityKey = mutation["entityKey"].string
                val payload = mutation["payload"]

                val comment = payload["commentEntityPayload"]
                if (comment.exists) {
                    (entityKey ?: comment["key"].string)?.let { commentsByKey[it] = comment }
                    comment["key"].string?.let { commentsByKey[it] = comment }
                    comment["properties"]["commentId"].string?.let { commentsById[it] = comment }
                    continue
                }
                val surface = payload["commentSurfaceEntityPayload"]
                if (surface.exists) {
                    (entityKey ?: surface["key"].string)?.let { surfacesByKey[it] = surface }
                    surface["key"].string?.let { surfacesByKey[it] = surface }
                    continue
                }
                val toolbar = payload["engagementToolbarStateEntityPayload"]
                if (toolbar.exists) {
                    (entityKey ?: toolbar["key"].string)?.let { toolbarStatesByKey[it] = toolbar }
                    toolbar["key"].string?.let { toolbarStatesByKey[it] = toolbar }
                }
            }
        }

        fun comment(key: String?, commentId: String?): JsonNode =
            key?.let { commentsByKey[it] } ?: commentId?.let { commentsById[it] } ?: JsonNode.EMPTY

        fun surface(key: String?): JsonNode = key?.let { surfacesByKey[it] } ?: JsonNode.EMPTY
        fun toolbarState(key: String?): JsonNode = key?.let { toolbarStatesByKey[it] } ?: JsonNode.EMPTY
    }

    companion object {
        private val SHORT_REGEX = Regex("([0-9]+(?:[.,][0-9]+)?)\\s*(k|m|b)(?:[^a-z]|$)")
        private val PLAIN_REGEX = Regex("([0-9][0-9 ,.]*)")
    }
}
