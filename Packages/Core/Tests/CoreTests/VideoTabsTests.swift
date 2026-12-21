import Foundation
import Testing
import Core

@MainActor
private final class MemoryTabStore: VideoTabStore {
    var snapshot: VideoTabsSnapshot
    private(set) var saves = 0

    init(_ snapshot: VideoTabsSnapshot = VideoTabsSnapshot()) { self.snapshot = snapshot }

    func loadVideoTabs() -> VideoTabsSnapshot { snapshot }

    func saveVideoTabs(_ snapshot: VideoTabsSnapshot) {
        self.snapshot = snapshot
        saves += 1
    }
}

@MainActor
private final class TestClock {
    var date = Date(timeIntervalSince1970: 1_000)
    func tick() -> Date {
        date = date.addingTimeInterval(1)
        return date
    }
}

private func video(_ id: String, title: String = "") -> VideoSummary {
    VideoSummary(id: id, title: title.isEmpty ? "Video \(id)" : title)
}

@MainActor
@Suite struct VideoTabsTests {
    @Test func originalTitleSurvivesMetadataRefreshAndTabRestoration() {
        let store = MemoryTabStore()
        let tabs = VideoTabs(store: store)
        tabs.open(video("a", title: "Translated"))
        tabs.setOriginalTitle("Le voyage", videoID: "a")
        tabs.updateMetadata(VideoSummary(id: "a", title: "Translated", channelName: "Channel"))
        tabs.openInBackground(video("a", title: "Another translation"))
        let restored = VideoTabs(store: store)
        #expect(restored.activeTab?.video.title == "Le voyage")
        #expect(restored.activeTab?.video.channelName == "Channel")
        restored.setOriginalTitle("Le voyage, deuxième édition", videoID: "a")
        #expect(restored.activeTab?.video.title == "Le voyage, deuxième édition")
    }

    @Test func openingInsertsAfterTheActiveTabWhileBackgroundTabsGoLast() {
        let tabs = VideoTabs()
        tabs.open(video("a"))
        tabs.openInBackground(video("b"))
        tabs.openInBackground(video("c"))
        #expect(tabs.tabs.map(\.id) == ["a", "b", "c"])
        #expect(tabs.activeID == "a")
        #expect(tabs.tab(videoID: "b")?.lastActiveAt == nil)

        tabs.open(video("d"))
        #expect(tabs.tabs.map(\.id) == ["a", "d", "b", "c"])
        #expect(tabs.activeID == "d")
        #expect(tabs.nextID == "b")
        #expect(tabs.previousID == "a")
    }

    @Test func openingAnOpenVideoSelectsItsTabWithoutDuplicating() {
        let tabs = VideoTabs()
        tabs.open(video("a"))
        tabs.openInBackground(VideoSummary(id: "b"))
        tabs.open(video("c"))
        tabs.open(VideoSummary(id: "b", title: "Better title"))
        #expect(tabs.tabs.map(\.id) == ["a", "c", "b"])
        #expect(tabs.activeID == "b")
        #expect(tabs.activeTab?.video.title == "Better title")

        tabs.openInBackground(VideoSummary(id: "a"))
        tabs.replaceActive(with: video("c"))
        #expect(tabs.tabs.map(\.id) == ["a", "c", "b"])
        #expect(tabs.activeID == "c")
        #expect(tabs.tab(videoID: "a")?.video.title == "Video a")
    }

    @Test func replacingTheActiveTabKeepsItsPlace() {
        let tabs = VideoTabs()
        tabs.open(video("a"))
        tabs.open(video("b"))
        tabs.openInBackground(video("c"))
        tabs.setWatched(true, id: "b")
        tabs.replaceActive(with: video("x"))
        #expect(tabs.tabs.map(\.id) == ["a", "x", "c"])
        #expect(tabs.activeID == "x")
        #expect(tabs.activeTab?.isWatched == false)
    }

    @Test func closingTheActiveTabSelectsTheRightNeighbourThenTheLeft() {
        let clock = TestClock()
        let tabs = VideoTabs(now: { clock.tick() })
        for id in ["a", "b", "c"] { tabs.openInBackground(video(id)) }
        tabs.select(id: "b")

        #expect(tabs.close(id: "b")?.id == "c")
        #expect(tabs.tab(videoID: "c")?.lastActiveAt == clock.date)
        #expect(tabs.close(id: "c")?.id == "a")
        #expect(tabs.close(id: "a") == nil)
        #expect(tabs.activeID == nil)
        #expect(tabs.isEmpty)
    }

    @Test func closingABackgroundTabKeepsTheActiveOne() {
        let tabs = VideoTabs()
        tabs.open(video("a"))
        tabs.openInBackground(video("b"))
        tabs.openInBackground(video("c"))
        #expect(tabs.close(id: "b")?.id == "a")
        #expect(tabs.tabs.map(\.id) == ["a", "c"])
        #expect(tabs.close(id: "missing")?.id == "a")
    }

    @Test func movingTabsKeepsTheActiveTabAndClampsTheTarget() {
        let tabs = VideoTabs()
        for id in ["a", "b", "c", "d"] { tabs.openInBackground(video(id)) }
        tabs.select(id: "b")
        tabs.move(fromOffsets: [0], toOffset: 3)
        #expect(tabs.tabs.map(\.id) == ["b", "c", "a", "d"])
        #expect(tabs.activeID == "b")
        #expect(tabs.previousID == nil)
        tabs.move(id: "d", to: -4)
        #expect(tabs.tabs.map(\.id) == ["d", "b", "c", "a"])
        tabs.move(id: "d", to: 99)
        #expect(tabs.tabs.map(\.id) == ["b", "c", "a", "d"])
    }

    @Test func nextAndPreviousStopAtTheEnds() {
        let tabs = VideoTabs()
        for id in ["a", "b"] { tabs.openInBackground(video(id)) }
        #expect(tabs.selectNext() == nil)
        tabs.select(id: "a")
        #expect(tabs.selectPrevious() == nil)
        #expect(tabs.selectNext()?.id == "b")
        #expect(tabs.selectNext() == nil)
        #expect(tabs.selectPrevious()?.id == "a")
        #expect(tabs.nextID(after: "a") == "b")
        #expect(tabs.nextID(after: "b") == nil)
        #expect(tabs.previousID(before: "b") == "a")
        #expect(tabs.previousID(before: "a") == nil)
        #expect(tabs.nextID(after: "missing") == nil)
        #expect(tabs.previousID(before: "missing") == nil)
    }

    @Test func playbackContinuesWithTheNextUnwatchedTab() {
        let tabs = VideoTabs()
        for id in ["a", "b", "c", "d"] { tabs.openInBackground(video(id)) }
        tabs.setWatched(true, id: "b")
        tabs.setWatched(true, id: "c")
        #expect(tabs.nextUnwatchedID(after: "a") == "d")
        #expect(tabs.nextUnwatchedID(after: "d") == nil)
        #expect(tabs.nextUnwatchedID(after: "missing") == nil)
        tabs.setWatched(false, id: "c")
        #expect(tabs.nextUnwatchedID(after: "a") == "c")
    }

    @Test func everyChangeIsSavedAndRestoredInOrder() {
        let store = MemoryTabStore()
        let clock = TestClock()
        let tabs = VideoTabs(store: store, now: { clock.tick() })
        tabs.open(video("a"))
        tabs.openInBackground(video("b"))
        tabs.open(video("c"))
        tabs.setWatched(true, id: "a")
        #expect(store.snapshot.tabs.map(\.id) == ["a", "c", "b"])
        #expect(store.snapshot.activeID == "c")

        let restored = VideoTabs(store: store)
        #expect(restored.tabs == tabs.tabs)
        #expect(restored.activeID == "c")
        #expect(restored.tab(videoID: "a")?.isWatched == true)
        #expect(restored.tab(videoID: "b")?.lastActiveAt == nil)
    }

    @Test func restoringDropsDuplicatesAndAnUnknownActiveTab() {
        let date = Date(timeIntervalSince1970: 10)
        let store = MemoryTabStore(VideoTabsSnapshot(
            tabs: [
                VideoTab(video: video("a"), addedAt: date),
                VideoTab(video: video("a", title: "Duplicate"), addedAt: date),
                VideoTab(video: video("b"), addedAt: date)
            ],
            activeID: "gone"
        ))
        let tabs = VideoTabs(store: store)
        #expect(tabs.tabs.map(\.id) == ["a", "b"])
        #expect(tabs.tab(videoID: "a")?.video.title == "Video a")
        #expect(tabs.activeID == nil)
        #expect(store.saves == 0)
    }
}
