import Core
import SwiftUI

public struct VideoCompactRow<ActionsMenu: View>: View {
    private let video: VideoSummary
    private let watchProgress: Double?
    private let isSavedOffline: Bool
    private let isInWatchLater: Bool
    private let extraBadge: String?
    private let showTrailingMenu: Bool
    private let accessibilityID: String
    private let onPlay: () -> Void
    private let actionsMenu: () -> ActionsMenu
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.openVideoTab) private var openVideoTab
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.pureBlackDarkMode) private var pureBlack

    public init(
        video: VideoSummary,
        watchProgress: Double? = nil,
        isSavedOffline: Bool = false,
        isInWatchLater: Bool = false,
        extraBadge: String? = nil,
        showTrailingMenu: Bool = true,
        accessibilityID: String? = nil,
        onPlay: @escaping () -> Void,
        @ViewBuilder actionsMenu: @escaping () -> ActionsMenu
    ) {
        self.video = video
        self.watchProgress = watchProgress
        self.isSavedOffline = isSavedOffline
        self.isInWatchLater = isInWatchLater
        self.extraBadge = extraBadge
        self.showTrailingMenu = showTrailingMenu
        self.accessibilityID = accessibilityID ?? ("video." + video.id)
        self.onPlay = onPlay
        self.actionsMenu = actionsMenu
    }

    public var body: some View {
        HStack(alignment: .top, spacing: 6) {
            Button {
                playOrOpenInBackground(video, opener: openVideoTab, play: onPlay)
            } label: {
                let layout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                    : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
                layout {
                    VideoThumbnailView(
                        video: video,
                        cornerRadius: TiTubeRadius.compactThumbnail,
                        watchProgress: watchProgress,
                        isSavedOffline: isSavedOffline,
                        isInWatchLater: isInWatchLater
                    )
                    .frame(width: typeSize.isAccessibilitySize ? nil : 144)

                    VStack(alignment: .leading, spacing: 4) {
                        Text(video.title.isEmpty ? String(localized: "Untitled video") : video.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                            .multilineTextAlignment(.leading)

                        if !video.channelName.isEmpty {
                            Text(verbatim: video.channelName)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        let metadata = VideoMetadataFormatter.metadata(video)
                        if !metadata.isEmpty {
                            Text(verbatim: metadata)
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                        }

                        if let extraBadge, !extraBadge.isEmpty {
                            Text(verbatim: extraBadge)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(
                                    TiTubeColors.secondarySurface(colorScheme: colorScheme, pureBlack: pureBlack),
                                    in: Capsule()
                                )
                                .padding(.top, 2)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(TiTubePressStyle(scale: 0.985))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(accessibilityID)

            if showTrailingMenu {
                Menu {
                    actionsMenu()
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 32, height: 34)
                        .contentShape(Rectangle())
                }
                .titubeBorderlessMenu()
                .accessibilityLabel("More actions for \(video.title)")
            }
        }
        .contextMenu {
            actionsMenu()
        }
    }
}

public extension VideoCompactRow where ActionsMenu == EmptyView {
    init(
        video: VideoSummary,
        watchProgress: Double? = nil,
        isSavedOffline: Bool = false,
        isInWatchLater: Bool = false,
        extraBadge: String? = nil,
        accessibilityID: String? = nil,
        onPlay: @escaping () -> Void
    ) {
        self.init(
            video: video,
            watchProgress: watchProgress,
            isSavedOffline: isSavedOffline,
            isInWatchLater: isInWatchLater,
            extraBadge: extraBadge,
            showTrailingMenu: false,
            accessibilityID: accessibilityID,
            onPlay: onPlay
        ) {
            EmptyView()
        }
    }
}

public struct SkeletonVideoRow: View {
    @State private var pulse = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.pureBlackDarkMode) private var pureBlack
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init() {}

    public var body: some View {
        let block = TiTubeColors.secondarySurface(colorScheme: colorScheme, pureBlack: pureBlack)
        HStack(alignment: .top, spacing: 12) {
            RoundedRectangle(cornerRadius: TiTubeRadius.compactThumbnail, style: .continuous)
                .fill(block)
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .frame(width: 144)
            VStack(alignment: .leading, spacing: 7) {
                RoundedRectangle(cornerRadius: 4).fill(block).frame(height: 14)
                RoundedRectangle(cornerRadius: 4).fill(block).frame(width: 120, height: 12)
                RoundedRectangle(cornerRadius: 4).fill(block).frame(width: 90, height: 10)
            }
        }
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
