import Core
import Foundation

struct CommentsParser {
    func metadata(from root: JSONNode) -> VideoCommentsMetadata {
        var countText: String?
        var sortOptions: [CommentSortOption] = []
        var panelToken: String?

        for panel in root["engagementPanels"].array {
            let renderer = panel["engagementPanelSectionListRenderer"]
            guard renderer["panelIdentifier"].string == "engagement-panel-comments-section" else { continue }
            let header = renderer["header"]["engagementPanelTitleHeaderRenderer"]
            if countText == nil {
                countText = trimmedNonEmpty(header["contextualInfo"].text)
            }
            if sortOptions.isEmpty {
                sortOptions = parseSortOptions(header["menu"]["sortFilterSubMenuRenderer"]["subMenuItems"].array)
            }
            if panelToken == nil {
                let sections = renderer["content"]["sectionListRenderer"]["contents"].array
                panelToken = continuationToken(in: sections)
            }
        }

        let results = root["contents"]["twoColumnWatchNextResults"]["results"]["results"]["contents"].array
        var sectionToken: String?
        var hasDisabledMessage = false

        for node in results {
            let section = node["itemSectionRenderer"]
            guard section.exists else { continue }
            let contents = section["contents"].array

            if countText == nil {
                for item in contents {
                    let entry = item["commentsEntryPointHeaderRenderer"]
                    if let entryCount = trimmedNonEmpty(entry["commentCount"].text) {
                        countText = entryCount
                        break
                    }
                }
            }

            let isCommentSection = section["sectionIdentifier"].string == "comment-item-section"
                || section["targetId"].string == "comments-section"
            guard isCommentSection else { continue }

            if sectionToken == nil {
                sectionToken = continuationToken(in: contents)
            }
            if contents.contains(where: { $0["messageRenderer"].exists }) {
                hasDisabledMessage = true
            }
        }

        let initialToken = panelToken ?? sectionToken
        let isDisabled = initialToken == nil && sortOptions.isEmpty && hasDisabledMessage

        return VideoCommentsMetadata(
            countText: countText,
            initialToken: initialToken,
            sortOptions: sortOptions,
            isDisabled: isDisabled
        )
    }

    func parse(_ root: JSONNode, currentToken: String? = nil) -> VideoCommentsPage {
        let entities = EntityLookup(root: root)
        let (items, fallbackToken) = continuationItems(from: root)

        var countText: String?
        var sortOptions: [CommentSortOption] = []
        var comments: [VideoComment] = []
        var seenIDs = Set<String>()
        var nextToken: String?

        for item in items {
            let header = item["commentsHeaderRenderer"]
            if header.exists {
                if countText == nil {
                    countText = trimmedNonEmpty(header["countText"].text ?? header["commentsCount"].text)
                }
                if sortOptions.isEmpty {
                    sortOptions = parseSortOptions(header["sortMenu"]["sortFilterSubMenuRenderer"]["subMenuItems"].array)
                }
                continue
            }

            let thread = item["commentThreadRenderer"]
            if thread.exists {
                let replies = thread["replies"]["commentRepliesRenderer"]
                let repliesToken = replies.exists ? continuationToken(in: replies["contents"].array) : nil
                let replyCountText = trimmedNonEmpty(
                    replies["viewReplies"]["buttonRenderer"]["text"].text
                        ?? replies["viewReplies"]["buttonViewModel"]["title"].text
                )
                let parsed: VideoComment?
                if thread["commentViewModel"].exists {
                    let vm = unwrapCommentViewModel(thread["commentViewModel"])
                    parsed = modernComment(
                        from: vm,
                        entities: entities,
                        repliesToken: repliesToken,
                        replyCountText: replyCountText
                    )
                } else if thread["comment"]["commentRenderer"].exists {
                    parsed = legacyComment(
                        from: thread["comment"]["commentRenderer"],
                        repliesToken: repliesToken,
                        replyCountText: replyCountText
                    )
                } else {
                    parsed = nil
                }
                if let parsed, seenIDs.insert(parsed.id).inserted {
                    comments.append(parsed)
                }
                continue
            }

            if item["commentViewModel"].exists {
                let vm = unwrapCommentViewModel(item["commentViewModel"])
                if let parsed = modernComment(from: vm, entities: entities, repliesToken: nil, replyCountText: nil),
                   seenIDs.insert(parsed.id).inserted {
                    comments.append(parsed)
                }
                continue
            }

            if item["commentRenderer"].exists {
                if let parsed = legacyComment(from: item["commentRenderer"], repliesToken: nil, replyCountText: nil),
                   seenIDs.insert(parsed.id).inserted {
                    comments.append(parsed)
                }
                continue
            }

            if nextToken == nil, item["continuationItemRenderer"].exists {
                nextToken = continuationToken(from: item["continuationItemRenderer"])
            }
        }

        let resolvedNext = nextToken ?? fallbackToken
        return VideoCommentsPage(
            items: comments,
            nextToken: resolvedNext == currentToken ? nil : resolvedNext,
            countText: countText,
            sortOptions: sortOptions
        )
    }

    // MARK: - Modern Entity-Backed Comments

    private func unwrapCommentViewModel(_ node: JSONNode) -> JSONNode {
        node["commentViewModel"].exists ? node["commentViewModel"] : node
    }

    private func modernComment(
        from vm: JSONNode,
        entities: EntityLookup,
        repliesToken: String?,
        replyCountText: String?
    ) -> VideoComment? {
        let commentKey = vm["commentKey"].string
        let vmCommentID = vm["commentId"].string
        let entity = entities.comment(key: commentKey, commentID: vmCommentID)
        guard entity.exists else { return nil }

        let properties = entity["properties"]
        guard let id = properties["commentId"].string ?? vmCommentID, !id.isEmpty else { return nil }

        let surface = entities.surface(key: vm["commentSurfaceKey"].string)
        let toolbarStateKey = vm["toolbarStateKey"].string ?? properties["toolbarStateKey"].string
        let toolbarState = entities.toolbarState(key: toolbarStateKey)

        let rawText = properties["content"]["content"].string ?? properties["content"].text ?? ""
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        let imageAttachmentURL = largestImageURL(
            surface["imageAttachmentViewModel"]["commentImageAttachmentViewModel"]["image"]
        )
        guard !text.isEmpty || imageAttachmentURL != nil else { return nil }

        let author = entity["author"]
        let authorName = trimmedNonEmpty(author["displayName"].string) ?? ""
        let authorChannelID = author["channelId"].string
            ?? browseID(author["channelCommand"]["innertubeCommand"])
            ?? browseID(surface["avatar"]["avatarViewModel"]["endpoint"]["innertubeCommand"])
        let authorAvatarURL = catalogImageURL(author["avatarThumbnailUrl"].string)
            ?? largestImageURL(surface["avatar"]["avatarViewModel"]["image"])
        let isAuthorCreator = author["isCreator"].bool ?? false
        let isAuthorVerified = (author["isVerified"].bool ?? false) || (author["isArtist"].bool ?? false)

        let isPinned = trimmedNonEmpty(vm["pinnedText"].text) != nil
        let isHeartedByCreator = toolbarState["heartState"].string == "TOOLBAR_HEART_STATE_HEARTED"
        let publishedTimeText = trimmedNonEmpty(properties["publishedTime"].string)

        let toolbar = entity["toolbar"]
        let likeCountText = normalizedLikeCount(toolbar["likeCountNotliked"].string)
        let replyCount = parseReplyCount(toolbar["replyCount"].string, fallbackText: replyCountText)

        return VideoComment(
            id: id,
            authorName: authorName,
            authorChannelID: authorChannelID,
            authorAvatarURL: authorAvatarURL,
            isAuthorCreator: isAuthorCreator,
            isAuthorVerified: isAuthorVerified,
            isPinned: isPinned,
            isHeartedByCreator: isHeartedByCreator,
            publishedTimeText: publishedTimeText,
            text: text,
            likeCountText: likeCountText,
            replyCount: replyCount,
            replyCountText: replyCountText,
            repliesToken: repliesToken,
            imageAttachmentURL: imageAttachmentURL
        )
    }

    // MARK: - Legacy Renderer Comments

    private func legacyComment(
        from renderer: JSONNode,
        repliesToken: String?,
        replyCountText: String?
    ) -> VideoComment? {
        guard let id = renderer["commentId"].string, !id.isEmpty else { return nil }
        let rawText = renderer["contentText"].text ?? ""
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }

        let authorName = trimmedNonEmpty(renderer["authorText"].text) ?? ""
        let authorChannelID = browseID(renderer["authorEndpoint"])
        let authorAvatarURL = largestImageURL(renderer["authorThumbnail"])
        let isAuthorCreator = renderer["authorIsChannelOwner"].bool ?? false
        let badgeIcon = renderer["authorCommentBadge"]["authorCommentBadgeRenderer"]["icon"]["iconType"].string
        let isAuthorVerified = badgeIcon != nil
        let isPinned = renderer["pinnedCommentBadge"].exists
        let creatorHeart = renderer["actionButtons"]["commentActionButtonsRenderer"]["creatorHeart"]["creatorHeartRenderer"]
        let isHeartedByCreator = creatorHeart["isHearted"].bool ?? false
        let publishedTimeText = trimmedNonEmpty(renderer["publishedTimeText"].text)
        let likeCountText = normalizedLikeCount(
            renderer["voteCount"].text ?? renderer["likeCount"].integer.map(String.init)
        )
        let replyCount = renderer["replyCount"].integer
            ?? parseReplyCount(nil, fallbackText: replyCountText)

        return VideoComment(
            id: id,
            authorName: authorName,
            authorChannelID: authorChannelID,
            authorAvatarURL: authorAvatarURL,
            isAuthorCreator: isAuthorCreator,
            isAuthorVerified: isAuthorVerified,
            isPinned: isPinned,
            isHeartedByCreator: isHeartedByCreator,
            publishedTimeText: publishedTimeText,
            text: text,
            likeCountText: likeCountText,
            replyCount: replyCount,
            replyCountText: replyCountText,
            repliesToken: repliesToken,
            imageAttachmentURL: nil
        )
    }

    // MARK: - Helpers

    private func continuationItems(from root: JSONNode) -> ([JSONNode], String?) {
        let responses = ["onResponseReceivedEndpoints", "onResponseReceivedActions", "onResponseReceivedCommands"]
            .flatMap { root[$0].array }
        let modernItems = responses.flatMap { response in
            ["reloadContinuationItemsCommand", "appendContinuationItemsAction"]
                .flatMap { response[$0]["continuationItems"].array }
        }
        if !modernItems.isEmpty {
            return (modernItems, nil)
        }

        let continuationContents = root["continuationContents"]
        let containers = [
            continuationContents["itemSectionContinuation"],
            continuationContents["commentRepliesContinuation"],
            continuationContents["sectionListContinuation"]
        ]
        let legacyItems = containers.flatMap { $0["contents"].array + $0["items"].array }
        let fallbackToken = containers.lazy.compactMap { container in
            container["continuations"].array.lazy.compactMap {
                $0["nextContinuationData"]["continuation"].string
            }.first
        }.first
        return (legacyItems, fallbackToken)
    }

    private func parseSortOptions(_ items: [JSONNode]) -> [CommentSortOption] {
        var seen = Set<String>()
        return items.compactMap { item in
            guard let title = trimmedNonEmpty(item["title"].text),
                  let token = item["serviceEndpoint"]["continuationCommand"]["token"].string
                      ?? item["continuation"]["reloadContinuationData"]["continuation"].string,
                  seen.insert(token).inserted else {
                return nil
            }
            return CommentSortOption(
                title: title,
                token: token,
                isSelected: item["selected"].bool ?? false
            )
        }
    }

    private func continuationToken(in nodes: [JSONNode]) -> String? {
        for node in nodes {
            if let token = continuationToken(from: node["continuationItemRenderer"]) {
                return token
            }
            let section = node["itemSectionRenderer"]
            if section.exists, let token = continuationToken(in: section["contents"].array) {
                return token
            }
        }
        return nil
    }

    private func continuationToken(from renderer: JSONNode) -> String? {
        guard renderer.exists else { return nil }
        return renderer["continuationEndpoint"]["continuationCommand"]["token"].string
            ?? renderer["button"]["buttonRenderer"]["command"]["continuationCommand"]["token"].string
            ?? renderer["button"]["buttonRenderer"]["navigationEndpoint"]["continuationCommand"]["token"].string
            ?? renderer["button"]["buttonViewModel"]["onTap"]["innertubeCommand"]["continuationCommand"]["token"].string
    }

    private func browseID(_ endpoint: JSONNode) -> String? {
        let id = endpoint["browseEndpoint"]["browseId"].string
        return id?.hasPrefix("UC") == true ? id : nil
    }

    private func largestImageURL(_ node: JSONNode) -> URL? {
        let candidates = node["thumbnails"].array + node["sources"].array
        return candidates.compactMap { item -> (Int, URL)? in
            guard let url = catalogImageURL(item["url"].string) else { return nil }
            return (item["width"].integer ?? 0, url)
        }.max { $0.0 < $1.0 }?.1
    }

    private func trimmedNonEmpty(_ text: String?) -> String? {
        guard let text else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private func normalizedLikeCount(_ text: String?) -> String? {
        guard let trimmed = trimmedNonEmpty(text), trimmed != "0" else { return nil }
        return trimmed
    }

    private func parseReplyCount(_ raw: String?, fallbackText: String?) -> Int {
        if let raw = trimmedNonEmpty(raw), let parsed = parseShortCount(raw) {
            return parsed
        }
        if let fallbackText = trimmedNonEmpty(fallbackText), let parsed = parseShortCount(fallbackText) {
            return parsed
        }
        return 0
    }

    private func parseShortCount(_ text: String) -> Int? {
        let compact = text.lowercased()
            .replacingOccurrences(of: "\u{00a0}", with: " ")
            .replacingOccurrences(of: "\u{202f}", with: " ")
        if let match = compact.firstMatch(of: /([0-9]+(?:[.,][0-9]+)?)\s*(k|m|b)(?:[^a-z]|$)/),
           let number = Double(match.1.replacingOccurrences(of: ",", with: ".")) {
            let multiplier: Double
            switch match.2 {
            case "k": multiplier = 1_000
            case "b": multiplier = 1_000_000_000
            default: multiplier = 1_000_000
            }
            let result = (number * multiplier).rounded()
            return result < Double(Int.max) ? Int(result) : nil
        }
        guard let match = compact.firstMatch(of: /([0-9][0-9 ,.]*)/) else { return nil }
        let digits = match.1.filter { $0.isASCII && $0.isWholeNumber }
        return Int(digits)
    }
}

private struct EntityLookup {
    private let commentsByKey: [String: JSONNode]
    private let commentsByID: [String: JSONNode]
    private let surfacesByKey: [String: JSONNode]
    private let toolbarStatesByKey: [String: JSONNode]

    init(root: JSONNode) {
        var commentsByKey: [String: JSONNode] = [:]
        var commentsByID: [String: JSONNode] = [:]
        var surfacesByKey: [String: JSONNode] = [:]
        var toolbarStatesByKey: [String: JSONNode] = [:]

        for mutation in root["frameworkUpdates"]["entityBatchUpdate"]["mutations"].array {
            let entityKey = mutation["entityKey"].string
            let payload = mutation["payload"]

            let comment = payload["commentEntityPayload"]
            if comment.exists {
                if let key = entityKey ?? comment["key"].string {
                    commentsByKey[key] = comment
                }
                if let payloadKey = comment["key"].string {
                    commentsByKey[payloadKey] = comment
                }
                if let commentID = comment["properties"]["commentId"].string {
                    commentsByID[commentID] = comment
                }
                continue
            }

            let surface = payload["commentSurfaceEntityPayload"]
            if surface.exists {
                if let key = entityKey ?? surface["key"].string {
                    surfacesByKey[key] = surface
                }
                if let payloadKey = surface["key"].string {
                    surfacesByKey[payloadKey] = surface
                }
                continue
            }

            let toolbarState = payload["engagementToolbarStateEntityPayload"]
            if toolbarState.exists {
                if let key = entityKey ?? toolbarState["key"].string {
                    toolbarStatesByKey[key] = toolbarState
                }
                if let payloadKey = toolbarState["key"].string {
                    toolbarStatesByKey[payloadKey] = toolbarState
                }
            }
        }

        self.commentsByKey = commentsByKey
        self.commentsByID = commentsByID
        self.surfacesByKey = surfacesByKey
        self.toolbarStatesByKey = toolbarStatesByKey
    }

    func comment(key: String?, commentID: String?) -> JSONNode {
        if let key, let node = commentsByKey[key] { return node }
        if let commentID, let node = commentsByID[commentID] { return node }
        return JSONNode(nil)
    }

    func surface(key: String?) -> JSONNode {
        guard let key else { return JSONNode(nil) }
        return surfacesByKey[key] ?? JSONNode(nil)
    }

    func toolbarState(key: String?) -> JSONNode {
        guard let key else { return JSONNode(nil) }
        return toolbarStatesByKey[key] ?? JSONNode(nil)
    }
}
