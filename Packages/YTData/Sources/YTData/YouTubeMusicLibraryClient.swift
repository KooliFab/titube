import Core
import Foundation

/// A playlist owned by the signed-in YouTube channel, listed before it is imported.
public struct YouTubeAccountPlaylist: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let itemCount: Int
    public let artworkURL: URL?

    public init(id: String, title: String, itemCount: Int, artworkURL: URL? = nil) {
        self.id = id
        self.title = title
        self.itemCount = itemCount
        self.artworkURL = artworkURL
    }
}

public protocol YouTubeMusicLibraryFetching: Sendable {
    func playlists(accessToken: String) async throws -> [YouTubeAccountPlaylist]
    func tracks(accessToken: String, playlistID: String) async throws -> [MusicTrack]
    /// Liked videos in YouTube's Music category, most recent like first.
    func likedMusic(accessToken: String) async throws -> [MusicTrack]
}

/// Reads the signed-in channel's playlists and liked music through the YouTube Data API, with the read-only scope.
public struct YouTubeMusicLibraryClient: YouTubeMusicLibraryFetching {
    static let musicCategoryID = "10"
    /// YouTube caps a playlist at 5,000 videos: 100 pages of 50.
    static let maxPages = 100
    private let transport: CatalogTransport

    public init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = 20
        let session = URLSession(configuration: configuration)
        self.init { try await session.data(for: $0) }
    }

    init(transport: @escaping CatalogTransport) { self.transport = transport }

    public func playlists(accessToken: String) async throws -> [YouTubeAccountPlaylist] {
        let pages: [PlaylistPage] = try await pages(
            "playlists", [("part", "snippet,contentDetails"), ("mine", "true")], accessToken: accessToken
        )
        var seen = Set<String>()
        return pages.flatMap(\.items).compactMap { item in
            guard !item.id.isEmpty, seen.insert(item.id).inserted else { return nil }
            return YouTubeAccountPlaylist(
                id: item.id,
                title: item.snippet.title,
                itemCount: item.contentDetails?.itemCount ?? 0,
                artworkURL: item.snippet.thumbnails?.preferredURL
            )
        }
    }

    public func tracks(accessToken: String, playlistID: String) async throws -> [MusicTrack] {
        let pages: [PlaylistItemPage] = try await pages(
            "playlistItems", [("part", "snippet"), ("playlistId", playlistID)], accessToken: accessToken
        )
        var seen = Set<String>()
        return pages.flatMap(\.items).compactMap { item in
            let snippet = item.snippet
            // Deleted and private videos keep a placeholder entry with no owner.
            guard let id = snippet.resourceId.videoId, Self.isVideoID(id), seen.insert(id).inserted,
                  let owner = snippet.videoOwnerChannelTitle, !owner.isEmpty else { return nil }
            return Self.track(
                id: id, title: snippet.title, channel: owner, channelID: snippet.videoOwnerChannelId,
                thumbnails: snippet.thumbnails, duration: nil
            )
        }
    }

    public func likedMusic(accessToken: String) async throws -> [MusicTrack] {
        let pages: [VideoPage] = try await pages(
            "videos", [("part", "snippet,contentDetails"), ("myRating", "like")], accessToken: accessToken
        )
        var seen = Set<String>()
        return pages.flatMap(\.items).compactMap { item in
            guard item.snippet.categoryId == Self.musicCategoryID, Self.isVideoID(item.id),
                  seen.insert(item.id).inserted else { return nil }
            return Self.track(
                id: item.id, title: item.snippet.title, channel: item.snippet.channelTitle,
                channelID: item.snippet.channelId, thumbnails: item.snippet.thumbnails,
                duration: item.contentDetails.flatMap { Self.seconds(iso8601: $0.duration) }
            )
        }
    }

    /// Songs uploaded by YouTube Music come from an "Artist - Topic" channel: keep the artist's name only.
    private static func track(
        id: String, title: String, channel: String, channelID: String?,
        thumbnails: [String: APIThumbnail]?, duration: TimeInterval?
    ) -> MusicTrack {
        let topicSuffix = " - Topic"
        let isTopic = channel.hasSuffix(topicSuffix)
        return MusicTrack(
            id: id,
            title: title,
            artist: isTopic ? String(channel.dropLast(topicSuffix.count)) : channel,
            artistID: isTopic ? channelID : nil,
            artworkURL: thumbnails?.preferredURL,
            duration: duration
        )
    }

    /// Parses an ISO 8601 duration such as `PT1H2M3S`.
    static func seconds(iso8601 text: String?) -> TimeInterval? {
        guard let text, text.hasPrefix("P") else { return nil }
        var total = 0.0
        var number = ""
        var inTime = false
        for character in text.dropFirst() {
            if character.isNumber || character == "." {
                number.append(character)
                continue
            }
            if character == "T" {
                inTime = true
                continue
            }
            guard let value = Double(number) else { return nil }
            number = ""
            switch (character, inTime) {
            case ("D", false): total += value * 86_400
            case ("H", true): total += value * 3_600
            case ("M", true): total += value * 60
            case ("S", true): total += value
            default: return nil
            }
        }
        return number.isEmpty && total > 0 ? total : nil
    }

    private static func isVideoID(_ id: String) -> Bool {
        id.range(of: #"^[A-Za-z0-9_-]{11}$"#, options: .regularExpression) != nil
    }

    private func pages<Page: PagedResponse>(
        _ resource: String, _ parameters: [(String, String)], accessToken: String
    ) async throws -> [Page] {
        var pages: [Page] = []
        var seenTokens = Set<String>()
        var token: String?
        repeat {
            try Task.checkCancellation()
            guard pages.count < Self.maxPages else { break }
            let page: Page = try await fetch(resource, parameters, accessToken: accessToken, token: token)
            pages.append(page)
            token = page.nextPageToken
            if let token, token.isEmpty || !seenTokens.insert(token).inserted { throw CatalogError.invalidResponse }
        } while token != nil
        return pages
    }

    private func fetch<Page: Decodable>(
        _ resource: String, _ parameters: [(String, String)], accessToken: String, token: String?
    ) async throws -> Page {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "www.googleapis.com"
        components.path = "/youtube/v3/\(resource)"
        var query = parameters.map { URLQueryItem(name: $0.0, value: $0.1) }
        query.append(URLQueryItem(name: "maxResults", value: "50"))
        if let token { query.append(URLQueryItem(name: "pageToken", value: token)) }
        components.queryItems = query
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = components.url else { throw CatalogError.invalidResponse }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        return try await JSONDecoder().decode(Page.self, from: catalogResponse(for: request, transport: transport))
    }
}

private protocol PagedResponse: Decodable {
    var nextPageToken: String? { get }
}

private struct PlaylistPage: PagedResponse {
    let nextPageToken: String?
    let items: [Item]

    struct Item: Decodable {
        let id: String
        let snippet: Snippet
        let contentDetails: Details?
    }

    struct Snippet: Decodable {
        let title: String
        let thumbnails: [String: APIThumbnail]?
    }

    struct Details: Decodable { let itemCount: Int? }
}

private struct PlaylistItemPage: PagedResponse {
    let nextPageToken: String?
    let items: [Item]

    struct Item: Decodable { let snippet: Snippet }

    struct Snippet: Decodable {
        let title: String
        let videoOwnerChannelTitle: String?
        let videoOwnerChannelId: String?
        let thumbnails: [String: APIThumbnail]?
        let resourceId: Resource
    }

    struct Resource: Decodable { let videoId: String? }
}

private struct VideoPage: PagedResponse {
    let nextPageToken: String?
    let items: [Item]

    struct Item: Decodable {
        let id: String
        let snippet: Snippet
        let contentDetails: Details?
    }

    struct Snippet: Decodable {
        let title: String
        let channelTitle: String
        let channelId: String?
        let categoryId: String?
        let thumbnails: [String: APIThumbnail]?
    }

    struct Details: Decodable { let duration: String? }
}

private struct APIThumbnail: Decodable { let url: URL? }

private extension Dictionary where Key == String, Value == APIThumbnail {
    var preferredURL: URL? { self["high"]?.url ?? self["medium"]?.url ?? self["default"]?.url }
}
