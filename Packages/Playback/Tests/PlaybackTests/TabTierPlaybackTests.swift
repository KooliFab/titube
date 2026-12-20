import Core
import CoreGraphics
import Foundation
import Testing
@testable import Playback

/// Resolves every video to a URL that names it, and records what it was asked for.
private actor CountingResolver: StreamResolver {
    private(set) var requests: [String] = []
    let expire: TimeInterval?

    init(expire: TimeInterval? = nil) { self.expire = expire }

    func resolve(videoID: String, maxHeight: Int) async throws -> URL {
        requests.append(videoID)
        var components = URLComponents(string: "https://example.com/\(videoID).mp4")!
        if let expire { components.queryItems = [URLQueryItem(name: "expire", value: String(Int(expire)))] }
        return components.url!
    }
}

private struct FailingResolver: StreamResolver {
    func resolve(videoID: String, maxHeight: Int) async throws -> URL {
        throw URLError(.resourceUnavailable)
    }
}

@MainActor
private final class Clock {
    var date = Date(timeIntervalSince1970: 1_000_000)
}

@MainActor
private func settle(_ prefetcher: StreamPrefetcher) async {
    let end = ContinuousClock.now.advanced(by: .seconds(2))
    while !prefetcher.pendingIDs.isEmpty, ContinuousClock.now < end {
        try? await Task.sleep(for: .milliseconds(5))
    }
}

@MainActor
@Suite struct StreamPrefetcherTests {
    @Test func prefetchResolvesWantedVideosOnceAndForgetsTheOthers() async {
        let resolver = CountingResolver()
        let prefetcher = StreamPrefetcher(resolver: resolver)

        prefetcher.prefetch(["a", "b"], maxHeight: 720)
        await settle(prefetcher)
        #expect(prefetcher.resolvedIDs == ["a", "b"])
        #expect(prefetcher.url(videoID: "a", maxHeight: 720)?.lastPathComponent == "a.mp4")
        #expect(prefetcher.url(videoID: "a", maxHeight: 1080) == nil)

        prefetcher.prefetch(["b", "c"], maxHeight: 720)
        await settle(prefetcher)
        #expect(prefetcher.resolvedIDs == ["b", "c"])
        #expect(await resolver.requests.sorted() == ["a", "b", "c"])
    }

    @Test func urlsStopBeingUsedBeforeTheyExpire() async {
        let clock = Clock()
        let expire = clock.date.timeIntervalSince1970 + 3_600
        let prefetcher = StreamPrefetcher(resolver: CountingResolver(expire: expire), lifetime: 7_200, now: { clock.date })

        prefetcher.prefetch(["a"], maxHeight: 720)
        await settle(prefetcher)
        #expect(prefetcher.url(videoID: "a", maxHeight: 720) != nil)

        clock.date = Date(timeIntervalSince1970: expire - StreamPrefetcher.expiryMargin + 1)
        #expect(prefetcher.url(videoID: "a", maxHeight: 720) == nil)
        #expect(prefetcher.resolvedIDs.isEmpty)
    }

    @Test func expiryIsCappedByTheLifetime() {
        let resolvedAt = Date(timeIntervalSince1970: 1_000_000)
        let far = URL(string: "https://example.com/v?expire=\(Int(resolvedAt.timeIntervalSince1970) + 21_600)")!
        let near = URL(string: "https://example.com/v?expire=\(Int(resolvedAt.timeIntervalSince1970) + 600)")!
        let unknown = URL(string: "https://example.com/v")!

        #expect(StreamPrefetcher.expiry(of: far, resolvedAt: resolvedAt, lifetime: 1_800) == resolvedAt.addingTimeInterval(1_800))
        #expect(StreamPrefetcher.expiry(of: near, resolvedAt: resolvedAt, lifetime: 1_800)
            == resolvedAt.addingTimeInterval(600 - StreamPrefetcher.expiryMargin))
        #expect(StreamPrefetcher.expiry(of: unknown, resolvedAt: resolvedAt, lifetime: 1_800) == resolvedAt.addingTimeInterval(1_800))
    }

    @Test func invalidateAndPurgeForgetURLs() async {
        let prefetcher = StreamPrefetcher(resolver: CountingResolver())
        prefetcher.prefetch(["a", "b"], maxHeight: 720)
        await settle(prefetcher)

        prefetcher.invalidate(videoID: "a")
        #expect(prefetcher.resolvedIDs == ["b"])

        prefetcher.purge()
        #expect(prefetcher.resolvedIDs.isEmpty)
    }

    @Test func failedResolutionsLeaveNothingBehind() async {
        let prefetcher = StreamPrefetcher(resolver: FailingResolver())
        prefetcher.prefetch(["a"], maxHeight: 720)
        await settle(prefetcher)
        #expect(prefetcher.resolvedIDs.isEmpty)
        #expect(prefetcher.pendingIDs.isEmpty)
    }
}

@MainActor
@Suite struct TabMemoryPressureTests {
    @Test func memoryPressureDropsSnapshots() {
        let tabs = VideoTabs()
        tabs.openInBackground(VideoSummary(id: "a", title: "A"))
        let player = PlayerController(resolver: FailingResolver(), videoTabs: tabs)
        let context = CGContext(
            data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        tabs.setSnapshot(context.makeImage()!, for: "a")

        player.handleMemoryPressure()

        #expect(tabs.snapshots.isEmpty)
        #expect(player.prefetchedVideoIDs.isEmpty)
    }
}
