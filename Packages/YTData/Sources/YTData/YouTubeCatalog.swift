import Core
import Foundation

public struct YouTubeCatalog: VideoCatalog {
    private static let baseURL = URL(string: "https://www.youtube.com")!
    private static let webClientVersion = "2.20261119.07.00"
    private static let userAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/142.0.0.0 Safari/537.36"

    private let transport: CatalogTransport
    private let now: @Sendable () -> Date
    private let uploads: UploadFeedCache
    private let titles: YouTubeVideoTitles?
    private let languageCode: String
    private let regionCode: String

    static var defaultLanguageCode: String {
        if let code = Locale.current.language.languageCode?.identifier, !code.isEmpty {
            return code
        }
        return "en"
    }

    static var defaultRegionCode: String {
        if let code = Locale.current.region?.identifier, !code.isEmpty {
            return code
        }
        return "US"
    }

    public init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 30
        let session = URLSession(configuration: configuration)
        self.init(transport: { request in
            try await session.data(for: request)
        }, titles: .shared)
    }

    init(
        transport: @escaping CatalogTransport,
        now: @escaping @Sendable () -> Date = { Date() },
        languageCode: String = YouTubeCatalog.defaultLanguageCode,
        regionCode: String = YouTubeCatalog.defaultRegionCode,
        titles: YouTubeVideoTitles? = nil
    ) {
        self.transport = transport
        self.now = now
        self.uploads = UploadFeedCache(transport: transport, now: now)
        self.titles = titles
        self.languageCode = languageCode
        self.regionCode = regionCode
    }

    public func search(_ query: String, token: String?) async throws -> Page<SearchResult> {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if query.isEmpty, token == nil { return Page(items: []) }
        let parameters = token.map { ["continuation": $0] } ?? ["query": query]
        let root = try await call("search", parameters)
        return CatalogParser(now: now()).search(root, continuation: token)
    }

    public func originalTitle(videoID: String) async -> String? {
        await titles?.title(for: videoID)
    }

    public func details(videoID: String) async throws -> VideoDetails {
        async let original = originalTitle(videoID: videoID)
        let root = try await call("next", ["videoId": videoID])
        let details = CatalogParser(now: now()).details(root, videoID: videoID)
        guard let title = await original else { return details }
        var summary = details.summary
        summary.title = title
        return VideoDetails(summary: summary, description: details.description, related: details.related, comments: details.comments)
    }

    public func comments(token: String) async throws -> VideoCommentsPage {
        let root = try await call("next", ["continuation": token])
        return CommentsParser().parse(root, currentToken: token)
    }

    public func channelVideos(channelID: String, token: String?) async throws -> Page<VideoSummary> {
        let parameters = token.map { ["continuation": $0] }
            ?? ["browseId": channelID, "params": "EgZ2aWRlb3PyBgQKAjoA"]
        let root = try await call("browse", parameters)
        return CatalogParser(now: now()).channelVideos(root, channelID: channelID, continuation: token)
    }

    public func latestUploads(channelIDs: [String]) async throws -> [VideoSummary] {
        try await uploads.latest(channelIDs)
    }

    private func call(_ endpoint: String, _ parameters: [String: String]) async throws -> JSONNode {
        var components = URLComponents(url: Self.baseURL, resolvingAgainstBaseURL: false)!
        components.path = "/youtubei/v1/\(endpoint)"
        components.queryItems = [URLQueryItem(name: "prettyPrint", value: "false")]

        var body: [String: Any] = parameters
        body["context"] = ["client": [
            "clientName": "WEB",
            "clientVersion": Self.webClientVersion,
            "hl": languageCode,
            "gl": regionCode,
        ]]

        var request = URLRequest(url: components.url!)
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("1", forHTTPHeaderField: "X-YouTube-Client-Name")
        request.setValue(Self.webClientVersion, forHTTPHeaderField: "X-YouTube-Client-Version")
        request.setValue(Self.baseURL.absoluteString, forHTTPHeaderField: "Origin")

        let data = try await catalogResponse(for: request, transport: transport)
        guard let response = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CatalogError.invalidResponse
        }
        let root = JSONNode(response)
        if root["error"].exists {
            if let status = root["error"]["code"].integer {
                throw CatalogError.httpStatus(status)
            }
            throw CatalogError.invalidResponse
        }
        return root
    }
}

typealias CatalogTransport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

func catalogResponse(for request: URLRequest, transport: CatalogTransport) async throws -> Data {
    let (data, response) = try await transport(request)
    guard let response = response as? HTTPURLResponse else { throw CatalogError.invalidResponse }
    if response.statusCode == 403,
       let failure = try? JSONDecoder().decode(GoogleAPIError.self, from: data),
       failure.isServiceDisabled {
        throw CatalogError.serviceDisabled
    }
    guard (200..<300).contains(response.statusCode) else {
        throw CatalogError.httpStatus(response.statusCode)
    }
    return data
}

public enum CatalogError: LocalizedError, Equatable {
    case httpStatus(Int)
    case serviceDisabled
    case invalidResponse
    case invalidFeed

    public var errorDescription: String? {
        switch self {
        case let .httpStatus(code): String(localized: "YouTube returned an HTTP error (\(code)).")
        case .serviceDisabled: String(localized: "YouTube Data API v3 is disabled for this Google Cloud project.")
        case .invalidResponse: String(localized: "YouTube returned an unreadable response.")
        case .invalidFeed: String(localized: "The YouTube subscription feed could not be read.")
        }
    }
}

private struct GoogleAPIError: Decodable {
    let error: Failure

    var isServiceDisabled: Bool {
        if let details = error.details?.compactMap(\.reason), !details.isEmpty {
            return details.contains("SERVICE_DISABLED") || details.contains("API_DISABLED")
        }
        return error.errors?.contains { $0.reason == "accessNotConfigured" } == true
    }

    struct Failure: Decodable {
        let details: [Reason]?
        let errors: [Reason]?
    }

    struct Reason: Decodable {
        let reason: String?
    }
}
