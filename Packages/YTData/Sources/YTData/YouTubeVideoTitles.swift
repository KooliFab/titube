import Core
import Foundation

/// YouTube's watch and browse responses can translate titles. oEmbed returns the publisher's title.
public actor YouTubeVideoTitles {
    public static let shared = YouTubeVideoTitles()
    private let transport: CatalogTransport
    private let now: @Sendable () -> Date
    private var pending: [String: Task<String?, Never>] = [:]
    private var cache: [String: (title: String?, expires: Date)] = [:]

    private init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.timeoutIntervalForResource = 5
        let session = URLSession(configuration: configuration)
        self.init(transport: { try await session.data(for: $0) })
    }

    init(transport: @escaping CatalogTransport, now: @escaping @Sendable () -> Date = { Date() }) {
        self.transport = transport
        self.now = now
    }

    public func title(for id: String) async -> String? {
        guard YouTubeID.isValidVideo(id) else { return nil }
        // Recheck after every suspension. Scrolling can cancel a row or start another lookup for the same ID.
        while !Task.isCancelled {
            if let hit = cache[id], hit.expires > now() { return hit.title }
            if let task = pending[id] { return await task.value }
            if pending.count >= 4, let running = pending.values.first {
                _ = await running.value
                continue
            }
            let task = Task {
                let title = try? await self.fetch(id)
                if cache.count >= 1024, let oldest = cache.min(by: { $0.value.expires < $1.value.expires }) {
                    cache.removeValue(forKey: oldest.key)
                }
                cache[id] = (title, now().addingTimeInterval(title == nil ? 30 : 21_600))
                pending[id] = nil
                return title
            }
            pending[id] = task
            return await task.value
        }
        return nil
    }

    private func fetch(_ id: String) async throws -> String? {
        struct Response: Decodable { let title: String }
        var url = URLComponents(string: "https://www.youtube.com/oembed")!
        url.queryItems = [
            URLQueryItem(name: "url", value: "https://www.youtube.com/watch?v=\(id)"),
            URLQueryItem(name: "format", value: "json")
        ]
        var request = URLRequest(url: url.url!)
        request.httpShouldHandleCookies = false
        let data = try await catalogResponse(for: request, transport: transport)
        let title = try JSONDecoder().decode(Response.self, from: data).title
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? nil : title
    }
}
