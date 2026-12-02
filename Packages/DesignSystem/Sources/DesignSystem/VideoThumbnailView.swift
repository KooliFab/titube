import Core
import SwiftUI

public struct DurationBadge: View {
    private let text: String
    private let isLive: Bool

    public init(text: String, isLive: Bool = false) {
        self.text = text
        self.isLive = isLive
    }

    public var body: some View {
        Text(verbatim: text)
            .font(.caption2.weight(.semibold))
            .monospacedDigit()
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .foregroundStyle(.white)
            .background(
                isLive ? Color.red.opacity(0.92) : Color.black.opacity(0.76),
                in: RoundedRectangle(cornerRadius: TiTubeRadius.badge, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: TiTubeRadius.badge, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5)
            )
    }
}

public struct WatchProgressBar: View {
    private let fraction: Double

    public init(fraction: Double) {
        self.fraction = min(1, max(0, fraction))
    }

    public var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Rectangle()
                    .fill(Color.black.opacity(0.42))
                Rectangle()
                    .fill(Color.accentColor)
                    .frame(width: geometry.size.width * fraction)
            }
        }
        .frame(height: 3)
        .accessibilityHidden(true)
    }
}

public struct VideoThumbnailView: View {
    private let video: VideoSummary
    private let cornerRadius: CGFloat
    private let watchProgress: Double?
    private let isSavedOffline: Bool
    private let isInWatchLater: Bool
    @Environment(\.colorScheme) private var colorScheme

    public init(
        video: VideoSummary,
        cornerRadius: CGFloat = TiTubeRadius.thumbnail,
        watchProgress: Double? = nil,
        isSavedOffline: Bool = false,
        isInWatchLater: Bool = false
    ) {
        self.video = video
        self.cornerRadius = cornerRadius
        self.watchProgress = watchProgress
        self.isSavedOffline = isSavedOffline
        self.isInWatchLater = isInWatchLater
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        Color.clear
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .overlay {
                CachedArtwork(url: video.thumbnailURL, symbol: "play.rectangle")
            }
            .overlay(alignment: .topLeading) {
                if isSavedOffline || isInWatchLater {
                    HStack(spacing: 4) {
                        if isSavedOffline {
                            Image(systemName: "arrow.down.circle.fill")
                        }
                        if isInWatchLater {
                            Image(systemName: "bookmark.fill")
                        }
                    }
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                    .background(Color.black.opacity(0.68), in: Capsule())
                    .padding(7)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if let text = VideoMetadataFormatter.durationText(video.duration) {
                    DurationBadge(text: text)
                        .padding(.trailing, 7)
                        .padding(.bottom, watchProgress != nil ? 9 : 7)
                }
            }
            .overlay(alignment: .bottom) {
                if let watchProgress {
                    WatchProgressBar(fraction: watchProgress)
                }
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(TiTubeColors.hairline(colorScheme: colorScheme), lineWidth: 0.5))
    }
}

public struct SettingsRowIcon: View {
    private let symbol: String
    private let color: Color

    public init(symbol: String, color: Color) {
        self.symbol = symbol
        self.color = color
    }

    public var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 29, height: 29)
            .background(
                color.gradient,
                in: RoundedRectangle(cornerRadius: TiTubeRadius.settingsIcon, style: .continuous)
            )
            .accessibilityHidden(true)
    }
}
