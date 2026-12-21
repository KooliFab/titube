import Core
import DesignSystem
import SwiftUI

private struct MiniOverlayButton: View {
    let label: LocalizedStringKey
    let symbol: String
    let id: String
    let alignment: Alignment
    let action: () -> Void

    var body: some View {
        Button {
            TiTubeHaptics.light()
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.white)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 32, height: 32)
                .titubeGlass(cornerRadius: 999, darkOverlay: true)
                .frame(width: 44, height: 44, alignment: alignment)
                .contentShape(Rectangle())
        }
        .buttonStyle(TiTubePressStyle(scale: 0.9))
        .help(label)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }
}

/// Segregated mini-player overlay: depends strictly on `PlaybackTransportControlling`.
struct MiniControls: View {
    let transport: any PlaybackTransportControlling
    let video: VideoSummary
    var showsTitleStrip: Bool = false
    var autoHideControlsUntilHover: Bool = false
    var onExpand: (() -> Void)? = nil
    var onTogglePiP: (() -> Void)? = nil
    var canTogglePiP: Bool = false
    @State private var isHovered = false

    private var progressFraction: Double {
        let d = transport.duration.isFinite ? max(0, transport.duration) : 0
        let p = transport.position.isFinite ? max(0, transport.position) : 0
        return d > 0 ? min(1, max(0, p / d)) : 0
    }

    private var controlsOpacity: Double {
        autoHideControlsUntilHover ? (isHovered || !transport.isPlaying ? 1 : 0.01) : 1
    }

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                LinearGradient(
                    colors: [Color.black.opacity(0.62), Color.black.opacity(0.18), Color.clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 54)
                Spacer(minLength: 0)
                if showsTitleStrip {
                    LinearGradient(
                        colors: [Color.clear, Color.black.opacity(0.76)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 68)
                }
            }
            .opacity(showsTitleStrip ? 1 : controlsOpacity)
            .allowsHitTesting(false)

            Button {
                TiTubeHaptics.light()
                if let onExpand {
                    onExpand()
                } else {
                    transport.presentation = .expanded
                }
            } label: {
                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Expand player, \(video.title)")
            .accessibilityIdentifier("player.expand")

            VStack(spacing: 0) {
                HStack(spacing: 2) {
                    MiniOverlayButton(
                        label: transport.isPlaying ? "Pause" : "Play",
                        symbol: transport.isPlaying ? "pause.fill" : "play.fill",
                        id: "player.miniPlayPause",
                        alignment: .topLeading,
                        action: transport.togglePlay
                    )
                    Spacer(minLength: 0)
                    if let onTogglePiP, canTogglePiP {
                        MiniOverlayButton(
                            label: "Picture in Picture",
                            symbol: "pip.enter",
                            id: "player.miniPiP",
                            alignment: .topTrailing,
                            action: onTogglePiP
                        )
                    }
                    MiniOverlayButton(
                        label: "Close player",
                        symbol: "xmark",
                        id: "player.close",
                        alignment: .topTrailing,
                        action: transport.close
                    )
                }
                .padding(.horizontal, 6)
                .padding(.top, 6)
                .opacity(controlsOpacity)

                Spacer(minLength: 0)

                if showsTitleStrip {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: video.title.isEmpty ? String(localized: "YouTube Video") : video.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        if !video.channelName.isEmpty {
                            Text(verbatim: video.channelName)
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.8))
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
                    .allowsHitTesting(false)
                }

                if progressFraction > 0 {
                    GeometryReader { geometry in
                        ZStack(alignment: .leading) {
                            Rectangle().fill(Color.white.opacity(0.24))
                            Rectangle()
                                .fill(Color.accentColor)
                                .frame(width: geometry.size.width * progressFraction)
                        }
                    }
                    .frame(height: 3)
                    .allowsHitTesting(false)
                }
            }
        }
        .onHover { active in
            withAnimation(.easeOut(duration: 0.16)) {
                isHovered = active
            }
        }
    }
}
