import Core
import Foundation

/// Native YouTube Music InnerTube (`WEB_REMIX`) catalog implementing `MusicCatalog`.
public struct YouTubeMusicCatalog: MusicCatalog {
    private static let baseURL = URL(string: "https://music.youtube.com")!
    private static let clientVersion = "1.20261119.01.00"
    private static let userAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/142.0.0.0 Safari/537.36"

    private let transport: CatalogTransport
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
        self.init { request in
            try await session.data(for: request)
        }
    }

    init(
        transport: @escaping CatalogTransport,
        languageCode: String = YouTubeMusicCatalog.defaultLanguageCode,
        regionCode: String = YouTubeMusicCatalog.defaultRegionCode
    ) {
        self.transport = transport
        self.languageCode = languageCode
        self.regionCode = regionCode
    }

    public func homeFeed(mood: MusicMood?) async throws -> MusicHomeFeed {
        var params: [String: Any] = ["browseId": "FEmusic_home"]
        if let moodParams = mood?.params, !moodParams.isEmpty {
            params["params"] = moodParams
        }
        let root = try await call("browse", params)
        var feed = MusicCatalogParser.parseHomeFeed(root)

        if feed.quickPicks.isEmpty {
            if let mood, mood.id != MusicMood.all.id, !mood.queryHint.isEmpty {
                let fallback = try await search(mood.queryHint, filter: .songs, token: nil)
                let candidates = fallback.items.compactMap { result -> MusicTrack? in
                    if case let .track(track) = result { return track }
                    return nil
                }
                let fullLength = candidates.filter { ($0.duration ?? 180) >= 45 }
                feed.quickPicks = Array((fullLength.isEmpty ? candidates : fullLength).prefix(24))
            } else {
                // Anonymous `FEmusic_home` frequently returns only playlist carousels without tracks.
                // Hydrate Quick Picks from `FEmusic_explore` first, then a trending song search fallback.
                if let exploreRoot = try? await call("browse", ["browseId": "FEmusic_explore"]) {
                    let exploreFeed = MusicCatalogParser.parseHomeFeed(exploreRoot)
                    let candidates = exploreFeed.quickPicks.filter { ($0.duration ?? 180) >= 45 }
                    if !candidates.isEmpty {
                        feed.quickPicks = Array(candidates.prefix(24))
                    }
                }
                if feed.quickPicks.isEmpty,
                   let fallback = try? await search("Top hits pop", filter: .songs, token: nil) {
                    let candidates = fallback.items.compactMap { result -> MusicTrack? in
                        if case let .track(track) = result { return track }
                        return nil
                    }
                    let fullLength = candidates.filter { ($0.duration ?? 180) >= 45 }
                    feed.quickPicks = Array((fullLength.isEmpty ? candidates : fullLength).prefix(24))
                }
            }
        }
        return feed
    }

    public func search(
        _ query: String,
        filter: MusicSearchFilter = .all,
        token: String? = nil
    ) async throws -> Page<MusicSearchResult> {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty, token == nil { return Page(items: []) }

        var payload: [String: Any] = [:]
        if let token {
            payload["continuation"] = token
        } else {
            payload["query"] = trimmed
            if let filterParam = Self.searchParam(for: filter) {
                payload["params"] = filterParam
            }
        }
        let root = try await call("search", payload)
        return MusicCatalogParser.parseSearch(root, filter: filter)
    }

    public func radioQueue(for videoID: String) async throws -> [MusicTrack] {
        guard YouTubeID.isValidVideo(videoID) else { return [] }
        let root = try await call("next", [
            "videoId": videoID,
            "playlistId": "RDAMVM\(videoID)",
            "isAudioOnly": true
        ])
        return MusicCatalogParser.parsePlaylistPanel(root, excludingVideoID: videoID)
    }

    public func lyrics(for videoID: String) async throws -> MusicLyrics? {
        guard YouTubeID.isValidVideo(videoID) else { return nil }
        let nextRoot = try await call("next", [
            "videoId": videoID,
            "isAudioOnly": true
        ])
        guard let browseID = MusicCatalogParser.parseLyricsBrowseID(nextRoot) else {
            return nil
        }
        let lyricsRoot = try await call("browse", ["browseId": browseID])
        return MusicCatalogParser.parseLyrics(lyricsRoot)
    }

    public func related(for videoID: String) async throws -> [MusicTrack] {
        guard YouTubeID.isValidVideo(videoID) else { return [] }
        let nextRoot = try await call("next", [
            "videoId": videoID,
            "isAudioOnly": true
        ])
        if let browseID = MusicCatalogParser.parseRelatedBrowseID(nextRoot) {
            let relatedRoot = try await call("browse", ["browseId": browseID])
            let tracks = MusicCatalogParser.parseTracks(relatedRoot)
            if !tracks.isEmpty {
                return tracks.filter { $0.id != videoID }
            }
        }
        return try await radioQueue(for: videoID)
    }

    public func playlist(id: String) async throws -> MusicPlaylist {
        let browseID = id.hasPrefix("VL") || id.hasPrefix("FE") ? id : "VL\(id)"
        let root = try await call("browse", ["browseId": browseID])
        return MusicCatalogParser.parsePlaylist(root, id: id)
    }

    public func artist(id: String) async throws -> MusicArtist {
        let root = try await call("browse", ["browseId": id])
        return MusicCatalogParser.parseArtist(root, id: id)
    }

    public func album(id: String) async throws -> MusicAlbum {
        let root = try await call("browse", ["browseId": id])
        return MusicCatalogParser.parseAlbum(root, id: id)
    }

    private func call(_ endpoint: String, _ parameters: [String: Any]) async throws -> JSONNode {
        var components = URLComponents(url: Self.baseURL, resolvingAgainstBaseURL: false)!
        components.path = "/youtubei/v1/\(endpoint)"
        components.queryItems = [URLQueryItem(name: "prettyPrint", value: "false")]

        var body = parameters
        body["context"] = [
            "client": [
                "clientName": "WEB_REMIX",
                "clientVersion": Self.clientVersion,
                "hl": languageCode,
                "gl": regionCode
            ]
        ]

        var request = URLRequest(url: components.url!)
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("67", forHTTPHeaderField: "X-YouTube-Client-Name")
        request.setValue(Self.clientVersion, forHTTPHeaderField: "X-YouTube-Client-Version")
        request.setValue(Self.baseURL.absoluteString, forHTTPHeaderField: "Origin")
        request.setValue(Self.baseURL.absoluteString + "/", forHTTPHeaderField: "Referer")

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

    private static func searchParam(for filter: MusicSearchFilter) -> String? {
        switch filter {
        case .all: nil
        case .songs: "EgWKAQIIAWoKEAkQBRAKEAMQBA=="
        case .albums: "EgWKAQIYAWoKEAkQBRAKEAMQBA=="
        case .artists: "EgWKAQIgAWoKEAkQBRAKEAMQBA=="
        case .playlists: "EgWKAQIoAWoKEAkQBRAKEAMQBA=="
        }
    }
}
