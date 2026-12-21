import Core
import DesignSystem
import SwiftUI

/// Segregated playback options menu: depends strictly on `PlaybackOptionsControlling`.
struct PlaybackSettingsMenu: View {
    let options: any PlaybackOptionsControlling
    var showsAudioTracks: Bool = true
    let isFullscreen: Bool
    let fillsScreen: Bool
    let onToggleFill: () -> Void
    let onOpenMenu: () -> Void
    let onInteract: () -> Void

    var body: some View {
        Menu {
            Menu("Speed", systemImage: "speedometer") {
                ForEach(PlaybackSpeed.allCases, id: \.self) { speed in
                    Button {
                        onInteract()
                        TiTubeHaptics.selection()
                        options.setSpeed(speed)
                    } label: {
                        if speed == options.speed {
                            Label(speed.label, systemImage: "checkmark")
                        } else {
                            Text(speed.label)
                        }
                    }
                }
            }

            if showsAudioTracks {
                Menu("Audio track", systemImage: "waveform") {
                    ForEach(options.audioTracks) { track in
                        Button {
                            onInteract()
                            TiTubeHaptics.selection()
                            options.selectAudioTrack(id: track.id)
                        } label: {
                            if track.id == options.selectedAudioTrackID {
                                Label(track.title, systemImage: "checkmark")
                            } else {
                                Text(track.title)
                            }
                        }
                    }
                    if options.canLookForOtherAudioTracks {
                        Button("Search for other languages in web player") {
                            onInteract()
                            options.lookForOtherAudioTracks()
                        }
                    } else if options.audioTracks.count < 2 {
                        Text("No other tracks available")
                    }
                }
            }

            Menu("Subtitles", systemImage: "captions.bubble") {
                Picker("Subtitles", selection: Binding(
                    get: { options.subtitlesEnabled },
                    set: { enabled in
                        onInteract()
                        TiTubeHaptics.selection()
                        options.setSubtitlesEnabled(enabled)
                    }
                )) {
                    Text("Auto").tag(true)
                    Text("Off").tag(false)
                }
                .pickerStyle(.inline)
            }

            if isFullscreen {
                Divider()
                Button {
                    onInteract()
                    onToggleFill()
                } label: {
                    Label(
                        fillsScreen ? "Original size" : "Fill screen",
                        systemImage: fillsScreen
                            ? "arrow.down.right.and.arrow.up.left"
                            : "arrow.up.left.and.arrow.down.right"
                    )
                }
            }
        } label: {
            Image(systemName: "gearshape")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 36, height: 36)
                .titubeGlass(cornerRadius: 999, darkOverlay: true)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .titubeMenuControl()
        .simultaneousGesture(TapGesture().onEnded { onOpenMenu() })
        .help("Playback settings")
        .accessibilityLabel("Playback settings")
        .accessibilityValue([
            options.speed.label,
            showsAudioTracks ? options.audioTracks.first { $0.id == options.selectedAudioTrackID }?.title : nil,
            options.subtitlesEnabled ? String(localized: "Auto subtitles") : String(localized: "Subtitles off")
        ].compactMap { $0 }.joined(separator: ", "))
        .accessibilityIdentifier("player.settings")
    }
}
