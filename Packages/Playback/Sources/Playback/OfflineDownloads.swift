import Core
import Darwin
import Foundation
import Observation
import OSLog

struct OfflineTrackSource: Sendable {
    let url: URL
    let expectedBytes: Int64?
    let supportsRangeQuery: Bool

    init(url: URL, expectedBytes: Int64? = nil, supportsRangeQuery: Bool = false) {
        self.url = url
        self.expectedBytes = expectedBytes
        self.supportsRangeQuery = supportsRangeQuery
    }
}

struct OfflineSource: Sendable {
    let video: OfflineTrackSource
    let audio: OfflineTrackSource?
    let isAudioOnly: Bool

    init(video: OfflineTrackSource, audio: OfflineTrackSource?, isAudioOnly: Bool = false) {
        self.video = video
        self.audio = audio
        self.isAudioOnly = isAudioOnly
    }

    init(video: URL, audio: URL?) {
        self.video = OfflineTrackSource(url: video)
        self.audio = audio.map { OfflineTrackSource(url: $0) }
        self.isAudioOnly = false
    }

    init(audioOnly: OfflineTrackSource) {
        self.video = audioOnly
        self.audio = nil
        self.isAudioOnly = true
    }
}

enum OfflineError: LocalizedError {
    case noCompatibleStream, invalidMedia, exportUnavailable

    var errorDescription: String? {
        switch self {
        case .noCompatibleStream: String(localized: "No stream compatible with offline downloads.")
        case .invalidMedia: String(localized: "The downloaded file is incomplete or unreadable.")
        case .exportUnavailable: String(localized: "This video format cannot be compressed on this device.")
        }
    }
}

struct PendingOfflineVideo: Codable {
    let video: VideoSummary
    let quality: OfflineQuality
    var musicTrack: MusicTrack?
    var attempt = UUID()
    var replacesExisting: Bool?
    /// Downloads started automatically wait for Wi-Fi instead of using cellular data.
    var wifiOnly: Bool?
    var needsAudio: Bool?
    var failure: String?
    var videoTaskID: Int?
    var audioTaskID: Int?
    var videoPartCount: Int?
    var audioPartCount: Int?
    var videoBytes: Int64?
    var audioBytes: Int64?
    var chunkSize: Int64?
    var partTaskIDs: [String: Int]?

    var id: String { video.id }
    var tracks: [OfflineTrack]? {
        needsAudio.map { $0 ? [.video, .audio] : [.video] }
    }

    func partCount(for track: OfflineTrack) -> Int? {
        switch track {
        case .video: videoPartCount
        case .audio: audioPartCount
        }
    }

    func totalBytes(for track: OfflineTrack) -> Int64? {
        switch track {
        case .video: videoBytes
        case .audio: audioBytes
        }
    }

    func keys(for track: OfflineTrack) -> [OfflineTransferKey] {
        if let count = partCount(for: track), count > 1 {
            return (0..<count).map { OfflineTransferKey(attempt: attempt, track: track, part: $0) }
        }
        return [OfflineTransferKey(attempt: attempt, track: track)]
    }

    func expectedBytes(for key: OfflineTransferKey) -> Int64? {
        guard let total = totalBytes(for: key.track), total > 0 else { return nil }
        guard let part = key.part, let count = partCount(for: key.track), count > 1 else { return total }
        let stride = chunkSize ?? OfflineDownloads.defaultChunkSize
        let start = Int64(part) * stride
        guard start < total else { return nil }
        return min(stride, total - start)
    }
}

@MainActor
@Observable
public final class OfflineDownloads: OfflineLibrary {
    nonisolated static let defaultChunkSize: Int64 = 8 * 1024 * 1024
    private static let logger = Logger(subsystem: "org.titube.app", category: "OfflineDownloads")

    private var files: [OfflineVideo] = []
    public var savedVideos: [OfflineVideo] {
        removals.pending.isEmpty ? files : files.filter { removals.pending[$0.id] == nil }
    }
    private struct RemovalState: Codable {
        struct Entry: Codable {
            let savedAt: Date
            let deadline: Date
            let alreadyExcluded: Bool
        }
        var excluded: Set<String> = []
        var pending: [String: Entry] = [:]
    }
    private var removals = RemovalState()
    @ObservationIgnored private var removalTask: Task<Void, Never>?
    @ObservationIgnored public var playingID: () -> String? = { nil }
    public var excludedMusicIDs: Set<String> { removals.excluded }
    public var canUndoMusicRemoval: Bool { removals.pending.values.contains { $0.deadline > .now } }
    private var removalURL: URL { directory.appending(path: "music-removals.json") }

    @discardableResult
    private func persistRemovals(_ next: RemovalState) -> Bool {
        do {
            try JSONEncoder().encode(next).write(to: removalURL, options: .atomic)
            removals = next
            return true
        } catch {
            errorMessage = String(localized: "Unable to remove the video from this device.")
            return false
        }
    }

    public func undoMusicRemoval() {
        var next = removals
        for (id, entry) in removals.pending where entry.deadline > .now {
            next.pending[id] = nil
            if !entry.alreadyExcluded { next.excluded.remove(id) }
        }
        persistRemovals(next)
        finishRemovals()
    }

    /// Never unlink a file while the player is using it, even when paused.
    public func finishRemovals() {
        removalTask?.cancel()
        guard !removals.pending.isEmpty else { return }
        let now = Date()
        var next = removals
        var wake: Date?
        for (id, entry) in removals.pending {
            guard let saved = files.first(where: { $0.id == id }), saved.savedAt == entry.savedAt else {
                next.pending[id] = nil
                continue
            }
            if entry.deadline > now {
                wake = min(wake ?? entry.deadline, entry.deadline)
                continue
            }
            if playingID() == id { continue }
            next.pending[id] = nil
            if !erase(id), !entry.alreadyExcluded { next.excluded.remove(id) }
        }
        if next.pending.count != removals.pending.count { persistRemovals(next) }
        else { removals = next }
        if let wake {
            removalTask = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(max(0, wake.timeIntervalSinceNow))) }
                catch { return }
                self?.finishRemovals()
            }
        }
    }
    public private(set) var jobs: [OfflineJob] = []
    public private(set) var errorMessage: String?

    private let directory: URL
    private let resolve: @Sendable (String, OfflineQuality) async throws -> OfflineSource
    private let transfer: OfflineTransferSession
    private let chunkSize: Int64
    @ObservationIgnored private var pending: [PendingOfflineVideo] = []
    @ObservationIgnored private var operations: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var finishing: UUID?
    @ObservationIgnored private var progress: [OfflineTransferKey: (received: Int64, expected: Int64)] = [:]
    @ObservationIgnored private var restoring: Set<UUID> = []
    @ObservationIgnored private var isForeground: Bool

    public convenience init(resolver: YouTubeKitResolver) {
        self.init(directory: OfflineTransferSession.directory, transfer: .background, foreground: false) { id, quality in
            try await resolver.offlineSource(videoID: id, quality: quality)
        }
    }

    public static func handleBackgroundEvents(identifier: String, completion: @escaping () -> Void) {
        guard identifier == OfflineTransferSession.identifier else {
            completion()
            return
        }
        OfflineTransferSession.background.handleEvents(completionHandler: completion)
    }

    init(directory: URL, transfer: OfflineTransferSession? = nil, foreground: Bool = true,
         chunkSize: Int64 = OfflineDownloads.defaultChunkSize,
         resolve: @escaping @Sendable (String, OfflineQuality) async throws -> OfflineSource) {
        self.directory = directory
        self.resolve = resolve
        self.transfer = transfer ?? OfflineTransferSession(directory: directory, background: false)
        self.chunkSize = max(1, chunkSize)
        isForeground = foreground

        let folders = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        files = folders.compactMap { folder in
            guard YouTubeID.isValidVideo(folder.lastPathComponent),
                  let data = try? Data(contentsOf: folder.appending(path: "video.json")),
                  let saved = try? JSONDecoder().decode(OfflineVideo.self, from: data),
                  saved.id == folder.lastPathComponent else { return nil }
            let mediaFilename = saved.quality.isAudioOnly ? "video.m4a" : "video.mp4"
            guard FileManager.default.fileExists(atPath: folder.appending(path: mediaFilename).path)
                    || FileManager.default.fileExists(atPath: folder.appending(path: "video.mp4").path) else { return nil }
            return saved
        }.sorted { $0.savedAt > $1.savedAt }

        if let data = try? Data(contentsOf: removalURL),
           let state = try? JSONDecoder().decode(RemovalState.self, from: data) {
            removals = state
            finishRemovals()
        }
        if let data = try? Data(contentsOf: manifest),
           let records = try? JSONDecoder().decode([PendingOfflineVideo].self, from: data) {
            let savedByID = Dictionary(uniqueKeysWithValues: savedVideos.map { ($0.id, $0) })
            pending = records.filter { record in
                guard YouTubeID.isValidVideo(record.id) else { return false }
                guard let saved = savedByID[record.id] else { return record.replacesExisting != true }
                return record.replacesExisting == true && saved.quality.isAudioOnly != record.quality.isAudioOnly
            }
        }
        let retainedFolders = Set(pending.filter { $0.failure == nil }.map { draft(for: $0).lastPathComponent })
        for folder in folders where folder.lastPathComponent.hasPrefix(".partial-")
            && !retainedFolders.contains(folder.lastPathComponent) {
            try? FileManager.default.removeItem(at: folder)
        }
        restoring = Set(pending.filter { $0.failure == nil && $0.tracks != nil }.map(\.attempt))
        jobs = pending.map { record in
            let state = record.failure.map(OfflineJob.State.failed) ?? transferState(for: record)
            return OfflineJob(video: record.video, quality: record.quality, state: state, replacesExisting: record.replacesExisting == true, musicTrack: record.musicTrack)
        }
        self.transfer.receive = { [weak self] in self?.receive($0) }
        self.transfer.recoverKey = { [weak self] in self?.key(forTaskID: $0) }
        if transfer != nil { self.transfer.connect() }
        if foreground { resumeForegroundWork() }
    }

    public func setForeground(_ foreground: Bool) {
        guard isForeground != foreground else { return }
        isForeground = foreground
        if foreground { resumeForegroundWork() }
    }

    public func localURL(videoID: String) -> URL? {
        guard let saved = savedVideos.first(where: { $0.id == videoID }) else { return nil }
        let preferred = folder(for: videoID).appending(path: saved.quality.isAudioOnly ? "video.m4a" : "video.mp4")
        if FileManager.default.fileExists(atPath: preferred.path) { return preferred }
        let fallback = folder(for: videoID).appending(path: "video.mp4")
        return FileManager.default.fileExists(atPath: fallback.path) ? fallback : nil
    }

    public func enqueue(_ video: VideoSummary, quality: OfflineQuality) {
        enqueue(video, quality: quality, wifiOnly: false)
    }

    public func enqueue(_ video: VideoSummary, quality: OfflineQuality, wifiOnly: Bool) {
        guard removals.pending[video.id] == nil, localURL(videoID: video.id) == nil else { return }
        queue(video, quality: quality, replacing: false, wifiOnly: wifiOnly)
    }

    public func includeInMusic(videoID: String) {
        guard let file = files.first(where: { $0.id == videoID }), file.quality.isAudioOnly else { return }
        enqueueMusic(MusicTrack(video: file.video), automatic: false)
    }

    public func enqueueMusic(_ track: MusicTrack, automatic: Bool) {
        guard !automatic || !excludedMusicIDs.contains(track.id) else { return }
        if let index = files.firstIndex(where: { $0.id == track.id }) {
            guard !automatic, files[index].quality.isAudioOnly else { return }
            var file = files[index]
            file.musicTrack = track
            do {
                try JSONEncoder().encode(file).write(to: folder(for: track.id).appending(path: "video.json"), options: .atomic)
                files[index] = file
                clearExclusion(track.id)
            } catch { errorMessage = String(localized: "Unable to prepare the download on this device.") }
            return
        }
        queue(track.videoSummary, quality: .audioOnly, replacing: false, wifiOnly: automatic, musicTrack: track)
    }

    private func clearExclusion(_ id: String) {
        guard removals.excluded.contains(id) else { return }
        var next = removals
        next.excluded.remove(id)
        next.pending[id] = nil
        persistRemovals(next)
    }

    public func replace(_ video: VideoSummary, quality: OfflineQuality) {
        guard let saved = savedVideos.first(where: { $0.id == video.id }),
              saved.quality.isAudioOnly != quality.isAudioOnly, localURL(videoID: video.id) != nil else { return }
        queue(saved.video, quality: quality, replacing: true)
    }

    private func queue(_ video: VideoSummary, quality: OfflineQuality, replacing: Bool, wifiOnly: Bool = false, musicTrack: Core.MusicTrack? = nil) {
        guard YouTubeID.isValidVideo(video.id),
              !pending.contains(where: { $0.id == video.id && $0.failure == nil }) else { return }
        let record = PendingOfflineVideo(
            video: video, quality: quality, musicTrack: musicTrack, replacesExisting: replacing ? true : nil, wifiOnly: wifiOnly ? true : nil
        )
        do {
            try commit(pending.filter { $0.id != video.id } + [record])
            jobs.removeAll { $0.id == video.id }
            jobs.append(OfflineJob(video: video, quality: quality, state: .queued, replacesExisting: replacing, musicTrack: musicTrack))
            advance(record)
        } catch {
            errorMessage = String(localized: "Unable to prepare the download on this device.")
        }
    }

    public func cancel(videoID: String) {
        guard let record = pending.first(where: { $0.id == videoID }) else { return }
        do {
            try commit(pending.filter { $0.id != videoID })
            discard(record)
            jobs.removeAll { $0.id == videoID }
        } catch {
            errorMessage = String(localized: "Unable to cancel this download.")
        }
    }

    public func remove(videoID: String) {
        guard savedVideos.contains(where: { $0.id == videoID }) else { return }
        if pending.contains(where: { $0.id == videoID }) {
            cancel(videoID: videoID)
            guard !pending.contains(where: { $0.id == videoID }) else { return }
        }
        if savedVideos.contains(where: { $0.id == videoID && $0.musicTrack != nil }) {
            removeMusic(ids: [videoID])
        } else {
            _ = erase(videoID)
        }
    }

    public func removeMusic(ids: Set<String>) {
        let selected = musicDownloads.filter { ids.contains($0.id) }
        guard !selected.isEmpty else { return }
        var next = removals
        let deadline = Date.now.addingTimeInterval(5)
        for (id, item) in removals.pending where item.deadline > .now {
            next.pending[id] = .init(savedAt: item.savedAt, deadline: deadline, alreadyExcluded: item.alreadyExcluded)
        }
        for file in selected {
            if pending.contains(where: { $0.id == file.id }) { cancel(videoID: file.id) }
            guard !pending.contains(where: { $0.id == file.id }) else { continue }
            next.pending[file.id] = .init(savedAt: file.savedAt, deadline: deadline,
                                          alreadyExcluded: next.excluded.contains(file.id))
            next.excluded.insert(file.id)
        }
        if persistRemovals(next) { finishRemovals() }
    }

    private func erase(_ videoID: String) -> Bool {
        errorMessage = nil
        do {
            let folder = folder(for: videoID)
            if FileManager.default.fileExists(atPath: folder.path) { try FileManager.default.removeItem(at: folder) }
            files.removeAll { $0.id == videoID }
            return true
        } catch {
            errorMessage = String(localized: "Unable to remove the video from this device.")
            return false
        }
    }

    private func resumeForegroundWork() {
        for record in pending where record.failure == nil { advance(record) }
        guard !restoring.isEmpty else { return }
        Task { [weak self] in
            // URLSession can still be delivering completions from the previous process at launch.
            try? await Task.sleep(for: .seconds(1))
            await self?.restoreTransfers()
        }
    }

    private func restoreTransfers() async {
        let tasks = await transfer.tasks()
        let active = Set(tasks.compactMap { transfer.key(for: $0) })
        let interrupted = pending.filter { record in
            guard restoring.contains(record.attempt), let tracks = record.tracks else { return false }
            return tracks.contains { track in
                if staged(OfflineTransferKey(attempt: record.attempt, track: track)) { return false }
                return record.keys(for: track).contains { key in
                    !active.contains(key) && !staged(key)
                }
            }
        }
        restoring.removeAll()
        for task in tasks {
            guard let key = transfer.key(for: task),
                  pending.contains(where: { $0.attempt == key.attempt && $0.failure == nil }) else {
                task.cancel()
                continue
            }
            receive(.progress(key, received: task.countOfBytesReceived, expected: task.countOfBytesExpectedToReceive))
            if task.state == .suspended { task.resume() }
        }
        for record in interrupted {
            fail(record, message: String(localized: "Download interrupted. Please try again."))
        }
    }

    private func advance(_ record: PendingOfflineVideo) {
        guard isForeground, operations[record.attempt] == nil else { return }
        if record.tracks == nil {
            update(record.id, state: .downloading(percent: nil))
            run(record) { try await self.prepare(record) }
        } else if finishing == nil, transferState(for: record) == .awaitingPreparation {
            finishing = record.attempt
            update(record.id, state: .compressing)
            run(record) {
                let saved = try await self.finish(record)
                self.files.removeAll { $0.id == saved.id }
                self.files.insert(saved, at: 0)
                if saved.musicTrack != nil { self.clearExclusion(saved.id) }
                let remaining = self.pending.filter { $0.attempt != record.attempt }
                if (try? self.commit(remaining)) == nil { self.pending = remaining }
                self.jobs.removeAll { $0.id == record.id }
                self.progress = self.progress.filter { $0.key.attempt != record.attempt }
            }
        }
    }

    private func run(_ record: PendingOfflineVideo, operation: @escaping @MainActor () async throws -> Void) {
        operations[record.attempt] = Task {
            defer {
                operations[record.attempt] = nil
                if finishing == record.attempt {
                    finishing = nil
                    for candidate in pending where candidate.failure == nil && candidate.tracks != nil { advance(candidate) }
                } else if let updated = pending.first(where: { $0.attempt == record.attempt && $0.failure == nil }) {
                    advance(updated)
                }
            }
            do {
                try Task.checkCancellation()
                try await operation()
            } catch {
                guard !Task.isCancelled else { return }
                if !isForeground, record.tracks != nil {
                    update(record.id, state: .awaitingPreparation)
                    return
                }
                Self.logger.error("Offline job failed for \(record.id, privacy: .public): \(String(describing: error), privacy: .public)")
                let message = (error as? OfflineError)?.errorDescription
                    ?? String(localized: "Unable to save this video. Check your connection and available storage.")
                fail(record, message: message)
            }
        }
    }

    private func prepare(_ record: PendingOfflineVideo) async throws {
        let source = try await resolve(record.id, record.quality)
        try Task.checkCancellation()
        let directory = draft(for: record)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var prepared = record
        prepared.needsAudio = source.audio != nil
        prepared.chunkSize = chunkSize
        var tasks: [URLSessionDownloadTask] = []
        var partTaskIDs: [String: Int] = [:]
        do {
            let videoPlan = try makeTasks(source.video, track: .video, record: record)
            prepared.videoPartCount = videoPlan.partCount
            prepared.videoBytes = videoPlan.expectedBytes
            if videoPlan.tasks.count == 1, videoPlan.partCount == nil {
                prepared.videoTaskID = videoPlan.tasks[0].taskIdentifier
            }
            for (key, task) in zip(videoPlan.keys, videoPlan.tasks) {
                partTaskIDs[key.description] = task.taskIdentifier
            }
            tasks.append(contentsOf: videoPlan.tasks)

            if let audio = source.audio {
                let audioPlan = try makeTasks(audio, track: .audio, record: record)
                prepared.audioPartCount = audioPlan.partCount
                prepared.audioBytes = audioPlan.expectedBytes
                if audioPlan.tasks.count == 1, audioPlan.partCount == nil {
                    prepared.audioTaskID = audioPlan.tasks[0].taskIdentifier
                }
                for (key, task) in zip(audioPlan.keys, audioPlan.tasks) {
                    partTaskIDs[key.description] = task.taskIdentifier
                }
                tasks.append(contentsOf: audioPlan.tasks)
            }
            if !partTaskIDs.isEmpty {
                prepared.partTaskIDs = partTaskIDs
            }
            try commit(pending.map { $0.attempt == record.attempt ? prepared : $0 })
        } catch {
            tasks.forEach { $0.cancel() }
            throw error
        }
        tasks.forEach { $0.resume() }
        update(record.id, state: transferState(for: prepared))
    }

    private struct TrackTaskPlan {
        let keys: [OfflineTransferKey]
        let tasks: [URLSessionDownloadTask]
        let partCount: Int?
        let expectedBytes: Int64?
    }

    private func makeTasks(_ source: OfflineTrackSource, track: OfflineTrack, record: PendingOfflineVideo) throws -> TrackTaskPlan {
        if source.url.isFileURL {
            let key = OfflineTransferKey(attempt: record.attempt, track: track)
            try FileManager.default.copyItem(at: source.url, to: key.location(in: directory))
            return TrackTaskPlan(keys: [], tasks: [], partCount: nil, expectedBytes: nil)
        }
        if source.supportsRangeQuery, let total = source.expectedBytes, total > chunkSize {
            let count = Int((total + chunkSize - 1) / chunkSize)
            var keys: [OfflineTransferKey] = []
            var tasks: [URLSessionDownloadTask] = []
            keys.reserveCapacity(count)
            tasks.reserveCapacity(count)
            for index in 0..<count {
                let start = Int64(index) * chunkSize
                let end = min(start + chunkSize - 1, total - 1)
                let chunkURL = Self.rangeURL(from: source.url, start: start, end: end)
                let key = OfflineTransferKey(attempt: record.attempt, track: track, part: index)
                keys.append(key)
                tasks.append(transfer.makeTask(chunkURL, key: key, wifiOnly: record.wifiOnly == true))
            }
            return TrackTaskPlan(keys: keys, tasks: tasks, partCount: count, expectedBytes: total)
        }
        let key = OfflineTransferKey(attempt: record.attempt, track: track)
        let requestURL: URL
        if source.supportsRangeQuery, let total = source.expectedBytes, total > 0 {
            requestURL = Self.rangeURL(from: source.url, start: 0, end: total - 1)
        } else {
            requestURL = source.url
        }
        return TrackTaskPlan(
            keys: [key],
            tasks: [transfer.makeTask(requestURL, key: key, wifiOnly: record.wifiOnly == true)],
            partCount: nil,
            expectedBytes: source.expectedBytes
        )
    }

    nonisolated static func rangeURL(from url: URL, start: Int64, end: Int64) -> URL {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        var items = components.queryItems ?? []
        items.removeAll { $0.name == "range" }
        items.append(URLQueryItem(name: "range", value: "\(start)-\(end)"))
        components.queryItems = items
        return components.url ?? url
    }

    private func key(forTaskID identifier: Int) -> OfflineTransferKey? {
        for record in pending where record.failure == nil {
            if record.videoTaskID == identifier { return OfflineTransferKey(attempt: record.attempt, track: .video) }
            if record.audioTaskID == identifier { return OfflineTransferKey(attempt: record.attempt, track: .audio) }
            if let mapping = record.partTaskIDs,
               let match = mapping.first(where: { $0.value == identifier }),
               let key = OfflineTransferKey(match.key) {
                return key
            }
        }
        return nil
    }

    private func receive(_ event: OfflineTransferSession.Event) {
        let key: OfflineTransferKey
        switch event {
        case let .progress(value, _, _), let .finished(value), let .failed(value): key = value
        }
        guard let record = pending.first(where: { $0.attempt == key.attempt && $0.failure == nil }),
              record.tracks?.contains(key.track) == true else { return }
        switch event {
        case let .progress(_, received, expected):
            let effectiveExpected = expected > 0 ? expected : (record.expectedBytes(for: key) ?? expected)
            progress[key] = (received, effectiveExpected)
        case .finished:
            break
        case .failed:
            if !staged(key) && !staged(OfflineTransferKey(attempt: record.attempt, track: key.track)) {
                fail(record, message: String(localized: "Download interrupted. Check your connection and try again."))
            }
            return
        }
        guard operations[record.attempt] == nil else { return }
        update(record.id, state: transferState(for: record))
        advance(record)
    }

    private func transferState(for record: PendingOfflineVideo) -> OfflineJob.State {
        guard let tracks = record.tracks else { return .queued }
        let allReady = tracks.allSatisfy { track in
            let combinedKey = OfflineTransferKey(attempt: record.attempt, track: track)
            if staged(combinedKey) { return true }
            return record.keys(for: track).allSatisfy(staged)
        }
        if allReady { return .awaitingPreparation }

        var counts: [(received: Int64, expected: Int64)] = []
        var totalUnits = 0
        for track in tracks {
            let combinedKey = OfflineTransferKey(attempt: record.attempt, track: track)
            if let size = try? OfflineMediaExporter.fileSize(combinedKey.location(in: directory)), size > 0 {
                counts.append((size, size))
                totalUnits += 1
                continue
            }
            let keys = record.keys(for: track)
            totalUnits += keys.count
            for key in keys {
                if let size = try? OfflineMediaExporter.fileSize(key.location(in: directory)), size > 0 {
                    counts.append((size, size))
                } else if let current = progress[key] {
                    counts.append(current)
                } else if let expected = record.expectedBytes(for: key) {
                    counts.append((0, expected))
                }
            }
        }
        return .downloading(percent: OfflineTransferProgress.percent(counts, trackCount: totalUnits))
    }

    private func staged(_ key: OfflineTransferKey) -> Bool {
        FileManager.default.fileExists(atPath: key.location(in: directory).path)
    }

    private func fail(_ record: PendingOfflineVideo, message: String) {
        guard let index = pending.firstIndex(where: { $0.attempt == record.attempt && $0.failure == nil }) else { return }
        let current = pending[index]
        pending[index].failure = message
        try? commit(pending)
        discard(current)
        update(record.id, state: .failed(message))
    }

    private func discard(_ record: PendingOfflineVideo) {
        operations[record.attempt]?.cancel()
        restoring.remove(record.attempt)
        progress = progress.filter { $0.key.attempt != record.attempt }
        try? FileManager.default.removeItem(at: draft(for: record))
        guard record.tracks != nil else { return }
        let knownTaskIDs = Set(
            [record.videoTaskID, record.audioTaskID].compactMap { $0 }
                + (record.partTaskIDs?.values.map { $0 } ?? [])
        )
        Task {
            for task in await transfer.tasks() where OfflineTransferKey(task.taskDescription)?.attempt == record.attempt
                || knownTaskIDs.contains(task.taskIdentifier) {
                task.cancel()
            }
        }
    }

    private func finish(_ record: PendingOfflineVideo) async throws -> OfflineVideo {
        let files = FileManager.default
        let draft = draft(for: record)
        let input = draft.appending(path: OfflineTrack.video.filename)
        let audio = record.needsAudio == true ? draft.appending(path: OfflineTrack.audio.filename) : nil
        let output = draft.appending(path: record.quality.isAudioOnly ? "video.m4a" : "video.mp4")

        try await Self.assembleChunksIfNeeded(in: draft, track: .video, partCount: record.partCount(for: .video))
        if record.needsAudio == true {
            try await Self.assembleChunksIfNeeded(in: draft, track: .audio, partCount: record.partCount(for: .audio))
        }

        let byteCount = try await OfflineMediaExporter.prepare(
            videoInput: input, audioInput: audio, output: output, quality: record.quality
        )

        let saved = OfflineVideo(video: record.video, quality: record.quality, byteCount: byteCount, musicTrack: record.musicTrack)
        try JSONEncoder().encode(saved).write(to: draft.appending(path: "video.json"), options: .atomic)
        let target = folder(for: record.id)
        try Task.checkCancellation()
        if record.replacesExisting == true {
            // Both folders are on the same volume. The old directory stays visible until the swap.
            guard renameatx_np(AT_FDCWD, draft.path, AT_FDCWD, target.path, UInt32(RENAME_SWAP)) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            try? files.removeItem(at: draft)
        } else {
            try files.moveItem(at: draft, to: target)
        }
        for track in OfflineTrack.allCases { try? files.removeItem(at: target.appending(path: track.filename)) }
        return saved
    }

    static func assembleChunksIfNeeded(in draft: URL, track: OfflineTrack, partCount: Int?) async throws {
        guard let partCount, partCount > 1 else { return }
        let destination = draft.appending(path: track.filename)
        if FileManager.default.fileExists(atPath: destination.path) { return }
        try await Task.detached(priority: .userInitiated) {
            let files = FileManager.default
            let parts = (0..<partCount).map { draft.appending(path: "\(track.filename).part-\($0)") }
            guard parts.allSatisfy({ files.fileExists(atPath: $0.path) }) else {
                throw OfflineError.invalidMedia
            }
            let staging = draft.appending(path: "\(track.filename).assembling")
            if files.fileExists(atPath: staging.path) { try files.removeItem(at: staging) }
            try files.copyItem(at: parts[0], to: staging)
            let writer = try FileHandle(forWritingTo: staging)
            var completed = false
            defer {
                try? writer.close()
                if !completed { try? files.removeItem(at: staging) }
            }
            try writer.seekToEnd()
            for part in parts.dropFirst() {
                try Task.checkCancellation()
                let reader = try FileHandle(forReadingFrom: part)
                defer { try? reader.close() }
                while let chunk = try reader.read(upToCount: 1024 * 1024), !chunk.isEmpty {
                    try writer.write(contentsOf: chunk)
                }
            }
            try writer.close()
            try files.moveItem(at: staging, to: destination)
            completed = true
            for part in parts { try? files.removeItem(at: part) }
        }.value
    }

    private var manifest: URL { directory.appending(path: "jobs.json") }

    private func commit(_ records: [PendingOfflineVideo]) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var offlineDirectory = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? offlineDirectory.setResourceValues(values)
        try JSONEncoder().encode(records).write(to: manifest, options: .atomic)
        pending = records
        errorMessage = nil
    }

    private func draft(for record: PendingOfflineVideo) -> URL {
        OfflineTransferKey.folder(in: directory, attempt: record.attempt)
    }

    private func update(_ id: String, state: OfflineJob.State) {
        if let index = jobs.firstIndex(where: { $0.id == id }), jobs[index].state != state {
            jobs[index].state = state
        }
    }

    private func folder(for id: String) -> URL { directory.appending(path: id, directoryHint: .isDirectory) }
}

enum OfflineTransferProgress {
    static func percent(_ counts: [(received: Int64, expected: Int64)], trackCount: Int) -> Int? {
        guard counts.count == trackCount, trackCount > 0,
              counts.allSatisfy({ $0.expected > 0 }) else { return nil }
        let received = counts.reduce(0.0) { $0 + Double(max(0, min($1.received, $1.expected))) }
        let total = counts.reduce(0.0) { $0 + Double($1.expected) }
        return min(99, Int(received / total * 100))
    }
}
