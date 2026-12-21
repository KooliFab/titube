import Core
import Foundation
import os

struct CatalogParser {
    let now: Date

    func search(_ root: JSONNode, continuation: String?) -> Page<SearchResult> {
        let column = root["contents"]["twoColumnSearchResultsRenderer"]["primaryContents"]
        let initial = column.exists ? column : root["contents"]
        let (items, nextToken) = page(from: root, initial: initial, continuation: continuation)
        var videos = Set<String>()
        var channels = Set<String>()
        let results: [SearchResult] = rows(in: items).compactMap { row in
            if let video = video(from: row), videos.insert(video.id).inserted {
                return .video(video)
            }
            let channel = row["channelRenderer"]
            if let id = channel["channelId"].string, channels.insert(id).inserted {
                return .channel(ChannelSummary(
                    id: id,
                    name: channel["title"].text ?? "",
                    avatarURL: thumbnail(channel["thumbnail"])
                ))
            }
            return nil
        }
        return Page(items: results, nextToken: nextToken)
    }

    func channelVideos(_ root: JSONNode, channelID: String, continuation: String?) -> Page<VideoSummary> {
        let column = root["contents"]["twoColumnBrowseResultsRenderer"]
        let contents = column.exists ? column : root["contents"]
        let tabs = contents["tabs"].array.map { $0["tabRenderer"] }.filter { $0["content"].exists }
        let tab = tabs.first { tab in
            let url = tab["endpoint"]["commandMetadata"]["webCommandMetadata"]["url"].string
                .flatMap(URLComponents.init(string:))
            let label = tab["title"].text?.lowercased()
            return tab["tabIdentifier"].string == "videos"
                || url?.path.split(separator: "/").last == "videos"
                || label == "vidéos" || label == "videos"
        } ?? tabs.first {
            $0["selected"].bool == true && !$0["endpoint"].exists && !$0["title"].exists
        }
        let initial = tab?["content"] ?? contents
        let channelName = root["metadata"]["channelMetadataRenderer"]["title"].text ?? ""
        let (items, nextToken) = page(from: root, initial: initial, continuation: continuation)
        let videos = distinctVideos(in: items, channelID: channelID, channelName: channelName)
        return Page(items: videos, nextToken: nextToken)
    }

    func details(_ root: JSONNode, videoID: String) -> VideoDetails {
        let column = root["contents"]["twoColumnWatchNextResults"]
        let info = column["results"]["results"]["contents"].array
        let primary = firstRenderer("videoPrimaryInfoRenderer", in: info)
        let secondary = firstRenderer("videoSecondaryInfoRenderer", in: info)
        let owner = secondary["owner"]["videoOwnerRenderer"]
        let microformat = root["microformat"]["microformatDataRenderer"]
        let playerOverlay = root["playerOverlays"]["playerOverlayRenderer"]
        let overlay = playerOverlay["videoDetails"]["playerOverlayVideoDetailsRenderer"]
        let descriptionItems = root["engagementPanels"].array.flatMap {
            $0["engagementPanelSectionListRenderer"]["content"]["structuredDescriptionContentRenderer"]["items"].array
        }
        let header = firstRenderer("videoDescriptionHeaderRenderer", in: descriptionItems)
        let body = firstRenderer("expandableVideoDescriptionBodyRenderer", in: descriptionItems)
        let viewCount = primary["viewCount"]["videoViewCountRenderer"]
        let summary = VideoSummary(
            id: videoID,
            title: primary["title"].text ?? header["title"].text ?? overlay["title"].text ?? microformat["title"].text ?? "",
            channelID: browseID(owner["navigationEndpoint"])
                ?? browseID(header["channelNavigationEndpoint"]) ?? channelID(in: owner["title"]) ?? "",
            channelName: owner["title"].text ?? header["channel"].text ?? "",
            thumbnailURL: thumbnail(primary["thumbnail"]) ?? thumbnail(microformat["thumbnail"])
                ?? YouTubeID.defaultThumbnailURL(videoID: videoID),
            duration: duration(primary["lengthText"].text) ?? microformat["lengthSeconds"].integer.map(Double.init),
            publishedAt: releaseDate(header["publishDate"].text ?? primary["dateText"].text)
                ?? releaseDate(primary["relativeDateText"].text),
            viewCount: viewCount["originalViewCount"].integer
                ?? count(viewCount["viewCount"].text ?? header["views"].text)
        )
        let description = secondary["attributedDescription"].text ?? secondary["description"].text
            ?? body["attributedDescriptionBodyText"].text ?? body["descriptionBodyText"].text
            ?? microformat["description"].text ?? ""
        let related = distinctVideos(in: column["secondaryResults"]["secondaryResults"]["results"].array)
            .filter { $0.id != videoID }
        let comments = CommentsParser().metadata(from: root)
        return VideoDetails(summary: summary, description: description, related: related, comments: comments)
    }

    private func firstRenderer(_ name: String, in nodes: [JSONNode]) -> JSONNode {
        nodes.lazy.map { $0[name] }.first { $0.exists } ?? JSONNode(nil)
    }

    private func page(
        from root: JSONNode,
        initial: JSONNode,
        continuation: String?
    ) -> ([JSONNode], String?) {
        let items: [JSONNode]
        var token: String?
        if continuation != nil {
            let responses = ["onResponseReceivedCommands", "onResponseReceivedActions", "onResponseReceivedEndpoints"]
                .flatMap { root[$0].array }
            items = responses.flatMap { response in
                ["appendContinuationItemsAction", "reloadContinuationItemsCommand"]
                    .flatMap { response[$0]["continuationItems"].array }
            }
            if items.isEmpty {
                let contents = root["continuationContents"]
                let containers = ["itemSectionContinuation", "sectionListContinuation", "gridContinuation", "richGridContinuation"]
                    .map { contents[$0] }
                let fallback = containers.flatMap(listItems)
                token = nextToken(in: fallback) ?? containers.lazy.compactMap(listToken).first
                return (fallback, token == continuation ? nil : token)
            }
        } else {
            let containers = [initial["sectionListRenderer"], initial["richGridRenderer"], initial["gridRenderer"], initial]
            items = containers.flatMap(listItems)
            token = containers.lazy.compactMap(listToken).first
        }
        token = nextToken(in: items) ?? token
        return (items, token == continuation ? nil : token)
    }

    private func listItems(_ node: JSONNode) -> [JSONNode] {
        node["contents"].array + node["items"].array
    }

    private func listToken(_ node: JSONNode) -> String? {
        node["continuations"].array.lazy.compactMap { $0["nextContinuationData"]["continuation"].string }.first
    }

    private func nextToken(in nodes: [JSONNode]) -> String? {
        for node in nodes {
            let continuation = node["continuationItemRenderer"]
            let token = continuation["continuationEndpoint"]["continuationCommand"]["token"].string
                ?? continuation["button"]["buttonRenderer"]["command"]["continuationCommand"]["token"].string
            if let token { return token }
        }
        for node in nodes {
            let section = node["itemSectionRenderer"]
            if let token = nextToken(in: listItems(section)) ?? listToken(section) { return token }
        }
        return nil
    }

    private func rows(in nodes: [JSONNode]) -> [JSONNode] {
        nodes.flatMap { node -> [JSONNode] in
            if node["itemSectionRenderer"].exists {
                return rows(in: listItems(node["itemSectionRenderer"]))
            }
            if node["richItemRenderer"].exists { return [node["richItemRenderer"]["content"]] }
            let shelf = node["shelfRenderer"]["content"]
            if shelf.exists {
                return rows(in: listItems(shelf["verticalListRenderer"]) + listItems(shelf["horizontalListRenderer"]))
            }
            return [node]
        }
    }

    private func distinctVideos(
        in items: [JSONNode],
        channelID: String = "",
        channelName: String = ""
    ) -> [VideoSummary] {
        var seen = Set<String>()
        return rows(in: items).compactMap { node in
            guard let video = video(from: node, channelID: channelID, channelName: channelName),
                  seen.insert(video.id).inserted else { return nil }
            return video
        }
    }

    private func video(from node: JSONNode, channelID fallbackID: String = "", channelName fallbackName: String = "") -> VideoSummary? {
        let legacy = ["videoRenderer", "compactVideoRenderer", "gridVideoRenderer"]
            .lazy.map { node[$0] }.first { $0["videoId"].string != nil }
        if let legacy, let id = legacy["videoId"].string {
            let bylines = ["ownerText", "shortBylineText", "longBylineText", "byline"].map { legacy[$0] }
            let overlays = legacy["thumbnailOverlays"].array.map { $0["thumbnailOverlayTimeStatusRenderer"] }
            let isLive = overlays.contains { $0["style"].string == "LIVE" }
                || legacy["badges"].array.contains { $0["metadataBadgeRenderer"]["style"].string == "BADGE_STYLE_TYPE_LIVE_NOW" }
            return VideoSummary(
                id: id,
                title: legacy["title"].text ?? "",
                channelID: bylines.lazy.compactMap(channelID(in:)).first ?? fallbackID,
                channelName: bylines.lazy.compactMap(\.text).first ?? fallbackName,
                thumbnailURL: thumbnail(legacy["thumbnail"]),
                duration: isLive ? nil : duration(legacy["lengthText"].text ?? overlays.lazy.compactMap { $0["text"].text }.first),
                publishedAt: releaseDate(legacy["publishedTimeText"].text),
                viewCount: count(legacy["viewCountText"].text ?? legacy["shortViewCountText"].text)
            )
        }

        let lockup = node["lockupViewModel"]
        guard lockup["contentType"].string == "LOCKUP_CONTENT_TYPE_VIDEO",
              let id = lockup["contentId"].string else { return nil }
        let metadata = lockup["metadata"]["lockupMetadataViewModel"]
        let parts = metadata["metadata"]["contentMetadataViewModel"]["metadataRows"].array.flatMap { $0["metadataParts"].array }
        let labels = parts.flatMap { [$0["accessibilityLabel"].text, $0["text"].text].compactMap { $0 } }
        let byline = parts.lazy.map { $0["text"] }.first { channelID(in: $0) != nil }
        let avatar = metadata["image"]["decoratedAvatarViewModel"]
        let avatarID = browseID(avatar["rendererContext"]["commandContext"]["onTap"]["innertubeCommand"])
        let image = lockup["contentImage"]["thumbnailViewModel"]
        let badges = image["overlays"].array.flatMap { overlay in
            overlay["thumbnailBottomOverlayViewModel"]["badges"].array.map { $0["thumbnailBadgeViewModel"] }
        }
        let isLive = badges.contains { $0["badgeStyle"].string?.contains("LIVE") == true }
        let name = byline?.text ?? ((avatarID != nil || fallbackID.isEmpty) ? parts.first?["text"].text : nil)
        return VideoSummary(
            id: id,
            title: metadata["title"].text ?? "",
            channelID: byline.flatMap(channelID(in:)) ?? avatarID ?? fallbackID,
            channelName: name ?? fallbackName,
            thumbnailURL: thumbnail(image["image"]) ?? thumbnail(lockup["thumbnail"]),
            duration: isLive ? nil : badges.lazy.compactMap { duration($0["text"].text) }.first,
            publishedAt: labels.lazy.compactMap(releaseDate).first,
            viewCount: labels.lazy.filter(isViewCount).compactMap(count).first
        )
    }

    private func browseID(_ endpoint: JSONNode) -> String? {
        let id = endpoint["browseEndpoint"]["browseId"].string
        return id?.hasPrefix("UC") == true ? id : nil
    }

    private func channelID(in text: JSONNode) -> String? {
        let runs = text["runs"].array.lazy.map { $0["navigationEndpoint"] }
        let commands = text["commandRuns"].array.lazy.map { $0["onTap"]["innertubeCommand"] }
        return runs.compactMap(browseID).first ?? commands.compactMap(browseID).first
    }

    private func thumbnail(_ node: JSONNode) -> URL? {
        let candidates = node["thumbnails"].array + node["sources"].array
        return candidates.compactMap { item -> (Int, URL)? in
            guard let url = catalogImageURL(item["url"].string) else { return nil }
            return (item["width"].integer ?? 0, url)
        }.max { $0.0 < $1.0 }?.1
    }

    private func duration(_ text: String?) -> TimeInterval? {
        guard let text, text.wholeMatch(of: /[0-9]+(?::[0-5][0-9]){1,2}/) != nil else { return nil }
        let seconds = text.split(separator: ":").compactMap { Double($0) }.reduce(0) { $0 * 60 + $1 }
        return seconds.isFinite ? seconds : nil
    }

    private func isViewCount(_ text: String) -> Bool {
        text.lowercased().contains("vue") || text.lowercased().contains("view")
    }

    private func count(_ text: String?) -> Int? {
        guard let text else { return nil }
        let compact = text.lowercased().replacingOccurrences(of: "\u{00a0}", with: " ")
            .replacingOccurrences(of: "\u{202f}", with: " ")
        if let match = compact.firstMatch(of: /^\s*([0-9]+(?:[.,][0-9]+)?)\s*(k|m|b|thousand|mille|million|billion|milliard)(?:[s\s]|$)/),
           let number = Double(match.1.replacingOccurrences(of: ",", with: ".")) {
            let units: Double
            switch match.2 {
            case "k", "thousand", "mille": units = 1_000
            case "b", "billion", "milliard": units = 1_000_000_000
            default: units = 1_000_000
            }
            let result = (number * units).rounded()
            return result < Double(Int.max) ? Int(result) : nil
        }
        guard let match = compact.firstMatch(of: /^\s*([0-9][0-9 ,.]*)/) else { return nil }
        return Int(match.1.filter(\.isASCIIWholeNumber))
    }

    private func releaseDate(_ text: String?) -> Date? {
        guard let text else { return nil }
        let normalized = text.lowercased().replacingOccurrences(of: "\u{00a0}", with: " ")
            .replacingOccurrences(of: "\u{202f}", with: " ")
        if let match = normalized.firstMatch(of: /il y a ([0-9]+)\s+([a-zé]+)|([0-9]+)\s+([a-z]+)\s+ago/),
           let value = Int(match.1 ?? match.3 ?? ""), value < 100_000 {
            let unit = match.2 ?? match.4 ?? ""
            let component: Calendar.Component
            switch unit {
            case "s", "semaine", "semaines", "week", "weeks": component = .weekOfYear
            case "j", "jour", "jours", "day", "days": component = .day
            case "h", "heure", "heures", "hour", "hours": component = .hour
            case "min", "minute", "minutes": component = .minute
            case "mois", "month", "months": component = .month
            case "an", "ans", "année", "années", "year", "years": component = .year
            default: return nil
            }
            return Calendar(identifier: .gregorian).date(byAdding: component, value: -value, to: now)
        }
        if let iso = isoDate(text) { return iso }
        if let match = normalized.firstMatch(of: /([a-z]+\.? [0-9]{1,2}, [0-9]{4})/),
           let parsed = Self.parseLocalizedDate(String(match.1)) {
            return parsed
        }
        guard let match = normalized.firstMatch(of: /([0-9]{1,2} [a-zéû.]+ [0-9]{4})/) else { return nil }
        return Self.parseLocalizedDate(String(match.1))
    }

    private static let localizedDateFormatters = OSAllocatedUnfairLock<[DateFormatter]>(uncheckedState: {
        let specs: [(locale: String, format: String)] = [
            ("en_US_POSIX", "MMM d, yyyy"),
            ("en_US_POSIX", "MMMM d, yyyy"),
            ("en_US_POSIX", "d MMM yyyy"),
            ("en_US_POSIX", "d MMMM yyyy"),
            ("fr_CA", "d MMM yyyy"),
            ("fr_CA", "d MMMM yyyy"),
        ]
        return specs.map { spec in
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: spec.locale)
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateFormat = spec.format
            return formatter
        }
    }())

    private static func parseLocalizedDate(_ value: String) -> Date? {
        localizedDateFormatters.withLockUnchecked { formatters in
            for formatter in formatters {
                if let date = formatter.date(from: value) { return date }
            }
            return nil
        }
    }
}

private extension Character {
    var isASCIIWholeNumber: Bool { isASCII && isWholeNumber }
}

func catalogImageURL(_ text: String?) -> URL? {
    guard let text else { return nil }
    let absolute = text.hasPrefix("//") ? "https:\(text)" : text
    guard let url = URL(string: absolute), let scheme = url.scheme,
          ["http", "https"].contains(scheme.lowercased()), url.host?.isEmpty == false else { return nil }
    return url
}

func isoDate(_ text: String) -> Date? {
    (try? Date.ISO8601FormatStyle().parse(text))
        ?? (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(text))
}
