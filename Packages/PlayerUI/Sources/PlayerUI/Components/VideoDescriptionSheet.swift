import Core
import DesignSystem
import SwiftUI

struct VideoDescriptionSheet: View {
    let video: VideoSummary
    let description: String
    let onSeek: (TimeInterval) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.pureBlackDarkMode) private var pureBlack
    @Environment(\.platformPolicy) private var policy

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(verbatim: video.title)
                        .font(.headline)

                    HStack(spacing: 12) {
                        if let views = VideoMetadataFormatter.viewCountText(video.viewCount) {
                            statPill(title: views, symbol: "eye")
                        }
                        if let date = VideoMetadataFormatter.relativeDateText(video.publishedAt) {
                            statPill(title: date, symbol: "calendar")
                        }
                    }

                    Divider()

                    let timestamps = TimestampParser.extract(from: description)
                    if !timestamps.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Timestamps")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.secondary)
                            TimestampChipsStrip(timestamps: timestamps) { seconds in
                                onSeek(seconds)
                                dismiss()
                            }
                        }
                        Divider()
                    }

                    Text(verbatim: description)
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(18)
            }
            .titubeCanvasBackground()
            .navigationTitle("Description")
            .titubeInlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .frame(
            minWidth: policy.isDesktop ? 460 : nil,
            minHeight: policy.isDesktop ? 420 : nil
        )
    }

    private func statPill(title: String, symbol: String) -> some View {
        Label(title, systemImage: symbol)
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                TiTubeColors.surface(colorScheme: colorScheme, pureBlack: pureBlack),
                in: Capsule()
            )
    }
}

struct TimestampChipsStrip: View {
    let timestamps: [TimestampMark]
    let onSelect: (TimeInterval) -> Void
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.pureBlackDarkMode) private var pureBlack

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(timestamps) { mark in
                    Button {
                        TiTubeHaptics.selection()
                        onSelect(mark.seconds)
                    } label: {
                        HStack(spacing: 6) {
                            Text(verbatim: mark.label)
                                .font(.caption.weight(.bold).monospacedDigit())
                                .foregroundStyle(Color.accentColor)
                            if !mark.title.isEmpty {
                                Text(verbatim: mark.title)
                                    .font(.caption)
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(
                            TiTubeColors.secondarySurface(colorScheme: colorScheme, pureBlack: pureBlack),
                            in: Capsule()
                        )
                        .overlay(
                            Capsule().strokeBorder(TiTubeColors.hairline(colorScheme: colorScheme), lineWidth: 0.5)
                        )
                    }
                    .buttonStyle(TiTubePressStyle(scale: 0.96))
                }
            }
        }
    }
}
