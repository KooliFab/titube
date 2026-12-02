import Core
import Foundation
import Observation

@MainActor
@Observable
final class CatalogResults<Item: Sendable> {
    private(set) var items: [Item] = []
    private(set) var nextToken: String?
    private(set) var isLoading = false
    private(set) var failed = false
    @ObservationIgnored private var request = UUID()
    @ObservationIgnored private var seenIDs = Set<String>()
    @ObservationIgnored private var usedTokens = Set<String>()
    private let id: (Item) -> String

    init(id: @escaping (Item) -> String) { self.id = id }

    func clear() {
        request = UUID()
        items = []
        seenIDs = []
        usedTokens = []
        nextToken = nil
        isLoading = false
        failed = false
    }

    func reload(
        debounce: Duration = .zero,
        fetch: (String?) async throws -> Page<Item>
    ) async {
        clear()
        await load(token: nil, debounce: debounce, fetch: fetch)
    }

    func more(fetch: (String?) async throws -> Page<Item>) async {
        guard !isLoading, let token = nextToken else { return }
        await load(token: token, debounce: .zero, fetch: fetch)
    }

    private func load(
        token: String?, debounce: Duration, fetch: (String?) async throws -> Page<Item>
    ) async {
        let active = request
        isLoading = true
        failed = false
        defer { if request == active { isLoading = false } }
        do {
            if debounce > .zero { try await Task.sleep(for: debounce) }
            try Task.checkCancellation()
            let page = try await fetch(token)
            try Task.checkCancellation()
            guard request == active else { return }
            if let token { usedTokens.insert(token) }
            for item in page.items where seenIDs.insert(id(item)).inserted {
                items.append(item)
            }
            nextToken = page.nextToken.flatMap { !$0.isEmpty && !usedTokens.contains($0) ? $0 : nil }
        } catch {
            if request == active, !Task.isCancelled { failed = true }
        }
    }
}

extension SearchResult {
    var featureID: String {
        switch self {
        case let .video(video): "video." + video.id
        case let .channel(channel): "channel." + channel.id
        }
    }
}

@MainActor
@Observable
final class UploadFeed {
    private(set) var items: [VideoSummary] = []
    private(set) var isLoading = false
    private(set) var failed = false
    @ObservationIgnored private var request = UUID()
    @ObservationIgnored private var channels: [String] = []

    func refresh(_ ids: [String], catalog: any VideoCatalog) async {
        let active = UUID()
        request = active
        if ids != channels { items = [] }
        channels = ids
        failed = false
        isLoading = !ids.isEmpty
        guard !ids.isEmpty else { return }
        defer { if request == active { isLoading = false } }
        do {
            let uploads = try await catalog.latestUploads(channelIDs: ids)
            try Task.checkCancellation()
            guard request == active else { return }
            var seen = Set<String>()
            items = uploads.sorted { ($0.publishedAt ?? .distantPast) > ($1.publishedAt ?? .distantPast) }
                .filter { seen.insert($0.id).inserted }
        } catch {
            if request == active, !Task.isCancelled { failed = true }
        }
    }
}
