import Core
import DesignSystem
import Foundation
import Observation
import Testing
@testable import Features

@MainActor
struct CatalogResultsTests {
    @Test func pagingKeepsOrderDropsDuplicatesAndStopsRepeatedTokens() async {
        let results = CatalogResults<VideoSummary>(id: { $0.id })
        let first = VideoSummary(id: "one")
        let second = VideoSummary(id: "two")
        await results.reload { _ in Page(items: [first, first], nextToken: "p2") }
        await results.more { token in
            #expect(token == "p2")
            return Page(items: [first, second], nextToken: "p2")
        }
        #expect(results.items.map(\.id) == ["one", "two"])
        #expect(results.nextToken == nil)
    }

    @Test func mockCatalogReturnsBothKindsAndRespectsPages() async {
        let catalog = MockCatalog(videos: [VideoSummary(id: "a", title: "Lofi tonight")], channels: [ChannelSummary(id: "a", name: "Radio Lofi")], pageSize: 1)
        let results = CatalogResults<SearchResult>(id: { $0.featureID })
        await results.reload { try await catalog.search("lofi", token: $0) }
        await results.more { try await catalog.search("lofi", token: $0) }
        #expect(results.items.map(\.featureID) == ["video.a", "channel.a"])
        #expect(results.nextToken == nil)
    }

    @Test func recoverablePageErrorPreservesResultsAndRetriesSameToken() async {
        let results = CatalogResults<String>(id: { $0 })
        await results.reload { _ in Page(items: ["a"], nextToken: "t") }
        await results.more { _ in throw URLError(.timedOut) }
        #expect(results.failed && !results.isLoading)
        #expect(results.items == ["a"])
        #expect(results.nextToken == "t")
        await results.more { token in
            #expect(token == "t")
            return Page(items: ["b"])
        }
        #expect(results.items == ["a", "b"])
        #expect(!results.failed)
    }

    @Test func cancelledDebounceNeverIssuesStaleSearch() async {
        let results = CatalogResults<String>(id: { $0 })
        let typing = Task {
            await results.reload(debounce: .milliseconds(300)) { _ in
                Issue.record("Request triggered despite debounce cancellation")
                return Page(items: ["old"])
            }
        }
        await Task.yield()
        typing.cancel()
        await typing.value
        await results.reload { _ in Page(items: ["new"]) }
        #expect(results.items == ["new"])
    }

    @Test func latePageCannotReplaceNewSearch() async {
        let results = CatalogResults<String>(id: { $0 })
        var delayed: CheckedContinuation<Page<String>, Never>?
        let old = Task {
            await results.reload { _ in await withCheckedContinuation { delayed = $0 } }
        }
        while delayed == nil { await Task.yield() }
        await results.reload { _ in Page(items: ["B"]) }
        delayed?.resume(returning: Page(items: ["A"]))
        await old.value
        #expect(results.items == ["B"])
    }

    @Test func feedTracksSubscriptionsAndSortsByDate() async {
        let today = VideoSummary(id: "new", channelID: "A", publishedAt: Date(timeIntervalSince1970: 70))
        let old = VideoSummary(id: "old", channelID: "A", publishedAt: Date(timeIntervalSince1970: 30))
        let other = VideoSummary(id: "else", channelID: "B")
        let catalog = MockCatalog(videos: [old, today, today, other], channels: [])
        let feed = UploadFeed()
        await feed.refresh(["A"], catalog: catalog)
        #expect(feed.items.map(\.id) == ["new", "old"])
        await feed.refresh([], catalog: catalog)
        #expect(feed.items.isEmpty && !feed.failed && !feed.isLoading)
    }

    @Test func videoRowsFormatDurationsAndMetadata() {
        #expect(VideoRow.durationText(5) == "0:05")
        #expect(VideoRow.durationText(3671) == "1:01:11")
        #expect(VideoRow.durationText(.infinity) == nil)
        #expect(VideoRow.durationText(nil) == nil)
        let now = Date(timeIntervalSince1970: 864000)
        let video = VideoSummary(id: "v", publishedAt: now.addingTimeInterval(-3 * 86400), viewCount: 45)
        let metadata = VideoRow.metadata(video, now: now)
        #expect(metadata.contains("45 views"))
        #expect(metadata.contains("3 days ago"))
    }

    @Test func platformPolicyIsolatesIPhoneAndExposes4KOnWideDevices() {
        #expect(!PlatformPolicy.iPhone.isWide)
        #expect(!PlatformPolicy.iPhone.isDesktop)
        #expect(!PlatformPolicy.iPhone.usesSidebarNavigation)
        #expect(!PlatformPolicy.iPhone.usesPadBottomBar)
        #expect(!PlatformPolicy.iPhone.usesDesktopYouTube)
        #expect(!PlatformPolicy.iPhone.showsInlineVolume)
        #expect(PlatformPolicy.iPhone.availableMaxHeights == [360, 480, 720, 1080])

        #expect(PlatformPolicy.iPadRegular.isWide)
        #expect(!PlatformPolicy.iPadRegular.isDesktop)
        #expect(!PlatformPolicy.iPadRegular.usesSidebarNavigation)
        #expect(PlatformPolicy.iPadRegular.usesPadBottomBar)
        #expect(PlatformPolicy.iPadCompact.usesPadBottomBar)
        #expect(PlatformPolicy.iPadRegular.availableMaxHeights.contains(2160))

        #expect(PlatformPolicy.mac.isDesktop)
        #expect(PlatformPolicy.mac.usesSidebarNavigation)
        #expect(!PlatformPolicy.mac.usesPadBottomBar)
        #expect(PlatformPolicy.mac.usesMacSettingsScene)
        #expect(PlatformPolicy.mac.showsInlineVolume)
        #expect(SettingsViewModel.resolutionLabel(2160) == "2160p (4K)")
        #expect(SettingsViewModel.resolutionLabel(1080) == "1080p")
        #expect(SettingsViewModel.speedLabel(.oneAndHalf) == "1.5×")
    }

    @Test func settingsViewModelDefersCacheWorkAndHandlesTakeoutImport() async throws {
        var measuredCalls = 0
        var diskUsage: Int64 = 4_096
        let viewModel = SettingsViewModel(
            measureCacheBytes: {
                measuredCalls += 1
                return diskUsage
            },
            clearCacheAction: {
                diskUsage = 0
            }
        )
        #expect(measuredCalls == 0)
        #expect(viewModel.cacheBytes == 0)

        viewModel.refreshCacheMetrics()
        #expect(measuredCalls == 1)
        #expect(viewModel.cacheBytes == 4_096)
        #expect(!viewModel.cacheCleared)

        viewModel.clearThumbnailCache()
        #expect(viewModel.cacheBytes == 0)
        #expect(viewModel.cacheCleared)

        let store = StubSubscriptionStore(importedCount: 3)
        let tempFile = FileManager.default.temporaryDirectory.appendingPathComponent("takeout-\(UUID().uuidString).csv")
        try Data("UC123,Channel\n".utf8).write(to: tempFile)
        defer { try? FileManager.default.removeItem(at: tempFile) }

        await viewModel.importTakeoutSelection(.success(tempFile), into: store)
        #expect(!viewModel.importing)
        #expect(viewModel.importSucceeded)
        #expect(viewModel.importMessage == "3 subscriptions added.")

        viewModel.importMessage = nil
        await viewModel.importTakeoutSelection(.failure(CocoaError(.userCancelled)), into: store)
        #expect(viewModel.importMessage == nil)

        await viewModel.importTakeoutSelection(.failure(URLError(.fileDoesNotExist)), into: store)
        #expect(!viewModel.importSucceeded)
        #expect(viewModel.importMessage != nil)
    }
}

@MainActor
@Observable
private final class StubSubscriptionStore: SubscriptionStore {
    let importedCount: Int

    init(importedCount: Int) {
        self.importedCount = importedCount
    }

    func subscriptions() -> [ChannelSummary] { [] }
    func isSubscribed(channelID: String) -> Bool { false }
    func isYouTubeSubscription(channelID: String) -> Bool { false }
    func subscribe(_ channel: ChannelSummary) {}
    func unsubscribe(channelID: String) {}
    func importTakeoutCSV(_ data: Data) throws -> Int { importedCount }
}
