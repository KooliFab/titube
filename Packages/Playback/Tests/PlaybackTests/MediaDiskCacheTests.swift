import AVFoundation
import Foundation
import Testing
@testable import Playback

private func temporaryDirectory() -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("media-cache-tests-" + UUID().uuidString)
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func bytes(_ count: Int, seed: UInt8 = 1) -> Data {
    Data((0..<count).map { UInt8(truncatingIfNeeded: $0) &+ seed })
}

@Suite struct ByteRangesTests {
    @Test func insertMergesOverlappingAndTouchingRanges() {
        var ranges = ByteRanges()
        ranges.insert(10..<20)
        ranges.insert(30..<40)
        ranges.insert(0..<5)
        #expect(ranges.ranges == [0..<5, 10..<20, 30..<40])

        ranges.insert(20..<30)
        #expect(ranges.ranges == [0..<5, 10..<40])

        ranges.insert(3..<12)
        #expect(ranges.ranges == [0..<40])
        #expect(ranges.totalLength == 40)

        ranges.insert(50..<50)
        #expect(ranges.ranges == [0..<40])
    }

    @Test func contiguousLengthAndNextStart() {
        var ranges = ByteRanges()
        ranges.insert(10..<20)
        ranges.insert(40..<50)
        #expect(ranges.contiguousLength(from: 12) == 8)
        #expect(ranges.contiguousLength(from: 20) == 0)
        #expect(ranges.contiguousLength(from: 5) == 0)
        #expect(ranges.nextStart(after: 12) == 40)
        #expect(ranges.nextStart(after: 0) == 10)
        #expect(ranges.nextStart(after: 45) == nil)
    }
}

@Suite struct MediaDiskCacheTests {
    @Test func entryStoresReadsAndRemembersRanges() {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = MediaDiskCache(directory: directory, limit: 1 << 30)

        do {
            let entry = cache.entry(videoID: "abc", streamKey: "itag18")
            entry.write(bytes(10), at: 0)
            #expect(entry.storedRanges.ranges.isEmpty, "bytes are ignored until the size is known")

            entry.prepare(length: 1_000, type: "video/mp4")
            entry.write(bytes(100), at: 0)
            entry.write(bytes(100, seed: 7), at: 500)
            #expect(entry.read(offset: 0, length: 100) == bytes(100))
            #expect(entry.read(offset: 500, length: 100) == bytes(100, seed: 7))
            #expect(entry.read(offset: 50, length: 100) == nil)
            #expect(entry.contiguousLength(from: 40) == 60)
            #expect(entry.nextStoredStart(after: 40) == 500)
            entry.save()
        }

        let reopened = cache.entry(videoID: "abc", streamKey: "itag18")
        #expect(reopened.contentInfo == MediaContentInfo(length: 1_000, type: "video/mp4"))
        #expect(reopened.storedRanges.ranges == [0..<100, 500..<600])
        #expect(reopened.read(offset: 500, length: 100) == bytes(100, seed: 7))

        // Another size means another file: the stored bytes go.
        reopened.prepare(length: 2_000, type: "video/mp4")
        #expect(reopened.storedRanges.ranges.isEmpty)
    }

    @Test func fileKeysKeepOnlySafeCharacters() {
        #expect(MediaDiskCache.fileKey(videoID: "dQw4w9WgXcQ", streamKey: "itag18") == "dQw4w9WgXcQ-itag18")
        #expect(MediaDiskCache.fileKey(videoID: "../etc", streamKey: "a/b") == "etc-ab")
    }

    @Test func trimEvictsClosedTabsFirstThenTheLeastRecentlyUsed() {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let size = 64 << 10
        func store(_ cache: MediaDiskCache, _ id: String) {
            let entry = cache.entry(videoID: id, streamKey: "s")
            entry.prepare(length: Int64(size), type: nil)
            entry.write(bytes(size), at: 0)
            entry.save()
        }
        let filler = MediaDiskCache(directory: directory, limit: 1 << 30)
        for id in ["old-open", "closed", "new-open"] {
            store(filler, id)
            Thread.sleep(forTimeInterval: 0.01)
        }
        let full = filler.diskUsageBytes()
        #expect(full >= Int64(3 * size))

        // Room for two streams: the closed tab's goes, though it is not the oldest.
        let cache = MediaDiskCache(directory: directory, limit: full - Int64(size) / 2)
        cache.trim(keepingOpen: ["old-open", "new-open"])
        var keys = Set((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [])
        #expect(!keys.contains("closed-s.json"))
        #expect(keys.contains("old-open-s.json") && keys.contains("new-open-s.json"))

        // Room for one: the least recently used open tab goes, unless a player is using it.
        let tight = MediaDiskCache(directory: directory, limit: Int64(size) + Int64(size) / 2)
        do {
            let inUse = tight.entry(videoID: "old-open", streamKey: "s")
            tight.trim(keepingOpen: ["old-open", "new-open"])
            keys = Set((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [])
            #expect(keys.contains("old-open-s.json"))
            #expect(!keys.contains("new-open-s.json"))

            // Clearing leaves what a player is reading.
            tight.clearAll()
            #expect(tight.diskUsageBytes() > 0)
            withExtendedLifetime(inUse) {}
        }

        tight.clearAll()
        #expect(tight.diskUsageBytes() == 0)
    }

    @Test func playlistsAreNotCachedAndStreamsAreKeyedByFormat() {
        #expect(PlayerController.isStreamingPlaylist(URL(string: "https://manifest.googlevideo.com/api/manifest/hls_playlist/id")!))
        #expect(PlayerController.isStreamingPlaylist(URL(string: "https://example.com/live/index.m3u8")!))
        #expect(!PlayerController.isStreamingPlaylist(URL(string: "https://r1.googlevideo.com/videoplayback?itag=18")!))
        #expect(PlayerController.streamKey(of: URL(string: "https://r1.googlevideo.com/videoplayback?itag=18&expire=1")!, height: 720) == "itag18")
        #expect(PlayerController.streamKey(of: URL(string: "https://example.com/v.mp4")!, height: 720) == "h720")
    }

    @Test func totalLengthComesFromContentRange() {
        let url = URL(string: "https://example.com/v.mp4")!
        let partial = HTTPURLResponse(url: url, statusCode: 206, httpVersion: nil, headerFields: ["Content-Range": "bytes 0-1/12345"])!
        let whole = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Length": "999"])!
        #expect(CachingResourceLoader.totalLength(of: partial) == 12_345)
        #expect(CachingResourceLoader.totalLength(of: whole) == 999)
    }
}

// MARK: - Loader, end to end

/// Serves one file over fake HTTPS with byte ranges, or fails every request.
private final class StubServer: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var body = Data()
    nonisolated(unsafe) private static var failing = false
    nonisolated(unsafe) private static var requestCount = 0

    static func serve(_ data: Data) { lock.withLock { body = data; failing = false; requestCount = 0 } }
    static func failEverything() { lock.withLock { failing = true } }
    static var requests: Int { lock.withLock { requestCount } }

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "stub.test" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let (data, failing) = Self.lock.withLock {
            Self.requestCount += 1
            return (Self.body, Self.failing)
        }
        guard !failing, let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        var start = 0, end = data.count - 1
        if let range = request.value(forHTTPHeaderField: "Range")?.replacingOccurrences(of: "bytes=", with: "") {
            let parts = range.split(separator: "-", omittingEmptySubsequences: false)
            start = Int(parts[0]) ?? 0
            if parts.count > 1, let last = Int(parts[1]) { end = min(last, data.count - 1) }
        }
        let response = HTTPURLResponse(url: url, statusCode: 206, httpVersion: "HTTP/1.1", headerFields: [
            "Content-Type": "video/mp4",
            "Content-Range": "bytes \(start)-\(end)/\(data.count)",
            "Content-Length": "\(end - start + 1)"
        ])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data.subdata(in: start..<(end + 1)))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

/// Writes a short H.264 movie, so AVFoundation has something real to read.
private func makeMovie() async throws -> Data {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
    defer { try? FileManager.default.removeItem(at: url) }
    let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 64
    ])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: 64, kCVPixelBufferHeightKey as String: 64
    ])
    writer.add(input)
    writer.startWriting()
    writer.startSession(atSourceTime: .zero)
    for frame in 0..<20 {
        while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_32BGRA, nil, &buffer)
        adaptor.append(buffer!, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 10))
    }
    input.markAsFinished()
    await writer.finishWriting()
    return try Data(contentsOf: url)
}

@Suite(.serialized) struct CachingResourceLoaderTests {
    @Test func assetsLoadThroughTheCacheAndThenFromDiskAlone() async throws {
        let movie = try await makeMovie()
        StubServer.serve(movie)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubServer.self]
        let session = MediaFetchSession(configuration: configuration)
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = MediaDiskCache(directory: directory, limit: 1 << 30)
        let url = URL(string: "https://stub.test/videoplayback?itag=18")!

        func loadDuration() async throws -> Double {
            let loader = try #require(CachingResourceLoader(
                url: url,
                entry: cache.entry(videoID: "movie", streamKey: "itag18"),
                fetchSession: session
            ))
            let asset = AVURLAsset(url: loader.assetURL)
            asset.resourceLoader.setDelegate(loader, queue: loader.queue)
            let duration = try await asset.load(.duration)
            _ = try await asset.loadTracks(withMediaType: .video)
            withExtendedLifetime(loader) {}
            return duration.seconds
        }

        let first = try await loadDuration()
        #expect(abs(first - 2) < 0.2)
        #expect(StubServer.requests > 0)
        let entry = cache.entry(videoID: "movie", streamKey: "itag18")
        #expect(entry.contentInfo?.length == Int64(movie.count))
        #expect(entry.storedRanges.totalLength > 0)

        // What AVFoundation read once now comes from disk, with the network gone.
        StubServer.failEverything()
        let second = try await loadDuration()
        #expect(abs(second - first) < 0.01)
    }
}
