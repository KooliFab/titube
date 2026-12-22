import Core
import Foundation
import Testing
@testable import Features

@MainActor
@Test func downloadStatusCountsSavedRunningAndFailedTracks() {
    let ids = ["M7lc1UVf-VE", "dQw4w9WgXcQ", "9bZkp7q19f0", "kJQP7kiw5Fk"]
    let tracks = (ids + [ids[0]]).map { MusicTrack(id: $0, title: $0) }
    let jobs = [
        OfflineJob(video: VideoSummary(id: ids[1], title: "b"), quality: .audioOnly, state: .downloading(percent: 40)),
        OfflineJob(video: VideoSummary(id: ids[2], title: "c"), quality: .audioOnly, state: .failed("x")),
    ]
    let status = MusicDownloadStatus(tracks: tracks, savedIDs: [ids[0]], jobs: jobs)
    #expect(status.total == 4)
    #expect(status.saved == 1)
    #expect(status.active == 1)
    #expect(status.failed == 1)
    #expect(status.remaining == 3)
    #expect(!status.isComplete)
    #expect(MusicDownloadButton.title(for: status) == String(localized: "Downloading 1/4"))

    let idle = MusicDownloadStatus(tracks: tracks, savedIDs: [ids[0]], jobs: [])
    #expect(MusicDownloadButton.title(for: idle) == String(localized: "Download 3 remaining"))
    let done = MusicDownloadStatus(tracks: tracks, savedIDs: Set(ids), jobs: [])
    #expect(done.isComplete)
}

@MainActor
@Test func failedDownloadsAreGroupedByCauseMostCommonFirst() {
    func job(_ id: String, _ state: OfflineJob.State) -> OfflineJob {
        OfflineJob(video: VideoSummary(id: id, title: id), quality: .audioOnly, state: state)
    }
    let jobs = [
        job("a", .failed("Interrupted")),
        job("b", .failed("Blocked")),
        job("c", .downloading(percent: 10)),
        job("d", .failed("Blocked")),
        job("e", .queued),
    ]
    let groups = MusicDownloadFailureGroup.groups(jobs)
    #expect(groups.map(\.message) == ["Blocked", "Interrupted"])
    #expect(groups.map { $0.jobs.map(\.id) } == [["b", "d"], ["a"]])
    #expect(MusicDownloadsBanner.title(active: 2, failed: 0) == String(localized: "Downloading 2 tracks"))
    #expect(MusicDownloadsBanner.title(active: 0, failed: 3) == String(localized: "3 downloads failed"))
}

@MainActor
@Test func offlineCardShowsOnlyKnownDurations() {
    let track = MusicTrack(id: "one", title: "Track")
    #expect(OfflineMusicCard.summary([track]) == String(localized: "1 track"))
    #expect(OfflineMusicCard.summary([track, MusicTrack(id: "two", title: "Song", duration: 180)]).contains("3"))
}
