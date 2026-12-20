import Core
import Foundation

/// Sorted, non-overlapping byte ranges of a resource that are stored on disk.
struct ByteRanges: Codable, Equatable, Sendable {
    private(set) var ranges: [Range<Int64>] = []

    var totalLength: Int64 { ranges.reduce(0) { $0 + ($1.upperBound - $1.lowerBound) } }

    /// Adds `range`, merging it with the ranges it overlaps or touches.
    mutating func insert(_ range: Range<Int64>) {
        guard !range.isEmpty else { return }
        var merged = range
        var kept: [Range<Int64>] = []
        for existing in ranges {
            if existing.upperBound < merged.lowerBound || existing.lowerBound > merged.upperBound {
                kept.append(existing)
            } else {
                merged = min(existing.lowerBound, merged.lowerBound)..<max(existing.upperBound, merged.upperBound)
            }
        }
        kept.append(merged)
        ranges = kept.sorted { $0.lowerBound < $1.lowerBound }
    }

    /// How many bytes are stored without a gap from `offset` on; 0 when `offset` itself is missing.
    func contiguousLength(from offset: Int64) -> Int64 {
        guard let range = ranges.first(where: { $0.contains(offset) }) else { return 0 }
        return range.upperBound - offset
    }

    /// Where the next stored range after `offset` starts.
    func nextStart(after offset: Int64) -> Int64? {
        ranges.first { $0.lowerBound > offset }?.lowerBound
    }
}

/// Size and type of a cached resource, as its server reported them.
struct MediaContentInfo: Equatable, Sendable {
    let length: Int64
    let type: String?
}

/// One cached stream: a sparse data file plus a small JSON file listing which byte ranges it holds.
/// Shared by every loader playing the same stream; all access goes through a lock.
final class MediaCacheEntry: @unchecked Sendable {
    struct Metadata: Codable {
        var videoID: String
        var contentLength: Int64?
        var contentType: String?
        var ranges = ByteRanges()
        var lastAccess: Date
    }

    let key: String
    private let dataURL: URL
    private let metadataURL: URL
    private let lock = NSLock()
    private var metadata: Metadata
    private var handle: FileHandle?
    private var unsavedBytes: Int64 = 0
    /// Bytes written between two saves of the range list.
    private static let saveInterval: Int64 = 4 << 20

    init(key: String, videoID: String, directory: URL) {
        self.key = key
        dataURL = directory.appendingPathComponent(key + ".media")
        metadataURL = directory.appendingPathComponent(key + ".json")
        let stored = (try? Data(contentsOf: metadataURL)).flatMap { try? JSONDecoder().decode(Metadata.self, from: $0) }
        if let stored, FileManager.default.fileExists(atPath: dataURL.path) {
            metadata = stored
        } else {
            metadata = Metadata(videoID: videoID, lastAccess: Date())
        }
        metadata.lastAccess = Date()
    }

    deinit {
        lock.lock()
        saveLocked()
        try? handle?.close()
        lock.unlock()
    }

    var contentInfo: MediaContentInfo? {
        lock.withLock { metadata.contentLength.map { MediaContentInfo(length: $0, type: metadata.contentType) } }
    }

    var storedRanges: ByteRanges { lock.withLock { metadata.ranges } }

    /// Records the resource's size and type. A different size means another file: the stored bytes are dropped.
    func prepare(length: Int64, type: String?) {
        lock.withLock {
            if metadata.contentLength == length {
                if metadata.contentType == nil { metadata.contentType = type }
                return
            }
            try? handle?.close()
            handle = nil
            try? FileManager.default.removeItem(at: dataURL)
            metadata.contentLength = length
            metadata.contentType = type
            metadata.ranges = ByteRanges()
            FileManager.default.createFile(atPath: dataURL.path, contents: nil)
            if let file = try? FileHandle(forUpdating: dataURL) {
                // Sized up front; the file stays sparse until bytes are written.
                try? file.truncate(atOffset: UInt64(max(0, length)))
                handle = file
            }
            saveLocked()
        }
    }

    func contiguousLength(from offset: Int64) -> Int64 {
        lock.withLock { metadata.ranges.contiguousLength(from: offset) }
    }

    func nextStoredStart(after offset: Int64) -> Int64? {
        lock.withLock { metadata.ranges.nextStart(after: offset) }
    }

    /// Stored bytes at `offset`, or `nil` when they are not all on disk.
    func read(offset: Int64, length: Int64) -> Data? {
        lock.withLock {
            guard length > 0, metadata.ranges.contiguousLength(from: offset) >= length, let file = openLocked() else { return nil }
            do {
                try file.seek(toOffset: UInt64(offset))
                let data = try file.read(upToCount: Int(length))
                return data?.count == Int(length) ? data : nil
            } catch {
                return nil
            }
        }
    }

    /// Stores bytes received for `offset`. Ignored until `prepare` has recorded the resource's size.
    func write(_ data: Data, at offset: Int64) {
        lock.withLock {
            guard let length = metadata.contentLength, offset >= 0, offset + Int64(data.count) <= length,
                  !data.isEmpty, let file = openLocked() else { return }
            do {
                try file.seek(toOffset: UInt64(offset))
                try file.write(contentsOf: data)
            } catch {
                return
            }
            metadata.ranges.insert(offset..<(offset + Int64(data.count)))
            unsavedBytes += Int64(data.count)
            if unsavedBytes >= Self.saveInterval { saveLocked() }
        }
    }

    func save() {
        lock.withLock { saveLocked() }
    }

    private func openLocked() -> FileHandle? {
        if let handle { return handle }
        handle = try? FileHandle(forUpdating: dataURL)
        return handle
    }

    private func saveLocked() {
        unsavedBytes = 0
        metadata.lastAccess = Date()
        guard let data = try? JSONEncoder().encode(metadata) else { return }
        try? data.write(to: metadataURL, options: .atomic)
    }
}

/// Keeps the bytes of streamed tab videos on disk so going back to a tab, or replaying a part, reads from disk.
/// Bounded by `limit`: least recently used streams go first, those of closed tabs before those of open tabs.
public final class MediaDiskCache: VideoCacheManaging, @unchecked Sendable {
    public let directory: URL
    public let limit: Int64
    private let lock = NSLock()
    private final class WeakEntry {
        weak var entry: MediaCacheEntry?
        init(_ entry: MediaCacheEntry) { self.entry = entry }
    }

    /// Entries some loader is using right now; they are never evicted.
    private var live: [String: WeakEntry] = [:]

    public init(directory: URL, limit: Int64) {
        self.directory = directory
        self.limit = limit
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    /// The default location, in the app's caches folder.
    public static func defaultDirectory() -> URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return caches.appendingPathComponent("TiTubeVideoCache", isDirectory: true)
    }

    func entry(videoID: String, streamKey: String) -> MediaCacheEntry {
        let key = Self.fileKey(videoID: videoID, streamKey: streamKey)
        return lock.withLock {
            if let existing = live[key]?.entry { return existing }
            let entry = MediaCacheEntry(key: key, videoID: videoID, directory: directory)
            live = live.filter { $0.value.entry != nil }
            live[key] = WeakEntry(entry)
            return entry
        }
    }

    public func diskUsageBytes() -> Int64 {
        storedFiles().reduce(0) { $0 + $1.size }
    }

    public func clearAll() {
        lock.withLock {
            let inUse = liveKeys()
            for file in storedFiles() where !inUse.contains(file.key) { remove(key: file.key) }
        }
    }

    /// Removes least recently used streams until the cache fits in `limit`. Streams of videos in `openVideoIDs`
    /// (open tabs) go after all the others.
    func trim(keepingOpen openVideoIDs: Set<String>) {
        lock.withLock {
            let files = storedFiles()
            var total = files.reduce(0) { $0 + $1.size }
            guard total > limit else { return }
            let inUse = liveKeys()
            let candidates = files
                .filter { !inUse.contains($0.key) }
                .sorted { lhs, rhs in
                    let lhsOpen = openVideoIDs.contains(lhs.videoID), rhsOpen = openVideoIDs.contains(rhs.videoID)
                    if lhsOpen != rhsOpen { return !lhsOpen }
                    return lhs.lastAccess < rhs.lastAccess
                }
            for file in candidates where total > limit {
                remove(key: file.key)
                total -= file.size
            }
        }
    }

    static func fileKey(videoID: String, streamKey: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let clean = { (value: String) in String(value.unicodeScalars.filter { allowed.contains($0) }.prefix(64)) }
        return clean(videoID) + "-" + clean(streamKey)
    }

    private struct StoredFile {
        let key: String
        let videoID: String
        let size: Int64
        let lastAccess: Date
    }

    private func storedFiles() -> [StoredFile] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.filter { $0.hasSuffix(".json") }.compactMap { name in
            let key = String(name.dropLast(".json".count))
            let metadataURL = directory.appendingPathComponent(name)
            guard let data = try? Data(contentsOf: metadataURL),
                  let metadata = try? JSONDecoder().decode(MediaCacheEntry.Metadata.self, from: data) else {
                remove(key: key)
                return nil
            }
            let dataURL = directory.appendingPathComponent(key + ".media")
            let allocated = (try? dataURL.resourceValues(forKeys: [.totalFileAllocatedSizeKey]))?.totalFileAllocatedSize
            return StoredFile(
                key: key,
                videoID: metadata.videoID,
                size: allocated.map(Int64.init) ?? metadata.ranges.totalLength,
                lastAccess: metadata.lastAccess
            )
        }
    }

    private func liveKeys() -> Set<String> {
        Set(live.filter { $0.value.entry != nil }.keys)
    }

    private func remove(key: String) {
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(key + ".media"))
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(key + ".json"))
    }
}
