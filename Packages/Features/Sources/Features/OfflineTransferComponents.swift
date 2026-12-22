import Core
import DesignSystem
import SwiftUI

public extension EnvironmentValues {
    @Entry var offlineLibrary: (any OfflineLibrary)? = nil
}

struct OfflineStorageSummaryRow: View {
    let count: Int
    let totalBytes: Int64

    var body: some View {
        HStack(spacing: 14) {
            SettingsRowIcon(symbol: "internaldrive.fill", color: .blue)
            VStack(alignment: .leading, spacing: 2) {
                Text(count == 1 ? String(localized: "1 saved video") : String(localized: "\(count) saved videos"))
                    .font(.subheadline.weight(.semibold))
                Text("Storage used: \(ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
    }
}

struct OfflineJobRow: View {
    let job: OfflineJob
    let offline: any OfflineLibrary

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VideoThumbnailView(video: job.video, cornerRadius: 8)
                .frame(width: 104)

            VStack(alignment: .leading, spacing: 6) {
                WithOriginalVideoTitle(job.video) { Text(verbatim: $0.title) }
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                Text(job.state.message)
                    .font(.caption)
                    .foregroundStyle(job.state.canRetry ? .red : .secondary)
                if job.state.isDownloading {
                    ProgressView(value: job.state.fractionCompleted)
                        .progressViewStyle(.linear)
                        .accessibilityLabel("Download progress")
                        .accessibilityIdentifier("offline.progress")
                }
                HStack(spacing: 8) {
                    if job.state.canRetry {
                        Button("Retry") { offline.retry(job) }
                            .buttonStyle(.borderedProminent)
                        Button("Remove", role: .destructive) { offline.cancel(videoID: job.id) }
                            .buttonStyle(.bordered)
                    } else {
                        Button("Cancel") {
                            TiTubeHaptics.light()
                            offline.cancel(videoID: job.id)
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .controlSize(.small)
            }
        }
    }
}

/// Adaptive view for Offline downloads & saved videos.
struct OfflineCollectionContent: View {
    let offline: any OfflineLibrary
    let library: (any LibraryStore)?
    let useGrid: Bool
    let bottomInset: CGFloat
    let onPlay: (OfflineVideo) -> Void
    let onOpenChannel: ((ChannelSummary) -> Void)?
    @Environment(\.platformPolicy) private var policy
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.pureBlackDarkMode) private var pureBlack

    @State private var trackForPlaylist: MusicTrack?
    @Environment(\.presentTVReceiver) private var presentTVReceiver

    @ViewBuilder private func savedActions(_ saved: OfflineVideo, video: VideoSummary) -> some View {
        DownloadReplacementAction(saved: saved, offline: offline)
        if saved.quality.isAudioOnly, library is any MusicLibraryStore {
            if saved.musicTrack == nil {
                Button("Add to My Music", systemImage: "music.note.list") {
                    offline.includeInMusic(videoID: saved.id)
                }
            }
            Button("Add to playlist…", systemImage: "music.note.list") {
                trackForPlaylist = MusicTrack(video: saved.video)
            }
        }
        if let presentTVReceiver {
            Button("Send to TV…", systemImage: "tv") { presentTVReceiver([video], false) }
        }
    }

    private var totalBytes: Int64 {
        offline.savedVideos.reduce(0) { $0 + $1.byteCount }
    }

    private func channelAction(
        for video: VideoSummary,
        subscriptionsByID: [String: ChannelSummary]
    ) -> (() -> Void)? {
        guard let onOpenChannel, !video.channelID.isEmpty else { return nil }
        let channel = subscriptionsByID[video.channelID]
            ?? ChannelSummary(id: video.channelID, name: video.channelName)
        return { onOpenChannel(channel) }
    }

    var body: some View {
        collection.sheet(item: $trackForPlaylist) { track in
            if let store = library as? any MusicLibraryStore {
                AddToMusicPlaylistSheet(track: track, musicLibrary: store)
            }
        }
    }

    @ViewBuilder private var collection: some View {
        if offline.savedVideos.isEmpty && offline.jobs.isEmpty && offline.errorMessage == nil {
            ContentUnavailableView(
                "No downloads",
                systemImage: "arrow.down.circle",
                description: Text("Download a video or its audio from any thumbnail or the player to enjoy it offline.")
            )
            .padding(.bottom, bottomInset)
        } else if useGrid {
            wideGridBody
        } else {
            compactListBody
        }
    }

    private var compactListBody: some View {
        List {
            if let error = offline.errorMessage {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.red)
                }
            }

            if !offline.jobs.isEmpty {
                Section("Downloads in progress") {
                    ForEach(offline.jobs) { job in
                        OfflineJobRow(job: job, offline: offline)
                            .padding(.vertical, 4)
                    }
                }
            }

            if !offline.savedVideos.isEmpty {
                Section {
                    OfflineStorageSummaryRow(count: offline.savedVideos.count, totalBytes: totalBytes)
                        .padding(.vertical, 2)
                }
            }

            if !offline.savedVideos.isEmpty {
                Section(policy.onThisDeviceTitle) {
                    ForEach(offline.savedVideos) { saved in
                        let sizeText = ByteCountFormatter.string(fromByteCount: saved.byteCount, countStyle: .file)
                        WithOriginalVideoTitle(saved.video) { video in
                            VideoCompactRow(
                                video: video,
                                isSavedOffline: true,
                                extraBadge: "\(saved.quality.shortLabel) · \(sizeText)",
                                showTrailingMenu: true
                            ) {
                                onPlay(saved)
                            } actionsMenu: {
                                savedActions(saved, video: video)
                                Button(policy.removeFromDeviceTitle, systemImage: "trash", role: .destructive) {
                                    TiTubeHaptics.warning()
                                    offline.remove(videoID: saved.id)
                                }
                            }
                        }
                        .padding(.vertical, 2)
                        .swipeActions(allowsFullSwipe: false) {
                            Button("Delete", role: .destructive) {
                                TiTubeHaptics.warning()
                                offline.remove(videoID: saved.id)
                            }
                        }
                        .accessibilityAction(named: Text(policy.removeFromDeviceTitle)) {
                            offline.remove(videoID: saved.id)
                        }
                    }
                }
            }
        }
        .titubeCollectionListStyle()
        .contentMargins(.bottom, bottomInset, for: .scrollContent)
    }

    private var wideGridBody: some View {
        let cardShape = RoundedRectangle(cornerRadius: TiTubeRadius.card, style: .continuous)
        let subscriptionsByID = Dictionary(
            (library?.subscriptions() ?? []).map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let error = offline.errorMessage {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.red)
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(TiTubeColors.surface(colorScheme: colorScheme, pureBlack: pureBlack), in: cardShape)
                }

                if !offline.jobs.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Downloads in progress")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .textCase(.uppercase)
                        VStack(spacing: 10) {
                            ForEach(offline.jobs) { job in
                                OfflineJobRow(job: job, offline: offline)
                                    .padding(12)
                                    .background(TiTubeColors.surface(colorScheme: colorScheme, pureBlack: pureBlack), in: cardShape)
                                    .overlay(cardShape.strokeBorder(TiTubeColors.hairline(colorScheme: colorScheme), lineWidth: 0.5))
                            }
                        }
                    }
                }

                if !offline.savedVideos.isEmpty {
                    OfflineStorageSummaryRow(count: offline.savedVideos.count, totalBytes: totalBytes)
                        .padding(14)
                        .background(TiTubeColors.surface(colorScheme: colorScheme, pureBlack: pureBlack), in: cardShape)
                        .overlay(cardShape.strokeBorder(TiTubeColors.hairline(colorScheme: colorScheme), lineWidth: 0.5))
                }

                if !offline.savedVideos.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(policy.onThisDeviceTitle)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .textCase(.uppercase)
                        AdaptiveVideoGrid(offline.savedVideos, minColumnWidth: 260, maxColumnWidth: 350, spacing: 16) { saved in
                            let sizeText = ByteCountFormatter.string(fromByteCount: saved.byteCount, countStyle: .file)
                            let progress = VideoMetadataFormatter.watchFraction(
                                position: library?.position(videoID: saved.video.id),
                                duration: saved.video.duration
                            )
                            WithOriginalVideoTitle(saved.video) { video in
                                VideoCardView(
                                    video: video,
                                    channelAvatarURL: subscriptionsByID[saved.video.channelID]?.avatarURL,
                                    watchProgress: progress,
                                    isSavedOffline: true,
                                    isInWatchLater: library?.isInWatchLater(videoID: saved.video.id) ?? false,
                                    onPlay: { onPlay(saved) },
                                    onOpenChannel: channelAction(for: saved.video, subscriptionsByID: subscriptionsByID)
                                ) {
                                    savedActions(saved, video: video)
                                    Text("\(saved.quality.shortLabel) · \(sizeText)")
                                    Divider()
                                    Button(policy.removeFromDeviceTitle, systemImage: "trash", role: .destructive) {
                                        TiTubeHaptics.warning()
                                        offline.remove(videoID: saved.id)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)
            .padding(.bottom, 24)
        }
        .contentMargins(.bottom, bottomInset, for: .scrollContent)
    }
}
