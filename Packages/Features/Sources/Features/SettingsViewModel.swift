import Core
import DesignSystem
import Foundation
import Observation

/// Single responsibility view-model for Settings operations (Takeout CSV import, cache & storage metrics).
/// Shared between `SettingsView` (iOS/iPadOS) and `MacSettingsView` (macOS) with zero duplicated business logic.
@MainActor
@Observable
public final class SettingsViewModel {
    public var importing = false
    public var importMessage: String?
    public var importSucceeded = true
    public var cacheBytes: Int64 = 0
    public var cacheCleared = false
    public var videoCacheBytes: Int64 = 0
    public var videoCacheCleared = false
    public var confirmClearHistory = false

    @ObservationIgnored private let measureCacheBytes: @MainActor () -> Int64
    @ObservationIgnored private let clearCacheAction: @MainActor () -> Void

    public init(
        measureCacheBytes: @escaping @MainActor () -> Int64 = { ArtworkCache.shared.diskUsageBytes() },
        clearCacheAction: @escaping @MainActor () -> Void = { ArtworkCache.shared.clearAll() }
    ) {
        self.measureCacheBytes = measureCacheBytes
        self.clearCacheAction = clearCacheAction
    }

    public static var appVersion: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        let commit = Bundle.main.object(forInfoDictionaryKey: "TiTubeBuildCommit") as? String ?? ""
        return commit.isEmpty ? "\(version) (\(build))" : "\(version) (\(build)) · \(commit)"
    }

    public static func formattedBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(0, bytes), countStyle: .file)
    }

    public static func speedLabel(_ speed: PlaybackSpeed) -> String {
        speed.label
    }

    public static func resolutionLabel(_ height: Int) -> String {
        height == 2160 ? "2160p (4K)" : "\(height)p"
    }

    public static func offlineTotalBytes(_ offline: (any OfflineLibrary)?) -> Int64 {
        offline?.savedVideos.reduce(0) { $0 + $1.byteCount } ?? 0
    }

    public func refreshCacheMetrics() {
        cacheBytes = measureCacheBytes()
        cacheCleared = false
    }

    public func clearThumbnailCache() {
        clearCacheAction()
        cacheBytes = measureCacheBytes()
        cacheCleared = true
        TiTubeHaptics.success()
    }

    public func refreshVideoCacheMetrics(_ cache: (any VideoCacheManaging)?) {
        videoCacheBytes = cache?.diskUsageBytes() ?? 0
        videoCacheCleared = false
    }

    public func clearVideoCache(_ cache: any VideoCacheManaging) {
        cache.clearAll()
        videoCacheBytes = cache.diskUsageBytes()
        videoCacheCleared = true
        TiTubeHaptics.success()
    }

    public func importTakeoutSelection(_ result: Result<URL, any Error>, into library: any SubscriptionStore) async {
        do {
            let url = try result.get()
            importing = true
            importMessage = nil
            defer { importing = false }
            let data = try await Task.detached(priority: .userInitiated) {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                return try Data(contentsOf: url)
            }.value
            let count = try library.importTakeoutCSV(data)
            importSucceeded = true
            TiTubeHaptics.success()
            switch count {
            case 0: importMessage = String(localized: "No new subscriptions found.")
            case 1: importMessage = String(localized: "1 subscription added.")
            default: importMessage = String(localized: "\(count) subscriptions added.")
            }
        } catch let error as CocoaError where error.code == .userCancelled {
            return
        } catch {
            importSucceeded = false
            TiTubeHaptics.warning()
            importMessage = String(localized: "Import failed. Check the CSV file and try again.")
        }
    }
}
