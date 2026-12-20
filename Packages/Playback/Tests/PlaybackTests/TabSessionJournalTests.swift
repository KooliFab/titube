import Core
import Foundation
import Testing
@testable import Playback

private struct UnavailableResolver: StreamResolver {
    func resolve(videoID: String, maxHeight: Int) async throws -> URL {
        throw URLError(.resourceUnavailable)
    }
}

@MainActor
@Suite struct TabSessionJournalTests {
    private func makeDefaults() -> UserDefaults {
        let suite = "TabSessionJournalTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    @Test func properExitRestoresNothing() {
        let defaults = makeDefaults()
        let first = TabSessionJournal(defaults: defaults)
        #expect(first.beginRun() == nil)
        first.showing(videoID: "a")
        first.pause()
        #expect(TabSessionJournal(defaults: defaults).beginRun() == nil)
    }

    @Test func abruptEndRestoresTheShownTab() {
        let defaults = makeDefaults()
        let first = TabSessionJournal(defaults: defaults)
        _ = first.beginRun()
        first.showing(videoID: "a")
        // The app ends here without a proper exit.
        #expect(TabSessionJournal(defaults: defaults).beginRun() == "a")
    }

    @Test func abruptEndWithoutAShownTabRestoresNothing() {
        let defaults = makeDefaults()
        let first = TabSessionJournal(defaults: defaults)
        _ = first.beginRun()
        first.showing(videoID: "a")
        first.showing(videoID: nil)
        #expect(TabSessionJournal(defaults: defaults).beginRun() == nil)
    }

    @Test func backgroundAndForegroundFollowTheRun() {
        let defaults = makeDefaults()
        let journal = TabSessionJournal(defaults: defaults)
        _ = journal.beginRun()
        journal.showing(videoID: "a")
        journal.pause()
        journal.resume()
        #expect(TabSessionJournal(defaults: defaults).beginRun() == "a")
    }

    @Test func restoringStopsAfterRepeatedFailedRecoveries() {
        let defaults = makeDefaults()
        let first = TabSessionJournal(defaults: defaults)
        _ = first.beginRun()
        first.showing(videoID: "a")
        // Each relaunch restores "a", which ends the app again before it gets ready.
        #expect(TabSessionJournal(defaults: defaults).beginRun() == "a")
        #expect(TabSessionJournal(defaults: defaults).beginRun() == "a")
        #expect(TabSessionJournal(defaults: defaults).beginRun() == nil)
        // A proper run afterwards resets the count.
        let calm = TabSessionJournal(defaults: defaults)
        calm.pause()
        _ = TabSessionJournal(defaults: defaults).beginRun()
        let next = TabSessionJournal(defaults: defaults)
        next.showing(videoID: "b")
        #expect(TabSessionJournal(defaults: defaults).beginRun() == "b")
    }

    @Test func aRecoveryThatGetsReadyIsNotCountedAsFailed() {
        let defaults = makeDefaults()
        let first = TabSessionJournal(defaults: defaults)
        _ = first.beginRun()
        first.showing(videoID: "a")
        for _ in 0..<4 {
            let journal = TabSessionJournal(defaults: defaults)
            #expect(journal.beginRun() == "a")
            journal.recovered()
        }
    }

    @Test func playerRecordsTabsAndRestoresOneMinimizedAndPaused() {
        let defaults = makeDefaults()
        let journal = TabSessionJournal(defaults: defaults)
        _ = journal.beginRun()
        let tabs = VideoTabs()
        tabs.openInBackground(VideoSummary(id: "a", title: "A"))
        tabs.openInBackground(VideoSummary(id: "b", title: "B"))
        let player = PlayerController(resolver: UnavailableResolver(), videoTabs: tabs, journal: journal)

        player.selectTab(id: "a")
        #expect(TabSessionJournal(defaults: defaults).beginRun() == "a")

        let relaunched = TabSessionJournal(defaults: defaults)
        let restoredTabs = VideoTabs()
        restoredTabs.openInBackground(VideoSummary(id: "a", title: "A"))
        restoredTabs.openInBackground(VideoSummary(id: "b", title: "B"))
        let restoredPlayer = PlayerController(resolver: UnavailableResolver(), videoTabs: restoredTabs, journal: relaunched)
        restoredPlayer.restoreTab(id: "b")
        #expect(restoredTabs.activeID == "b")
        #expect(restoredPlayer.current?.id == "b")
        #expect(restoredPlayer.presentation == .minimized)
        #expect(!restoredPlayer.isPlaying)

        restoredPlayer.close()
        #expect(TabSessionJournal(defaults: defaults).beginRun() == nil)
    }

    @Test func restoringAClosedTabDoesNothing() {
        let journal = TabSessionJournal(defaults: makeDefaults())
        let tabs = VideoTabs()
        tabs.openInBackground(VideoSummary(id: "a", title: "A"))
        let player = PlayerController(resolver: UnavailableResolver(), videoTabs: tabs, journal: journal)
        player.restoreTab(id: "gone")
        #expect(player.current == nil)
        #expect(player.presentation == .hidden)
    }
}
