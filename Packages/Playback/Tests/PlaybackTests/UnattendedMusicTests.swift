import Core
import Foundation
import MediaPlayer
import Testing
@testable import Playback

/// Resolves every track to the same file, except the ones marked as failing.
private actor PartialResolver: StreamResolver {
    let file: URL
    private var failing: Set<String>
    private(set) var calls: [String] = []

    init(file: URL, failing: Set<String> = []) {
        self.file = file
        self.failing = failing
    }

    func repair() { failing = [] }

    func resolve(videoID: String, maxHeight: Int) async throws -> URL { try await resolveAudioOnly(videoID: videoID) }

    func resolveAudioOnly(videoID: String) async throws -> URL {
        calls.append(videoID)
        if failing.contains(videoID) { throw URLError(.resourceUnavailable) }
        return file
    }
}

/// A web player that loads and then never reports anything, as when the page cannot start in the background.
@MainActor
private final class SilentWeb: WebPlaybackEngine {
    var onEvent: (@MainActor (WebPlaybackEvent) -> Void)?
    private(set) var loads: [String] = []
    func load(videoID: String, startAt: TimeInterval, autoplay: Bool) { loads.append(videoID) }
    func setPlaying(_ isPlaying: Bool) {}
    func seek(to seconds: TimeInterval) {}
    func setSpeed(_ speed: PlaybackSpeed) {}
    func setSubtitlesEnabled(_ enabled: Bool) {}
    func selectAudioTrack(id: String) {}
    func stop() {}
}

/// Music playing with nobody looking at the app: in the car, or with the device locked.
@MainActor
@Suite(.serialized)
struct UnattendedMusicTests {
    private let tracks = ["M7lc1UVf-VE", "9bZkp7q19f0", "dQw4w9WgXcQ", "mXFx10RFOjk"].map {
        Core.MusicTrack(id: $0, title: $0, artist: "Test", duration: 14)
    }

    private func audio() throws -> URL {
        try #require(Bundle.module.url(forResource: "silence", withExtension: "m4a", subdirectory: "Fixtures"))
    }

    private func temporaryFile() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "queue-\(UUID()).json")
    }

    private func wait(upTo seconds: Double = 6, until condition: @MainActor () async -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(seconds))
        while !(await condition()), .now < deadline { try await Task.sleep(for: .milliseconds(25)) }
        #expect(await condition())
    }

    @Test func nextStaysAvailableOnTheLastTrackWhileTheRadioCanCarryOn() async throws {
        let radio = tracks[1]
        let player = PlayerController(resolver: PartialResolver(file: try audio()), fetchRadioQueue: { _ in [radio] })
        defer { player.close() }
        player.playMusic(tracks[0], queue: [tracks[0]])
        let next = MPRemoteCommandCenter.shared().nextTrackCommand
        #expect(player.canPlayNext && next.isEnabled)
        player.autoRadioEnabled = false
        #expect(!player.canPlayNext && !next.isEnabled)
        player.autoRadioEnabled = true
        player.nextTrack()
        try await wait { player.currentTrack?.id == radio.id }
    }

    @Test func aStreamEndsAtItsStatedDuration() async throws {
        // The file is longer than what the URL states, like a stream whose length the player over-reports.
        let stream = try audio().appending(queryItems: [URLQueryItem(name: "dur", value: "2.5")])
        let unknownLength = tracks.prefix(2).map { Core.MusicTrack(id: $0.id, title: $0.title, artist: $0.artist) }
        let player = PlayerController(resolver: PartialResolver(file: stream))
        defer { player.close() }
        player.playMusic(unknownLength[0], queue: unknownLength)
        try await wait { player.isPlaying }
        #expect(player.duration == 2.5)
        try await wait { player.currentTrack?.id == unknownLength[1].id }
    }

    @Test(arguments: [
        ("https://example.com/videoplayback?itag=140&dur=174.474&clen=100", 174.474),
        ("https://example.com/videoplayback?itag=140", nil),
        ("https://example.com/videoplayback?dur=0.000", nil),
        ("https://example.com/videoplayback?dur=abc", nil),
        ("https://example.com/videoplayback?dur=inf", nil)
    ] as [(String, TimeInterval?)])
    func readsTheDurationStatedInAStreamURL(url: String, expected: TimeInterval?) throws {
        #expect(StreamDuration.stated(in: try #require(URL(string: url))) == expected)
    }

    @Test func theSystemShuffleButtonTurnsShuffleOnAndOff() {
        func request(_ type: MPShuffleType, _ shuffled: Bool) -> Bool {
            SystemPlaybackSession.isShuffled(requesting: type, whileShuffled: shuffled)
        }
        #expect(request(.items, false) && request(.items, true))
        #expect(!request(.off, true) && !request(.off, false))
        // What CarPlay sends for a tap while items are shuffled.
        #expect(!request(.collections, true))
        #expect(request(.collections, false))
    }

    @Test func aTrackThatCannotPlayIsSkipped() async throws {
        let player = PlayerController(resolver: PartialResolver(file: try audio(), failing: [tracks[0].id]))
        defer { player.close() }
        player.playMusic(tracks[0], queue: tracks)
        try await wait { player.isPlaying }
        #expect(player.currentTrack?.id == tracks[1].id)
        #expect(player.playbackError == nil)
    }

    @Test func aWebPlayerThatNeverStartsDoesNotHoldTheQueue() async throws {
        let web = SilentWeb()
        let player = PlayerController(
            resolver: PartialResolver(file: try audio(), failing: [tracks[0].id]), web: web,
            webStartupTimeout: .milliseconds(150)
        )
        defer { player.close() }
        player.playMusic(tracks[0], queue: tracks)
        try await wait { player.isPlaying }
        #expect(web.loads == [tracks[0].id])
        #expect(player.currentTrack?.id == tracks[1].id)
    }

    @Test func repeatedFailuresComeBackToTheFirstTrackAndPlayTriesAgain() async throws {
        let resolver = PartialResolver(file: try audio(), failing: Set(tracks.map(\.id)))
        let player = PlayerController(resolver: resolver)
        defer { player.close() }
        player.playMusic(tracks[0], queue: tracks)
        try await wait { await resolver.calls.count == 3 && player.currentTrack?.id == tracks[0].id }
        #expect(await resolver.calls == tracks.prefix(3).map(\.id))
        #expect(!player.isPlaying && !player.isLoading)

        await resolver.repair()
        player.setPlaying(true)
        try await wait { player.isPlaying }
        #expect(player.currentTrack?.id == tracks[0].id)
    }

    @Test func theQueueComesBackPausedAndLoadsOnlyWhenPlayed() async throws {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(at: file) }
        let first = PlayerController(resolver: PartialResolver(file: try audio()), queueStore: MusicQueueStore(file: file))
        first.playMusic(tracks[0], queue: tracks)
        first.playQueueIndex(2)
        first.cycleRepeatMode()
        first.pause()

        let resolver = PartialResolver(file: try audio())
        let player = PlayerController(resolver: resolver, loadPosition: { _ in 5 }, queueStore: MusicQueueStore(file: file))
        defer { player.close() }
        player.restoreSavedQueue()
        #expect(player.mode == .music && player.presentation == .minimized)
        #expect(player.queue == tracks)
        #expect(player.currentTrack?.id == tracks[2].id)
        #expect(player.repeatMode == .all)
        #expect(player.position == 5)
        #expect(!player.isPlaying && !player.isLoading)
        #expect(await resolver.calls.isEmpty)

        player.togglePlay()
        try await wait { player.isPlaying }
        #expect(player.position >= 5)
        #expect(await resolver.calls == [tracks[2].id])
    }

    @Test func aDownloadedQueueComesBackWithoutTheFilesRemovedSince() async throws {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(at: file) }
        let local = try audio()
        let first = PlayerController(resolver: PartialResolver(file: local), offlineURL: { _ in local },
                                     queueStore: MusicQueueStore(file: file))
        first.playDownloadedMusic(tracks, shuffled: false)
        first.playQueueIndex(2)

        let removed = tracks[0].id
        let player = PlayerController(resolver: PartialResolver(file: local), offlineURL: { $0 == removed ? nil : local },
                                      queueStore: MusicQueueStore(file: file))
        defer { player.close() }
        player.restoreSavedQueue()
        #expect(player.downloadedQueue)
        #expect(player.queue.map(\.id) == tracks.dropFirst().map(\.id))
        #expect(player.currentTrack?.id == tracks[2].id)
    }

    @Test func closingThePlayerOrStartingAVideoForgetsTheQueue() throws {
        let file = temporaryFile()
        let player = PlayerController(resolver: PartialResolver(file: try audio()), queueStore: MusicQueueStore(file: file))
        player.playMusic(tracks[0], queue: tracks)
        #expect(FileManager.default.fileExists(atPath: file.path))
        player.play(tracks[1].videoSummary)
        #expect(!FileManager.default.fileExists(atPath: file.path))
        player.playMusic(tracks[0], queue: tracks)
        player.close()
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func systemControlsFollowShuffleAndRepeat() throws {
        let player = PlayerController(resolver: PartialResolver(file: try audio()))
        defer { player.close() }
        let center = MPRemoteCommandCenter.shared()
        player.playMusic(tracks[0], queue: tracks)
        #expect(center.changeShuffleModeCommand.isEnabled && center.changeRepeatModeCommand.isEnabled)
        #expect(center.changeShuffleModeCommand.currentShuffleType == .off)
        #expect(center.previousTrackCommand.isEnabled)
        player.toggleShuffle()
        player.setRepeatMode(.one)
        #expect(center.changeShuffleModeCommand.currentShuffleType == .items)
        #expect(center.changeRepeatModeCommand.currentRepeatType == .one)
        player.play(tracks[1].videoSummary)
        #expect(!center.changeShuffleModeCommand.isEnabled && !center.changeRepeatModeCommand.isEnabled)
    }
}
