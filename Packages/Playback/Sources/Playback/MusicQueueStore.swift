import Core
import Foundation

/// The music queue as it was last played, kept so it can be brought back at the next launch.
struct SavedMusicQueue: Codable, Equatable, Sendable {
    var tracks: [MusicTrack]
    var originalTracks: [MusicTrack]
    var index: Int
    var isShuffled: Bool
    var repeatMode: RepeatMode
    var isDownloaded: Bool
}

/// Remembers the music queue across launches. The position within the track is saved with every other position.
@MainActor
public final class MusicQueueStore {
    private let file: URL
    private var saved: SavedMusicQueue?

    public init(file: URL = URL.applicationSupportDirectory.appending(path: "MusicQueue.json")) {
        self.file = file
    }

    func load() -> SavedMusicQueue? {
        guard let data = try? Data(contentsOf: file),
              let queue = try? JSONDecoder().decode(SavedMusicQueue.self, from: data),
              queue.tracks.indices.contains(queue.index) else { return nil }
        saved = queue
        return queue
    }

    func save(_ queue: SavedMusicQueue) {
        guard queue != saved, let data = try? JSONEncoder().encode(queue) else { return }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
            saved = queue
        } catch {
            // Losing the queue only costs the resume; playback goes on.
        }
    }

    func clear() {
        saved = nil
        try? FileManager.default.removeItem(at: file)
    }
}
