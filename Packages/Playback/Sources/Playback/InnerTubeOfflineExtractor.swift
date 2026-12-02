import Core
import Foundation
#if canImport(VideoToolbox)
import VideoToolbox
#endif

struct InnerTubeOfflineExtractor: Sendable {
    typealias Fetch = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    private static let watchUserAgent = "Mozilla/5.0"
    private static let visionOSUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"
    private static let visionOSClientVersion = "1.02"
    private static let visionOSClientID = "101"

    private let fetch: Fetch

    init(fetch: @escaping Fetch = Self.defaultFetch) {
        self.fetch = fetch
    }

    func resolve(videoID: String, quality: OfflineQuality) async throws -> OfflineSource {
        guard YouTubeID.isValidVideo(videoID) else { throw OfflineError.noCompatibleStream }
        let visitorData = try await fetchVisitorData(videoID: videoID)
        try Task.checkCancellation()
        let response = try await fetchPlayerResponse(videoID: videoID, visitorData: visitorData)
        try Task.checkCancellation()
        return try Self.selectOfflineSource(from: response, videoID: videoID, quality: quality)
    }

    func resolveAudioOnlyURL(videoID: String) async throws -> URL {
        let source = try await resolve(videoID: videoID, quality: .audioOnly)
        return source.video.url
    }

    private func fetchVisitorData(videoID: String) async throws -> String {
        guard let url = URL(string: "https://www.youtube.com/watch?v=\(videoID)&bpctr=9999999999&has_verified=1") else {
            throw OfflineError.noCompatibleStream
        }
        var request = URLRequest(url: url)
        request.setValue(Self.watchUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("en-US,en", forHTTPHeaderField: "Accept-Language")
        request.httpShouldHandleCookies = false
        let (data, response) = try await fetch(request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
        let html = String(decoding: data, as: UTF8.self)
        guard let visitorData = Self.extractVisitorData(from: html) else {
            throw URLError(.cannotParseResponse)
        }
        return visitorData
    }

    private func fetchPlayerResponse(videoID: String, visitorData: String) async throws -> PlayerResponse {
        let payload = PlayerRequest(
            context: .init(
                client: .init(
                    clientName: "VISIONOS",
                    clientVersion: Self.visionOSClientVersion,
                    deviceMake: "Apple",
                    deviceModel: "RealityDevice17,1",
                    osName: "visionOS",
                    osVersion: "26.5.23O471"
                )
            ),
            videoId: videoID,
            playbackContext: .init(contentPlaybackContext: .init(html5Preference: "HTML5_PREF_WANTS")),
            contentCheckOk: true,
            racyCheckOk: true
        )
        var request = URLRequest(url: URL(string: "https://www.youtube.com/youtubei/v1/player?prettyPrint=false")!)
        request.httpMethod = "POST"
        request.httpBody = try JSONEncoder().encode(payload)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(Self.visionOSUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("en-US,en", forHTTPHeaderField: "Accept-Language")
        request.setValue(visitorData, forHTTPHeaderField: "X-Goog-Visitor-Id")
        request.setValue(Self.visionOSClientID, forHTTPHeaderField: "X-Youtube-Client-Name")
        request.setValue(Self.visionOSClientVersion, forHTTPHeaderField: "X-Youtube-Client-Version")
        request.setValue("https://www.youtube.com", forHTTPHeaderField: "Origin")
        request.httpShouldHandleCookies = false

        let (data, response) = try await fetch(request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
        return try JSONDecoder().decode(PlayerResponse.self, from: data)
    }

    static func extractVisitorData(from html: String) -> String? {
        for pattern in [#"\"VISITOR_DATA\"\s*:\s*\"([^\"]+)\""#, #"\"visitorData\"\s*:\s*\"([^\"]+)\""#] {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(html.startIndex..<html.endIndex, in: html)
            if let match = regex.firstMatch(in: html, range: range),
               let tokenRange = Range(match.range(at: 1), in: html) {
                let token = String(html[tokenRange])
                if !token.isEmpty { return token }
            }
        }
        return nil
    }

    static func selectOfflineSource(
        from response: PlayerResponse,
        videoID: String,
        quality: OfflineQuality,
        av1Supported: Bool = Self.isAV1HardwareDecodeSupported
    ) throws -> OfflineSource {
        if let returnedID = response.videoDetails?.videoId, returnedID != videoID {
            throw URLError(.resourceUnavailable)
        }
        if let status = response.playabilityStatus?.status, status != "OK" {
            throw URLError(.resourceUnavailable)
        }
        guard let streamingData = response.streamingData else {
            throw OfflineError.noCompatibleStream
        }

        let allFormats = (streamingData.formats ?? []) + (streamingData.adaptiveFormats ?? [])
        let usable = allFormats.compactMap { format -> ParsedStream? in
            guard format.drmFamilies?.isEmpty ?? true,
                  let rawURL = format.url,
                  let url = URL(string: rawURL),
                  url.scheme?.lowercased() == "https",
                  !hasUnsolvedThrottleParam(url),
                  let parsedMime = parseMimeType(format.mimeType) else { return nil }
            let bytes = format.contentLength.flatMap(Int64.init).flatMap { $0 > 0 ? $0 : nil }
            return ParsedStream(
                url: url,
                mime: parsedMime.mime,
                codecs: parsedMime.codecs,
                height: format.height,
                bitrate: format.averageBitrate ?? format.bitrate ?? 0,
                byteCount: bytes,
                audioTrack: format.audioTrack
            )
        }

        let allAudio = usable.filter { $0.isCompatibleM4AAudio }
        let originalAudio = allAudio.filter { $0.isOriginalAudio }
        let audioPool = originalAudio.isEmpty ? allAudio : originalAudio
        let bestAudio = audioPool.max {
            ($0.isAACLC ? 1 : 0, $0.bitrate) < ($1.isAACLC ? 1 : 0, $1.bitrate)
        }

        if quality.isAudioOnly {
            guard let bestAudio else { throw OfflineError.noCompatibleStream }
            let audioTrack = OfflineTrackSource(
                url: bestAudio.url,
                expectedBytes: bestAudio.byteCount,
                supportsRangeQuery: bestAudio.byteCount != nil
            )
            return OfflineSource(audioOnly: audioTrack)
        }

        let videoCandidates = usable.filter { stream in
            guard stream.isCompatibleMP4Video(av1Supported: av1Supported),
                  stream.height != nil else { return false }
            return stream.hasAudioCodec || bestAudio != nil
        }

        let limit = quality.maximumHeight ?? Int.max
        let eligible = videoCandidates.filter { ($0.height ?? 0) <= limit }
        let choice = eligible.max {
            videoRank($0) < videoRank($1)
        } ?? videoCandidates.min {
            fallbackVideoRank($0) < fallbackVideoRank($1)
        }

        guard let choice else { throw OfflineError.noCompatibleStream }
        let videoTrack = OfflineTrackSource(
            url: choice.url,
            expectedBytes: choice.byteCount,
            supportsRangeQuery: choice.byteCount != nil
        )
        let audioTrack: OfflineTrackSource? = choice.hasAudioCodec ? nil : bestAudio.map {
            OfflineTrackSource(
                url: $0.url,
                expectedBytes: $0.byteCount,
                supportsRangeQuery: $0.byteCount != nil
            )
        }
        return OfflineSource(video: videoTrack, audio: audioTrack)
    }

    private static func videoRank(_ stream: ParsedStream) -> (Int, Int, Int, Int) {
        // Highest allowed resolution, prefer H.264/avc1 over AV1, prefer progressive if tied, then higher bitrate.
        (stream.height ?? 0, stream.prefersH264 ? 1 : 0, stream.hasAudioCodec ? 1 : 0, stream.bitrate)
    }

    private static func fallbackVideoRank(_ stream: ParsedStream) -> (Int, Int, Int) {
        // When all streams exceed limit, pick lowest resolution, preferring H.264 and progressive.
        (stream.height ?? Int.max, stream.prefersH264 ? 0 : 1, stream.hasAudioCodec ? 0 : 1)
    }

    private static func hasUnsolvedThrottleParam(_ url: URL) -> Bool {
        guard let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else {
            return false
        }
        return items.contains { $0.name == "n" && !($0.value?.isEmpty ?? true) }
    }

    private static func parseMimeType(_ raw: String) -> (mime: String, codecs: [String])? {
        let parts = raw.split(separator: ";", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        guard let mime = parts.first?.lowercased(), !mime.isEmpty else { return nil }
        var codecs: [String] = []
        if parts.count > 1,
           let range = parts[1].range(of: #"codecs="([^"]+)""#, options: .regularExpression) {
            let value = parts[1][range].dropFirst(8).dropLast()
            codecs = value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        }
        return (mime, codecs)
    }

    private static let isAV1HardwareDecodeSupported: Bool = {
        #if canImport(VideoToolbox) && !os(watchOS)
        return VTIsHardwareDecodeSupported(kCMVideoCodecType_AV1)
        #else
        return false
        #endif
    }()

    private static func defaultFetch(_ request: URLRequest) async throws -> (Data, URLResponse) {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        return try await session.data(for: request)
    }

    private struct ParsedStream {
        let url: URL
        let mime: String
        let codecs: [String]
        let height: Int?
        let bitrate: Int
        let byteCount: Int64?
        let audioTrack: PlayerResponse.AudioTrack?

        var hasAudioCodec: Bool {
            codecs.contains { $0.hasPrefix("mp4a") || $0 == "ec-3" || $0 == "ac-3" }
        }

        var prefersH264: Bool {
            codecs.contains { $0.hasPrefix("avc1") || $0.hasPrefix("mp4v") }
        }

        var isCompatibleM4AAudio: Bool {
            mime == "audio/mp4" && codecs.contains { $0.hasPrefix("mp4a") }
        }

        var isAACLC: Bool {
            codecs.contains { $0.hasPrefix("mp4a.40.2") }
        }

        var isOriginalAudio: Bool {
            guard let audioTrack else { return true }
            if audioTrack.audioIsDefault == true { return true }
            return audioTrack.displayName?.lowercased().contains("original") == true
        }

        func isCompatibleMP4Video(av1Supported: Bool) -> Bool {
            guard mime == "video/mp4" else { return false }
            if prefersH264 { return true }
            return av1Supported && codecs.contains { $0.hasPrefix("av01") || $0.hasPrefix("av1") }
        }
    }

    struct PlayerResponse: Decodable {
        let playabilityStatus: PlayabilityStatus?
        let streamingData: StreamingData?
        let videoDetails: VideoDetails?

        struct PlayabilityStatus: Decodable {
            let status: String?
            let reason: String?
        }

        struct VideoDetails: Decodable {
            let videoId: String?
        }

        struct StreamingData: Decodable {
            let formats: [Format]?
            let adaptiveFormats: [Format]?
        }

        struct Format: Decodable {
            let itag: Int?
            let url: String?
            let mimeType: String
            let bitrate: Int?
            let averageBitrate: Int?
            let height: Int?
            let contentLength: String?
            let drmFamilies: [String]?
            let audioTrack: AudioTrack?
        }

        struct AudioTrack: Decodable {
            let displayName: String?
            let id: String?
            let audioIsDefault: Bool?
        }
    }

    private struct PlayerRequest: Encodable {
        let context: Context
        let videoId: String
        let playbackContext: PlaybackContext
        let contentCheckOk: Bool
        let racyCheckOk: Bool

        struct Context: Encodable {
            let client: Client
        }

        struct Client: Encodable {
            let clientName: String
            let clientVersion: String
            let deviceMake: String
            let deviceModel: String
            let osName: String
            let osVersion: String
        }

        struct PlaybackContext: Encodable {
            let contentPlaybackContext: ContentPlaybackContext

            struct ContentPlaybackContext: Encodable {
                let html5Preference: String
            }
        }
    }
}
