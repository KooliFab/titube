import Core
import Foundation

/// Resolves the stream URLs of warm video tabs ahead of time, so switching to one of them skips the resolution
/// step. Holds only the tabs it was last asked for, and drops a URL before the stream server expires it.
@MainActor
final class StreamPrefetcher {
    private struct Key: Hashable {
        let videoID: String
        let maxHeight: Int
    }

    private struct Entry {
        let url: URL
        let expiresAt: Date
    }

    /// How long a resolved URL is kept when it does not say when it expires.
    nonisolated static let defaultLifetime: TimeInterval = 30 * 60
    /// How long before its stated expiry a URL stops being used.
    nonisolated static let expiryMargin: TimeInterval = 5 * 60

    private let resolver: any StreamResolver
    private let lifetime: TimeInterval
    private let now: @MainActor () -> Date
    private var entries: [Key: Entry] = [:]
    private var tasks: [Key: Task<Void, Never>] = [:]

    init(
        resolver: any StreamResolver,
        lifetime: TimeInterval = StreamPrefetcher.defaultLifetime,
        now: @escaping @MainActor () -> Date = { Date() }
    ) {
        self.resolver = resolver
        self.lifetime = lifetime
        self.now = now
    }

    /// The videos with a usable resolved URL.
    var resolvedIDs: Set<String> {
        let date = now()
        return Set(entries.filter { $0.value.expiresAt > date }.map(\.key.videoID))
    }

    /// The videos still being resolved.
    var pendingIDs: Set<String> { Set(tasks.keys.map(\.videoID)) }

    /// A resolved URL for `videoID` at `maxHeight` that has not expired yet.
    func url(videoID: String, maxHeight: Int) -> URL? {
        let key = Key(videoID: videoID, maxHeight: maxHeight)
        guard let entry = entries[key] else { return nil }
        guard entry.expiresAt > now() else {
            entries[key] = nil
            return nil
        }
        return entry.url
    }

    /// Resolves `videoIDs` that have no usable URL yet, and forgets every other video.
    func prefetch(_ videoIDs: [String], maxHeight: Int) {
        let wanted = Set(videoIDs.map { Key(videoID: $0, maxHeight: maxHeight) })
        for (key, task) in tasks where !wanted.contains(key) {
            task.cancel()
            tasks[key] = nil
        }
        let date = now()
        entries = entries.filter { wanted.contains($0.key) && $0.value.expiresAt > date }
        for key in wanted where entries[key] == nil && tasks[key] == nil {
            tasks[key] = Task { [weak self, resolver] in
                let url = try? await resolver.resolve(videoID: key.videoID, maxHeight: key.maxHeight)
                guard let self, !Task.isCancelled else { return }
                self.tasks[key] = nil
                guard let url else { return }
                let resolvedAt = self.now()
                self.entries[key] = Entry(
                    url: url,
                    expiresAt: Self.expiry(of: url, resolvedAt: resolvedAt, lifetime: self.lifetime)
                )
            }
        }
    }

    /// Forgets the URLs of `videoID`, for instance after one failed to play.
    func invalidate(videoID: String) {
        entries = entries.filter { $0.key.videoID != videoID }
    }

    /// Cancels pending resolutions and forgets every URL.
    func purge() {
        tasks.values.forEach { $0.cancel() }
        tasks = [:]
        entries = [:]
    }

    /// When a resolved URL stops being usable: its `expire` timestamp minus a margin, capped at `lifetime`.
    nonisolated static func expiry(of url: URL, resolvedAt: Date, lifetime: TimeInterval) -> Date {
        let cap = resolvedAt.addingTimeInterval(lifetime)
        guard let value = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "expire" })?.value,
            let seconds = TimeInterval(value) else { return cap }
        return min(cap, Date(timeIntervalSince1970: seconds - expiryMargin))
    }
}
