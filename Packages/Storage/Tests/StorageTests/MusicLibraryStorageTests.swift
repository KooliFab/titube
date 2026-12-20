import Core
import Foundation
import Testing
@testable import Storage

@MainActor
@Test func musicLibraryPersistsLikesHistoryAndPlaylistsAcrossReopen() throws {
    let url = FileManager.default.temporaryDirectory.appending(path: "titube-music-\(UUID()).store")
    defer {
        try? FileManager.default.removeItem(at: url)
        try? FileManager.default.removeItem(at: URL(fileURLWithPath: url.path + "-wal"))
        try? FileManager.default.removeItem(at: URL(fileURLWithPath: url.path + "-shm"))
    }

    let trackA = MusicTrack(id: "M7lc1UVf-VE", title: "Midnight City", artist: "M83", album: "Hurry Up", duration: 243)
    let trackB = MusicTrack(id: "dQw4w9WgXcQ", title: "Lofi Rain", artist: "Studio Lofi", duration: 198)

    let store = try SwiftDataLibraryStore(url: url)
    store.setLiked(true, track: trackA)
    store.recordMusicPlay(trackA)
    store.recordMusicPlay(trackB)

    let created = store.createPlaylist(title: "Focus Code", initialTracks: [trackA])
    store.addTrack(trackB, toPlaylistID: created.id)
    store.moveTrack(inPlaylistID: created.id, fromOffsets: IndexSet(integer: 1), toOffset: 0)
    store.renamePlaylist(id: created.id, title: "Deep Focus")

    #expect(store.isTrackLiked(videoID: trackA.id))
    #expect(store.musicHistory().map(\.id) == [trackB.id, trackA.id])
    #expect(store.playlists().first?.title == "Deep Focus")
    #expect(store.playlists().first?.tracks.map(\.id) == [trackB.id, trackA.id])

    // Reopen from disk to verify SwiftData persistence
    let reopened = try SwiftDataLibraryStore(url: url)
    #expect(reopened.isTrackLiked(videoID: trackA.id))
    #expect(reopened.likedTracks().first?.title == "Midnight City")
    #expect(reopened.musicHistory().map(\.id) == [trackB.id, trackA.id])
    #expect(reopened.playlists().first?.title == "Deep Focus")
    #expect(reopened.playlists().first?.tracks.map(\.id) == [trackB.id, trackA.id])

    reopened.removeTrack(videoID: trackB.id, fromPlaylistID: created.id)
    #expect(reopened.playlists().first?.tracks.map(\.id) == [trackA.id])
    reopened.removeFromMusicHistory(videoIDs: [trackB.id])
    #expect(reopened.musicHistory().map(\.id) == [trackA.id])
    reopened.deletePlaylist(id: created.id)
    #expect(reopened.playlists().isEmpty)
}

@MainActor
@Test func importedMusicLibraryFillsPlaylistsInsteadOfDuplicatingThem() throws {
    let url = FileManager.default.temporaryDirectory.appending(path: "titube-music-import-\(UUID()).store")
    defer {
        try? FileManager.default.removeItem(at: url)
        try? FileManager.default.removeItem(at: URL(fileURLWithPath: url.path + "-wal"))
        try? FileManager.default.removeItem(at: URL(fileURLWithPath: url.path + "-shm"))
    }
    let trackA = MusicTrack(id: "M7lc1UVf-VE", title: "A")
    let trackB = MusicTrack(id: "dQw4w9WgXcQ", title: "B")
    let trackC = MusicTrack(id: "9bZkp7q19f0", title: "C")

    let store = try SwiftDataLibraryStore(url: url)
    store.setLiked(true, track: trackA)
    let first = store.importMusicLibrary(
        likedTracks: [trackB, trackC, trackA, trackB],
        playlists: [ImportedMusicPlaylist(sourceID: "youtube:PLA", title: "Road Trip", tracks: [trackA, trackB, trackA])]
    )
    #expect(first == MusicLibraryImportResult(likedAdded: 2, playlistsCreated: 1, tracksAdded: 2))
    // Imported likes keep YouTube's newest-first order; the like made in TiTube keeps its own date.
    #expect(store.likedTracks().map(\.id) == [trackB.id, trackC.id, trackA.id])
    #expect(store.playlists().map(\.title) == ["Road Trip"])
    #expect(store.playlists().first?.tracks.map(\.id) == [trackA.id, trackB.id])

    let playlistID = try #require(store.playlists().first?.id)
    store.renamePlaylist(id: playlistID, title: "Summer")

    let reopened = try SwiftDataLibraryStore(url: url)
    let second = reopened.importMusicLibrary(
        likedTracks: [trackB],
        playlists: [ImportedMusicPlaylist(sourceID: "youtube:PLA", title: "Road Trip", tracks: [trackC, trackA])]
    )
    #expect(second == MusicLibraryImportResult(playlistsUpdated: 1, tracksAdded: 1))
    #expect(reopened.playlists().count == 1)
    #expect(reopened.playlists().first?.title == "Summer")
    #expect(reopened.playlists().first?.tracks.map(\.id) == [trackA.id, trackB.id, trackC.id])

    let unchanged = reopened.importMusicLibrary(
        likedTracks: [], playlists: [ImportedMusicPlaylist(sourceID: "youtube:PLA", title: "Road Trip", tracks: [trackA])]
    )
    #expect(unchanged == MusicLibraryImportResult())

    reopened.deletePlaylist(id: playlistID)
    let recreated = reopened.importMusicLibrary(
        likedTracks: [], playlists: [ImportedMusicPlaylist(sourceID: "youtube:PLA", title: "Road Trip", tracks: [trackA])]
    )
    #expect(recreated == MusicLibraryImportResult(playlistsCreated: 1, tracksAdded: 1))
    #expect(reopened.playlists().map(\.title) == ["Road Trip"])
}
