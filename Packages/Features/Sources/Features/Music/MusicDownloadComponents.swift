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

/// The audio downloads waiting, running or failed, so they can be followed from the Music tab.
struct MusicDownloadsSection: View {
    let jobs: [OfflineJob]
    @Environment(\.offlineLibrary) private var offline
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.pureBlackDarkMode) private var pureBlack
    @State private var showAll = false

    private static let previewCount = 5

    var body: some View {
        if let offline, !jobs.isEmpty {
            let failed = jobs.filter(\.state.canRetry)
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Downloads")
                        .font(.title3.weight(.bold))
                    Text(verbatim: "\(jobs.count)")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if !failed.isEmpty {
                        Button("Retry failed") {
                            TiTubeHaptics.light()
                            for job in failed { offline.retry(job) }
                        }
                        .font(.caption.weight(.semibold))
                    }
                    Menu {
                        Button("Cancel all downloads", systemImage: "xmark.circle", role: .destructive) {
                            TiTubeHaptics.warning()
                            for job in jobs { offline.cancel(videoID: job.id) }
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .foregroundStyle(.secondary)
                            .frame(width: 44, height: 32)
                    }
                    .accessibilityLabel("Download options")
                }
                .padding(.horizontal, 16)

                VStack(spacing: 0) {
                    let visible = showAll ? jobs : Array(jobs.prefix(Self.previewCount))
                    ForEach(visible) { job in
                        row(job, offline: offline)
                        if job.id != visible.last?.id {
                            Divider().padding(.leading, 60)
                        }
                    }
                    if jobs.count > Self.previewCount {
                        Divider()
                        Button(showAll ? String(localized: "Show less") : String(localized: "Show all \(jobs.count)")) {
                            withAnimation(.snappy) { showAll.toggle() }
                        }
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                    }
                }
                .padding(.vertical, 4)
                .background(
                    TiTubeColors.surface(colorScheme: colorScheme, pureBlack: pureBlack),
                    in: RoundedRectangle(cornerRadius: TiTubeRadius.card, style: .continuous)
                )
                .padding(.horizontal, 16)
            }
            .accessibilityIdentifier("music.downloads")
        }
    }

    private func row(_ job: OfflineJob, offline: any OfflineLibrary) -> some View {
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
            .accessibilityLabel("Cancel download")
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}
