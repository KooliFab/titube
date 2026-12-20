import CoreGraphics
import Foundation
import Testing
import Core

@MainActor
private final class StepClock {
    var date = Date(timeIntervalSince1970: 1_000)
    func tick() -> Date {
        date = date.addingTimeInterval(1)
        return date
    }
}

private func video(_ id: String) -> VideoSummary {
    VideoSummary(id: id, title: "Video \(id)")
}

private func pixel() -> CGImage {
    let context = CGContext(
        data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    return context.makeImage()!
}

@MainActor
@Suite struct VideoTabTierTests {
    @Test func warmTabsArePlaybacksNextStopThenTheNeighbours() {
        let tabs = VideoTabs()
        for id in ["a", "b", "c", "d", "e"] { tabs.openInBackground(video(id)) }
        tabs.select(id: "c")
        tabs.setWatched(true, id: "d")

        // "e" is where playback continues after "c" (d is watched), then the tab after, then the one before.
        #expect(tabs.warmIDs(limit: 3) == ["e", "d", "b"])
        #expect(tabs.warmIDs(limit: 2) == ["e", "d"])
        #expect(tabs.warmIDs(limit: 0).isEmpty)
        #expect(tabs.tier(of: "c") == .active)
        #expect(tabs.tier(of: "e") == .warm)
        #expect(tabs.tier(of: "a") == .cold)
    }

    @Test func warmTabsAreDeduplicatedAndNeedAnActiveTab() {
        let tabs = VideoTabs()
        tabs.openInBackground(video("a"))
        tabs.openInBackground(video("b"))
        #expect(tabs.warmIDs().isEmpty)

        tabs.select(id: "a")
        // The next unwatched tab and the next tab are both "b".
        #expect(tabs.warmIDs(limit: 3) == ["b"])
    }

    @Test func snapshotsKeepTheMostRecentlyActiveTabsAndGoWithTheirTab() {
        let clock = StepClock()
        let tabs = VideoTabs(now: clock.tick)
        for id in ["a", "b", "c"] { tabs.open(video(id)) }
        tabs.select(id: "a")
        for id in ["a", "b", "c"] { tabs.setSnapshot(pixel(), for: id) }
        tabs.setSnapshot(pixel(), for: "unknown")
        #expect(Set(tabs.snapshots.keys) == ["a", "b", "c"])

        // "a" was selected last, then "c" opened before it.
        tabs.trimSnapshots(limit: 2)
        #expect(Set(tabs.snapshots.keys) == ["a", "c"])

        tabs.close(id: "c")
        #expect(Set(tabs.snapshots.keys) == ["a"])

        tabs.replaceActive(with: video("z"))
        #expect(tabs.snapshots.isEmpty)

        tabs.setSnapshot(pixel(), for: "z")
        tabs.dropSnapshots()
        #expect(tabs.snapshots.isEmpty)
    }

    @Test func almostFinishedTabsAreWatchedOrPastNinetyPercentButNeverActive() {
        let tabs = VideoTabs()
        for id in ["a", "b", "c", "d"] { tabs.openInBackground(video(id)) }
        tabs.select(id: "a")
        tabs.setWatched(true, id: "b")
        let progress: [String: Double] = ["a": 0.99, "c": 0.95, "d": 0.5]

        #expect(tabs.almostFinishedIDs { progress[$0.id] } == ["b", "c"])
    }

    @Test func cleanupIsSuggestedAboveTheThreshold() {
        let tabs = VideoTabs()
        for index in 0..<VideoTabs.cleanupSuggestionThreshold { tabs.openInBackground(video("\(index)")) }
        #expect(!tabs.suggestsCleanup)
        tabs.openInBackground(video("one-more"))
        #expect(tabs.suggestsCleanup)
    }
}
