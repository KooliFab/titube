import CoreGraphics
import Foundation
import Observation

/// One open video tab. A video can be open in at most one tab, so the video ID identifies the tab.
public struct VideoTab: Identifiable, Hashable, Codable, Sendable {
    public var id: String { video.id }
    public var video: VideoSummary
    public var addedAt: Date
    /// When the tab was last selected; `nil` for a tab opened in the background and never selected.
    public var lastActiveAt: Date?
    public var isWatched: Bool
    fileprivate var hasOriginalTitle: Bool?

    public init(video: VideoSummary, addedAt: Date, lastActiveAt: Date? = nil, isWatched: Bool = false) {
        self.video = video
        self.addedAt = addedAt
        self.lastActiveAt = lastActiveAt
        self.isWatched = isWatched
    }
}

/// How much a tab keeps ready besides its metadata and saved position.
public enum VideoTabTier: Sendable {
    /// The tab on screen.
    case active
    /// A tab playback is likely to reach next: its stream is resolved ahead of time.
    case warm
    /// Every other tab: only metadata and the saved position.
    case cold
}

/// The persisted form of the open tabs: their order and which one is active.
public struct VideoTabsSnapshot: Equatable, Sendable {
    public var tabs: [VideoTab]
    public var activeID: String?

    public init(tabs: [VideoTab] = [], activeID: String? = nil) {
        self.tabs = tabs
        self.activeID = activeID
    }
}

/// Ordered video tabs with one active tab. Tabs act as the video queue: the active tab is the video on screen,
/// the tabs to its right play next.
///
/// - `open` inserts a new tab right after the active one and selects it ("play now, then continue").
/// - `openInBackground` appends a tab at the end without selecting it ("queue it").
/// - `replaceActive` puts another video in the active tab, like following a link in a browser tab.
/// - Opening a video that is already open selects its tab instead of adding a duplicate.
/// - Closing the active tab selects the tab to its right, or the one to its left when it was the last.
@MainActor
@Observable
public final class VideoTabs {
    public private(set) var tabs: [VideoTab] = []
    public private(set) var activeID: String?
    /// Whether the end of a video moves on to the next unwatched tab.
    public var autoAdvance = true
    /// The frame each recently left tab stopped on, shown in place of its thumbnail. Kept in memory only.
    public private(set) var snapshots: [String: CGImage] = [:]

    /// Above this many open tabs, the tab views suggest closing the ones almost finished.
    public static let cleanupSuggestionThreshold = 20
    /// A tab watched past this fraction counts as almost finished.
    public static let almostFinishedFraction = 0.9

    @ObservationIgnored private let store: (any VideoTabStore)?
    @ObservationIgnored private let now: @MainActor () -> Date

    public init(store: (any VideoTabStore)? = nil, now: @escaping @MainActor () -> Date = { Date() }) {
        self.store = store
        self.now = now
        if let snapshot = store?.loadVideoTabs() {
            var seen = Set<String>()
            tabs = snapshot.tabs.filter { !$0.id.isEmpty && seen.insert($0.id).inserted }
            activeID = snapshot.activeID.flatMap { id in seen.contains(id) ? id : nil }
        }
    }

    public var activeTab: VideoTab? { activeIndex.map { tabs[$0] } }

    public var activeIndex: Int? {
        guard let activeID else { return nil }
        return index(of: activeID)
    }

    public var isEmpty: Bool { tabs.isEmpty }

    public func contains(videoID: String) -> Bool { index(of: videoID) != nil }

    public func tab(videoID: String) -> VideoTab? { index(of: videoID).map { tabs[$0] } }

    /// The tab right after the active one.
    public var nextID: String? {
        guard let activeIndex, activeIndex + 1 < tabs.count else { return nil }
        return tabs[activeIndex + 1].id
    }

    /// The tab right before the active one.
    public var previousID: String? {
        guard let activeIndex, activeIndex > 0 else { return nil }
        return tabs[activeIndex - 1].id
    }

    /// The tab right after `videoID`.
    public func nextID(after videoID: String) -> String? {
        guard let index = index(of: videoID), index + 1 < tabs.count else { return nil }
        return tabs[index + 1].id
    }

    /// The tab right before `videoID`.
    public func previousID(before videoID: String) -> String? {
        guard let index = index(of: videoID), index > 0 else { return nil }
        return tabs[index - 1].id
    }

    /// The first unwatched tab to the right of `videoID`, where playback continues once that video ends.
    public func nextUnwatchedID(after videoID: String) -> String? {
        guard let start = index(of: videoID) else { return nil }
        return tabs[(start + 1)...].first(where: { !$0.isWatched })?.id
    }

    /// Opens `video` in a new tab right after the active tab and selects it.
    /// When the video is already open, selects its tab instead.
    @discardableResult
    public func open(_ video: VideoSummary) -> VideoTab? {
        guard !video.id.isEmpty else { return nil }
        if let existing = index(of: video.id) {
            mergeMetadata(video, at: existing)
            return select(id: video.id)
        }
        let date = now()
        let insertAt = activeIndex.map { $0 + 1 } ?? tabs.count
        tabs.insert(VideoTab(video: video, addedAt: date, lastActiveAt: date), at: insertAt)
        activeID = video.id
        persist()
        return tabs[insertAt]
    }

    /// Appends `video` as a new tab without selecting it. Does nothing but refresh metadata when it is already open.
    @discardableResult
    public func openInBackground(_ video: VideoSummary) -> VideoTab? {
        guard !video.id.isEmpty else { return nil }
        if let existing = index(of: video.id) {
            mergeMetadata(video, at: existing)
            persist()
            return tabs[existing]
        }
        tabs.append(VideoTab(video: video, addedAt: now()))
        persist()
        return tabs.last
    }

    /// Shows `video` in the active tab in place of its current video. Selects the video's tab when it is already
    /// open elsewhere, and opens a new tab when none is active.
    @discardableResult
    public func replaceActive(with video: VideoSummary) -> VideoTab? {
        guard !video.id.isEmpty else { return nil }
        guard let activeIndex, index(of: video.id) == nil else { return open(video) }
        let date = now()
        snapshots[tabs[activeIndex].id] = nil
        tabs[activeIndex] = VideoTab(video: video, addedAt: date, lastActiveAt: date)
        activeID = video.id
        persist()
        return tabs[activeIndex]
    }

    /// Selects the tab of `id`. Returns the selected tab, or `nil` when no tab has that ID.
    @discardableResult
    public func select(id: String) -> VideoTab? {
        guard let target = index(of: id) else { return nil }
        tabs[target].lastActiveAt = now()
        activeID = id
        persist()
        return tabs[target]
    }

    /// Closes the tab of `id` and returns the tab that is active afterwards.
    /// Closing the active tab selects the tab to its right, or the one to its left when it was the last.
    @discardableResult
    public func close(id: String) -> VideoTab? {
        guard let target = index(of: id) else { return activeTab }
        let wasActive = activeID == id
        tabs.remove(at: target)
        snapshots[id] = nil
        if wasActive {
            if tabs.isEmpty {
                activeID = nil
            } else {
                let successor = min(target, tabs.count - 1)
                tabs[successor].lastActiveAt = now()
                activeID = tabs[successor].id
            }
        }
        persist()
        return activeTab
    }

    /// Closes every tab.
    public func closeAll() {
        guard !tabs.isEmpty else { return }
        tabs = []
        activeID = nil
        snapshots = [:]
        persist()
    }

    /// Reorders tabs with `List.onMove` semantics. The active tab stays active.
    public func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        let valid = source.filter { tabs.indices.contains($0) }
        guard !valid.isEmpty else { return }
        let moving = valid.map { tabs[$0] }
        for offset in valid.sorted(by: >) { tabs.remove(at: offset) }
        let adjusted = destination - valid.filter { $0 < destination }.count
        tabs.insert(contentsOf: moving, at: max(0, min(tabs.count, adjusted)))
        persist()
    }

    /// Moves the tab of `id` to `index` (clamped). The active tab stays active.
    public func move(id: String, to index: Int) {
        guard let from = self.index(of: id) else { return }
        let tab = tabs.remove(at: from)
        tabs.insert(tab, at: max(0, min(tabs.count, index)))
        persist()
    }

    /// Selects the tab after the active one. Returns it, or `nil` when the active tab is the last.
    @discardableResult
    public func selectNext() -> VideoTab? {
        nextID.flatMap { select(id: $0) }
    }

    /// Selects the tab before the active one. Returns it, or `nil` when the active tab is the first.
    @discardableResult
    public func selectPrevious() -> VideoTab? {
        previousID.flatMap { select(id: $0) }
    }

    public func setWatched(_ watched: Bool, id: String) {
        guard let target = index(of: id), tabs[target].isWatched != watched else { return }
        tabs[target].isWatched = watched
        persist()
    }

    /// Keep an original title through later refreshes of the localized catalog metadata.
    public func setOriginalTitle(_ title: String, videoID: String) {
        guard !title.isEmpty, let target = index(of: videoID) else { return }
        if tabs[target].hasOriginalTitle != true { tabs[target].hasOriginalTitle = true }
        guard tabs[target].video.title != title else { return }
        tabs[target].video.title = title
        persist()
    }

    /// Refreshes an open tab's metadata, keeping fields the incoming summary leaves empty.
    public func updateMetadata(_ video: VideoSummary) {
        guard let target = index(of: video.id) else { return }
        let before = tabs[target].video
        mergeMetadata(video, at: target)
        if tabs[target].video != before { persist() }
    }

    // MARK: - Tiers

    /// The tabs to keep warm, most likely first: where playback continues when the active video ends, then the
    /// tabs on each side of it.
    public func warmIDs(limit: Int = 2) -> [String] {
        guard limit > 0, let activeID else { return [] }
        var ids: [String] = []
        for candidate in [nextUnwatchedID(after: activeID), nextID, previousID] {
            guard let candidate, candidate != activeID, !ids.contains(candidate) else { continue }
            ids.append(candidate)
            if ids.count == limit { break }
        }
        return ids
    }

    public func tier(of id: String, warmLimit: Int = 2) -> VideoTabTier {
        if id == activeID { return .active }
        return warmIDs(limit: warmLimit).contains(id) ? .warm : .cold
    }

    // MARK: - Snapshots

    public func setSnapshot(_ image: CGImage, for id: String) {
        guard contains(videoID: id) else { return }
        snapshots[id] = image
    }

    /// Keeps the snapshots of the `limit` most recently active tabs and drops the rest.
    public func trimSnapshots(limit: Int) {
        guard snapshots.count > limit else { return }
        let keep = tabs
            .filter { snapshots[$0.id] != nil }
            .sorted { ($0.lastActiveAt ?? $0.addedAt) > ($1.lastActiveAt ?? $1.addedAt) }
            .prefix(max(0, limit))
            .map(\.id)
        snapshots = snapshots.filter { keep.contains($0.key) }
    }

    public func dropSnapshots() {
        if !snapshots.isEmpty { snapshots = [:] }
    }

    // MARK: - Cleanup

    /// Whether there are enough tabs to suggest closing some.
    public var suggestsCleanup: Bool { tabs.count > Self.cleanupSuggestionThreshold }

    /// The tabs, other than the active one, that are watched or watched past `almostFinishedFraction`.
    /// `progress` gives a tab's watched fraction, or `nil` when unknown.
    public func almostFinishedIDs(progress: (VideoTab) -> Double?) -> [String] {
        tabs.filter { tab in
            guard tab.id != activeID else { return false }
            return tab.isWatched || (progress(tab) ?? 0) >= Self.almostFinishedFraction
        }.map(\.id)
    }

    private func index(of id: String) -> Int? {
        tabs.firstIndex { $0.id == id }
    }

    private func mergeMetadata(_ incoming: VideoSummary, at index: Int) {
        let existing = tabs[index].video
        tabs[index].video = VideoSummary(
            id: existing.id,
            title: tabs[index].hasOriginalTitle == true || incoming.title.isEmpty ? existing.title : incoming.title,
            channelID: incoming.channelID.isEmpty ? existing.channelID : incoming.channelID,
            channelName: incoming.channelName.isEmpty ? existing.channelName : incoming.channelName,
            thumbnailURL: incoming.thumbnailURL ?? existing.thumbnailURL,
            duration: incoming.duration ?? existing.duration,
            publishedAt: incoming.publishedAt ?? existing.publishedAt,
            viewCount: incoming.viewCount ?? existing.viewCount
        )
    }

    private func persist() {
        store?.saveVideoTabs(VideoTabsSnapshot(tabs: tabs, activeID: activeID))
    }
}
