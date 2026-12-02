import Core
import Foundation
import SwiftData
import Testing
@testable import Storage

@MainActor
@Test func migratingTheLibraryPreservesLocalSubscriptionsAndPlaybackHistory() throws {
    let testDirectory = FileManager.default.temporaryDirectory.appending(path: "sync-migration-\(UUID())")
    try FileManager.default.createDirectory(at: testDirectory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: testDirectory) }
    let url = testDirectory.appending(path: "library.store")
    let local = ChannelSummary(id: "UC0000000000000000000001", name: "Local channel")
    let remote = ChannelSummary(id: "UC0000000000000000000002", name: "YouTube channel")
    let personal = ChannelSummary(id: "UC0000000000000000000011", name: "Personal channel")
    let brand = ChannelSummary(id: "UC0000000000000000000012", name: "Brand channel")
    do {
        let legacy = try ModelContainer(for: Schema([Subscription.self, PlaybackPosition.self]),
                                        configurations: [ModelConfiguration(url: url)])
        legacy.mainContext.insert(Subscription(channel: local))
        legacy.mainContext.insert(PlaybackPosition(videoID: "saved-video", seconds: 42))
        try legacy.mainContext.save()
    }
    do {
        let store = try SwiftDataLibraryStore(url: url)
        #expect(store.subscriptions() == [local])
        #expect(store.position(videoID: "saved-video") == 42)
        try store.replaceYouTubeSubscriptions([local, remote, remote], for: personal)
        #expect(store.subscriptions().count == 2)
    }
    let reopened = try SwiftDataLibraryStore(url: url)
    #expect(reopened.youTubeChannel == personal)
    #expect(reopened.isYouTubeSubscription(channelID: remote.id))
    try reopened.replaceYouTubeSubscriptions([], for: brand)
    #expect(reopened.youTubeChannel == brand)
    #expect(!reopened.isYouTubeSubscription(channelID: remote.id))
    #expect(reopened.subscriptions() == [local])
    try reopened.clearYouTubeSubscriptions()
    #expect(!reopened.isYouTubeSubscription(channelID: local.id))
    #expect(reopened.subscriptions() == [local])
}

@MainActor
@Test func legacyGoogleAccountSnapshotRequiresANewChannelSync() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: "legacy-youtube-\(UUID())")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = directory.appending(path: "library.store")
    let local = ChannelSummary(id: "UC0000000000000000000001", name: "Local channel")
    let remote = ChannelSummary(id: "UC0000000000000000000002", name: "Legacy YouTube subscription")
    do {
        let schema = Schema([Subscription.self, PlaybackPosition.self, Legacy.YouTubeSubscriptions.self])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(url: url)])
        container.mainContext.insert(Subscription(channel: local))
        let data = try JSONEncoder().encode([remote])
        container.mainContext.insert(Legacy.YouTubeSubscriptions(channels: data))
        try container.mainContext.save()
    }

    let library = try SwiftDataLibraryStore(url: url)
    #expect(library.youTubeChannel == nil)
    #expect(library.subscriptions() == [local])
}

private enum Legacy {
    @Model
    final class YouTubeSubscriptions {
        var accountID: String
        var channels: Data
        var updatedAt: Date

        init(channels: Data) {
            accountID = "legacy-google-id"
            self.channels = channels
            updatedAt = .now
        }
    }
}

@MainActor
@Test func videoHistoryAndWatchLaterAreIndependentAcrossRelaunches() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: "video-library-\(UUID())")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = directory.appending(path: "library.store")
    let earlier = VideoSummary(id: "M7lc1UVf-VE", title: "Previously watched video")
    let latest = VideoSummary(id: "QdBZY2fkU-0", title: "Latest video")
    let queued = VideoSummary(id: "dQw4w9WgXcQ", title: "Saved video")

    do {
        let schema = Schema([Subscription.self, PlaybackPosition.self, YouTubeSubscriptions.self])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(url: url)])
        let owner = ChannelSummary(id: "UC0000000000000000000011", name: "Channel")
        container.mainContext.insert(YouTubeSubscriptions(channel: owner, channels: Data("[]".utf8), updatedAt: .now))
        container.mainContext.insert(PlaybackPosition(videoID: latest.id, seconds: 42))
        try container.mainContext.save()
    }

    do {
        let library = try SwiftDataLibraryStore(url: url)
        #expect(library.youTubeChannel?.name == "Channel")
        #expect(library.position(videoID: latest.id) == 42)
        library.recordWatch(earlier)
        library.recordWatch(latest)
        library.recordWatch(latest)
        library.setWatchLater(true, video: latest)
        library.setWatchLater(true, video: queued)
        library.setWatchLater(true, video: queued)
        #expect(library.watchHistory() == [latest, earlier])
        #expect(library.watchLater() == [queued, latest])
    }

    let library = try SwiftDataLibraryStore(url: url)
    #expect(library.watchHistory() == [latest, earlier])
    #expect(library.watchLater() == [queued, latest])
    library.removeFromHistory(videoIDs: [latest.id, earlier.id])
    #expect(library.watchHistory().isEmpty)
    #expect(library.isInWatchLater(videoID: latest.id))
    library.recordWatch(latest)
    library.removeFromWatchLater(videoIDs: [latest.id, queued.id])
    #expect(library.watchLater().isEmpty)
    #expect(library.watchHistory() == [latest])
    #expect(library.position(videoID: latest.id) == 42)
}

@MainActor
@Test func takeoutHandlesFrenchHeadersQuotesAndDuplicates() throws {
    let store = try SwiftDataLibraryStore(inMemory: true)
    let data = Data(#"""
    Identifiant de la chaîne,URL de la chaîne,Titre de la chaîne
    UC0000000000000000000001,https://www.youtube.com/channel/UC0000000000000000000001,"Lofi, ""Vinyles"""
    UC0000000000000000000001,https://www.youtube.com/channel/UC0000000000000000000001,Doublon
    UC0000000000000000000002,https://www.youtube.com/channel/UC0000000000000000000002,Carnets nature
    """#.utf8)
    #expect(try store.importTakeoutCSV(data) == 2)
    #expect(try store.importTakeoutCSV(data) == 0)
    #expect(store.subscriptions().map(\.name) == ["Lofi, \"Vinyles\"", "Carnets nature"])
    store.unsubscribe(channelID: "UC0000000000000000000001")
    #expect(store.subscriptions().map(\.name) == ["Carnets nature"])
}

@MainActor
@Test func takeoutImportsTwoHundredRowsAndStoredDataCanBeReopened() throws {
    let directory = FileManager.default.temporaryDirectory
    let testDirectory = directory.appending(path: "storage-test-\(UUID())", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: testDirectory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: testDirectory) }
    let url = testDirectory.appending(path: "test.store")
    var first: SwiftDataLibraryStore? = try SwiftDataLibraryStore(url: url)
    let rows = (0..<200).map { index in
        let suffix = String(index)
        let id = "UC" + String(repeating: "0", count: 22 - suffix.count) + suffix
        return "\(id),https://www.youtube.com/channel/\(id),Channel \(index)"
    }
    let payload = Data(("\u{FEFF}Channel ID,Channel URL,Channel title\r\n" + rows.joined(separator: "\r\n")).utf8)
    let clock = ContinuousClock()
    let start = clock.now
    #expect(try first?.importTakeoutCSV(payload) == 200)
    #expect(start.duration(to: clock.now) < .seconds(1))
    first?.savePosition(42.5, videoID: "M7lc1UVf-VE")
    first = nil
    let reopened = try SwiftDataLibraryStore(url: url)
    #expect(reopened.subscriptions().count == 200)
    #expect(reopened.position(videoID: "M7lc1UVf-VE") == 42.5)
}

@MainActor
@Test func toggleSubscriptionRespectsYouTubeManagedChannels() throws {
    let store = try SwiftDataLibraryStore(inMemory: true)
    let local = ChannelSummary(id: "UC0000000000000000000001", name: "Local")
    let remote = ChannelSummary(id: "UC0000000000000000000002", name: "YouTube")
    let owner = ChannelSummary(id: "UC0000000000000000000011", name: "Owner")

    #expect(!store.isSubscribed(channelID: local.id))
    store.toggleSubscription(local)
    #expect(store.isSubscribed(channelID: local.id))
    store.toggleSubscription(local)
    #expect(!store.isSubscribed(channelID: local.id))

    try store.replaceYouTubeSubscriptions([remote], for: owner)
    #expect(store.isSubscribed(channelID: remote.id))
    store.toggleSubscription(remote)
    #expect(store.isSubscribed(channelID: remote.id))
}

@MainActor
@Test func recordingFallbackSharedLinkPreservesExistingRichVideoMetadata() throws {
    let store = try SwiftDataLibraryStore(inMemory: true)
    let rich = VideoSummary(
        id: "M7lc1UVf-VE",
        title: "Lofi — Morning Coffee",
        channelID: "UC0000000000000000000001",
        channelName: "Studio Lofi",
        thumbnailURL: URL(string: "https://i.ytimg.com/vi/M7lc1UVf-VE/hqdefault.jpg"),
        duration: 240,
        viewCount: 1200
    )
    store.setWatchLater(true, video: rich)

    let fallback = VideoSummary(id: "M7lc1UVf-VE", title: "YouTube Video · M7lc1UVf-VE")
    store.recordWatch(fallback)

    let watched = try #require(store.watchHistory().first)
    #expect(watched.title == "Lofi — Morning Coffee")
    #expect(watched.channelName == "Studio Lofi")
    #expect(watched.duration == 240)
    #expect(watched.viewCount == 1200)
}

@MainActor
@Test func updatingSavedWatchLaterEnrichesMetadataWithoutReordering() throws {
    let store = try SwiftDataLibraryStore(inMemory: true)
    let first = VideoSummary(id: "dQw4w9WgXcQ", title: "YouTube Video · dQw4w9WgXcQ")
    let second = VideoSummary(id: "9bZkp7q19f0", title: "Second video")
    store.setWatchLater(true, video: first)
    store.setWatchLater(true, video: second)
    #expect(store.watchLater().map(\.id) == ["9bZkp7q19f0", "dQw4w9WgXcQ"])

    let enriched = VideoSummary(
        id: "dQw4w9WgXcQ",
        title: "Full title",
        channelID: "UC0000000000000000000099",
        channelName: "Full channel",
        duration: 212
    )
    store.setWatchLater(true, video: enriched)

    let saved = store.watchLater()
    #expect(saved.map(\.id) == ["9bZkp7q19f0", "dQw4w9WgXcQ"])
    #expect(saved.last?.title == "Full title")
    #expect(saved.last?.channelName == "Full channel")
    #expect(saved.last?.duration == 212)
}
