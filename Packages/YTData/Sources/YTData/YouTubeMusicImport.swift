import Core
import Foundation
import Observation

/// Copies the connected YouTube channel's playlists and liked music into the local music library.
@MainActor
@Observable
public final class YouTubeMusicImport {
    public enum State: Equatable {
        case idle
        case loading
        case ready
        case importing(completed: Int, total: Int)
        case finished(MusicLibraryImportResult)
        case failed(String)
    }

    public private(set) var state: State = .idle
    public private(set) var playlists: [YouTubeAccountPlaylist] = []

    private let sync: YouTubeSubscriptionSync
    private let library: any MusicLibraryStore
    private let client: any YouTubeMusicLibraryFetching

    public init(
        sync: YouTubeSubscriptionSync,
        library: any MusicLibraryStore,
        client: any YouTubeMusicLibraryFetching = YouTubeMusicLibraryClient()
    ) {
        self.sync = sync
        self.library = library
        self.client = client
    }

    public var isAvailable: Bool { sync.isConnected && !sync.requiresSignIn }

    public var isBusy: Bool {
        switch state {
        case .loading, .importing: true
        default: false
        }
    }

    /// Links each imported playlist to its YouTube playlist, so importing again fills it instead of copying it.
    static func sourceID(playlistID: String) -> String { "youtube:\(playlistID)" }

    public func loadPlaylists() async {
        guard !isBusy else { return }
        state = .loading
        do {
            playlists = try await client.playlists(accessToken: sync.accessToken())
            state = .ready
        } catch {
            report(error, fallback: .idle)
        }
    }

    public func importSelection(playlistIDs: Set<String>, includeLiked: Bool) async {
        let chosen = playlists.filter { playlistIDs.contains($0.id) }
        let total = chosen.count + (includeLiked ? 1 : 0)
        guard total > 0, !isBusy else { return }
        var completed = 0
        state = .importing(completed: completed, total: total)
        do {
            var liked: [MusicTrack] = []
            if includeLiked {
                liked = try await client.likedMusic(accessToken: sync.accessToken())
                completed += 1
                state = .importing(completed: completed, total: total)
            }
            var imported: [ImportedMusicPlaylist] = []
            for playlist in chosen {
                let tracks = try await client.tracks(accessToken: sync.accessToken(), playlistID: playlist.id)
                imported.append(ImportedMusicPlaylist(
                    sourceID: Self.sourceID(playlistID: playlist.id), title: playlist.title, tracks: tracks
                ))
                completed += 1
                state = .importing(completed: completed, total: total)
            }
            try Task.checkCancellation()
            state = .finished(library.importMusicLibrary(likedTracks: liked, playlists: imported))
        } catch {
            report(error, fallback: .ready)
        }
    }

    /// Leaves a finished or failed import so the playlist choice shows again.
    public func reset() {
        guard !isBusy else { return }
        state = playlists.isEmpty ? .idle : .ready
    }

    private func report(_ error: any Error, fallback: State) {
        if error is CancellationError || Task.isCancelled {
            state = fallback
            return
        }
        let message = switch error as? CatalogError {
        case .httpStatus(401)?:
            String(localized: "Reconnect your YouTube channel, then try again.")
        case .serviceDisabled?:
            String(localized: "YouTube Data API v3 is disabled in TiTube's Google Cloud project. Enable it, then sync again.")
        case .httpStatus(403)?:
            String(localized: "YouTube refused the request. Try again later.")
        default:
            String(localized: "Unable to import from YouTube. Please try again.")
        }
        state = .failed(message)
    }
}
