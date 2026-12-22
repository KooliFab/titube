import Foundation
import Observation

public enum OfflineQuality: String, CaseIterable, Codable, Sendable {
    case original, standard, compact, veryLow, audioOnly

    public var isAudioOnly: Bool { self == .audioOnly }

    public var title: String {
        switch self {
        case .original: String(localized: "Original quality")
        case .standard: String(localized: "Compressed · 720p max")
        case .compact: String(localized: "Compact · 480p max")
        case .veryLow: String(localized: "Very compact · 144p max")
        case .audioOnly: String(localized: "Audio only · M4A")
        }
    }

    public var shortLabel: String {
        switch self {
        case .original: String(localized: "Source")
        case .standard: "720p"
        case .compact: "480p"
        case .veryLow: "144p"
        case .audioOnly: "M4A"
        }
    }

    public var maximumHeight: Int? {
        switch self {
        case .original: nil
        case .standard: 720
        case .compact: 480
        case .veryLow: 144
        case .audioOnly: nil
        }
    }
}

public struct OfflineVideo: Identifiable, Codable, Sendable {
    public let video: VideoSummary
    public let quality: OfflineQuality
    public let byteCount: Int64
    public let savedAt: Date
    public var musicTrack: MusicTrack?

    public var id: String { video.id }

    public init(video: VideoSummary, quality: OfflineQuality, byteCount: Int64, savedAt: Date = .now, musicTrack: MusicTrack? = nil) {
        self.musicTrack = musicTrack
        self.video = video
        self.quality = quality
        self.byteCount = byteCount
        self.savedAt = savedAt
    }
}

public struct OfflineJob: Identifiable, Sendable {
    public enum State: Equatable, Sendable {
        case queued, downloading(percent: Int?), awaitingPreparation, compressing, failed(String)

        public var message: String {
            switch self {
            case .queued: String(localized: "Queued")
            case let .downloading(percent):
                percent.map { String(localized: "Downloading · \($0)%") } ?? String(localized: "Downloading…")
            case .awaitingPreparation: String(localized: "Downloaded · preparing on reopen")
            case .compressing: String(localized: "Compressing…")
            case let .failed(message): message
            }
        }

        public var canRetry: Bool {
            if case .failed = self { return true }
            return false
        }

        public var isDownloading: Bool {
            if case .downloading = self { return true }
            return false
        }

        public var fractionCompleted: Double? {
            guard case let .downloading(percent?) = self else { return nil }
            return Double(percent) / 100
        }
    }

    public let video: VideoSummary
    public let quality: OfflineQuality
    public var state: State
    public var musicTrack: MusicTrack?

    public var id: String { video.id }

    public let replacesExisting: Bool

    public init(video: VideoSummary, quality: OfflineQuality, state: State, replacesExisting: Bool = false, musicTrack: MusicTrack? = nil) {
        self.musicTrack = musicTrack
        self.video = video
        self.quality = quality
        self.state = state
        self.replacesExisting = replacesExisting
    }
}

@MainActor
public protocol OfflineLibrary: AnyObject, Observable, Sendable {
    var savedVideos: [OfflineVideo] { get }
    var jobs: [OfflineJob] { get }
    var errorMessage: String? { get }
    func enqueue(_ video: VideoSummary, quality: OfflineQuality)
    /// Queues a download that, when `wifiOnly`, waits for Wi-Fi instead of using cellular data.
    func enqueue(_ video: VideoSummary, quality: OfflineQuality, wifiOnly: Bool)
    func enqueueMusic(_ track: MusicTrack, automatic: Bool)
    func includeInMusic(videoID: String)
    var excludedMusicIDs: Set<String> { get }
    var canUndoMusicRemoval: Bool { get }
    func undoMusicRemoval()
    func removeMusic(ids: Set<String>)
    func replace(_ video: VideoSummary, quality: OfflineQuality)
    func cancel(videoID: String)
    func remove(videoID: String)
    func setForeground(_ foreground: Bool)
}

public extension OfflineLibrary {
    var musicDownloads: [OfflineVideo] {
        var seen = Set<String>()
        return savedVideos.filter { $0.quality.isAudioOnly && $0.musicTrack?.id == $0.id && seen.insert($0.id).inserted }
    }
    var downloadedTracks: [MusicTrack] { musicDownloads.compactMap(\.musicTrack) }
    var excludedMusicIDs: Set<String> { [] }
    var canUndoMusicRemoval: Bool { false }
    func undoMusicRemoval() {}
    func removeMusic(ids: Set<String>) { for id in ids { remove(videoID: id) } }
    func includeInMusic(videoID: String) {}
    func enqueueMusic(_ track: MusicTrack, automatic: Bool = false) {
        enqueue(track.videoSummary, quality: .audioOnly, wifiOnly: automatic)
    }
    func setForeground(_ foreground: Bool) {}

    func enqueue(_ video: VideoSummary, quality: OfflineQuality, wifiOnly: Bool) {
        enqueue(video, quality: quality)
    }

    func retry(_ job: OfflineJob) {
        if let track = job.musicTrack {
            enqueueMusic(track, automatic: false)
        } else if job.replacesExisting {
            replace(job.video, quality: job.quality)
        } else {
            enqueue(job.video, quality: job.quality)
        }
    }
}
