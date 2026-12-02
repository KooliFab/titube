import Core
import DesignSystem
import SwiftUI

/// Segregated inline volume & mute pill: depends strictly on `AudioVolumeControlling` (0 `#if os`).
struct VolumeControlPill: View {
    let audio: any AudioVolumeControlling
    let onInteract: () -> Void

    private var volumeSymbol: String {
        if audio.isMuted || audio.volume <= 0.001 { return "speaker.slash.fill" }
        if audio.volume < 0.35 { return "speaker.wave.1.fill" }
        if audio.volume < 0.72 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }

    var body: some View {
        HStack(spacing: 6) {
            Button {
                onInteract()
                audio.toggleMute()
            } label: {
                Image(systemName: volumeSymbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(audio.isMuted ? "Unmute (M)" : "Mute (M)")
            .accessibilityLabel(audio.isMuted ? "Unmute" : "Mute")

            Slider(
                value: Binding(
                    get: { audio.isMuted ? 0 : Double(audio.volume) },
                    set: { newValue in
                        onInteract()
                        audio.setVolume(Float(newValue))
                    }
                ),
                in: 0...1
            )
            .controlSize(.mini)
            .tint(.white)
            .frame(width: 72)
            .accessibilityLabel("Volume")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 3)
        .titubeGlass(cornerRadius: 999, darkOverlay: true)
    }
}
