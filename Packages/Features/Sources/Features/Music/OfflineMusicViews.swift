import Core
import DesignSystem
import SwiftUI

struct OfflineMusicCard: View {
    let tracks: [MusicTrack]
    let player: any PlayerControlling
    let open: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var textSize

    static func summary(_ tracks: [MusicTrack]) -> String {
        let count = tracks.count == 1 ? String(localized: "1 track") : String(localized: "\(tracks.count) tracks")
        let seconds = tracks.compactMap(\.duration).reduce(0, +)
        guard seconds > 0, seconds.isFinite else { return count }
        let duration = Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
        return count + " · " + duration
    }

    var body: some View {
        let accent = TiTubeColors.accent(colorScheme: scheme)
        let active = player.downloadedQueue && tracks.contains { $0.id == player.currentTrack?.id }
        let playing = active && player.isPlaying
        HStack(spacing: 10) {
            Button(action: open) {
                HStack(spacing: 12) {
                    if !textSize.isAccessibilitySize {
                        artwork.frame(width: 72, height: 72).clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 4) {
                            Text("Offline").font(.headline)
                            Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(accent)
                        }
                        Text(verbatim: tracks.isEmpty ? String(localized: "Add tracks") : Self.summary(tracks))
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("music.library.downloads")
            if !tracks.isEmpty {
                if tracks.count > 1 && !textSize.isAccessibilitySize {
                    Button {
                        player.playDownloadedMusic(tracks, shuffled: true)
                    } label: {
                        Image(systemName: "shuffle").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Shuffle")
                }
                Button {
                    if active { player.togglePlay() }
                    else { player.playDownloadedMusic(tracks, shuffled: false) }
                } label: {
                    Image(systemName: playing ? "pause.fill" : "play.fill")
                        .frame(width: 48, height: 48)
                        .foregroundStyle(scheme == .dark ? Color.black : .white)
                        .background(accent, in: Circle())
                }
                .accessibilityLabel(playing ? "Pause" : "Play offline")
                .accessibilityIdentifier("music.offline.play")
            }
        }
        .padding(12)
        .background(accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 20))
    }

    @ViewBuilder private var artwork: some View {
        if tracks.isEmpty {
            Image(systemName: "arrow.down.circle.fill").font(.largeTitle).foregroundStyle(.tint)
        } else if tracks.count < 4, let track = tracks.first {
            MusicArtworkView(url: track.artworkURL, seed: track.id, cornerRadius: 0)
        } else {
            LazyVGrid(columns: [.init(.fixed(36), spacing: 0), .init(.fixed(36), spacing: 0)], spacing: 0) {
                ForEach(tracks.prefix(4)) { track in
                    MusicArtworkView(url: track.artworkURL, seed: track.id, cornerRadius: 0)
                        .frame(width: 36, height: 36)
                }
            }
        }
    }
}

struct MusicDownloadManager: View {
    let settings: PlaybackSettings
    let bottomInset: CGFloat
    @Environment(\.offlineLibrary) private var offline
    @State private var selected: Set<String> = []

    var body: some View {
        @Bindable var settings = settings
        let tracks = offline?.downloadedTracks ?? []
        let ids = Set(tracks.map(\.id))
        let chosen = selected.intersection(ids)
        List {
            Section {
                Toggle("Download liked songs on Wi-Fi", isOn: $settings.downloadLikedMusicOnWiFi)
                    .accessibilityIdentifier("music.liked.autoDownload")
            } footer: {
                Text("Removing a download keeps your likes and playlists. Removed songs stay off this device until you download them again.")
            }
            if let offline {
                let jobs = offline.jobs.filter { $0.musicTrack != nil }
                ForEach(jobs) { job in
                    MusicDownloadJobRow(job: job, offline: offline)
                }
            }
            if let message = offline?.errorMessage { Text(verbatim: message).foregroundStyle(.red) }
            if tracks.isEmpty {
                ContentUnavailableView("No offline audio tracks", systemImage: "arrow.down.circle")
            } else {
                Section {
                    Button(chosen == ids ? "Deselect all" : "Select all") {
                        selected = chosen == ids ? [] : ids
                    }
                    ForEach(tracks) { track in
                        Button {
                            if !selected.insert(track.id).inserted { selected.remove(track.id) }
                        } label: {
                            HStack {
                                MusicArtworkView(url: track.artworkURL, seed: track.id, cornerRadius: 8)
                                    .frame(width: 44, height: 44)
                                VStack(alignment: .leading) {
                                    Text(verbatim: track.title).font(.body.bold())
                                    Text(verbatim: track.artist).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: chosen.contains(track.id) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(.tint)
                            }.contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(chosen.contains(track.id) ? .isSelected : [])
                    }
                } header: { Text(verbatim: OfflineMusicCard.summary(tracks)) }
            }
        }
        .navigationTitle("Manage downloads")
        .titubeInlineNavigationTitle()
        .safeAreaInset(edge: .bottom) {
            VStack {
                if !chosen.isEmpty {
                    Button("Remove downloads", role: .destructive) {
                        offline?.removeMusic(ids: chosen)
                        selected = []
                    }.buttonStyle(.bordered)
                }
                if bottomInset == 0, let offline, offline.canUndoMusicRemoval {
                    Button("Undo") { offline.undoMusicRemoval() }.buttonStyle(.borderedProminent)
                }
            }.padding(.bottom, bottomInset)
        }
    }
}
