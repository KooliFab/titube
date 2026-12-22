import Core
import Foundation
import Observation
import Testing
@testable import Playback

@MainActor
struct LikedMusicOfflineSyncTests {
    private let ids = ["M7lc1UVf-VE", "dQw4w9WgXcQ", "9bZkp7q19f0", "kJQP7kiw5Fk", "OPf0YbXqDm0", "JGwWNGJdvx8"]

    private func liked(_ library: InMemoryMusicLibraryStore, _ ids: [String]) {
        for id in ids.reversed() { library.setLiked(true, track: MusicTrack(id: id, title: id)) }
    }

    @Test func queuesLikedSongsInSmallBatchesOnlyOnWiFi() {
        let library = InMemoryMusicLibraryStore()
        liked(library, ids)
        let offline = OfflineLibrarySpy()
        let network = NetworkStub(isUnmetered: false)
        var enabled = true
        let sync = LikedMusicOfflineSync(music: library, offline: offline, network: network, isEnabled: { enabled })
        #expect(offline.enqueued.isEmpty)

        network.set(unmetered: true)
        #expect(offline.enqueued.map(\.id) == Array(ids.prefix(LikedMusicOfflineSync.batchSize)))
        #expect(offline.enqueued.allSatisfy { $0.wifiOnly && $0.quality == .audioOnly })

        // A finished download makes room for the next liked song.
        offline.finish(ids[0])
        sync.reconcile()
        #expect(offline.enqueued.map(\.id) == Array(ids.prefix(LikedMusicOfflineSync.batchSize + 1)))

        enabled = false
        offline.finish(ids[1])
        sync.reconcile()
        #expect(offline.enqueued.count == LikedMusicOfflineSync.batchSize + 1)
    }

    @Test func manualRemovalSurvivesNetworkChangesAndReliking() {
        let library = InMemoryMusicLibraryStore()
        let offline = OfflineLibrarySpy()
        offline.excludedMusicIDs = [ids[0]]
        let network = NetworkStub(isUnmetered: true)
        liked(library, [ids[0]])
        let sync = LikedMusicOfflineSync(music: library, offline: offline, network: network, isEnabled: { true })
        network.set(unmetered: false)
        library.setLiked(false, track: MusicTrack(id: ids[0], title: "A"))
        liked(library, Array(ids.prefix(2)))
        network.set(unmetered: true)
        sync.reconcile()
        #expect(offline.enqueued.map(\.id) == [ids[1]])
    }

    @Test func skipsSavedAndFailedSongs() {
        let library = InMemoryMusicLibraryStore()
        liked(library, Array(ids.prefix(3)))
        let offline = OfflineLibrarySpy()
        offline.savedVideos = [OfflineVideo(video: VideoSummary(id: ids[0], title: "saved"), quality: .standard, byteCount: 1)]
        offline.jobs = [OfflineJob(video: VideoSummary(id: ids[1], title: "failed"), quality: .audioOnly, state: .failed("x"))]
        let sync = LikedMusicOfflineSync(
            music: library, offline: offline, network: NetworkStub(isUnmetered: true), isEnabled: { true }
        )
        sync.reconcile()
        #expect(offline.enqueued.map(\.id) == [ids[2]])
    }

    @Test func aFailedDownloadPausesTheSyncLongerAfterEachFailureInARow() {
        let library = InMemoryMusicLibraryStore()
        liked(library, ids)
        let offline = OfflineLibrarySpy()
        var date = Date(timeIntervalSince1970: 1_000_000)
        let sync = LikedMusicOfflineSync(
            music: library, offline: offline, network: NetworkStub(isUnmetered: true), isEnabled: { true }, now: { date }
        )
        let batch = Array(ids.prefix(LikedMusicOfflineSync.batchSize))
        #expect(offline.enqueued.map(\.id) == batch)

        // The whole batch fails, as it does when the stream server turns requests away: nothing more is queued.
        for id in batch { offline.fail(id) }
        sync.reconcile()
        #expect(sync.isPaused)
        #expect(offline.enqueued.count == batch.count)

        // After the wait the remaining songs are tried; a failure starts a wait twice as long.
        date += LikedMusicOfflineSync.initialPause
        sync.reconcile()
        #expect(offline.enqueued.map(\.id) == ids)
        offline.fail(ids[4])
        sync.reconcile()
        date += LikedMusicOfflineSync.initialPause
        #expect(sync.isPaused)
        date += LikedMusicOfflineSync.initialPause
        #expect(!sync.isPaused)

        // A saved song ends the run of failures.
        offline.finish(ids[5])
        offline.fail(ids[0])
        sync.reconcile()
        #expect(!sync.isPaused)
    }

    @Test func likingASongOnWiFiQueuesItRightAway() async throws {
        let library = InMemoryMusicLibraryStore()
        let offline = OfflineLibrarySpy()
        let sync = LikedMusicOfflineSync(
            music: library, offline: offline, network: NetworkStub(isUnmetered: true), isEnabled: { true }
        )
        library.setLiked(true, track: MusicTrack(id: ids[0], title: "new"))
        for _ in 0..<20 where offline.enqueued.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        #expect(offline.enqueued.map(\.id) == [ids[0]])
        _ = sync
    }

    @Test func wifiOnlyRequestsAvoidCellularAndLowDataNetworks() throws {
        let session = OfflineTransferSession(directory: FileManager.default.temporaryDirectory, background: false)
        let url = try #require(URL(string: "https://example.com/audio.m4a"))
        let key = OfflineTransferKey(attempt: UUID(), track: .video)
        let wifi = try #require(session.makeTask(url, key: key, wifiOnly: true).originalRequest)
        #expect(!wifi.allowsExpensiveNetworkAccess)
        #expect(!wifi.allowsConstrainedNetworkAccess)
        let any = try #require(session.makeTask(url, key: key).originalRequest)
        #expect(any.allowsExpensiveNetworkAccess)
    }
}

@MainActor
private final class NetworkStub: UnmeteredNetworkObserving {
    private(set) var isUnmetered: Bool
    var onChange: (@MainActor () -> Void)?

    init(isUnmetered: Bool) { self.isUnmetered = isUnmetered }

    func set(unmetered: Bool) {
        isUnmetered = unmetered
        onChange?()
    }
}

@MainActor
@Observable
private final class OfflineLibrarySpy: OfflineLibrary {
    struct Request { let id: String; let quality: OfflineQuality; let wifiOnly: Bool }

    var excludedMusicIDs: Set<String> = []
    var savedVideos: [OfflineVideo] = []
    var jobs: [OfflineJob] = []
    var errorMessage: String?
    @ObservationIgnored var enqueued: [Request] = []

    func enqueue(_ video: VideoSummary, quality: OfflineQuality) {
        enqueue(video, quality: quality, wifiOnly: false)
    }

    func enqueue(_ video: VideoSummary, quality: OfflineQuality, wifiOnly: Bool) {
        enqueued.append(Request(id: video.id, quality: quality, wifiOnly: wifiOnly))
        jobs.append(OfflineJob(video: video, quality: quality, state: .queued))
    }

    func finish(_ id: String) {
        guard let job = jobs.first(where: { $0.id == id }) else { return }
        jobs.removeAll { $0.id == id }
        savedVideos.append(OfflineVideo(video: job.video, quality: job.quality, byteCount: 1))
    }

    func fail(_ id: String) {
        guard let index = jobs.firstIndex(where: { $0.id == id }) else { return }
        jobs[index] = OfflineJob(video: jobs[index].video, quality: jobs[index].quality, state: .failed("refused"))
    }

    func replace(_ video: VideoSummary, quality: OfflineQuality) {}
    func cancel(videoID: String) {}
    func remove(videoID: String) {}
}
