import Core
import Foundation

public struct YouTubeSubscriptionsClient: Sendable {
    public static let scope = "https://www.googleapis.com/auth/youtube.readonly"
    private let transport: CatalogTransport

    public init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = 20
        let session = URLSession(configuration: configuration)
        self.init { try await session.data(for: $0) }
    }

    init(transport: @escaping CatalogTransport) { self.transport = transport }

    public func authorizedChannel(accessToken: String) async throws -> ChannelSummary? {
        let page: ChannelPage = try await fetch("channels", accessToken: accessToken)
        if page.items.isEmpty { return nil }
        guard page.items.count == 1, page.nextPageToken == nil,
              let item = page.items.first, !item.id.isEmpty else {
            throw CatalogError.invalidResponse
        }
        return ChannelSummary(id: item.id, name: item.snippet.title, avatarURL: item.snippet.thumbnails?.preferredURL)
    }

    public func subscriptions(accessToken: String, channelID: String) async throws -> [ChannelSummary] {
        var channels: [ChannelSummary] = []
        var channelIDs = Set<String>()
        var seenTokens = Set<String>()
        var token: String?
        repeat {
            try Task.checkCancellation()
            let page: SubscriptionPage = try await fetch("subscriptions", accessToken: accessToken, token: token)
            for item in page.items {
                let snippet = item.snippet
                guard snippet.channelId == channelID else { throw CatalogError.invalidResponse }
                let id = snippet.resourceId.channelId
                guard !id.isEmpty, channelIDs.insert(id).inserted else { continue }
                channels.append(ChannelSummary(id: id, name: snippet.title, avatarURL: snippet.thumbnails?.preferredURL))
            }
            token = page.nextPageToken
            if let token, token.isEmpty || !seenTokens.insert(token).inserted { throw CatalogError.invalidResponse }
        } while token != nil
        return channels
    }

    private func fetch<Page: Decodable>(
        _ resource: String, accessToken: String, token: String? = nil
    ) async throws -> Page {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "www.googleapis.com"
        components.path = "/youtube/v3/\(resource)"
        var query = [URLQueryItem(name: "part", value: "snippet"), URLQueryItem(name: "mine", value: "true"),
                     URLQueryItem(name: "maxResults", value: "50")]
        if let token { query.append(URLQueryItem(name: "pageToken", value: token)) }
        components.queryItems = query
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = components.url else { throw CatalogError.invalidResponse }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        return try await JSONDecoder().decode(Page.self, from: catalogResponse(for: request, transport: transport))
    }
}

private struct ChannelPage: Decodable {
    let nextPageToken: String?
    let items: [Item]

    struct Item: Decodable {
        let id: String
        let snippet: ChannelSnippet
    }

    struct ChannelSnippet: Decodable {
        let title: String
        let thumbnails: [String: Thumbnail]?
    }
}

private struct SubscriptionPage: Decodable {
    let nextPageToken: String?
    let items: [Item]

    struct Item: Decodable {
        let snippet: Snippet
    }

    struct Snippet: Decodable {
        let title: String
        let channelId: String
        let resourceId: Resource
        let thumbnails: [String: Thumbnail]?
    }

    struct Resource: Decodable { let channelId: String }
}

private struct Thumbnail: Decodable { let url: URL? }

private extension Dictionary where Key == String, Value == Thumbnail {
    var preferredURL: URL? { self["medium"]?.url ?? self["default"]?.url }
}
