import Core
import SwiftUI

public struct MusicArtworkView: View {
    private let url: URL?
    private let seed: String
    private let cornerRadius: CGFloat
    private let isPlayingOverlay: Bool
    private let isPlaying: Bool
    @Environment(\.colorScheme) private var colorScheme

    public init(
        url: URL?,
        seed: String = "",
        cornerRadius: CGFloat = 10,
        isPlayingOverlay: Bool = false,
        isPlaying: Bool = false
    ) {
        self.url = url
        self.seed = seed
        self.cornerRadius = cornerRadius
        self.isPlayingOverlay = isPlayingOverlay
        self.isPlaying = isPlaying
    }

    private var needsFourByThreeLetterboxCrop: Bool {
        guard let url, url.host?.contains("ytimg.com") == true else { return false }
        let name = url.lastPathComponent.lowercased()
        return name.contains("hqdefault") || name.contains("sddefault") || name == "0.jpg"
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        ZStack {
            if url != nil {
                CachedArtwork(url: url, symbol: "music.note")
                    .scaleEffect(needsFourByThreeLetterboxCrop ? 1.35 : 1.0)
            } else {
                LinearGradient(
                    colors: MusicPalette.gradient(for: seed),
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .overlay {
                    Image(systemName: "music.note")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.85))
                }
            }

            if isPlayingOverlay {
                Color.black.opacity(0.45)
                EqualizerIndicator(isPlaying: isPlaying)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(shape)
        .overlay(
            shape.strokeBorder(TiTubeColors.hairline(colorScheme: colorScheme), lineWidth: 0.5)
        )
    }
}

public struct EqualizerIndicator: View {
    public let isPlaying: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase = false

    @Environment(\.colorScheme) private var colorScheme

    public init(isPlaying: Bool) {
        self.isPlaying = isPlaying
    }

    public var body: some View {
        HStack(alignment: .bottom, spacing: 2.5) {
            bar(minH: 4, maxH: 13, delay: 0)
            bar(minH: 11, maxH: 5, delay: 0.14)
            bar(minH: 6, maxH: 14, delay: 0.28)
        }
        .frame(height: 15, alignment: .bottom)
        .onAppear {
            guard isPlaying, !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.55).repeatForever(autoreverses: true)) {
                phase = true
            }
        }
        .onChange(of: isPlaying) { _, playing in
            if playing && !reduceMotion {
                withAnimation(.easeInOut(duration: 0.55).repeatForever(autoreverses: true)) {
                    phase = true
                }
            } else {
                withAnimation(.easeOut(duration: 0.2)) {
                    phase = false
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func bar(minH: CGFloat, maxH: CGFloat, delay: Double) -> some View {
        let height: CGFloat = !isPlaying ? 4 : (reduceMotion ? 10 : (phase ? maxH : minH))
        return Capsule(style: .continuous)
            .fill(TiTubeColors.accent(colorScheme: colorScheme))
            .frame(width: 2.8, height: height)
            .animation(
                isPlaying && !reduceMotion
                    ? .easeInOut(duration: 0.52).repeatForever(autoreverses: true).delay(delay)
                    : .easeOut(duration: 0.2),
                value: phase
            )
    }
}

public struct AmbientArtworkBackdrop: View {
    private let seed: String
    private let hueOverride: Double?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.pureBlackDarkMode) private var pureBlack

    public init(seed: String, hueOverride: Double? = nil) {
        self.seed = seed
        self.hueOverride = hueOverride
    }

    public var body: some View {
        let base = TiTubeColors.canvas(colorScheme: colorScheme, pureBlack: pureBlack)
        let tint = hueOverride.map { Color(hue: $0, saturation: 0.62, brightness: colorScheme == .dark ? 0.72 : 0.62) }
            ?? MusicPalette.accent(for: seed)
        let strength: Double = pureBlack ? 0.14 : (colorScheme == .dark ? 0.28 : 0.14)

        ZStack {
            base
            RadialGradient(
                colors: [tint.opacity(strength), tint.opacity(strength * 0.35), .clear],
                center: UnitPoint(x: 0.5, y: 0.12),
                startRadius: 20,
                endRadius: 420
            )
        }
        .ignoresSafeArea()
    }
}

public struct MoodChipBar: View {
    private let moods: [MusicMood]
    private let selected: MusicMood
    private let onSelect: (MusicMood) -> Void
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.pureBlackDarkMode) private var pureBlack

    public init(moods: [MusicMood], selected: MusicMood, onSelect: @escaping (MusicMood) -> Void) {
        self.moods = moods
        self.selected = selected
        self.onSelect = onSelect
    }

    public var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(moods) { mood in
                    let isSelected = mood.id == selected.id
                    Button {
                        TiTubeHaptics.selection()
                        onSelect(mood)
                    } label: {
                        Text(mood.title)
                            .font(.subheadline.weight(isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? (colorScheme == .dark ? Color.black : Color.white) : Color.primary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(
                                isSelected
                                    ? Color.primary
                                    : TiTubeColors.surface(colorScheme: colorScheme, pureBlack: pureBlack),
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(
                                        isSelected ? Color.clear : TiTubeColors.hairline(colorScheme: colorScheme),
                                        lineWidth: 0.75
                                    )
                            )
                    }
                    .buttonStyle(TiTubePressStyle(scale: 0.96))
                    .accessibilityIdentifier("music.mood.\(mood.id)")
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .padding(.horizontal, 16)
        }
    }
}

public struct MusicTrackRow<ActionsMenu: View>: View {
    @Environment(\.presentTVReceiver) private var presentTVReceiver
    private let track: MusicTrack
    private let isCurrent: Bool
    private let isPlaying: Bool
    private let isOffline: Bool
    private let isLiked: Bool
    private let indexLabel: String?
    private let onPlay: () -> Void
    private let actionsMenu: () -> ActionsMenu
    @Environment(\.colorScheme) private var colorScheme

    public init(
        track: MusicTrack,
        isCurrent: Bool = false,
        isPlaying: Bool = false,
        isOffline: Bool = false,
        isLiked: Bool = false,
        indexLabel: String? = nil,
        onPlay: @escaping () -> Void,
        @ViewBuilder actionsMenu: @escaping () -> ActionsMenu = { EmptyView() }
    ) {
        self.track = track
        self.isCurrent = isCurrent
        self.isPlaying = isPlaying
        self.isOffline = isOffline
        self.isLiked = isLiked
        self.indexLabel = indexLabel
        self.onPlay = onPlay
        self.actionsMenu = actionsMenu
    }

    private var subtitleText: String {
        var parts: [String] = []
        if !track.artist.isEmpty { parts.append(track.artist) }
        if let duration = PlaybackDurationFormat.compact(track.duration) {
            parts.append(duration)
        }
        return parts.joined(separator: " · ")
    }

    public var body: some View {
        HStack(spacing: 11) {
            if let indexLabel {
                Text(indexLabel)
                    .font(.caption.monospacedDigit().weight(.medium))
                    .foregroundStyle(isCurrent ? TiTubeColors.accent(colorScheme: colorScheme) : Color.secondary)
                    .frame(width: 20, alignment: .center)
            }

            Button {
                TiTubeHaptics.light()
                onPlay()
            } label: {
                HStack(spacing: 11) {
                    MusicArtworkView(
                        url: track.artworkURL,
                        seed: track.id,
                        cornerRadius: 8,
                        isPlayingOverlay: isCurrent,
                        isPlaying: isPlaying
                    )
                    .frame(width: 48, height: 48)

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 5) {
                            Text(verbatim: track.title.isEmpty ? String(localized: "Untitled track") : track.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(isCurrent ? TiTubeColors.accent(colorScheme: colorScheme) : Color.primary)
                                .lineLimit(1)

                            if track.isExplicit {
                                Text("E")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 1)
                                    .background(Color.secondary.opacity(0.18), in: RoundedRectangle(cornerRadius: 3))
                            }
                        }

                        HStack(spacing: 5) {
                            if isOffline {
                                Image(systemName: "arrow.down.circle.fill")
                                    .font(.system(size: 10))
                                    .foregroundStyle(TiTubeColors.accent(colorScheme: colorScheme))
                            }
                            if isLiked {
                                Image(systemName: "heart.fill")
                                    .font(.system(size: 9))
                                    .foregroundStyle(TiTubeColors.accent(colorScheme: colorScheme).opacity(0.85))
                            }
                            if !subtitleText.isEmpty {
                                Text(verbatim: subtitleText)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("music.track.\(track.id)")

            if ActionsMenu.self != EmptyView.self || presentTVReceiver != nil {
                Menu {
                    if let presentTVReceiver {
                        Button("Send to TV…", systemImage: "tv") { presentTVReceiver([track.videoSummary], false) }
                    }
                    actionsMenu()
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 34, height: 34)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Options for \(track.title)")
            }
        }
        .padding(.vertical, 5)
        .padding(.horizontal, 8)
        .background(
            isCurrent ? TiTubeColors.accentTint(colorScheme: colorScheme) : Color.clear,
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
    }
}

public enum MusicPalette {
    private static let pairs: [(Color, Color)] = [
        (Color(red: 0.06, green: 0.42, blue: 0.39), Color(red: 0.14, green: 0.24, blue: 0.56)),
        (Color(red: 0.25, green: 0.11, blue: 0.48), Color(red: 0.72, green: 0.22, blue: 0.54)),
        (Color(red: 0.09, green: 0.31, blue: 0.44), Color(red: 0.20, green: 0.68, blue: 0.58)),
        (Color(red: 0.42, green: 0.18, blue: 0.16), Color(red: 0.78, green: 0.44, blue: 0.18)),
        (Color(red: 0.12, green: 0.18, blue: 0.36), Color(red: 0.24, green: 0.52, blue: 0.76)),
        (Color(red: 0.16, green: 0.38, blue: 0.28), Color(red: 0.12, green: 0.54, blue: 0.64))
    ]

    public static func gradient(for seed: String) -> [Color] {
        let hash = abs(seed.unicodeScalars.reduce(0) { ($0 &* 31) &+ Int($1.value) })
        let pair = pairs[hash % pairs.count]
        return [pair.0, pair.1]
    }

    public static func accent(for seed: String) -> Color {
        gradient(for: seed)[1]
    }
}

public enum MusicLink: Identifiable {
    case artist(MusicTrack), album(MusicTrack)
    public var id: String {
        switch self {
        case .artist(let track): "artist." + track.id
        case .album(let track): "album." + track.id
        }
    }
}

private struct OpenMusicLink: EnvironmentKey {
    static let defaultValue: @MainActor @Sendable (MusicLink) -> Void = { _ in }
}

public extension EnvironmentValues {
    var openMusicLink: @MainActor @Sendable (MusicLink) -> Void {
        get { self[OpenMusicLink.self] }
        set { self[OpenMusicLink.self] = newValue }
    }
}
