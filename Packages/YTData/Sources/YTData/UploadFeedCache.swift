import Core
import Foundation

actor UploadFeedCache {
    private struct CachedFeed {
        let videos: [VideoSummary]
        let expiresAt: Date
    }

    private let transport: CatalogTransport
    private let now: @Sendable () -> Date
    private var cache: [String: CachedFeed] = [:]
    private var inFlight: [String: Task<[VideoSummary], Error>] = [:]
    private var activeRequests = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(transport: @escaping CatalogTransport, now: @escaping @Sendable () -> Date) {
        self.transport = transport
        self.now = now
    }

    func latest(_ channelIDs: [String]) async throws -> [VideoSummary] {
        try Task.checkCancellation()
        let ids = Set(channelIDs.filter { !$0.isEmpty })
        guard !ids.isEmpty else { return [] }
        let time = now()
        cache = cache.filter { $0.value.expiresAt > time }

        return try await withThrowingTaskGroup(of: Result<[VideoSummary], Error>.self) { group in
            for id in ids {
                group.addTask {
                    do { return .success(try await self.feed(for: id)) }
                    catch { return .failure(error) }
                }
            }
            var uploads: [VideoSummary] = []
            var successfulChannels = 0
            var firstError: Error?
            for try await result in group {
                switch result {
                case let .success(videos):
                    successfulChannels += 1
                    uploads.append(contentsOf: videos)
                case let .failure(error):
                    if firstError == nil { firstError = error }
                }
            }
            try Task.checkCancellation()
            if successfulChannels == 0, let firstError { throw firstError }
            var seen = Set<String>()
            return uploads.sorted {
                let left = $0.publishedAt ?? .distantPast
                let right = $1.publishedAt ?? .distantPast
                return left == right ? ($0.id, $0.channelID) < ($1.id, $1.channelID) : left > right
            }.filter { seen.insert($0.id).inserted }
        }
    }

    private func feed(for channelID: String) async throws -> [VideoSummary] {
        try Task.checkCancellation()
        if let cached = cache[channelID], cached.expiresAt > now() { return cached.videos }
        if let pending = inFlight[channelID] { return try await pending.value }

        let task = Task {
            await acquireSlot()
            defer { releaseSlot() }
            return try await UploadFeed.read(channelID: channelID, transport: transport)
        }
        inFlight[channelID] = task
        defer { inFlight[channelID] = nil }
        let videos = try await task.value
        cache[channelID] = CachedFeed(videos: videos, expiresAt: now().addingTimeInterval(15 * 60))
        return videos
    }

    private func acquireSlot() async {
        if activeRequests < 8 {
            activeRequests += 1
        } else {
            await withCheckedContinuation { waiters.append($0) }
        }
    }

    private func releaseSlot() {
        if waiters.isEmpty {
            activeRequests -= 1
        } else {
            waiters.removeFirst().resume()
        }
    }
}

private final class UploadFeed: NSObject, XMLParserDelegate {
    private static let atom = "http://www.w3.org/2005/Atom"
    private static let youtube = "http://www.youtube.com/xml/schemas/2015"
    private static let media = "http://search.yahoo.com/mrss/"

    private struct Entry {
        var id: String?
        var title = ""
        var channelID: String?
        var channelName: String?
        var thumbnailURL: URL?
        var publishedAt: Date?
        var viewCount: Int?
    }

    private let channelID: String
    private var channelName = ""
    private var hasAtomFeed = false
    private var elements: [String] = []
    private var text = ""
    private var entry: Entry?
    private var videos: [VideoSummary] = []

    private init(channelID: String) {
        self.channelID = channelID
    }

    static func read(channelID: String, transport: CatalogTransport) async throws -> [VideoSummary] {
        var components = URLComponents(string: "https://www.youtube.com/feeds/videos.xml")!
        components.queryItems = [URLQueryItem(name: "channel_id", value: channelID)]
        let data = try await catalogResponse(for: URLRequest(url: components.url!), transport: transport)
        let delegate = UploadFeed(channelID: channelID)
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        guard parser.parse(), delegate.hasAtomFeed else { throw CatalogError.invalidFeed }
        return delegate.videos
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName: String?,
        attributes: [String: String]
    ) {
        if elements.isEmpty { hasAtomFeed = elementName == "feed" && namespaceURI == Self.atom }
        elements.append(elementName)
        text = ""
        if namespaceURI == Self.atom, elementName == "entry" {
            entry = Entry()
        } else if namespaceURI == Self.media, elementName == "thumbnail" {
            if let thumbnailURL = catalogImageURL(attributes["url"]) {
                entry?.thumbnailURL = thumbnailURL
            }
        } else if namespaceURI == Self.media, elementName == "statistics" {
            entry?.viewCount = attributes["views"].flatMap(Int.init)
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        text += string
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        text += String(decoding: CDATABlock, as: UTF8.self)
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName: String?
    ) {
        elements.removeLast()
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        text = ""
        if namespaceURI == Self.youtube, elementName == "videoId", !value.isEmpty {
            entry?.id = value
        } else if namespaceURI == Self.youtube, elementName == "channelId", !value.isEmpty {
            entry?.channelID = value
        } else if namespaceURI == Self.atom {
            switch elementName {
            case "title" where elements.last == "entry": entry?.title = value
            case "name" where elements.last == "author" && !value.isEmpty:
                if entry != nil {
                    entry?.channelName = value
                } else {
                    channelName = value
                }
            case "published": entry?.publishedAt = isoDate(value)
            case "entry":
                if let entry, let id = entry.id {
                    videos.append(VideoSummary(
                        id: id,
                        title: entry.title,
                        channelID: entry.channelID ?? channelID,
                        channelName: entry.channelName ?? channelName,
                        thumbnailURL: entry.thumbnailURL,
                        publishedAt: entry.publishedAt,
                        viewCount: entry.viewCount
                    ))
                }
                entry = nil
            default: break
            }
        }
    }
}
