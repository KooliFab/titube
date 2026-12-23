import Core
import Foundation
import Observation

/// Adds each track to the music history once it starts playing, whichever screen started it: the phone, the car or
/// the queue moving on by itself. Resuming after a pause does not count the track again.
@MainActor
public final class MusicPlayRecorder {
    private let player: any PlayerControlling
    private let library: any MusicLibraryStore
    private var countedID: String?

    public init(player: any PlayerControlling, library: any MusicLibraryStore) {
        self.player = player
        self.library = library
        observe()
        record()
    }

    func record() {
        let current = player.current
        if current?.id != countedID { countedID = nil }
        guard player.mode == .music, player.isPlaying, let current, countedID == nil else { return }
        countedID = current.id
        library.recordMusicPlay(player.currentTrack ?? MusicTrack(video: current))
    }

    private func observe() {
        withObservationTracking {
            _ = player.current
            _ = player.isPlaying
            _ = player.mode
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.observe()
                self?.record()
            }
        }
    }
}
