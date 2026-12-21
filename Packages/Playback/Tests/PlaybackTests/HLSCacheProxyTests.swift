import Foundation
import Testing
@testable import Playback

@Suite struct HLSPlaylistRewriterTests {
    private let base = URL(string: "https://manifest.example.com/api/manifest/hls_variant/id/1/master.m3u8")!

    @Test func masterRoutesVariantsAndRenditions() {
        let master = """
        #EXTM3U
        #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="a",URI="https://cdn.example.com/hls_playlist/itag/234/index.m3u8",DEFAULT=YES
        #EXT-X-STREAM-INF:BANDWIDTH=800000,AUDIO="a"
        https://cdn.example.com/hls_playlist/itag/229/index.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=300000
        low/index.m3u8
        """
        var routed: [(String, String)] = []
        let rewritten = HLSPlaylistRewriter.rewriteMaster(master, base: base) { url, key in
            routed.append((url.absoluteString, key))
            return "http://proxy/\(routed.count).m3u8"
        }
        #expect(routed[0].1.hasPrefix("234-"))
        #expect(routed.dropFirst().map(\.1) == ["229", "v2"])
        #expect(routed[2].0 == "https://manifest.example.com/api/manifest/hls_variant/id/1/low/index.m3u8")
        #expect(rewritten.contains("URI=\"http://proxy/1.m3u8\""))
        #expect(rewritten.contains("\nhttp://proxy/2.m3u8\n"))
        #expect(rewritten.hasSuffix("http://proxy/3.m3u8"))
        #expect(rewritten.contains("#EXT-X-STREAM-INF:BANDWIDTH=800000,AUDIO=\"a\""))
    }

    @Test func audioRenditionsSharingAnItagHaveSeparateCachedBytes() throws {
        let master = """
        #EXTM3U
        #EXT-X-MEDIA:URI="a/itag/234/index.m3u8",TYPE=AUDIO,GROUP-ID="234",LANGUAGE="en-US",NAME="English - dubbed-auto",YT-EXT-AUDIO-CONTENT-ID="en-US.10"
        #EXT-X-MEDIA:URI="b/itag/234/index.m3u8",TYPE=AUDIO,GROUP-ID="234",LANGUAGE="fr-FR",NAME="Français - original",YT-EXT-AUDIO-CONTENT-ID="fr-FR.4"
        """
        let media = """
        #EXTM3U
        #EXT-X-MAP:URI="itag/234/init.mp4"
        #EXTINF:5.0,
        itag/234/gosq/0/file/seg.ts
        #EXT-X-ENDLIST
        """
        var variants: [String] = []
        _ = HLSPlaylistRewriter.rewriteMaster(master, base: base) { url, key in
            variants.append(key)
            return url.absoluteString
        }
        try #require(variants.count == 2)
        let renewed = master.replacingOccurrences(of: "index.m3u8", with: "index.m3u8?sig=renewed")
        var renewedVariants: [String] = []
        _ = HLSPlaylistRewriter.rewriteMaster(renewed, base: base) { url, key in
            renewedVariants.append(key)
            return url.absoluteString
        }
        #expect(renewedVariants == variants)
        var keys = Set<String>()
        for variant in variants {
            _ = HLSPlaylistRewriter.rewriteMedia(media, base: base, variantKey: variant) { url, key in
                keys.insert(MediaDiskCache.fileKey(videoID: "video", streamKey: key))
                return url.absoluteString
            }
        }
        #expect(keys.count == 4)
    }

    @Test func mediaKeysSegmentsByFormatAndSequence() throws {
        let media = """
        #EXTM3U
        #EXT-X-PLAYLIST-TYPE:VOD
        #EXT-X-MAP:URI="init.mp4"
        #EXTINF:5.0,
        https://rr.example.com/videoplayback/itag/229/gosq/0/file/seg.ts
        #EXTINF:5.0,
        https://rr.example.com/videoplayback/itag/229/gosq/1/file/seg.ts
        #EXTINF:4.0,
        part3.ts
        #EXT-X-ENDLIST
        """
        var keys: [String] = []
        let rewritten = try #require(HLSPlaylistRewriter.rewriteMedia(media, base: base, variantKey: "229") { _, key in
            keys.append(key)
            return "http://proxy/\(keys.count).ts"
        })
        #expect(keys == ["hls-229-init", "hls-229-0", "hls-229-1", "hls-229-i2"])
        #expect(rewritten.contains("#EXT-X-MAP:URI=\"http://proxy/1.ts\""))
        #expect(rewritten.contains("#EXT-X-ENDLIST"))
    }

    @Test func liveAndByteRangePlaylistsAreNotCachedBySegment() {
        let live = "#EXTM3U\n#EXTINF:5,\nseg0.ts\n"
        let ranged = "#EXTM3U\n#EXTINF:5,\n#EXT-X-BYTERANGE:1000@0\nall.ts\n#EXT-X-ENDLIST\n"
        #expect(HLSPlaylistRewriter.rewriteMedia(live, base: base, variantKey: "v0") { _, _ in "x" } == nil)
        #expect(HLSPlaylistRewriter.rewriteMedia(ranged, base: base, variantKey: "v0") { _, _ in "x" } == nil)
        #expect(HLSPlaylistRewriter.absolutize(live, base: base).contains("https://manifest.example.com/api/manifest/hls_variant/id/1/seg0.ts"))
    }

    @Test func readsPathAndQueryValues() {
        #expect(HLSPlaylistRewriter.pathValue("itag", in: URL(string: "https://x.test/a/itag/137/sq/4/seg.ts")!) == "137")
        #expect(HLSPlaylistRewriter.pathValue("sq", in: URL(string: "https://x.test/seg.ts?itag=1&sq=9")!) == "9")
        #expect(HLSPlaylistRewriter.pathValue("itag", in: URL(string: "https://x.test/seg.ts")!) == nil)
    }

    @Test func parsesRangeHeaders() {
        #expect(HLSCacheProxy.byteRange(header: " bytes=0-1") == 0...1)
        #expect(HLSCacheProxy.byteRange(header: "bytes=10-") == 10...Int.max)
        #expect(HLSCacheProxy.byteRange(header: "bytes=5-2") == nil)
        #expect(HLSCacheProxy.byteRange(header: "items=0-1") == nil)
    }

    @Test func recognizesHLSPlaylists() {
        #expect(PlayerController.isHLSPlaylist(URL(string: "https://manifest.googlevideo.com/api/manifest/hls_variant/expire/1/x")!))
        #expect(PlayerController.isHLSPlaylist(URL(string: "https://cdn.test/a/index.m3u8")!))
        #expect(!PlayerController.isHLSPlaylist(URL(string: "https://cdn.test/videoplayback?itag=18")!))
        #expect(!PlayerController.isHLSPlaylist(URL(string: "https://cdn.test/a/manifest.mpd")!))
    }
}

@Suite(.serialized) struct HLSCacheProxyTests {
    @Test func cachesSegmentsAndServesThemWithoutTheNetwork() async throws {
        HLSStub.reset()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = MediaDiskCache(directory: directory, limit: 1 << 30)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [HLSStub.self]
        let proxy = HLSCacheProxy(cache: cache, configuration: configuration)
        proxy.start()
        for _ in 0..<200 where !proxy.isReady { try await Task.sleep(for: .milliseconds(10)) }
        #expect(proxy.isReady)

        let client = URLSession(configuration: .ephemeral)
        let first = try #require(proxy.session(videoID: "vid", url: HLSStub.master))
        let segmentURLs = try await mediaSegmentURLs(client: client, session: first)
        #expect(segmentURLs.count == 2)
        for (index, url) in segmentURLs.enumerated() {
            let (data, response) = try await client.data(from: url)
            #expect((response as? HTTPURLResponse)?.statusCode == 200)
            #expect(data == HLSStub.segment(index))
        }
        #expect(HLSStub.segmentRequests == 2)

        // A fresh session for the same video, as after going back to the tab: segments come from disk.
        HLSStub.failSegments = true
        let second = try #require(proxy.session(videoID: "vid", url: HLSStub.master))
        let again = try await mediaSegmentURLs(client: client, session: second)
        #expect(again != segmentURLs)
        let (cached, _) = try await client.data(from: again[1])
        #expect(cached == HLSStub.segment(1))
        var ranged = URLRequest(url: again[0])
        ranged.setValue("bytes=2-5", forHTTPHeaderField: "Range")
        let (slice, sliceResponse) = try await client.data(for: ranged)
        #expect((sliceResponse as? HTTPURLResponse)?.statusCode == 206)
        #expect(slice == HLSStub.segment(0).subdata(in: 2..<6))
        #expect(HLSStub.segmentRequests == 2)

        // Routes end with their session.
        let stale = again[0]
        _ = consume second
        let (_, gone) = try await client.data(from: stale)
        #expect((gone as? HTTPURLResponse)?.statusCode == 404)
        withExtendedLifetime(first) {}
    }

    @Test func reportsUpstreamFailures() async throws {
        HLSStub.reset()
        HLSStub.failSegments = true
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [HLSStub.self]
        let proxy = HLSCacheProxy(cache: MediaDiskCache(directory: directory, limit: 1 << 30), configuration: configuration)
        proxy.start()
        for _ in 0..<200 where !proxy.isReady { try await Task.sleep(for: .milliseconds(10)) }
        let client = URLSession(configuration: .ephemeral)
        let session = try #require(proxy.session(videoID: "vid", url: HLSStub.master))
        let segments = try await mediaSegmentURLs(client: client, session: session)
        let (_, response) = try await client.data(from: segments[0])
        #expect((response as? HTTPURLResponse)?.statusCode == 502)
    }

    private func mediaSegmentURLs(client: URLSession, session: HLSCacheProxy.Session) async throws -> [URL] {
        let master = String(decoding: try await client.data(from: session.playlistURL).0, as: UTF8.self)
        let variant = try #require(master.split(separator: "\n").first { !$0.hasPrefix("#") }.flatMap { URL(string: String($0)) })
        #expect(variant.host == "127.0.0.1")
        let media = String(decoding: try await client.data(from: variant).0, as: UTF8.self)
        return media.split(separator: "\n").filter { !$0.hasPrefix("#") }.compactMap { URL(string: String($0)) }
    }
}

/// Serves a master playlist, one VOD media playlist and its two segments.
private final class HLSStub: URLProtocol, @unchecked Sendable {
    static let master = URL(string: "https://stub.test/api/manifest/hls_variant/master.m3u8")!
    private static let lock = NSLock()
    nonisolated(unsafe) private static var failing = false
    nonisolated(unsafe) private static var segmentCount = 0

    static var failSegments: Bool {
        get { lock.withLock { failing } }
        set { lock.withLock { failing = newValue } }
    }

    static var segmentRequests: Int { lock.withLock { segmentCount } }

    static func reset() {
        lock.withLock {
            failing = false
            segmentCount = 0
        }
    }

    static func segment(_ index: Int) -> Data {
        Data((0..<(1000 + index * 37)).map { UInt8(($0 * 7 + index) % 251) })
    }

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "stub.test" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        let path = url.path
        var status = 200
        var body = Data()
        if path.hasSuffix("master.m3u8") {
            body = Data("#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1000\n/hls_playlist/itag/229/index.m3u8?sig=\(UUID())\n".utf8)
        } else if path.hasSuffix("index.m3u8") {
            body = Data("""
            #EXTM3U
            #EXT-X-PLAYLIST-TYPE:VOD
            #EXTINF:5.0,
            /videoplayback/itag/229/gosq/0/file/seg.ts?sig=\(UUID())
            #EXTINF:5.0,
            /videoplayback/itag/229/gosq/1/file/seg.ts?sig=\(UUID())
            #EXT-X-ENDLIST
            """.utf8)
        } else if path.hasSuffix("seg.ts") {
            let failing = Self.lock.withLock {
                Self.segmentCount += 1
                return Self.failing
            }
            if failing {
                status = 403
            } else {
                body = Self.segment(path.contains("/gosq/1/") ? 1 : 0)
            }
        } else {
            status = 404
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: [
            "Content-Type": path.hasSuffix(".ts") ? "video/mp2t" : "application/vnd.apple.mpegurl",
            "Content-Length": "\(body.count)"
        ])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
