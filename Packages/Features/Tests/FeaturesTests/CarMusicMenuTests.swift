import Core
import Foundation
import Testing
@testable import Features

@MainActor
struct CarMusicMenuTests {
    private let player = MockPlayerController()
    private let library = InMemoryMusicLibraryStore(seedSampleData: true)
    private let roomy = CarMusicMenu.Limits(rows: 500, sections: 50)

    private func menu(offline: (any OfflineLibrary)? = nil, catalog: any MusicCatalog = MockMusicCatalog()) -> CarMusicMenu {
        CarMusicMenu(player: player, library: library, offline: offline, catalog: catalog)
    }

    private func actions(_ screen: CarMusicScreen) -> [CarMusicAction] {
        screen.sections.flatMap(\.rows).map(\.action)
    }

    @Test func libraryLeadsToLikedRecentAndPlaylists() throws {
        let screen = menu().screen(for: .library, limits: roomy)
        let playlist = try #require(library.playlists().first)
        #expect(actions(screen) == [
            .open(.liked), .open(.recent),
            .open(.playlist(id: playlist.id, title: playlist.title, isLocal: true)),
        ])
        #expect(!screen.isLoading)
    }

    @Test func offlineTabNeedsADownloadStore() {
        #expect(menu().tabs == [.library, .discover])
        #expect(menu(offline: DownloadsStub()).tabs == [.library, .offline, .discover])
    }

    @Test func playingATrackQueuesItsWholeListEvenWhenTheCarShowsLess() async throws {
        let menu = menu()
        let liked = library.musicHistory()
        let screen = menu.screen(for: .recent, limits: .init(rows: 3, sections: 5))
        #expect(screen.sections.flatMap(\.rows).count == 3)
        let outcome = await menu.select(.play(trackID: liked[1].id), on: .recent)
        #expect(outcome == .showPlayer)
        #expect(player.queue.map(\.id) == liked.map(\.id))
        #expect(player.currentTrack?.id == liked[1].id)
        let current = menu.screen(for: .recent, limits: roomy).sections.flatMap(\.rows).filter(\.isCurrent)
        #expect(current.map(\.action) == [.play(trackID: liked[1].id)])
    }

    @Test func shuffleTurnsOnThePlayersShuffle() async {
        let outcome = await menu().select(.shuffle, on: .recent)
        #expect(outcome == .showPlayer)
        #expect(player.isShuffled)
        #expect(player.queue.count == library.musicHistory().count)
    }

    @Test func offlinePlaysOnlyDownloadsStartingAtTheChosenTrack() async {
        let tracks = Array(MockMusicCatalog.sampleTracks.prefix(3))
        let downloads = DownloadsStub(tracks: tracks)
        let menu = menu(offline: downloads)
        #expect(actions(menu.screen(for: .offline, limits: roomy)) == [.shuffle] + tracks.map { .play(trackID: $0.id) })
        _ = await menu.select(.play(trackID: tracks[1].id), on: .offline)
        #expect(player.queue.map(\.id) == [tracks[1].id, tracks[2].id, tracks[0].id])
    }

    @Test func emptyOfflinePageExplainsItself() {
        let screen = menu(offline: DownloadsStub()).screen(for: .offline, limits: roomy)
        #expect(screen.sections.isEmpty)
        #expect(!screen.emptyTitle.isEmpty)
        #expect(!screen.emptyMessage.isEmpty)
    }

    @Test func discoverLoadsThenOffersRadioAndSuggestions() async throws {
        let menu = menu()
        #expect(menu.screen(for: .discover, limits: roomy).isLoading)
        await menu.load(.discover)
        let screen = menu.screen(for: .discover, limits: roomy)
        #expect(!screen.isLoading)
        let seed = try #require(library.musicHistory().first)
        #expect(actions(screen).first == .radio(seed))
        #expect(actions(screen).contains(.play(trackID: MockMusicCatalog.sampleTracks[0].id)))

        _ = await menu.select(.radio(seed), on: .discover)
        #expect(player.queue.first?.id == seed.id)
        #expect(player.queue.count == MockMusicCatalog.sampleTracks.count)
    }

    @Test func aFailedLoadCanBeRetried() async throws {
        let catalog = FlakyCatalog()
        let menu = menu(catalog: catalog)
        let page = CarMusicPage.playlist(id: "PLx", title: "Mix", isLocal: false)
        await menu.load(page)
        #expect(actions(menu.screen(for: page, limits: roomy)) == [.retry])
        #expect(!menu.screen(for: page, limits: roomy).isLoading)

        catalog.isOnline = true
        let outcome = await menu.select(.retry, on: page)
        #expect(outcome == .stay)
        #expect(!actions(menu.screen(for: page, limits: roomy)).contains(.retry))
        #expect(menu.screen(for: page, limits: roomy).sections.flatMap(\.rows).count > 1)
    }

    @Test func queueStartsAtTheCurrentTrackAndFollowsMovedTracks() async {
        let menu = menu()
        let tracks = Array(MockMusicCatalog.sampleTracks.prefix(4))
        player.playMusic(tracks[1], queue: tracks, startExpanded: false)
        #expect(actions(menu.screen(for: .queue, limits: roomy)) == (1...3).map {
            .playQueued(index: $0, trackID: tracks[$0].id)
        })
        // Drawn at index 3, now at index 2.
        player.removeQueueItem(at: 0)
        let outcome = await menu.select(.playQueued(index: 3, trackID: tracks[3].id), on: .queue)
        #expect(outcome == .showPlayer)
        #expect(player.currentTrack?.id == tracks[3].id)
    }

    @Test func rowsAreSharedBetweenSections() {
        func section(_ count: Int) -> CarMusicSection {
            CarMusicSection(rows: (0..<count).map {
                CarMusicRow(title: "\($0)", symbol: "music.note", action: .play(trackID: "\($0)"))
            })
        }
        func counts(_ sizes: [Int], rows: Int, sections: Int = 10) -> [Int] {
            CarMusicMenu.fit(sizes.map(section), limits: .init(rows: rows, sections: sections)).map(\.rows.count)
        }
        #expect(counts([1, 20, 20], rows: 12) == [1, 6, 5])
        #expect(counts([1, 2, 3], rows: 12) == [1, 2, 3])
        #expect(counts([5, 5, 5], rows: 2) == [1, 1])
        #expect(counts([5, 5, 5], rows: 12, sections: 2) == [5, 5])
        #expect(counts([5], rows: 0) == [])
    }
}

@MainActor
@Observable
private final class DownloadsStub: OfflineLibrary {
    var savedVideos: [OfflineVideo] = []
    let jobs: [OfflineJob] = []
    let errorMessage: String? = nil

    init(tracks: [MusicTrack] = []) {
        savedVideos = tracks.map {
            var saved = OfflineVideo(video: $0.videoSummary, quality: .audioOnly, byteCount: 1)
            saved.musicTrack = $0
            return saved
        }
    }

    func enqueue(_ video: VideoSummary, quality: OfflineQuality) {}
    func replace(_ video: VideoSummary, quality: OfflineQuality) {}
    func cancel(videoID: String) {}
    func remove(videoID: String) {}
}

/// Fails like a phone without a connection until `isOnline` is set.
private final class FlakyCatalog: MusicCatalog, @unchecked Sendable {
    var isOnline = false
    private let mock = MockMusicCatalog()

    private func check() throws { if !isOnline { throw URLError(.notConnectedToInternet) } }

    func homeFeed(mood: MusicMood?) async throws -> MusicHomeFeed { try check(); return try await mock.homeFeed(mood: mood) }
    func search(_ query: String, filter: MusicSearchFilter, token: String?) async throws -> Page<MusicSearchResult> {
        try check()
        return try await mock.search(query, filter: filter, token: token)
    }
    func radioQueue(for videoID: String) async throws -> [MusicTrack] { try check(); return try await mock.radioQueue(for: videoID) }
    func lyrics(for videoID: String) async throws -> MusicLyrics? { nil }
    func related(for videoID: String) async throws -> [MusicTrack] { [] }
    func playlist(id: String) async throws -> MusicPlaylist { try check(); return try await mock.playlist(id: id) }
    func artist(id: String) async throws -> MusicArtist { try check(); return try await mock.artist(id: id) }
    func album(id: String) async throws -> MusicAlbum { try check(); return try await mock.album(id: id) }
}
