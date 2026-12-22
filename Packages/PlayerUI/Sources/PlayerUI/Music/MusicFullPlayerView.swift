#if os(iOS) || os(macOS)
import AVFoundation
import Core
import DesignSystem
import SwiftUI

private enum MusicDrawerTab: String, CaseIterable, Identifiable {
    case queue = "Up Next"
    case lyrics = "Lyrics"
    case related = "Related"

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .queue: "Up Next"
        case .lyrics: "Lyrics"
        case .related: "Related"
        }
    }

    var localizedTitle: String {
        switch self {
        case .queue: String(localized: "Up Next")
        case .lyrics: String(localized: "Lyrics")
        case .related: String(localized: "Related")
        }
    }
}

/// Full-screen YouTube Music-inspired player with `Track | Video` switch, ambient backdrop,
/// offline M4A download, sleep timer, SponsorBlock music toggle, and `Up Next / Lyrics / Related` drawer.
@MainActor
struct MusicFullPlayerView: View {
    let player: any PlayerControlling
    let track: Core.MusicTrack
    let playerLayer: AVPlayerLayer?
    let webView: PlatformPlayerView?
    let musicCatalog: (any MusicCatalog)?
    let musicLibrary: (any MusicLibraryStore)?
    @Environment(\.presentTVReceiver) private var presentTVReceiver
    let offline: (any OfflineLibrary)?
    let settings: PlaybackSettings?

    @State private var scrubPosition: TimeInterval?
    @State private var activeDrawerTab: MusicDrawerTab?
    @State private var lyrics: MusicLyrics?
    @State private var lyricsTrackID: String?
    @State private var loadingLyrics = false
    @State private var relatedTracks: [Core.MusicTrack] = []
    @State private var relatedTrackID: String?
    @State private var loadingRelated = false
    @Environment(\.openMusicLink) private var openMusicLink
    @State private var relatedSelection: Core.MusicTrack?
    @State private var showPlaylistPicker = false
    @State private var showNewPlaylistAlert = false
    @State private var newPlaylistTitle = ""
    @State private var dismissOffset: CGFloat = 0

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.titubeLayoutMode) private var layoutMode

    private var displayedPosition: TimeInterval {
        scrubPosition ?? player.position
    }

    private var effectiveDuration: TimeInterval {
        player.duration > 0 ? player.duration : max(track.duration ?? 0, 1)
    }

    private var isLiked: Bool {
        musicLibrary?.isTrackLiked(videoID: track.id) ?? false
    }

    private var savedOffline: OfflineVideo? {
        offline?.musicDownloads.first(where: { $0.id == track.id })
    }

    private var activeOfflineJob: OfflineJob? {
        offline?.jobs.first(where: { $0.id == track.id })
    }

    private var accentColor: Color {
        TiTubeColors.accent(colorScheme: colorScheme)
    }

    var body: some View {
        GeometryReader { geometry in
            let edge: CGFloat = geometry.size.width < 375 ? 16 : 24
            let contentWidth = max(0, geometry.size.width - 2 * edge)
            let chromeHeight: CGFloat = layoutMode.isWide ? 380 : (dynamicTypeSize.isAccessibilitySize ? 720 : 520)
            let artworkSide = min(contentWidth, layoutMode.isWide ? 320 : 300, max(dynamicTypeSize.isAccessibilitySize ? 76 : 132, geometry.size.height - chromeHeight))
            let scrolls = dynamicTypeSize >= .xxLarge || geometry.size.height < 660

            ZStack {
                AmbientArtworkBackdrop(seed: track.id)

                if scrolls {
                    ScrollView {
                        playerContent(artworkSide: artworkSide, edge: edge, contentWidth: min(568, contentWidth))
                    }
                } else {
                    playerContent(artworkSide: artworkSide, edge: edge, contentWidth: min(568, contentWidth))
                        .frame(maxHeight: .infinity)
                        .offset(y: max(0, dismissOffset))
                }
            }
            .simultaneousGesture(minimizeGesture, including: scrolls ? .none : .all)
        }
        .sheet(item: $activeDrawerTab) { tab in
            drawerSheet(initialTab: tab)
                .sheet(item: $relatedSelection) { item in
                    NavigationStack {
                        List(musicLibrary?.playlists() ?? []) { list in
                            Button(list.title) {
                                musicLibrary?.addTrack(item, toPlaylistID: list.id)
                                relatedSelection = nil
                            }
                        }
                        .navigationTitle("Add to playlist")
                        .toolbar {
                            Button("New playlist…") {
                                musicLibrary?.createPlaylist(title: item.title, initialTracks: [item])
                                relatedSelection = nil
                            }
                        }
                    }
                }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showPlaylistPicker) {
            playlistPickerSheet
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
        }
        .alert("New playlist", isPresented: $showNewPlaylistAlert) {
            TextField("Playlist name", text: $newPlaylistTitle)
            Button("Create") {
                if let musicLibrary {
                    musicLibrary.createPlaylist(title: newPlaylistTitle, initialTracks: [track])
                    TiTubeHaptics.success()
                }
                newPlaylistTitle = ""
                showPlaylistPicker = false
            }
            Button("Cancel", role: .cancel) {
                newPlaylistTitle = ""
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("music.fullPlayer")
    }

    private var minimizeGesture: some Gesture {
        DragGesture(minimumDistance: 24)
            .onChanged { value in
                guard value.translation.height > 0,
                      abs(value.translation.height) > abs(value.translation.width) else { return }
                dismissOffset = value.translation.height
            }
            .onEnded { value in
                if value.translation.height > 110 || value.predictedEndTranslation.height > 260 {
                    TiTubeHaptics.light()
                    player.presentation = .minimized
                }
                withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.88)) {
                    dismissOffset = 0
                }
            }
    }

    private func playerContent(artworkSide: CGFloat, edge: CGFloat, contentWidth: CGFloat) -> some View {
        VStack(spacing: 0) {
            VStack(spacing: 16) {
                topBar(width: contentWidth)
                if layoutMode.isWide { Spacer(minLength: 0) }
                VStack(spacing: 20) {
                    mediaStage(artworkSide: artworkSide)
                        .frame(maxHeight: layoutMode.isWide ? artworkSide : .infinity)
                    VStack(alignment: .leading, spacing: 16) {
                        metadataHeader
                        primaryActions
                        scrubberSection
                        transportRow
                    }
                    .frame(maxWidth: 520)
                }
                if layoutMode.isWide { Spacer(minLength: 0) }
            }
            .frame(maxWidth: 568)
            .padding(.horizontal, edge)
            .padding(.top, 8)
            .padding(.bottom, 16)
            drawerBar
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Player header

    @ViewBuilder private func topBar(width: CGFloat) -> some View {
        let sideWidth: CGFloat = 44 * CGFloat(routeCount + 1) + 4 * CGFloat(routeCount)
        if dynamicTypeSize <= .large && width >= 2 * sideWidth + 168 {
            HStack(spacing: 8) {
                minimizeButton.frame(width: sideWidth, alignment: .leading)
                Spacer(minLength: 0)
                visualModePicker
                Spacer(minLength: 0)
                routeButtons
            }
        } else {
            VStack(spacing: 8) {
                HStack {
                    minimizeButton
                    Spacer(minLength: 8)
                    routeButtons
                }
                visualModePicker
            }
        }
    }

    private var routeCount: Int {
        #if os(iOS)
        presentTVReceiver == nil ? 1 : 2
        #else
        presentTVReceiver == nil ? 0 : 1
        #endif
    }

    private var minimizeButton: some View {
        Button {
            TiTubeHaptics.light()
            player.presentation = .minimized
        } label: {
            toolbarIcon("chevron.down")
        }
        .buttonStyle(TiTubePressStyle(scale: 0.92))
        .accessibilityLabel("Minimize music player")
        .accessibilityIdentifier("music.player.minimize")
    }

    private var routeButtons: some View {
        HStack(spacing: 4) {
            if let presentTVReceiver {
                Button { presentTVReceiver([track.videoSummary], true) } label: {
                    toolbarIcon("tv")
                }
                .buttonStyle(TiTubePressStyle(scale: 0.92))
                .accessibilityLabel("Stream to TV")
            }
            #if os(iOS)
            AirPlayRouteButton(tint: colorScheme == .dark ? .white : .black)
                .frame(width: 44, height: 44)
                .titubeGlass(cornerRadius: 22)
            #endif
            Button {
                TiTubeHaptics.light()
                player.close()
            } label: {
                toolbarIcon("xmark")
            }
            .buttonStyle(TiTubePressStyle(scale: 0.92))
            .accessibilityLabel("Close player")
            .accessibilityIdentifier("music.player.close")
        }
    }

    private func toolbarIcon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(.primary)
            .frame(width: 44, height: 44)
            .titubeGlass(cornerRadius: 22)
    }

    private var visualModePicker: some View {
        HStack(spacing: 4) {
            ForEach(MusicVisualMode.allCases) { mode in
                let isSelected = player.musicVisualMode == mode
                Button {
                    TiTubeHaptics.selection()
                    withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.86)) {
                        player.setMusicVisualMode(mode)
                    }
                } label: {
                    Text(mode.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .foregroundStyle(isSelected ? (colorScheme == .dark ? Color.black : Color.white) : Color.secondary)
                        .padding(.horizontal, 9)
                        .frame(minWidth: 44, minHeight: 44)
                        .background(isSelected ? accentColor : Color.clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .disabled(player.downloadedQueue && mode == .video)
                .accessibilityIdentifier("music.player.mode.\(mode.rawValue)")
            }
        }
        .padding(3)
        .titubeGlass(cornerRadius: 999)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("music.player.visualMode")
    }

    // MARK: - Artwork / Video Stage

    @ViewBuilder
    private func mediaStage(artworkSide: CGFloat) -> some View {
        if player.musicVisualMode == .video {
            ZStack {
                Color.black
                MusicInlineVideoSurface(
                    playerLayer: playerLayer,
                    webView: webView,
                    useWeb: player.usingFallback
                )
                if player.isLoading || player.isBuffering {
                    ProgressView()
                        .tint(.white)
                        .padding(14)
                        .background(.ultraThinMaterial, in: Circle())
                }
            }
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .frame(maxWidth: 520)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .shadow(color: .black.opacity(0.32), radius: 22, y: 12)
            .transition(reduceMotion ? .opacity : .scale(scale: 0.96).combined(with: .opacity))
        } else {
            ZStack(alignment: .bottomLeading) {
                MusicArtworkView(
                    url: track.artworkURL,
                    seed: track.id,
                    cornerRadius: 22
                )
                .frame(width: artworkSide, height: artworkSide)
                .shadow(color: .black.opacity(colorScheme == .dark ? 0.45 : 0.2), radius: 24, y: 14)

                if player.isLoading || player.isBuffering {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.mini).tint(.white)
                        Text("Loading…")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.black.opacity(0.62), in: Capsule(style: .continuous))
                    .padding(12)
                } else if let skip = player.lastSponsorSkip {
                    HStack(spacing: 6) {
                        Image(systemName: "bolt.fill")
                            .foregroundStyle(accentColor)
                        Text(skip.category.skippedMessage)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white)
                        Button("Undo") {
                            player.undoLastSponsorSkip()
                        }
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(accentColor)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.black.opacity(0.72), in: Capsule(style: .continuous))
                    .padding(12)
                }
            }
            .transition(reduceMotion ? .opacity : .scale(scale: 0.96).combined(with: .opacity))
        }
    }

    // MARK: - Metadata & Action Pills

    private var metadataHeader: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: track.title.isEmpty ? String(localized: "Untitled track") : track.title)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)

                HStack(spacing: 6) {
                    if !track.artist.isEmpty {
                        Button(track.artist) { openMusicLink(.artist(track)) }
                            .accessibilityIdentifier("music.player.artist")
                    }
                    if let album = track.album, !album.isEmpty {
                        Text("·")
                        Button(album) { openMusicLink(.album(track)) }
                            .accessibilityIdentifier("music.player.album")
                    }
                }
                .buttonStyle(.plain)
                .foregroundStyle(accentColor)
                .font(.subheadline.weight(.medium))
                .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if let musicLibrary {
                Button {
                    TiTubeHaptics.selection()
                    musicLibrary.toggleLike(track)
                } label: {
                    Image(systemName: isLiked ? "heart.fill" : "heart")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(isLiked ? accentColor : Color.primary)
                        .frame(width: 44, height: 44)
                        .titubeGlass(cornerRadius: 999)
                }
                .buttonStyle(TiTubePressStyle(scale: 0.9))
                .accessibilityLabel(isLiked ? "Remove from liked tracks" : "Like this track")
                .accessibilityIdentifier("music.player.like")
            }
        }
    }

    private var primaryActions: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                regularActions
                moreOptions
            }
            .fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading, spacing: 8) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { regularActions }
                        .fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: 8) { regularActions }
                }
                moreOptions
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var regularActions: some View {
        if let offline {
            offlineAudioPill(offline: offline)
        }
        if musicLibrary != nil {
            Button {
                TiTubeHaptics.light()
                showPlaylistPicker = true
            } label: {
                actionLabel("Playlist", symbol: "text.badge.plus")
            }
            .buttonStyle(TiTubePressStyle(scale: 0.95))
            .accessibilityIdentifier("music.player.addPlaylist")
        }
    }

    private var moreOptions: some View {
        Menu {
            Menu {
                ForEach(SleepTimerOption.allCases) { option in
                    Button {
                        player.setSleepTimer(option)
                    } label: {
                        if player.activeSleepTimer == option {
                            Label(option.title, systemImage: "checkmark")
                        } else {
                            Text(option.title)
                        }
                    }
                }
            } label: {
                let remaining = player.sleepTimerRemaining.map(PlaybackDurationFormat.clock)
                Label(remaining.map { String(localized: "Sleep · \($0)") } ?? String(localized: "Sleep timer"), systemImage: "moon.zzz")
            }
            .accessibilityIdentifier("music.player.sleepTimer")

            if let settings {
                Toggle(isOn: Binding(
                    get: { settings.musicSponsorBlockEnabled },
                    set: { settings.musicSponsorBlockEnabled = $0 }
                )) {
                    Label("SponsorBlock", systemImage: "bolt.circle")
                }
                .accessibilityIdentifier("music.player.sponsorBlock")
            }

            Menu {
                ForEach(PlaybackSpeed.allCases, id: \.self) { speed in
                    Button {
                        player.setSpeed(speed)
                    } label: {
                        if player.speed == speed {
                            Label(speed.label, systemImage: "checkmark")
                        } else {
                            Text(speed.label)
                        }
                    }
                }
            } label: {
                Label("Speed · \(player.speed.label)", systemImage: "speedometer")
            }
        } label: {
            actionLabel("More options", symbol: "ellipsis")
        }
        .accessibilityIdentifier("music.player.moreOptions")
    }

    private func actionLabel(_ title: LocalizedStringKey, symbol: String) -> some View {
        Label(title, systemImage: symbol)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.primary)
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .titubeGlass(cornerRadius: 20)
    }

    @ViewBuilder
    private func offlineAudioPill(offline: any OfflineLibrary) -> some View {
        if let saved = savedOffline {
            Menu {
                Text("\(saved.quality.title) · \(ByteCountFormatter.string(fromByteCount: saved.byteCount, countStyle: .file))")
                DownloadReplacementAction(saved: saved, offline: offline)
                Button("Remove from offline", systemImage: "trash", role: .destructive) {
                    TiTubeHaptics.warning()
                    offline.remove(videoID: track.id)
                }
            } label: {
                Label("Offline", systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(accentColor)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .titubeGlass(cornerRadius: 999)
            }
        } else if let job = activeOfflineJob {
            Button {
                TiTubeHaptics.light()
                offline.cancel(videoID: track.id)
            } label: {
                Label(job.state.message, systemImage: "arrow.down.circle")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(accentColor)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .titubeGlass(cornerRadius: 999)
            }
            .buttonStyle(.plain)
        } else {
            Button {
                TiTubeHaptics.medium()
                offline.enqueueMusic(track, automatic: false)
            } label: {
                Label("Offline", systemImage: "arrow.down.circle")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .titubeGlass(cornerRadius: 999)
            }
            .buttonStyle(TiTubePressStyle(scale: 0.95))
            .accessibilityIdentifier("music.player.offlineAudio")
        }
    }

    // MARK: - Scrubber & Transport

    private var scrubberSection: some View {
        let total = effectiveDuration
        let currentPos = min(total, max(0, displayedPosition))
        let progress = total > 0 ? min(1, max(0, currentPos / total)) : 0
        let isDragging = scrubPosition != nil

        return VStack(spacing: 4) {
            GeometryReader { geometry in
                let width = max(1, geometry.size.width)
                let trackHeight: CGFloat = isDragging ? 6 : 3.5
                let thumbDiameter: CGFloat = isDragging ? 16 : 11
                let thumbX = width * progress

                ZStack(alignment: .leading) {
                    Capsule(style: .continuous)
                        .fill(colorScheme == .dark ? Color.white.opacity(0.22) : Color.black.opacity(0.14))
                        .frame(height: trackHeight)

                    if total > 0 {
                        ForEach(Array(player.sponsorSegments.enumerated()), id: \.offset) { _, segment in
                            let start = min(1, max(0, segment.range.lowerBound / total))
                            let end = min(1, max(start, segment.range.upperBound / total))
                            Capsule(style: .continuous)
                                .fill(Color.yellow.opacity(0.85))
                                .frame(width: max(3, width * (end - start)), height: trackHeight)
                                .offset(x: width * start)
                        }
                    }

                    Capsule(style: .continuous)
                        .fill(accentColor)
                        .frame(width: max(trackHeight, width * progress), height: trackHeight)

                    Circle()
                        .fill(accentColor)
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.9), lineWidth: isDragging ? 2 : 1.25))
                        .frame(width: thumbDiameter, height: thumbDiameter)
                        .shadow(color: .black.opacity(0.32), radius: 4, y: 1)
                        .offset(x: min(max(0, thumbX - thumbDiameter / 2), max(0, width - thumbDiameter)))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            guard total > 0 else { return }
                            if scrubPosition == nil {
                                TiTubeHaptics.selection()
                            }
                            let fraction = min(1, max(0, value.location.x / width))
                            scrubPosition = fraction * total
                        }
                        .onEnded { value in
                            guard total > 0 else { return }
                            let fraction = min(1, max(0, value.location.x / width))
                            player.seek(to: fraction * total)
                            scrubPosition = nil
                            TiTubeHaptics.light()
                        }
                )
                .animation(reduceMotion ? nil : .spring(response: 0.2, dampingFraction: 0.85), value: isDragging)
            }
            .frame(height: 28)
            .accessibilityRepresentation {
                Slider(
                    value: Binding(
                        get: { currentPos },
                        set: { player.seek(to: $0) }
                    ),
                    in: 0...total
                )
                .accessibilityLabel("Playback position")
                .accessibilityValue(Text("\(PlaybackDurationFormat.clock(currentPos)) of \(PlaybackDurationFormat.clock(total))"))
                .accessibilityIdentifier("music.player.scrubber")
            }

            HStack {
                Text(PlaybackDurationFormat.clock(currentPos))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("music.player.elapsed")
                Spacer()
                Text(PlaybackDurationFormat.clock(total))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("music.player.duration")
            }
        }
    }

    private var transportRow: some View {
        HStack {
            Button {
                TiTubeHaptics.selection()
                player.toggleShuffle()
            } label: {
                Image(systemName: "shuffle")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(player.isShuffled ? accentColor : Color.secondary)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(TiTubePressStyle(scale: 0.9))
            .accessibilityLabel("Shuffle")
            .accessibilityIdentifier("music.player.shuffle")

            Spacer()

            Button {
                TiTubeHaptics.light()
                player.previousTrack()
            } label: {
                Image(systemName: "backward.end.fill")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(player.canPlayPrevious ? Color.primary : Color.secondary.opacity(0.4))
                    .frame(width: 48, height: 48)
            }
            .buttonStyle(TiTubePressStyle(scale: 0.9))
            .disabled(!player.canPlayPrevious)
            .accessibilityLabel("Previous track")
            .accessibilityIdentifier("music.player.previous")

            Spacer()

            Button {
                TiTubeHaptics.medium()
                player.togglePlay()
            } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 26, weight: .bold))
                    .foregroundStyle(colorScheme == .dark ? Color.black : Color.white)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 66, height: 66)
                    .background(accentColor, in: Circle())
                    .shadow(color: accentColor.opacity(0.32), radius: 14, y: 6)
            }
            .buttonStyle(TiTubePressStyle(scale: 0.92))
            .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
            .accessibilityIdentifier("music.player.playPause")

            Spacer()

            Button {
                TiTubeHaptics.light()
                player.nextTrack()
            } label: {
                Image(systemName: "forward.end.fill")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(player.canPlayNext ? Color.primary : Color.secondary.opacity(0.4))
                    .frame(width: 48, height: 48)
            }
            .buttonStyle(TiTubePressStyle(scale: 0.9))
            .disabled(!player.canPlayNext)
            .accessibilityLabel("Next track")
            .accessibilityIdentifier("music.player.next")

            Spacer()

            Button {
                TiTubeHaptics.selection()
                player.cycleRepeatMode()
            } label: {
                Image(systemName: player.repeatMode.symbol)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(player.repeatMode != .off ? accentColor : Color.secondary)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(TiTubePressStyle(scale: 0.9))
            .accessibilityLabel(player.repeatMode.title)
            .accessibilityIdentifier("music.player.repeat")
        }
    }

    // MARK: - Bottom 3-Tab Drawer Bar (`UP NEXT` | `LYRICS` | `RELATED`)

    private var drawerBar: some View {
        HStack(spacing: 0) {
            ForEach(MusicDrawerTab.allCases) { tab in
                Button {
                    TiTubeHaptics.selection()
                    activeDrawerTab = tab
                } label: {
                    Text(verbatim: tab.localizedTitle.uppercased())
                        .font(.caption.weight(.bold))
                        .tracking(0.5)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 44)
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("music.drawer.\(tab.rawValue)")
            }
        }
        .padding(.horizontal, 16)
        .background(.ultraThinMaterial, ignoresSafeAreaEdges: .bottom)
        .overlay(alignment: .top) {
            Divider()
        }
    }

    @ViewBuilder
    private func drawerSheet(initialTab: MusicDrawerTab) -> some View {
        NavigationStack {
            Group {
                switch activeDrawerTab ?? initialTab {
                case .queue:
                    queueDrawerContent
                case .lyrics:
                    lyricsDrawerContent
                case .related:
                    relatedDrawerContent
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .titubeCanvasBackground()
            .titubeInlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Picker("Player tab", selection: Binding(
                        get: { activeDrawerTab ?? initialTab },
                        set: { activeDrawerTab = $0 }
                    )) {
                        ForEach(MusicDrawerTab.allCases) { tab in
                            Text(tab.title).tag(tab)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 260)
                }

                ToolbarItem(placement: .confirmationAction) {
                    Button("Close") { activeDrawerTab = nil }
                }
            }
        }
    }

    private var queueDrawerContent: some View {
        List {
            if player.downloadedQueue {
                Label("Offline", systemImage: "arrow.down.circle.fill")
            } else {
                Toggle(isOn: Binding(
                    get: { player.autoRadioEnabled },
                    set: { player.autoRadioEnabled = $0 }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Autoplay (Radio)")
                            .font(.subheadline.weight(.semibold))
                        Text("Adds similar tracks at the end of the queue")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .tint(accentColor)
            }

            Section("Queue (\(player.queue.count))") {
                ForEach(Array(player.queue.enumerated()), id: \.offset) { index, item in
                    if player.radioStartIndex == index { Label("Radio", systemImage: "radio") }
                    MusicTrackRow(
                        track: item,
                        isCurrent: index == player.currentQueueIndex,
                        isPlaying: player.isPlaying,
                        isOffline: offline?.musicDownloads.contains(where: { $0.id == item.id }) ?? false,
                        isLiked: musicLibrary?.isTrackLiked(videoID: item.id) ?? false,
                        onPlay: {
                            player.playQueueIndex(index)
                        }
                    )
                    .listRowInsets(EdgeInsets(top: 2, leading: 10, bottom: 2, trailing: 10))
                }
                .onMove { offsets, destination in
                    player.moveQueueItem(fromOffsets: offsets, toOffset: destination)
                }
                .onDelete { offsets in
                    for index in offsets.sorted(by: >) {
                        player.removeQueueItem(at: index)
                    }
                }
            }
        }
        .titubeCollectionListStyle()
    }

    private var lyricsDrawerContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if loadingLyrics {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Searching for lyrics…")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.top, 48)
                } else if let lyrics, !lyrics.text.isEmpty {
                    Text(verbatim: lyrics.text)
                        .font(.title3.weight(.semibold))
                        .lineSpacing(8)
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)

                    if let source = lyrics.source, !source.isEmpty {
                        Text(verbatim: source)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.top, 8)
                    }
                } else {
                    ContentUnavailableView(
                        "Lyrics unavailable",
                        systemImage: "quote.bubble",
                        description: Text("No lyrics are available from YouTube Music for this track.")
                    )
                    .padding(.top, 32)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
        }
        .task(id: track.id) {
            await loadLyricsIfNeeded()
        }
    }

    private var relatedDrawerContent: some View {
        Group {
            if loadingRelated && relatedTracks.isEmpty {
                VStack(spacing: 10) {
                    ProgressView()
                    Text("Loading related tracks…")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if relatedTracks.isEmpty {
                ContentUnavailableView(
                    "No recommendations",
                    systemImage: "sparkles",
                    description: Text("Unable to load related tracks right now.")
                )
            } else {
                List {
                    ForEach(relatedTracks) { item in
                        MusicTrackRow(
                            track: item,
                            isCurrent: item.id == track.id,
                            isPlaying: player.isPlaying,
                            isOffline: offline?.musicDownloads.contains(where: { $0.id == item.id }) ?? false,
                            isLiked: musicLibrary?.isTrackLiked(videoID: item.id) ?? false,
                            onPlay: {
                                player.playMusic(item, queue: relatedTracks, startExpanded: true)
                            }
                        ) {
                            Button("Play next", systemImage: "text.insert") {
                                player.enqueueNext(item)
                            }
                            Button("Add to queue", systemImage: "text.append") {
                                player.appendToQueue(item)
                            }
                            Button("Add to playlist…", systemImage: "text.badge.plus") { relatedSelection = item }
                        }
                        .listRowInsets(EdgeInsets(top: 2, leading: 10, bottom: 2, trailing: 10))
                    }
                }
                .titubeCollectionListStyle()
            }
        }
        .task(id: track.id) {
            await loadRelatedIfNeeded()
        }
    }

    private var playlistPickerSheet: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        newPlaylistTitle = ""
                        showNewPlaylistAlert = true
                    } label: {
                        Label("New playlist…", systemImage: "plus.circle.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(accentColor)
                    }
                }

                if let musicLibrary {
                    let playlists = musicLibrary.playlists()
                    if !playlists.isEmpty {
                        Section("Your playlists") {
                            ForEach(playlists) { playlist in
                                let contains = playlist.tracks.contains(where: { $0.id == track.id })
                                Button {
                                    musicLibrary.addTrack(track, toPlaylistID: playlist.id)
                                    TiTubeHaptics.success()
                                    showPlaylistPicker = false
                                } label: {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(verbatim: playlist.title)
                                                .font(.subheadline.weight(.medium))
                                                .foregroundStyle(.primary)
                                            Text(playlist.tracks.count == 1 ? "\(playlist.tracks.count) track" : "\(playlist.tracks.count) tracks")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        if contains {
                                            Image(systemName: "checkmark.circle.fill")
                                                .foregroundStyle(accentColor)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .titubeCollectionListStyle()
            .navigationTitle("Add to playlist")
            .titubeInlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { showPlaylistPicker = false }
                }
            }
        }
    }

    private func loadLyricsIfNeeded() async {
        guard let musicCatalog, lyricsTrackID != track.id else { return }
        loadingLyrics = true
        lyrics = nil
        let targetID = track.id
        let fetched = try? await musicCatalog.lyrics(for: targetID)
        guard !Task.isCancelled, track.id == targetID else { return }
        lyrics = fetched
        lyricsTrackID = targetID
        loadingLyrics = false
    }

    private func loadRelatedIfNeeded() async {
        guard let musicCatalog, relatedTrackID != track.id else { return }
        loadingRelated = true
        let targetID = track.id
        let fetched = (try? await musicCatalog.related(for: targetID)) ?? []
        guard !Task.isCancelled, track.id == targetID else { return }
        relatedTracks = fetched
        relatedTrackID = targetID
        loadingRelated = false
    }
}

// MARK: - Inline Video Surface Bridge for `Track | Video` Mode

#if os(iOS)
private struct MusicInlineVideoSurface: UIViewRepresentable {
    let playerLayer: AVPlayerLayer?
    let webView: UIView?
    let useWeb: Bool

    func makeUIView(context: Context) -> VideoSurface {
        let surface = VideoSurface()
        surface.backgroundColor = .black
        return surface
    }

    func updateUIView(_ uiView: VideoSurface, context: Context) {
        uiView.attach(playerLayer: playerLayer, webView: webView, useWeb: useWeb)
    }

    static func dismantleUIView(_ uiView: VideoSurface, coordinator: ()) {
        uiView.detach()
    }
}
#elseif os(macOS)
private struct MusicInlineVideoSurface: View {
    let playerLayer: AVPlayerLayer?
    let webView: NSView?
    let useWeb: Bool

    var body: some View {
        MacVideoSurface(
            playerLayer: playerLayer,
            webView: webView,
            useWeb: useWeb,
            fillsScreen: false
        )
    }
}
#endif
#endif
