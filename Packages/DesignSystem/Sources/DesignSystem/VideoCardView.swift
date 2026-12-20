import Core
import SwiftUI

public struct VideoCardView<ActionsMenu: View>: View {
    private let video: VideoSummary
    private let channelAvatarURL: URL?
    private let watchProgress: Double?
    private let isSavedOffline: Bool
    private let isInWatchLater: Bool
    private let compact: Bool
    private let onPlay: () -> Void
    private let onOpenChannel: (() -> Void)?
    private let actionsMenu: () -> ActionsMenu
    @Environment(\.openVideoTab) private var openVideoTab
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.pureBlackDarkMode) private var pureBlack

    public init(
        video: VideoSummary,
        channelAvatarURL: URL? = nil,
        watchProgress: Double? = nil,
        isSavedOffline: Bool = false,
        isInWatchLater: Bool = false,
        compact: Bool = false,
        onPlay: @escaping () -> Void,
        onOpenChannel: (() -> Void)? = nil,
        @ViewBuilder actionsMenu: @escaping () -> ActionsMenu
    ) {
        self.video = video
        self.channelAvatarURL = channelAvatarURL
        self.watchProgress = watchProgress
        self.isSavedOffline = isSavedOffline
        self.isInWatchLater = isInWatchLater
        self.compact = compact
        self.onPlay = onPlay
        self.onOpenChannel = onOpenChannel
        self.actionsMenu = actionsMenu
    }

    public var body: some View {
        let cornerRadius = compact ? TiTubeRadius.control : TiTubeRadius.card
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        VStack(alignment: .leading, spacing: compact ? 7 : 11) {
            Button {
                playOrOpenInBackground(video, opener: openVideoTab, play: onPlay)
            } label: {
                VideoThumbnailView(
                    video: video,
                    cornerRadius: compact ? TiTubeRadius.compactThumbnail : TiTubeRadius.thumbnail,
                    watchProgress: watchProgress,
                    isSavedOffline: isSavedOffline,
                    isInWatchLater: isInWatchLater
                )
            }
            .buttonStyle(TiTubePressStyle(scale: 0.985))
            .accessibilityIdentifier("video." + video.id)
            .accessibilityLabel(accessibilityTitle)

            if compact {
                compactDetailsRow
            } else {
                regularDetailsRow
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .padding(compact ? 7 : 10)
        .background(TiTubeColors.surface(colorScheme: colorScheme, pureBlack: pureBlack), in: shape)
        .overlay(shape.strokeBorder(TiTubeColors.hairline(colorScheme: colorScheme), lineWidth: 0.5))
        .titubeHoverSurface(cornerRadius: cornerRadius)
        .contextMenu {
            actionsMenu()
        }
    }

    private var regularDetailsRow: some View {
        HStack(alignment: .top, spacing: 11) {
            if let onOpenChannel, !video.channelID.isEmpty {
                Button(action: onOpenChannel) {
                    ChannelAvatarView(url: channelAvatarURL, name: video.channelName, size: 36)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open channel \(video.channelName)")
            } else {
                ChannelAvatarView(url: channelAvatarURL, name: video.channelName, size: 36)
            }

            Button {
                playOrOpenInBackground(video, opener: openVideoTab, play: onPlay)
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(video.title.isEmpty ? String(localized: "Untitled video") : video.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    let meta = VideoMetadataFormatter.metadata(video, includeChannel: true)
                    if !meta.isEmpty {
                        Text(verbatim: meta)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Menu {
                actionsMenu()
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 34, height: 34)
                    .contentShape(Rectangle())
            }
            .titubeBorderlessMenu()
            .accessibilityLabel("More actions for \(video.title)")
        }
        .padding(.horizontal, 4)
    }

    private var compactDetailsRow: some View {
        HStack(alignment: .top, spacing: 4) {
            Button {
                playOrOpenInBackground(video, opener: openVideoTab, play: onPlay)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(video.title.isEmpty ? String(localized: "Untitled video") : video.title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    let subtitle = !video.channelName.isEmpty
                        ? video.channelName
                        : VideoMetadataFormatter.metadata(video)
                    if !subtitle.isEmpty {
                        Text(verbatim: subtitle)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Menu {
                actionsMenu()
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .titubeBorderlessMenu()
            .accessibilityLabel("More actions for \(video.title)")
        }
        .padding(.horizontal, 2)
    }

    private var accessibilityTitle: String {
        var parts = [video.title.isEmpty ? String(localized: "Untitled video") : video.title]
        if !video.channelName.isEmpty { parts.append(video.channelName) }
        if let duration = VideoMetadataFormatter.durationText(video.duration) { parts.append(duration) }
        return parts.joined(separator: ", ")
    }
}

public struct SkeletonVideoCard: View {
    @State private var pulse = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.pureBlackDarkMode) private var pureBlack
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init() {}

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: TiTubeRadius.card, style: .continuous)
        let block = TiTubeColors.secondarySurface(colorScheme: colorScheme, pureBlack: pureBlack)
        VStack(alignment: .leading, spacing: 11) {
            RoundedRectangle(cornerRadius: TiTubeRadius.thumbnail, style: .continuous)
                .fill(block)
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
            HStack(alignment: .top, spacing: 11) {
                Circle()
                    .fill(block)
                    .frame(width: 36, height: 36)
                VStack(alignment: .leading, spacing: 7) {
                    RoundedRectangle(cornerRadius: 4).fill(block).frame(height: 14)
                    RoundedRectangle(cornerRadius: 4).fill(block).frame(width: 170, height: 12)
                }
            }
            .padding(.horizontal, 4)
        }
        .padding(10)
        .background(TiTubeColors.surface(colorScheme: colorScheme, pureBlack: pureBlack), in: shape)
        .opacity(pulse ? 0.55 : 1)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.95).repeatForever(autoreverses: true)) {
                pulse = true
            }
        }
        .accessibilityHidden(true)
    }
}
