import AVFoundation
import Core
import Foundation
import Testing
@testable import Playback

private struct Resolver: StreamResolver {
    let fetch: @Sendable (String, Int) async throws -> URL

    func resolve(videoID: String, maxHeight: Int) async throws -> URL {
        try await fetch(videoID, maxHeight)
    }

    static let unavailable = Self { _, _ in throw URLError(.resourceUnavailable) }
}

@MainActor
private final class Web: WebPlaybackEngine {
    var onEvent: (@MainActor (WebPlaybackEvent) -> Void)?
    var loads: [String] = []
    var start: TimeInterval?
    var playing: Bool?
    var seekTime: TimeInterval?
    var speed: PlaybackSpeed?
    var subtitlesEnabled: Bool?
    var selectedAudioTrackID: String?
    var stops = 0
    var scrubBegins = 0
    var scrubPreviews: [TimeInterval] = []
    var scrubEnds: [TimeInterval?] = []

    func load(videoID: String, startAt: TimeInterval, autoplay: Bool) {
        loads.append(videoID)
        start = startAt
        playing = autoplay
    }

    func setPlaying(_ isPlaying: Bool) { playing = isPlaying }
    func seek(to seconds: TimeInterval) { seekTime = seconds }
    func beginScrubPreview() { scrubBegins += 1 }
    func updateScrubPreview(to seconds: TimeInterval) { scrubPreviews.append(seconds) }
    func endScrubPreview(commitTo seconds: TimeInterval?) { scrubEnds.append(seconds) }
    func setSpeed(_ speed: PlaybackSpeed) { self.speed = speed }
    func setSubtitlesEnabled(_ enabled: Bool) { subtitlesEnabled = enabled }
    func selectAudioTrack(id: String) { selectedAudioTrackID = id }
    func stop() { stops += 1 }
}

@MainActor
@Suite(.serialized)
struct PlayerControllerTests {
    private func wait(upTo seconds: Int = 2, until condition: () -> Bool) async throws {
        let end = ContinuousClock.now.advanced(by: .seconds(seconds))
        while !condition(), ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(20)) }
        try #require(condition())
    }

    @Test func frenchOriginalReplacesAutomaticDubOnceAndRespectsManualChanges() {
        let web = Web()
        let player = PlayerController(resolver: Resolver.unavailable, web: web, forceWeb: { true })
        defer { player.close() }
        let dub = AudioTrackOption(id: "yt:en-US.10", title: "English (US)")
        let original = AudioTrackOption(id: "yt:fr-FR.4", title: "Français (France)")
        let tracks = [dub, original]
        player.play(VideoSummary(id: "first"))
        web.onEvent?(.audioTracks([dub], selectedID: dub.id))
        web.onEvent?(.audioTracks(tracks, selectedID: dub.id))
        #expect(web.selectedAudioTrackID == original.id)
        #expect(player.selectedAudioTrackID == dub.id)
        web.onEvent?(.audioTracks(tracks, selectedID: original.id))
        player.selectAudioTrack(id: dub.id)
        web.onEvent?(.audioTracks(tracks, selectedID: dub.id))
        #expect(web.selectedAudioTrackID == dub.id)

        player.play(VideoSummary(id: "second"))
        web.onEvent?(.audioTracks(tracks, selectedID: dub.id))
        #expect(web.selectedAudioTrackID == original.id)
    }

    @Test func resolverFailureOpensWebWithResumeAndReportsPlayback() async throws {
        let web = Web()
        var saves: [String: TimeInterval] = [:]
        let player = PlayerController(resolver: Resolver.unavailable, web: web, loadPosition: { _ in 14 }, savePosition: { saves[$1] = $0 })
        player.play(VideoSummary(id: "first", duration: 90))
        try await wait { player.usingFallback }
        #expect(player.presentation == .expanded)
        #expect(web.loads == ["first"])
        #expect(web.start == 14)
        #expect(web.playing == true)
        player.setSpeed(.double)
        #expect(web.speed == .double)
        let french = AudioTrackOption(id: "fr", title: "French")
        web.onEvent?(.audioTracks([french], selectedID: nil))
        #expect(player.audioTracks == [french])
        player.selectAudioTrack(id: "fr")
        #expect(web.selectedAudioTrackID == "fr")
        web.onEvent?(.audioTracks([french], selectedID: "fr"))
        #expect(player.selectedAudioTrackID == "fr")
        web.onEvent?(.status(position: 17, duration: 90, isPlaying: true))
        #expect(player.isPlaying)
        #expect(!player.isLoading)
        player.togglePlay()
        #expect(web.playing == false)
        #expect(saves["first"] == 17)
        player.seek(to: 127)
        #expect(web.seekTime == 90)
        web.onEvent?(.ended)
        #expect(saves["first"] == 0)
        player.togglePlay()
        #expect(web.seekTime == 0)
        player.close()
        #expect(web.stops == 1)
        #expect(player.presentation == .hidden)
        #expect(player.current == nil)
    }

    @Test func sponsorBlockSkipsDuringWebPlaybackAndAfterSeekingBack() async throws {
        @MainActor final class Settings { var enabled = true }
        let settings = Settings()
        let client = SponsorBlockClient.fixture(#"[{"videoID":"first","segments":[{"category":"sponsor","actionType":"skip","segment":[10,25]}]}]"#)
        let web = Web()
        let player = PlayerController(resolver: Resolver.unavailable, web: web, forceWeb: { true },
                                      sponsorBlock: client, isSponsorBlockEnabled: { settings.enabled })
        defer { player.close() }
        player.play(VideoSummary(id: "first"))
        player.setSpeed(.double)
        web.onEvent?(.status(position: 12, duration: 30, isPlaying: true))
        try await wait { web.seekTime == 25 }
        web.seekTime = nil
        web.onEvent?(.status(position: 12.5, duration: 30, isPlaying: true))
        #expect(player.position == 25)
        #expect(web.seekTime == nil)
        web.onEvent?(.status(position: 25, duration: 30, isPlaying: true))
        player.togglePlay()
        player.seek(to: 15)
        web.onEvent?(.status(position: 15, duration: 30, isPlaying: false))
        #expect(web.seekTime == 15)
        player.togglePlay()
        web.onEvent?(.status(position: 15, duration: 30, isPlaying: true))
        #expect(web.seekTime == 25)
        #expect(web.speed == .double)
        settings.enabled = false
        player.seek(to: 15)
        web.onEvent?(.status(position: 15, duration: 30, isPlaying: true))
        #expect(web.seekTime == 15)
    }

    @Test func disablingSponsorBlockBeforeOpeningTheVideoAvoidsTheLookup() async throws {
        let client = SponsorBlockClient { _ in
            Issue.record("The client queried SponsorBlock while the setting was disabled.")
            throw URLError(.cancelled)
        }
        let player = PlayerController(resolver: Resolver.unavailable, web: Web(), sponsorBlock: client,
                                      isSponsorBlockEnabled: { false })
        defer { player.close() }
        player.play(VideoSummary(id: "first"))
        try await wait { player.usingFallback }
    }

    @Test func sponsorBlockSkipsOnTheNativePlayerAtTheSelectedSpeed() async throws {
        let asset = try #require(Bundle.module.url(forResource: "silence", withExtension: "m4a", subdirectory: "Fixtures"))
        let client = SponsorBlockClient.fixture("""
        [{"videoID":"local","segments":[
          {"category":"intro","actionType":"skip","segment":[0,9]},
          {"category":"outro","actionType":"skip","segment":[11,14]}
        ]}]
        """)
        var saved: TimeInterval?
        let player = PlayerController(resolver: Resolver { _, _ in asset }, sponsorBlock: client,
                                      savePosition: { seconds, _ in saved = seconds })
        defer { player.close() }
        player.setSpeed(.double)
        player.play(VideoSummary(id: "local"))
        let native = try #require(player.playerLayer.player)
        try await wait(upTo: 3) { native.currentTime().seconds >= 9 && native.rate == 2 }
        #expect(!player.usingFallback)
        player.seek(to: 11.5)
        try await wait { !player.isPlaying && saved == 0 }
    }

    @Test func changingVideosCancelsSponsorBlockAndNetworkFailureLeavesPlaybackAvailable() async throws {
        @MainActor final class Server {
            var pending: CheckedContinuation<Void, Never>?
            var cancelled = false

            func fetch(_ url: URL) async throws -> (Data, URLResponse) {
                guard url.lastPathComponent == "a793" else { throw URLError(.notConnectedToInternet) }
                await withCheckedContinuation { pending = $0 }
                cancelled = Task.isCancelled
                let body = #"[{"videoID":"first","segments":[{"category":"sponsor","actionType":"skip","segment":[0,50]}]}]"#
                let response = try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
                return (Data(body.utf8), response)
            }
        }
        let server = Server()
        let web = Web()
        let player = PlayerController(resolver: Resolver.unavailable, web: web, forceWeb: { true },
                                      sponsorBlock: SponsorBlockClient { try await server.fetch($0) })
        defer { player.close() }
        player.play(VideoSummary(id: "first"))
        try await wait { server.pending != nil }
        player.play(VideoSummary(id: "second"))
        server.pending?.resume()
        try await wait { server.cancelled }
        web.onEvent?(.status(position: 2, duration: 60, isPlaying: true))
        #expect(web.seekTime == nil)
        #expect(player.isPlaying && player.playbackError == nil)
    }

    @Test func subtitlesPreferenceIsSavedAndAppliedToTheFallbackForEachVideo() {
        let web = Web()
        var preferences: [Bool] = []
        let player = PlayerController(resolver: Resolver.unavailable, web: web, forceWeb: { true },
                                      subtitlesEnabled: false, saveSubtitlesPreference: { preferences.append($0) })
        player.play(VideoSummary(id: "first"))
        #expect(web.subtitlesEnabled == false)
        player.setSubtitlesEnabled(true)
        #expect(web.subtitlesEnabled == true)
        player.setSubtitlesEnabled(false)
        player.close()
        player.play(VideoSummary(id: "second"))
        #expect(web.subtitlesEnabled == false)
        #expect(preferences == [true, false])
        player.close()
    }

    @Test func disablingSubtitlesClearsTheNativeTextTrack() async throws {
        let asset = try #require(Bundle.module.url(forResource: "subtitles", withExtension: "mp4", subdirectory: "Fixtures"))
        let player = PlayerController(resolver: Resolver { _, _ in asset })
        defer { player.close() }
        player.play(VideoSummary(id: "subtitled"))
        let native = try #require(player.playerLayer.player)
        try await wait(upTo: 5) { native.currentItem?.status == .readyToPlay }
        let item = try #require(native.currentItem)
        let legible = try await item.asset.loadMediaSelectionGroup(for: .legible)
        let group = try #require(legible)
        let option = try #require(group.options.first)
        item.select(option, in: group)
        try await wait { item.currentMediaSelection.selectedMediaOption(in: group) != nil }
        player.setSubtitlesEnabled(false)
        try await wait { item.currentMediaSelection.selectedMediaOption(in: group) == nil }
    }

    @Test func forcingWebReadsSettingOnEachPlayAndIgnoresOldEvents() async throws {
        let web = Web()
        @MainActor final class Settings { var forced = true }
        let settings = Settings()
        let resolver = Resolver { id, height in
            #expect(id == "second" && height == 480)
            throw URLError(.resourceUnavailable)
        }
        let player = PlayerController(resolver: resolver, web: web, maxHeight: { 480 }, forceWeb: { settings.forced })
        player.play(VideoSummary(id: "first"))
        #expect(web.loads == ["first"])
        let old = web.onEvent
        settings.forced = false
        player.play(VideoSummary(id: "second"))
        try await wait { web.loads.count == 2 }
        old?(.failed("Previous playback"))
        #expect(player.playbackError == nil)
        web.onEvent?(.failed("Video unavailable"))
        #expect(player.playbackError == "Video unavailable")
        #expect(!player.isLoading)
        player.close()
    }

    @Test func stalledResolverFallsBackWithinStartupBudget() async throws {
        let web = Web()
        let player = PlayerController(resolver: Resolver { _, _ in
            try await Task.sleep(for: .seconds(60))
            throw URLError(.timedOut)
        }, web: web)
        let start = ContinuousClock.now
        player.play(VideoSummary(id: "slow"))
        try await wait(upTo: 10) { web.loads == ["slow"] }
        #expect(start.duration(to: .now) >= .seconds(8))
        player.close()
    }

    @Test func localMediaResumesPersistsAndKeepsItsPlayerAcrossPresentation() async throws {
        let asset = try #require(Bundle.module.url(forResource: "silence", withExtension: "m4a", subdirectory: "Fixtures"))
        var saved: TimeInterval?
        let player = PlayerController(resolver: Resolver { _, _ in asset }, loadPosition: { _ in 3 }, savePosition: { seconds, _ in saved = seconds })
        defer { player.close() }
        let native = try #require(player.playerLayer.player)
        player.play(VideoSummary(id: "local"))
        try await wait(upTo: 5) { player.isPlaying && player.position >= 3 }
        #expect(!player.usingFallback)
        #expect(abs(player.duration - 14) < 0.2)
        player.setSpeed(.double)
        try await wait { native.rate == 2 }
        player.togglePlay()
        #expect(native.rate == 0)
        player.togglePlay()
        try await wait { native.rate == 2 }
        player.setSpeed(.normal)
        player.presentation = .minimized
        #expect(native === player.playerLayer.player)
        try await wait(upTo: 7) { (saved ?? 0) > 6 }
        player.isPictureInPictureActive = true
        player.setBackgrounded(true)
        #expect(native === player.playerLayer.player)
        player.isPictureInPictureActive = false
        #expect(player.playerLayer.player == nil)
        player.setBackgrounded(false)
        #expect(native === player.playerLayer.player)
        player.play(VideoSummary(id: "other"))
        #expect(native === player.playerLayer.player)
        player.close()
        #expect(native.currentItem == nil)
    }

    @Test func unplayableNativeItemSwitchesToWeb() async throws {
        let web = Web()
        let player = PlayerController(resolver: Resolver { _, _ in
            Bundle.module.bundleURL.appendingPathComponent("missing-item.mp4")
        }, web: web)
        defer { player.close() }
        player.play(VideoSummary(id: "broken-stream"))
        try await wait { web.loads == ["broken-stream"] }
        #expect(player.usingFallback)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["TITUBE_PLAYBACK_VIDEO_ID"] != nil))
    func liveNativeStartup() async throws {
        let id = try #require(ProcessInfo.processInfo.environment["TITUBE_PLAYBACK_VIDEO_ID"])
        let player = PlayerController(resolver: YouTubeKitResolver())
        defer { player.close() }
        let start = ContinuousClock.now
        player.play(VideoSummary(id: id))
        try await wait(upTo: 10) { player.isPlaying || player.usingFallback }
        try #require(player.isPlaying, "The video did not start with AVPlayer within eight seconds.")
        let elapsed = start.duration(to: .now)
        print("Native startup for \(id) in \(elapsed)")
        #expect(elapsed < .seconds(3))
    }

    @Test func closeCancelsPendingResolution() async throws {
        let web = Web()
        let player = PlayerController(resolver: Resolver { _, _ in
            try? await Task.sleep(for: .milliseconds(40))
            throw URLError(.cancelled)
        }, web: web)
        player.play(VideoSummary(id: "dismissed"))
        player.close()
        try await Task.sleep(for: .milliseconds(70))
        #expect(web.loads.isEmpty)
        #expect(player.current == nil)
    }

    @Test func unexpectedWebPauseShowsBufferingAutoResumesAndAllowsSeek() async throws {
        let web = Web()
        let player = PlayerController(
            resolver: Resolver.unavailable,
            web: web,
            forceWeb: { true },
            autoResumeDelay: .milliseconds(50)
        )
        defer { player.close() }

        player.play(VideoSummary(id: "mid-pause", duration: 180))
        web.onEvent?(.status(position: 20, duration: 180, isPlaying: true, isBuffering: false))
        #expect(player.isPlaying)
        #expect(!player.isBuffering)

        // Simulate an unexpected mid-playback interruption leaving the video paused while user still wants playback
        web.playing = nil
        web.onEvent?(.status(position: 20, duration: 180, isPlaying: false, isBuffering: true))
        #expect(!player.isPlaying)
        #expect(player.isBuffering)

        // Seeking during buffering must still work and keep playback intent
        player.seek(to: 45)
        #expect(web.seekTime == 45)
        #expect(web.playing == true)

        // Another unexpected pause must trigger automatic play recovery
        web.playing = nil
        web.onEvent?(.status(position: 45, duration: 180, isPlaying: false, isBuffering: false))
        #expect(player.isBuffering)
        try await wait(upTo: 1) { web.playing == true }

        // Once playback resumes, buffering clears
        web.onEvent?(.status(position: 46, duration: 180, isPlaying: true, isBuffering: false))
        #expect(player.isPlaying)
        #expect(!player.isBuffering)

        // Explicit user pause must NOT trigger buffering or auto-resume
        player.togglePlay()
        #expect(web.playing == false)
        web.playing = nil
        web.onEvent?(.status(position: 46, duration: 180, isPlaying: false, isBuffering: false))
        try await Task.sleep(for: .milliseconds(100))
        #expect(!player.isBuffering)
        #expect(web.playing == nil)
    }

    @Test func webScrubPreviewForwardsFramesCommitsAndCancelsCleanly() async throws {
        let web = Web()
        let player = PlayerController(resolver: Resolver.unavailable, web: web, forceWeb: { true })
        defer { player.close() }

        player.play(VideoSummary(id: "scrub-web", duration: 120))
        web.onEvent?(.status(position: 20, duration: 120, isPlaying: true, isBuffering: false))
        #expect(player.isPlaying)

        player.beginScrubPreview()
        #expect(web.scrubBegins == 1)
        player.updateScrubPreview(to: 35)
        #expect(web.scrubPreviews == [35])
        // Intermediate status events during scrub must not clobber playback state
        web.onEvent?(.status(position: 20, duration: 120, isPlaying: false, isBuffering: true))
        #expect(player.isPlaying)
        #expect(!player.isBuffering)

        player.endScrubPreview(commitTo: 48)
        #expect(web.scrubEnds.count == 1)
        #expect(web.scrubEnds.first == 48)
        #expect(player.position == 48)

        // Cancelling a scrub preview leaves saved position intact
        player.beginScrubPreview()
        player.updateScrubPreview(to: 90)
        player.endScrubPreview(commitTo: nil)
        #expect(web.scrubEnds.count == 2)
        #expect(web.scrubEnds.last == .some(nil))
        #expect(player.position == 48)
    }

    @Test func nativeScrubPreviewUpdatesFrameAndRestoresPlaybackOnCommitAndCancel() async throws {
        let asset = try #require(Bundle.module.url(forResource: "silence", withExtension: "m4a", subdirectory: "Fixtures"))
        let player = PlayerController(resolver: Resolver { _, _ in asset })
        defer { player.close() }

        let native = try #require(player.playerLayer.player)
        player.play(VideoSummary(id: "scrub-native"))
        try await wait(upTo: 5) { player.isPlaying && player.duration > 10 }

        // Scrub forward and commit
        player.beginScrubPreview()
        #expect(native.rate == 0)
        #expect(player.isPlaying)
        #expect(!player.isBuffering)
        player.updateScrubPreview(to: 7)
        try await wait(upTo: 3) { native.currentTime().seconds >= 6 }
        player.endScrubPreview(commitTo: 8)
        try await wait(upTo: 3) { player.isPlaying && native.currentTime().seconds >= 7.5 }

        // Scrub and cancel returns to origin and resumes
        let origin = player.position
        player.beginScrubPreview()
        player.updateScrubPreview(to: 2)
        try await wait(upTo: 3) { native.currentTime().seconds <= 3.5 }
        player.endScrubPreview(commitTo: nil)
        try await wait(upTo: 3) { player.isPlaying && abs(native.currentTime().seconds - origin) < 1.5 }
    }
}
