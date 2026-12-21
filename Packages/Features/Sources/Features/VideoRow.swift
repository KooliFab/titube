import Core
import DesignSystem
import SwiftUI

public struct VideoRow: View {
    public let video: VideoSummary
    private let library: (any WatchLaterStore)?
    private let positionStore: (any PlaybackPositionStore)?
    private let onPlay: () -> Void
    private let onOpenChannel: (() -> Void)?
    @Environment(\.offlineLibrary) private var offline

    public init(
        video: VideoSummary,
        library: (any LibraryStore)? = nil,
        onOpenChannel: (() -> Void)? = nil,
        onPlay: @escaping () -> Void
    ) {
        self.video = video
        self.library = library
        self.positionStore = library
        self.onOpenChannel = onOpenChannel
        self.onPlay = onPlay
    }

    public init(
        video: VideoSummary,
        library: (any WatchLaterStore)? = nil,
        onPlay: @escaping () -> Void
    ) {
        self.video = video
        self.library = library
        self.positionStore = library as? (any PlaybackPositionStore)
        self.onOpenChannel = nil
        self.onPlay = onPlay
    }

    public var body: some View {
        WithOriginalVideoTitle(video) { row($0) }
    }

    @ViewBuilder private func row(_ video: VideoSummary) -> some View {
        let savedLater = library?.isInWatchLater(videoID: video.id) ?? false
        let savedOffline = offline?.savedVideos.contains(where: { $0.id == video.id }) ?? false
        let watchProgress = VideoMetadataFormatter.watchFraction(
            position: positionStore?.position(videoID: video.id),
            duration: video.duration
        )

        VideoCompactRow(
            video: video,
            watchProgress: watchProgress,
            isSavedOffline: savedOffline,
            isInWatchLater: savedLater,
            showTrailingMenu: true,
            onPlay: onPlay
        ) {
            VideoQuickActionsMenu(
                video: video,
                library: library,
                offline: offline,
                onOpenChannel: onOpenChannel
            )
        }
        .padding(.vertical, 3)
    }

    static func durationText(_ seconds: TimeInterval?) -> String? {
        VideoMetadataFormatter.durationText(seconds)
    }

    static func metadata(_ video: VideoSummary, now: Date = .now) -> String {
        VideoMetadataFormatter.metadata(video, now: now)
    }
}

struct VideoQuickActionsMenu: View {
    let video: VideoSummary
    let library: (any WatchLaterStore)?
    let offline: (any OfflineLibrary)?
    let onOpenChannel: (() -> Void)?
    @Environment(\.presentTVReceiver) private var presentTVReceiver
    @Environment(\.openVideoTab) private var openVideoTab

    var body: some View {
        if let openVideoTab {
            Button("Open in Tab", systemImage: "plus.rectangle.on.rectangle") { openVideoTab(video, inBackground: false) }
            Button("Open in Background Tab", systemImage: "rectangle.stack.badge.plus") { openVideoTab(video, inBackground: true) }
        }
        if let presentTVReceiver {
            Button("Send to TV…", systemImage: "play.tv") { presentTVReceiver([video], false) }
        }
        if let library {
            let saved = library.isInWatchLater(videoID: video.id)
            Button {
                TiTubeHaptics.light()
                library.setWatchLater(!saved, video: video)
            } label: {
                Label(
                    saved ? String(localized: "Remove from Watch Later") : String(localized: "Watch Later"),
                    systemImage: saved ? "bookmark.slash" : "bookmark"
                )
            }
        }
        if let offline {
            if let saved = offline.savedVideos.first(where: { $0.id == video.id }) {
                DownloadReplacementAction(saved: saved, offline: offline)
            } else {
                Menu("Download", systemImage: "arrow.down.circle") {
                    DownloadFormatActions(video: video, offline: offline)
                }
            }
        }
        if let onOpenChannel, !video.channelID.isEmpty {
            Button(action: onOpenChannel) {
                Label("View channel", systemImage: "person.crop.circle")
            }
        }
        if let url = URL(string: "https://youtu.be/\(video.id)") {
            ShareLink(item: url, subject: Text(video.title)) {
                Label("Share", systemImage: "square.and.arrow.up")
            }
        }
    }
}

struct ChannelLabel: View {
    let channel: ChannelSummary
    var isSubscribed: Bool = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.pureBlackDarkMode) private var pureBlack

    var body: some View {
        HStack(spacing: 12) {
            ChannelAvatarView(url: channel.avatarURL, name: channel.name, size: 42)
            VStack(alignment: .leading, spacing: 2) {
                Text(channel.name.isEmpty ? channel.id : channel.name)
                    .font(.body.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if isSubscribed {
                    Text("Subscribed")
                        .font(.caption)
                        .foregroundStyle(Color.accentColor)
                }
            }
            Spacer()
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
    }
}

struct RetryRow: View {
    let message: String
    let action: () async -> Void
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.pureBlackDarkMode) private var pureBlack

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        HStack(spacing: 12) {
            Image(systemName: "wifi.exclamationmark")
                .font(.title3)
                .foregroundStyle(.orange)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Retry") {
                TiTubeHaptics.light()
                Task { await action() }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(14)
        .background(TiTubeColors.surface(colorScheme: colorScheme, pureBlack: pureBlack), in: shape)
        .overlay(shape.strokeBorder(TiTubeColors.hairline(colorScheme: colorScheme), lineWidth: 0.5))
    }
}
