import Core
import DesignSystem
import SwiftUI

/// Segregated timeline scrubber: depends strictly on `PlaybackTransportControlling & SponsorSkipControlling`.
struct PlayerScrubber: View {
    let player: any PlaybackTransportControlling & SponsorSkipControlling
    let hud: PlayerHUDState
    var standbyElapsed: TimeInterval? = nil
    var standbyDuration: TimeInterval? = nil
    var onStandbySeek: ((TimeInterval) -> Void)? = nil
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var draft: Double?
    @State private var isDragging = false

    private func clock(_ seconds: TimeInterval) -> String {
        PlaybackDurationFormat.clock(seconds)
    }

    var body: some View {
        let isStandby = standbyDuration != nil
        let duration = isStandby
            ? max(0, standbyDuration ?? 0)
            : (player.duration.isFinite ? max(0, player.duration) : 0)
        let elapsed = isStandby
            ? max(0, standbyElapsed ?? 0)
            : (player.position.isFinite ? max(0, player.position) : 0)
        let buffered = isStandby
            ? 0
            : (player.bufferedPosition.isFinite ? max(0, player.bufferedPosition) : 0)
        let displayed = draft ?? (isStandby ? nil : hud.gestureSeek?.target) ?? elapsed
        let progressFraction = duration > 0 ? min(1, max(0, displayed / duration)) : 0
        let bufferedFraction = duration > 0 ? min(1, max(0, buffered / duration)) : 0

        GeometryReader { geometry in
            let width = max(1, geometry.size.width)
            let trackHeight: CGFloat = isDragging ? 7 : 4
            let thumbDiameter: CGFloat = isDragging ? 18 : 12
            let thumbCenterX = width * progressFraction

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.28))
                    .frame(height: trackHeight)

                if bufferedFraction > progressFraction {
                    Capsule()
                        .fill(Color.white.opacity(0.45))
                        .frame(width: width * bufferedFraction, height: trackHeight)
                }

                if !isStandby, duration > 0 {
                    ForEach(Array(player.sponsorSegments.enumerated()), id: \.offset) { _, segment in
                        let start = min(1, max(0, segment.range.lowerBound / duration))
                        let end = min(1, max(start, segment.range.upperBound / duration))
                        Capsule()
                            .fill(Color.yellow.opacity(0.85))
                            .frame(width: max(3, width * (end - start)), height: trackHeight)
                            .offset(x: width * start)
                    }
                }

                Capsule()
                    .fill(Color.accentColor)
                    .frame(width: max(trackHeight, width * progressFraction), height: trackHeight)

                Circle()
                    .fill(Color.white)
                    .frame(width: thumbDiameter, height: thumbDiameter)
                    .shadow(color: .black.opacity(0.42), radius: 4, y: 1)
                    .offset(x: min(max(0, thumbCenterX - thumbDiameter / 2), max(0, width - thumbDiameter)))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            .overlay(alignment: .topLeading) {
                if isDragging, duration > 0 {
                    Text(verbatim: clock(displayed))
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .titubeGlass(cornerRadius: 8, darkOverlay: true)
                        .offset(
                            x: min(max(0, thumbCenterX - 28), max(0, width - 56)),
                            y: -30
                        )
                        .transition(.opacity)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard duration > 0 else { return }
                        if !isDragging {
                            isDragging = true
                            hud.beginScrubbing()
                            TiTubeHaptics.selection()
                        }
                        let raw = min(1, max(0, value.location.x / width))
                        let fraction = layoutDirection == .leftToRight ? raw : (1 - raw)
                        draft = fraction * duration
                    }
                    .onEnded { value in
                        guard duration > 0 else { return }
                        let raw = min(1, max(0, value.location.x / width))
                        let fraction = layoutDirection == .leftToRight ? raw : (1 - raw)
                        let target = fraction * duration
                        if let onStandbySeek {
                            onStandbySeek(target)
                        } else {
                            player.seek(to: target)
                        }
                        draft = nil
                        isDragging = false
                        hud.endScrubbing(reduceMotion: reduceMotion)
                        TiTubeHaptics.light()
                    }
            )
            .animation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.85), value: isDragging)
        }
        .frame(height: 36)
        .accessibilityRepresentation {
            Slider(
                value: Binding(
                    get: { min(displayed, max(1, duration)) },
                    set: { value in
                        if duration > 0 {
                            if let onStandbySeek {
                                onStandbySeek(value)
                            } else {
                                player.seek(to: value)
                            }
                        }
                    }
                ),
                in: 0...max(1, duration)
            )
            .accessibilityLabel("Playback position")
            .accessibilityValue(Text("\(clock(displayed)) of \(clock(duration))"))
            .accessibilityIdentifier("player.position")
        }
    }
}
