import Core
import Foundation
import Testing
@testable import Playback

/// Always fails so every video opens in the (fake) web player, whose events the tests drive.
private struct FailingResolver: StreamResolver {
    func resolve(videoID: String, maxHeight: Int) async throws -> URL {
        throw URLError(.resourceUnavailable)
    }
}

/// Resolves every video to the same playable file.
private struct FixedResolver: StreamResolver {
    let url: URL

    func resolve(videoID: String, maxHeight: Int) async throws -> URL { url }
}

@MainActor
private final class FakeWeb: WebPlaybackEngine {
    var onEvent: (@MainActor (WebPlaybackEvent) -> Void)?
    var loads: [(id: String, start: TimeInterval, autoplay: Bool)] = []

    func load(videoID: String, startAt: TimeInterval, autoplay: Bool) {
        loads.append((videoID, startAt, autoplay))
    }

    func setPlaying(_ isPlaying: Bool) {}
    func seek(to seconds: TimeInterval) {}
    func setSpeed(_ speed: PlaybackSpeed) {}
    func setSubtitlesEnabled(_ enabled: Bool) {}
    func selectAudioTrack(id: String) {}
    func stop() {}
}

@MainActor
private final class Positions {
    var saved: [String: TimeInterval] = [:]
}

private func video(_ id: String) -> VideoSummary {
    VideoSummary(id: id, title: "Video \(id)", duration: 120)
}

@MainActor
@Suite(.serialized)
struct VideoTabPlaybackTests {
    private let web = FakeWeb()
    private let positions = Positions()
    private let tabs = VideoTabs()
    private let player: PlayerController

    init() {
        let positions = positions
        player = PlayerController(
            resolver: FailingResolver(),
            web: web,
            loadPosition: { positions.saved[$0] },
            savePosition: { positions.saved[$1] = $0 },
            videoTabs: tabs
        )
    }

    private func waitForLoad(of id: String) async throws {
        let end = ContinuousClock.now.advanced(by: .seconds(2))
        while web.loads.last?.id != id || player.current?.id != id, ContinuousClock.now < end {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(web.loads.last?.id == id)
    }

    @Test func switchingTabsSavesThePositionAndResumesTheSelectedTab() async throws {
        defer { player.close() }
        positions.saved["b"] = 25
        player.play(video("a"))
        try await waitForLoad(of: "a")
        web.onEvent?(.status(position: 40, duration: 120, isPlaying: true))
        player.openInBackgroundTab(video("b"))
        #expect(player.current?.id == "a")
        #expect(tabs.tabs.map(\.id) == ["a", "b"])

        player.selectTab(id: "b")
        #expect(positions.saved["a"] == 40)
        try await waitForLoad(of: "b")
        #expect(web.loads.last?.start == 25)
        #expect(tabs.activeID == "b")

        web.onEvent?(.status(position: 31, duration: 120, isPlaying: true))
        player.selectTab(id: "a")
        #expect(positions.saved["b"] == 31)
        try await waitForLoad(of: "a")
        #expect(web.loads.last?.start == 40)
    }

    @Test func playingReplacesTheTabOnScreenAndSelectsAnOpenVideo() async throws {
        defer { player.close() }
        player.play(video("a"))
        player.openInBackgroundTab(video("b"))
        player.play(video("x"))
        #expect(tabs.tabs.map(\.id) == ["x", "b"])
        #expect(tabs.activeID == "x")

        player.play(video("b"))
        #expect(tabs.tabs.map(\.id) == ["x", "b"])
        #expect(tabs.activeID == "b")

        player.openInTab(video("c"))
        player.openInTab(video("x"))
        #expect(tabs.tabs.map(\.id) == ["x", "b", "c"])
        #expect(tabs.activeID == "x")
        #expect(player.current?.id == "x")
    }

    @Test func theEndOfAVideoMarksItsTabWatchedAndPlaysTheNextUnwatchedTab() async throws {
        defer { player.close() }
        player.play(video("a"))
        for id in ["b", "c"] { player.openInBackgroundTab(video(id)) }
        tabs.setWatched(true, id: "b")
        try await waitForLoad(of: "a")

        web.onEvent?(.status(position: 119, duration: 120, isPlaying: true))
        web.onEvent?(.ended)
        #expect(tabs.tab(videoID: "a")?.isWatched == true)
        #expect(tabs.tabs.map(\.id) == ["a", "b", "c"])
        #expect(tabs.activeID == "c")
        #expect(positions.saved["a"] == 0)
        try await waitForLoad(of: "c")
        #expect(web.loads.last?.autoplay == true)

        web.onEvent?(.ended)
        #expect(tabs.tab(videoID: "c")?.isWatched == true)
        #expect(tabs.activeID == "c")
        #expect(player.current?.id == "c")
    }

    @Test func turningAutoAdvanceOffKeepsTheFinishedTab() async throws {
        defer { player.close() }
        tabs.autoAdvance = false
        player.play(video("a"))
        player.openInBackgroundTab(video("b"))
        try await waitForLoad(of: "a")
        web.onEvent?(.ended)
        #expect(tabs.tab(videoID: "a")?.isWatched == true)
        #expect(tabs.activeID == "a")
        #expect(player.current?.id == "a")
    }

    @Test func nextAndPreviousCommandsMoveBetweenTabsInVideoMode() async throws {
        defer { player.close() }
        #expect(!player.canPlayNext)
        player.play(video("a"))
        #expect(!player.canPlayNext)
        #expect(!player.canPlayPrevious)
        player.openInBackgroundTab(video("b"))
        #expect(player.canPlayNext)

        player.nextTrack()
        #expect(tabs.activeID == "b")
        #expect(player.current?.id == "b")
        #expect(!player.canPlayNext)
        #expect(player.canPlayPrevious)

        player.previousTrack()
        #expect(player.current?.id == "a")
        player.previousTab()
        #expect(player.current?.id == "a")
    }

    @Test func closingThePlayingTabPlaysItsSuccessorAndTheLastClosesThePlayer() async throws {
        defer { player.close() }
        player.play(video("a"))
        for id in ["b", "c"] { player.openInBackgroundTab(video(id)) }
        player.closeTab(id: "c")
        #expect(player.current?.id == "a")
        #expect(tabs.tabs.map(\.id) == ["a", "b"])

        player.closeTab(id: "a")
        #expect(tabs.activeID == "b")
        #expect(player.current?.id == "b")
        #expect(player.presentation == .expanded)

        player.closeTab(id: "b")
        #expect(tabs.isEmpty)
        #expect(player.current == nil)
        #expect(player.presentation == .hidden)
    }

    @Test func theMusicQueueIgnoresTabsAndAVideoAfterMusicOpensANewTab() async throws {
        defer { player.close() }
        player.play(video("a"))
        player.openInBackgroundTab(video("b"))
        let tracks = [
            Core.MusicTrack(id: "t1", title: "One", artist: "Artist"),
            Core.MusicTrack(id: "t2", title: "Two", artist: "Artist")
        ]
        player.playMusic(tracks[0], queue: tracks, startExpanded: true)
        #expect(player.mode == .music)
        #expect(player.canPlayNext)
        #expect(!player.canPlayPrevious)
        player.nextTrack()
        #expect(player.currentTrack?.id == "t2")
        #expect(player.queue.map(\.id) == ["t1", "t2"])
        #expect(tabs.tabs.map(\.id) == ["a", "b"])
        #expect(tabs.activeID == "a")

        player.play(video("x"))
        #expect(player.mode == .video)
        #expect(player.queue.isEmpty)
        #expect(tabs.tabs.map(\.id) == ["a", "x", "b"])
        #expect(tabs.activeID == "x")
    }

    @Test func aRestoredTabStaysNativeWhilePausedPastTheStartupTimeout() async throws {
        let file = try #require(Bundle.module.url(forResource: "subtitles", withExtension: "mp4", subdirectory: "Fixtures"))
        let restoredTabs = VideoTabs()
        let restored = PlayerController(
            resolver: FixedResolver(url: file),
            web: web,
            videoTabs: restoredTabs,
            startupTimeout: .milliseconds(300)
        )
        defer { restored.close() }
        restored.openInBackgroundTab(video("a"))
        restored.restoreTab(id: "a")

        let end = ContinuousClock.now.advanced(by: .seconds(5))
        while restored.isLoading, ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(20)) }
        try #require(!restored.isLoading)
        try await Task.sleep(for: .milliseconds(600))
        #expect(!restored.usingFallback)
        #expect(web.loads.isEmpty)
        #expect(restored.playbackError == nil)
    }

    @Test func aPlayerWithoutTabsKeepsSingleVideoBehaviour() async throws {
        let plain = PlayerController(resolver: FailingResolver(), web: web)
        defer { plain.close() }
        plain.play(video("a"))
        plain.openInBackgroundTab(video("b"))
        plain.selectTab(id: "b")
        #expect(plain.videoTabs == nil)
        #expect(plain.current?.id == "a")
        #expect(!plain.canPlayNext)
        plain.openInTab(video("c"))
        #expect(plain.current?.id == "c")
    }
}
