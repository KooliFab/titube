import Core
import DesignSystem
import SwiftUI

/// How much of a group of tracks is saved on the device, downloading, or failed.
struct MusicDownloadStatus: Equatable {
    var total = 0
    var saved = 0
    var active = 0
    var failed = 0

    init(tracks: [MusicTrack], savedIDs: Set<String>, jobs: [OfflineJob]) {
        let ids = Set(tracks.map(\.id))
        total = ids.count
        saved = ids.intersection(savedIDs).count
        let jobsByID = Dictionary(jobs.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for id in ids where !savedIDs.contains(id) {
            guard let job = jobsByID[id] else { continue }
            if job.state.canRetry { failed += 1 } else { active += 1 }
        }
    }

    @MainActor
    init(tracks: [MusicTrack], offline: any OfflineLibrary) {
        self.init(tracks: tracks, savedIDs: Set(offline.savedVideos.map(\.id)), jobs: offline.jobs)
    }

    var isComplete: Bool { total > 0 && saved == total }
    var remaining: Int { total - saved }
}

/// Saves the audio of a playlist, an album or the liked tracks, and shows how far the download got.
struct MusicDownloadButton: View {
    let tracks: [MusicTrack]
    @Environment(\.offlineLibrary) private var offline
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if let offline, !tracks.isEmpty {
            let status = MusicDownloadStatus(tracks: tracks, offline: offline)
            Button {
                TiTubeHaptics.medium()
                Self.download(tracks, offline: offline)
            } label: {
                HStack(spacing: 7) {
                    if status.active > 0 {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Image(systemName: status.isComplete ? "checkmark.circle.fill" : "arrow.down.circle")
                            .font(.system(size: 14, weight: .semibold))
                    }
                    Text(Self.title(for: status))
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(status.isComplete ? TiTubeColors.accent(colorScheme: colorScheme) : Color.primary)
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
                .background(
                    TiTubeColors.secondarySurface(colorScheme: colorScheme, pureBlack: false),
                    in: Capsule(style: .continuous)
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(TiTubeColors.hairline(colorScheme: colorScheme), lineWidth: 0.75)
                )
            }
            .buttonStyle(TiTubePressStyle(scale: 0.96))
            .disabled(status.isComplete || status.active > 0)
            .accessibilityIdentifier("music.download")
        }
    }

    static func title(for status: MusicDownloadStatus) -> String {
        if status.isComplete { return String(localized: "Downloaded") }
        if status.active > 0 { return String(localized: "Downloading \(status.saved)/\(status.total)") }
        if status.saved > 0 { return String(localized: "Download \(status.remaining) remaining") }
        return String(localized: "Download")
    }

    /// Queues the tracks that are not saved yet, and retries the ones that failed.
    @MainActor
    static func download(_ tracks: [MusicTrack], offline: any OfflineLibrary) {
        let saved = Set(offline.savedVideos.map(\.id))
        let jobs = Dictionary(offline.jobs.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<String>()
        for track in tracks where !saved.contains(track.id) && seen.insert(track.id).inserted {
            if let job = jobs[track.id] {
                if job.state.canRetry { offline.retry(job) }
            } else {
                offline.enqueue(track.videoSummary, quality: .audioOnly)
            }
        }
    }
}

/// Failed downloads that share the same error, shown as one line instead of one per track.
struct MusicDownloadFailureGroup: Identifiable, Equatable {
    let message: String
    let jobs: [OfflineJob]

    var id: String { message }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.message == rhs.message && lhs.jobs.map(\.id) == rhs.jobs.map(\.id)
    }

    /// Groups the failed jobs by error, the most common error first.
    static func groups(_ jobs: [OfflineJob]) -> [MusicDownloadFailureGroup] {
        var order: [String] = []
        var byMessage: [String: [OfflineJob]] = [:]
        for job in jobs {
            guard case let .failed(message) = job.state else { continue }
            if byMessage[message] == nil { order.append(message) }
            byMessage[message, default: []].append(job)
        }
        return order
            .map { MusicDownloadFailureGroup(message: $0, jobs: byMessage[$0] ?? []) }
            .sorted { $0.jobs.count > $1.jobs.count }
    }
}

/// One audio download waiting or running, with its progress and a cancel button.
struct MusicDownloadJobRow: View {
    let job: OfflineJob
    let offline: any OfflineLibrary
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 12) {
            MusicArtworkView(url: job.video.thumbnailURL, seed: job.id, cornerRadius: 8)
                .frame(width: 36, height: 36)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: job.video.title)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                if let fraction = job.state.fractionCompleted {
                    ProgressView(value: fraction)
                        .tint(TiTubeColors.accent(colorScheme: colorScheme))
                }
                Text(job.state.message)
                    .font(.caption)
                    .foregroundStyle(job.state.canRetry ? Color.red : Color.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if job.state.canRetry {
                Button {
                    offline.retry(job)
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .frame(width: 36, height: 36)
                }
                .accessibilityLabel("Retry")
            }
            Button {
                offline.cancel(videoID: job.id)
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
                    .frame(width: 36, height: 36)
            }
            .accessibilityLabel(job.state.canRetry ? "Remove" : "Cancel download")
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

/// A one-line summary of the audio downloads at the top of the library, shown only while something is
/// downloading or has failed. It opens the Downloads screen.
struct MusicDownloadsBanner: View {
    let jobs: [OfflineJob]
    let onOpen: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let failed = jobs.filter(\.state.canRetry).count
        let active = jobs.count - failed
        if !jobs.isEmpty {
            Button {
                TiTubeHaptics.light()
                onOpen()
            } label: {
                HStack(spacing: 10) {
                    if active > 0 {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "exclamationmark.triangle.fill")
                    }
                    Text(Self.title(active: active, failed: failed))
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.bold))
                }
                .foregroundStyle(active > 0 ? TiTubeColors.accent(colorScheme: colorScheme) : Color.red)
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .background(
                    (active > 0 ? TiTubeColors.accentTint(colorScheme: colorScheme) : Color.red.opacity(0.12)),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
            }
            .buttonStyle(TiTubePressStyle(scale: 0.98))
            .accessibilityIdentifier("music.downloads.banner")
        }
    }

    static func title(active: Int, failed: Int) -> String {
        switch (active, failed) {
        case (0, 1): String(localized: "1 download failed")
        case (0, _): String(localized: "\(failed) downloads failed")
        case (_, 0): active == 1 ? String(localized: "Downloading 1 track") : String(localized: "Downloading \(active) tracks")
        default: String(localized: "Downloading \(active) · \(failed) failed")
        }
    }
}
