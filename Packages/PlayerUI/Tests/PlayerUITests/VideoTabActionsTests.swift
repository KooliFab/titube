import Core
import DesignSystem
import Foundation
import Observation
import Testing
@testable import PlayerUI

@MainActor
@Observable
private final class TestLibrary: LibraryStore {
    var later: [VideoSummary] = []
    var positions: [String: TimeInterval] = [:]

    func subscriptions() -> [ChannelSummary] { [] }
    func isSubscribed(channelID: String) -> Bool { false }
    func isYouTubeSubscription(channelID: String) -> Bool { false }
    func subscribe(_ channel: ChannelSummary) {}
    func unsubscribe(channelID: String) {}
    func importTakeoutCSV(_ data: Data) throws -> Int { 0 }
    func watchLater() -> [VideoSummary] { later }
    func isInWatchLater(videoID: String) -> Bool { later.contains { $0.id == videoID } }
    func setWatchLater(_ saved: Bool, video: VideoSummary) {
        later.removeAll { $0.id == video.id }
        if saved { later.insert(video, at: 0) }
    }
    func removeFromWatchLater(videoIDs: Set<String>) { later.removeAll { videoIDs.contains($0.id) } }
    func watchHistory() -> [VideoSummary] { [] }
    func recordWatch(_ video: VideoSummary) {}
    func removeFromHistory(videoIDs: Set<String>) {}
    func savePosition(_ seconds: TimeInterval, videoID: String) { positions[videoID] = seconds }
    func position(videoID: String) -> TimeInterval? { positions[videoID] }
}

@MainActor
private final class TVSpy: TVReceiverPresenting {
    var sent: [[VideoSummary]] = []
    func callAsFunction(_ videos: [VideoSummary], _ fromPlayer: Bool) { sent.append(videos) }
}

private func video(_ id: String) -> VideoSummary {
    VideoSummary(id: id, title: "Video \(id)", duration: 100)
}

@MainActor
@Suite struct VideoTabActionsTests {
    private let tabs = VideoTabs()
    private let player: MockPlayerController
    private let library = TestLibrary()
    private let tv = TVSpy()
    private var actions: VideoTabActions {
        VideoTabActions(player: player, tabs: tabs, library: library, presentTVReceiver: tv)
    }

    init() {
        player = MockPlayerController(videoTabs: tabs)
        player.play(video("a"))
        for id in ["b", "c", "d"] { player.openInBackgroundTab(video(id)) }
    }

    @Test func draggingATabOntoAnotherTakesItsPlace() {
        actions.move("a", onto: "c")
        #expect(tabs.tabs.map(\.id) == ["b", "c", "a", "d"])
        actions.move("d", onto: "b")
        #expect(tabs.tabs.map(\.id) == ["d", "b", "c", "a"])
        actions.move("d", onto: "d")
        actions.move("missing", onto: "a")
        #expect(tabs.tabs.map(\.id) == ["d", "b", "c", "a"])
        #expect(tabs.activeID == "a")
    }

    @Test func closingOtherTabsKeepsTheChosenTabPlaying() {
        actions.closeOthers(keeping: "c")
        #expect(tabs.tabs.map(\.id) == ["c"])
        #expect(player.current?.id == "c")
    }

    @Test func closingWatchedTabsMovesPlaybackToATabThatStays() {
        tabs.setWatched(true, id: "a")
        tabs.setWatched(true, id: "b")
        actions.closeWatched()
        #expect(tabs.tabs.map(\.id) == ["c", "d"])
        #expect(tabs.activeID == "c")
        #expect(player.current?.id == "c")
    }

    @Test func closingAllTabsClosesThePlayer() {
        actions.closeAll()
        #expect(tabs.isEmpty)
        #expect(player.current == nil)
        #expect(player.presentation == .hidden)
    }

    @Test func movingToWatchLaterSavesTheVideoAndClosesItsTab() {
        actions.moveToWatchLater(try! #require(tabs.tab(videoID: "b")))
        #expect(library.isInWatchLater(videoID: "b"))
        #expect(tabs.tabs.map(\.id) == ["a", "c", "d"])
        #expect(player.current?.id == "a")
    }

    @Test func sendingAllTabsToTheTVKeepsTheirOrder() {
        actions.sendAllToTV()
        #expect(tv.sent.map { $0.map(\.id) } == [["a", "b", "c", "d"]])
    }

    @Test func progressIsLiveForThePlayingTabAndSavedForTheOthers() {
        library.positions["b"] = 25
        library.positions["c"] = 50
        tabs.setWatched(true, id: "c")
        player.seek(to: 40)
        #expect(actions.progress(of: try! #require(tabs.tab(videoID: "a"))) == 0.4)
        #expect(actions.progress(of: try! #require(tabs.tab(videoID: "b"))) == 0.25)
        #expect(actions.progress(of: try! #require(tabs.tab(videoID: "c"))) == nil)
        #expect(actions.progress(of: try! #require(tabs.tab(videoID: "d"))) == nil)
    }

    @Test func cleanupClosesAlmostFinishedTabsOnceManyAreOpen() {
        library.positions["b"] = 95
        library.positions["c"] = 50
        tabs.setWatched(true, id: "d")
        #expect(actions.almostFinishedIDs == ["b", "d"])
        #expect(!actions.suggestsCleanup)

        for index in 0..<VideoTabs.cleanupSuggestionThreshold { player.openInBackgroundTab(video("extra\(index)")) }
        #expect(actions.suggestsCleanup)

        actions.closeAlmostFinished()
        #expect(!tabs.contains(videoID: "b"))
        #expect(!tabs.contains(videoID: "d"))
        #expect(tabs.contains(videoID: "c"))
        #expect(tabs.activeID == "a")
        #expect(player.current?.id == "a")
    }

    @Test func selectingATabExpandsAndKeepsPreviousVideoPlayingUntilPlayIsPressed() {
        player.presentation = .hidden
        actions.select("d")
        #expect(tabs.activeID == "d")
        #expect(player.standbyTab?.id == "d")
        #expect(player.current?.id == "a")
        #expect(actions.playingID == "a")
        #expect(player.presentation == .expanded)

        player.togglePlay()
        #expect(player.current?.id == "d")
        #expect(player.standbyTab == nil)
        #expect(player.isPlaying)
    }

    @Test func cleanupDoesNotCloseTheBackgroundPlayingTab() {
        player.seek(to: 95)
        actions.select("b")
        #expect(actions.playingID == "a")
        #expect(!actions.almostFinishedIDs.contains("a"))
    }
}
