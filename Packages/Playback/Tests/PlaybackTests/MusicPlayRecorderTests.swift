import Core
import Testing
@testable import Playback

@MainActor
struct MusicPlayRecorderTests {
    private let tracks = ["M7lc1UVf-VE", "dQw4w9WgXcQ"].map { MusicTrack(id: $0, title: $0) }

    @Test func countsEachTrackOnceEvenAfterAPause() {
        let player = MockPlayerController()
        let library = InMemoryMusicLibraryStore()
        let recorder = MusicPlayRecorder(player: player, library: library)

        player.playMusic(tracks[0], queue: tracks, startExpanded: false)
        recorder.record()
        library.removeFromMusicHistory(videoIDs: [tracks[0].id])
        player.togglePlay()
        recorder.record()
        player.togglePlay()
        recorder.record()
        #expect(library.musicHistory().isEmpty)

        player.playQueueIndex(1)
        recorder.record()
        #expect(library.musicHistory().map(\.id) == [tracks[1].id])
    }

    @Test func noticesPlaybackByItselfAndIgnoresVideos() async throws {
        let player = MockPlayerController()
        let library = InMemoryMusicLibraryStore()
        let recorder = MusicPlayRecorder(player: player, library: library)

        player.play(VideoSummary(id: "9bZkp7q19f0", title: "Video"))
        for _ in 0..<20 { await Task.yield() }
        #expect(library.musicHistory().isEmpty)

        player.playMusic(tracks[0], queue: tracks, startExpanded: false)
        for _ in 0..<200 where library.musicHistory().isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        #expect(library.musicHistory().map(\.id) == [tracks[0].id])
        withExtendedLifetime(recorder) {}
    }
}
