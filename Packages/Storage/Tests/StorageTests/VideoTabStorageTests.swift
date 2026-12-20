import Core
import Foundation
import SwiftData
import Testing
@testable import Storage

@MainActor
@Test func openTabsComeBackAfterRelaunchInOrderWithTheActiveTab() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: "open-tabs-\(UUID())")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = directory.appending(path: "library.store")
    let thumbnail = YouTubeID.defaultThumbnailURL(videoID: "M7lc1UVf-VE")

    do {
        let store = try SwiftDataLibraryStore(url: url)
        #expect(store.loadVideoTabs() == VideoTabsSnapshot())
        let tabs = VideoTabs(store: store)
        tabs.open(VideoSummary(id: "M7lc1UVf-VE", title: "First", channelName: "Channel", thumbnailURL: thumbnail, duration: 90))
        tabs.openInBackground(VideoSummary(id: "dQw4w9WgXcQ", title: "Second"))
        tabs.openInBackground(VideoSummary(id: "9bZkp7q19f0", title: "Third"))
        tabs.setWatched(true, id: "M7lc1UVf-VE")
        tabs.select(id: "9bZkp7q19f0")
        tabs.move(id: "9bZkp7q19f0", to: 0)
        tabs.close(id: "dQw4w9WgXcQ")
        store.savePosition(42, videoID: "9bZkp7q19f0")
    }

    let reopened = try SwiftDataLibraryStore(url: url)
    let restored = VideoTabs(store: reopened)
    #expect(restored.tabs.map(\.id) == ["9bZkp7q19f0", "M7lc1UVf-VE"])
    #expect(restored.activeID == "9bZkp7q19f0")
    #expect(restored.activeTab?.lastActiveAt != nil)
    let first = try #require(restored.tab(videoID: "M7lc1UVf-VE"))
    #expect(first.isWatched)
    #expect(first.video.channelName == "Channel")
    #expect(first.video.thumbnailURL == thumbnail)
    #expect(first.video.duration == 90)
    #expect(reopened.position(videoID: "9bZkp7q19f0") == 42)

    restored.closeAll()
    #expect(try SwiftDataLibraryStore(url: url).loadVideoTabs() == VideoTabsSnapshot())
}

@MainActor
@Test func duplicateOpenTabsAreSavedOnce() throws {
    let store = try SwiftDataLibraryStore(inMemory: true)
    let date = Date(timeIntervalSince1970: 100)
    store.saveVideoTabs(VideoTabsSnapshot(
        tabs: [
            VideoTab(video: VideoSummary(id: "M7lc1UVf-VE"), addedAt: date),
            VideoTab(video: VideoSummary(id: "M7lc1UVf-VE", title: "Duplicate"), addedAt: date),
            VideoTab(video: VideoSummary(id: "dQw4w9WgXcQ"), addedAt: date, lastActiveAt: date)
        ],
        activeID: "dQw4w9WgXcQ"
    ))
    let snapshot = store.loadVideoTabs()
    #expect(snapshot.tabs.map(\.id) == ["M7lc1UVf-VE", "dQw4w9WgXcQ"])
    #expect(snapshot.tabs.first?.video.title == "")
    #expect(snapshot.activeID == "dQw4w9WgXcQ")
}
