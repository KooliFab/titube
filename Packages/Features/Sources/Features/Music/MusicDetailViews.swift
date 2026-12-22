import Core
import DesignSystem
import SwiftUI

struct MusicPlaylistDetailView: View {
    let playlist: MusicPlaylist
    let catalog: any MusicCatalog
    let musicLibrary: any MusicLibraryStore
    let player: any PlayerControlling
    let bottomInset: CGFloat
    let onAddTrackToPlaylist: (MusicTrack) -> Void

    @Environment(\.presentTVReceiver) private var presentTVReceiver
    var onSearch: () -> Void = {}
    @State private var removed: [(Int, MusicTrack)] = []
    @State private var loadedPlaylist: MusicPlaylist?
    @State private var isLoading = false
    @Environment(\.offlineLibrary) private var offline
    @Environment(\.colorScheme) private var colorScheme

    private var activePlaylist: MusicPlaylist {
        if playlist.isLocal, let live = musicLibrary.playlists().first(where: { $0.id == playlist.id }) {
            return live
        }
        return loadedPlaylist ?? playlist
    }

    private var offlineIDs: Set<String> {
        Set((offline?.musicDownloads ?? []).map(\.id))
    }

    var body: some View {
        let current = activePlaylist
        let tracks = current.tracks
        let localTracks = tracks.filter { offlineIDs.contains($0.id) }
        let useDownloads = current.isLocal && !localTracks.isEmpty

        List {
            Section {
                VStack(spacing: 14) {
                    MusicArtworkView(url: current.artworkURL, seed: current.id, cornerRadius: 18)
                        .frame(width: 188, height: 188)
                        .shadow(color: .black.opacity(colorScheme == .dark ? 0.35 : 0.14), radius: 16, y: 8)

                    VStack(spacing: 4) {
                        Text(verbatim: current.title)
                            .font(.title3.weight(.bold))
                            .multilineTextAlignment(.center)
                        let countText = tracks.count == 1
                            ? String(localized: "1 track")
                            : String(localized: "\(tracks.count) tracks")
                        Text(verbatim: "\(countText)\(current.subtitle.map { " · \($0)" } ?? "")")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    MusicDetailActions {
                        Button {
                            guard let first = tracks.first else { return }
                            TiTubeHaptics.medium()
                            if useDownloads { player.playDownloadedMusic(localTracks, shuffled: false) }
                            else { player.playMusic(first, queue: tracks, startExpanded: false) }
                        } label: {
                            HStack(spacing: 7) {
                                Image(systemName: "play.fill")
                                    .font(.system(size: 13, weight: .bold))
                                Text(useDownloads && localTracks.count < tracks.count ? String(localized: "Play offline (\(localTracks.count))") : String(localized: "Play"))
                                    .font(.subheadline.weight(.semibold))
                            }
                            .multilineTextAlignment(.center)
                            .foregroundStyle(colorScheme == .dark ? Color.black : Color.white)
                            .padding(.horizontal, 16)
                            .frame(minHeight: 44)
                            .background(TiTubeColors.accent(colorScheme: colorScheme), in: Capsule(style: .continuous))
                        }
                        .buttonStyle(TiTubePressStyle(scale: 0.96))
                        .opacity(tracks.isEmpty ? 0.45 : 1)
                        .disabled(tracks.isEmpty)

                        Button {
                            TiTubeHaptics.medium()
                            if useDownloads {
                                player.playDownloadedMusic(localTracks, shuffled: true)
                            } else {
                                let order = tracks.shuffled()
                                if let first = order.first { player.playMusic(first, queue: order, startExpanded: false) }
                            }
                        } label: {
                            HStack(spacing: 7) {
                                Image(systemName: "shuffle")
                                    .font(.system(size: 13, weight: .semibold))
                                Text("Shuffle")
                                    .font(.subheadline.weight(.semibold))
                            }
                            .multilineTextAlignment(.center)
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 16)
                            .frame(minHeight: 44)
                            .background(
                                TiTubeColors.secondarySurface(colorScheme: colorScheme, pureBlack: false),
                                in: Capsule(style: .continuous)
                            )
                            .overlay(
                                Capsule(style: .continuous)
                                    .strokeBorder(TiTubeColors.hairline(colorScheme: colorScheme), lineWidth: 0.75)
                            )
                        }
                        .buttonStyle(TiTubePressStyle(scale: 0.96))
                        .opacity(tracks.isEmpty ? 0.45 : 1)
                        .disabled(tracks.isEmpty)
                    }

                    MusicDownloadButton(tracks: tracks)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
                if let presentTVReceiver, !tracks.isEmpty {
                    Button("Send playlist to TV…", systemImage: "tv") {
                        presentTVReceiver(tracks.map(\.videoSummary), false)
                    }
                }
            }

            if !removed.isEmpty {
                Button("Undo") {
                    for (index, track) in removed {
                        musicLibrary.addTrack(track, toPlaylistID: current.id)
                        let count = activePlaylist.tracks.count
                        if count > index + 1 {
                            musicLibrary.moveTrack(inPlaylistID: current.id, fromOffsets: IndexSet(integer: count - 1), toOffset: index)
                        }
                    }
                    removed = []
                }
            }
            if isLoading && tracks.isEmpty {
                Section {
                    HStack {
                        Spacer()
                        ProgressView()
                        Spacer()
                    }
                }
            } else if tracks.isEmpty {
                Section {
                    ContentUnavailableView(
                        "Empty playlist",
                        systemImage: "music.note",
                        description: Text("Add tracks from Discover or music search.")
                    )
                    if current.isLocal { Button("Search music", action: onSearch) }
                }
            } else {
                Section("Tracks") {
                    ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                        MusicTrackRow(
                            track: track,
                            isCurrent: player.mode == .music && player.currentTrack?.id == track.id,
                            isPlaying: player.isPlaying,
                            isOffline: offlineIDs.contains(track.id),
                            isLiked: musicLibrary.isTrackLiked(videoID: track.id),
                            indexLabel: "\(index + 1)",
                            onPlay: {
                                player.playMusic(track, queue: tracks, startExpanded: false)
                            }
                        ) {
                            Button("Play next", systemImage: "text.insert") { player.enqueueNext(track) }
                            Button("Add to playlist…", systemImage: "text.badge.plus") { onAddTrackToPlaylist(track) }
                            if let offline, !offlineIDs.contains(track.id) {
                                Button("Download audio (.m4a)", systemImage: "arrow.down.circle") {
                                    offline.enqueueMusic(track, automatic: false)
                                }
                            }
                            if current.isLocal {
                                Divider()
                                Button("Remove from playlist", systemImage: "trash", role: .destructive) {
                                    removed = [(index, track)]
                                    musicLibrary.removeTrack(videoID: track.id, fromPlaylistID: current.id)
                                }
                            }
                        }
                        .listRowInsets(EdgeInsets(top: 2, leading: 10, bottom: 2, trailing: 10))
                    }
                    .onMove { offsets, destination in
                        guard current.isLocal else { return }
                        musicLibrary.moveTrack(inPlaylistID: current.id, fromOffsets: offsets, toOffset: destination)
                    }
                    .onDelete { offsets in
                        guard current.isLocal else { return }
                        removed = offsets.compactMap { tracks.indices.contains($0) ? ($0, tracks[$0]) : nil }
                        for idx in offsets where tracks.indices.contains(idx) {
                            musicLibrary.removeTrack(videoID: tracks[idx].id, fromPlaylistID: current.id)
                        }
                    }
                }
            }
        }
        .titubeCollectionListStyle()
        .contentMargins(.bottom, bottomInset, for: .scrollContent)
        .navigationTitle(current.title)
        .titubeInlineNavigationTitle()
        .task(id: playlist.id) {
            guard !playlist.isLocal, playlist.tracks.isEmpty, loadedPlaylist == nil else { return }
            isLoading = true
            loadedPlaylist = try? await catalog.playlist(id: playlist.id)
            isLoading = false
        }
    }
}

struct MusicArtistDetailView: View {
    let onSimilarArtist: (MusicArtist) -> Void
    let artist: MusicArtist
    let catalog: any MusicCatalog
    let musicLibrary: any MusicLibraryStore
    let player: any PlayerControlling
    let bottomInset: CGFloat
    let onOpenAlbum: (MusicAlbum) -> Void
    let onAddTrackToPlaylist: (MusicTrack) -> Void

    @State private var loaded: MusicArtist?
    @State private var isLoading = false
    @Environment(\.offlineLibrary) private var offline
    @Environment(\.colorScheme) private var colorScheme

    private var active: MusicArtist { loaded ?? artist }

    private var offlineIDs: Set<String> {
        Set((offline?.musicDownloads ?? []).map(\.id))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(spacing: 12) {
                    ChannelAvatarView(url: active.avatarURL, name: active.name, size: 112)
                    Text(verbatim: active.name)
                        .font(.title2.weight(.bold))
                    if let subtitle = active.subtitle, !subtitle.isEmpty {
                        Text(verbatim: subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if !active.id.isEmpty {
                        let followed = musicLibrary.followedArtists().contains { $0.id == active.id }
                        Button {
                            musicLibrary.setFollowed(!followed, artist: active)
                        } label: {
                            Label(followed ? "Following" : "Follow", systemImage: followed ? "checkmark" : "plus")
                        }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("music.artist.follow")
                    }
                    if let first = active.topTracks.first {
                        Button {
                            TiTubeHaptics.medium()
                            player.playMusic(first, queue: active.topTracks, startExpanded: false)
                        } label: {
                            HStack(spacing: 7) {
                                Image(systemName: "play.fill")
                                    .font(.system(size: 13, weight: .bold))
                                Text("Play top tracks")
                                    .font(.subheadline.weight(.semibold))
                            }
                            .multilineTextAlignment(.center)
                            .foregroundStyle(colorScheme == .dark ? Color.black : Color.white)
                            .padding(.horizontal, 20)
                            .frame(minHeight: 44)
                            .background(TiTubeColors.accent(colorScheme: colorScheme), in: Capsule(style: .continuous))
                        }
                        .buttonStyle(TiTubePressStyle(scale: 0.96))
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 12)

                if isLoading && active.topTracks.isEmpty {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                }

                if !active.topTracks.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Top Tracks")
                            .font(.title3.weight(.bold))
                            .padding(.horizontal, 16)

                        VStack(spacing: 4) {
                            ForEach(active.topTracks) { track in
                                MusicTrackRow(
                                    track: track,
                                    isCurrent: player.mode == .music && player.currentTrack?.id == track.id,
                                    isPlaying: player.isPlaying,
                                    isOffline: offlineIDs.contains(track.id),
                                    isLiked: musicLibrary.isTrackLiked(videoID: track.id),
                                    onPlay: {
                                        player.playMusic(track, queue: active.topTracks, startExpanded: false)
                                    }
                                ) {
                                    Button("Play next", systemImage: "text.insert") { player.enqueueNext(track) }
                                    Button("Add to playlist…", systemImage: "text.badge.plus") { onAddTrackToPlaylist(track) }
                                }
                            }
                        }
                        .padding(.horizontal, 8)
                    }
                }

                if !active.albums.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Albums & Singles")
                            .font(.title3.weight(.bold))
                            .padding(.horizontal, 16)

                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHStack(spacing: 14) {
                                ForEach(active.albums) { album in
                                    Button {
                                        onOpenAlbum(album)
                                    } label: {
                                        VStack(alignment: .leading, spacing: 6) {
                                            MusicArtworkView(url: album.artworkURL, seed: album.id, cornerRadius: 12)
                                                .frame(width: 136, height: 136)
                                            Text(verbatim: album.title)
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(.primary)
                                                .lineLimit(2)
                                            if let year = album.year {
                                                Text(verbatim: year)
                                                    .font(.caption2)
                                                    .foregroundStyle(.secondary)
                                            }
                                        }
                                        .frame(width: 136, alignment: .leading)
                                    }
                                    .buttonStyle(TiTubePressStyle(scale: 0.96))
                                }
                            }
                            .padding(.horizontal, 16)
                        }
                    }
                }
                if let links = active.similarArtists, !links.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Similar artists").font(.headline)
                        ForEach(links) { link in
                            Button {
                                onSimilarArtist(link)
                            } label: {
                                HStack {
                                    MusicArtworkView(url: link.avatarURL, seed: link.id, cornerRadius: 22)
                                        .frame(width: 44, height: 44)
                                    Text(verbatim: link.name).lineLimit(2)
                                    Spacer()
                                    Image(systemName: "chevron.right").foregroundStyle(.secondary)
                                }
                            }.buttonStyle(.plain)
                        }
                    }.padding(.horizontal, 16)
                }
            }
            .padding(.bottom, bottomInset + 24)
        }
        .titubeCanvasBackground()
        .navigationTitle(active.name)
        .titubeInlineNavigationTitle()
        .task(id: artist.id) {
            guard active.topTracks.isEmpty else { return }
            isLoading = true
            loaded = try? await catalog.artist(id: artist.id)
            isLoading = false
        }
    }
}

struct MusicAlbumDetailView: View {
    let onVersion: (MusicAlbum) -> Void
    let onArtist: (String, String?) -> Void
    let album: MusicAlbum
    let catalog: any MusicCatalog
    let musicLibrary: any MusicLibraryStore
    let player: any PlayerControlling
    let bottomInset: CGFloat
    let onAddTrackToPlaylist: (MusicTrack) -> Void

    @State private var loaded: MusicAlbum?
    @State private var isLoading = false
    @Environment(\.offlineLibrary) private var offline
    @Environment(\.colorScheme) private var colorScheme

    private var active: MusicAlbum { loaded ?? album }

    private var offlineIDs: Set<String> {
        Set((offline?.musicDownloads ?? []).map(\.id))
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                VStack(spacing: 12) {
                    MusicArtworkView(url: active.artworkURL, seed: active.id, cornerRadius: 18)
                        .frame(width: 196, height: 196)
                    Text(verbatim: active.title)
                        .font(.title3.weight(.bold))
                        .multilineTextAlignment(.center)
                    let artist = active.artist.isEmpty ? active.tracks.first?.artist ?? "" : active.artist
                    if !artist.isEmpty {
                        Button {
                            onArtist(artist, active.artistID ?? album.artistID ?? active.tracks.first(where: { $0.artist == artist })?.artistID)
                        } label: {
                            Text(verbatim: artist).font(.subheadline.weight(.medium)).frame(minHeight: 44)
                        }
                    }
                    if let year = active.year ?? album.year {
                        Text(verbatim: year).font(.subheadline).foregroundStyle(.secondary)
                    }
                    if let first = active.tracks.first {
                        MusicDetailActions {
                            Button {
                                TiTubeHaptics.medium()
                                player.playMusic(first, queue: active.tracks, startExpanded: false)
                            } label: {
                                HStack(spacing: 7) {
                                    Image(systemName: "play.fill")
                                        .font(.system(size: 13, weight: .bold))
                                    Text("Play")
                                        .font(.subheadline.weight(.semibold))
                                }
                                .multilineTextAlignment(.center)
                                .foregroundStyle(colorScheme == .dark ? Color.black : Color.white)
                                .padding(.horizontal, 16)
                                .frame(minHeight: 44)
                                .background(TiTubeColors.accent(colorScheme: colorScheme), in: Capsule(style: .continuous))
                            }
                            .buttonStyle(TiTubePressStyle(scale: 0.96))

                            Button {
                                guard let pick = active.tracks.randomElement() else { return }
                                TiTubeHaptics.medium()
                                player.playMusic(pick, queue: active.tracks.shuffled(), startExpanded: false)
                            } label: {
                                HStack(spacing: 7) {
                                    Image(systemName: "shuffle")
                                        .font(.system(size: 13, weight: .semibold))
                                    Text("Shuffle")
                                        .font(.subheadline.weight(.semibold))
                                }
                                .multilineTextAlignment(.center)
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 16)
                                .frame(minHeight: 44)
                                .background(
                                    TiTubeColors.secondarySurface(colorScheme: colorScheme, pureBlack: false),
                                    in: Capsule(style: .continuous)
                                )
                                .overlay(
                                    Capsule(style: .continuous)
                                        .strokeBorder(TiTubeColors.hairline(colorScheme: colorScheme), lineWidth: 0.75)
                                )
                            }
                            .buttonStyle(TiTubePressStyle(scale: 0.96))
                        }
                        MusicDownloadButton(tracks: active.tracks)
                    }
                }
                .padding(.top, 10)

                if isLoading && active.tracks.isEmpty {
                    ProgressView().padding(.vertical, 24)
                } else {
                    VStack(spacing: 4) {
                        ForEach(Array(active.tracks.enumerated()), id: \.element.id) { index, track in
                            MusicTrackRow(
                                track: track,
                                isCurrent: player.mode == .music && player.currentTrack?.id == track.id,
                                isPlaying: player.isPlaying,
                                isOffline: offlineIDs.contains(track.id),
                                isLiked: musicLibrary.isTrackLiked(videoID: track.id),
                                indexLabel: "\(index + 1)",
                                onPlay: {
                                    player.playMusic(track, queue: active.tracks, startExpanded: false)
                                }
                            ) {
                                Button("Play next", systemImage: "text.insert") { player.enqueueNext(track) }
                                Button("Add to playlist…", systemImage: "text.badge.plus") { onAddTrackToPlaylist(track) }
                                if let offline, !offlineIDs.contains(track.id) {
                                    Button("Download audio (.m4a)", systemImage: "arrow.down.circle") {
                                        offline.enqueueMusic(track, automatic: false)
                                    }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 8)
                }
                if let links = active.otherVersions, !links.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Other versions").font(.headline)
                        ForEach(links) { link in
                            Button {
                                onVersion(link)
                            } label: {
                                HStack {
                                    MusicArtworkView(url: link.artworkURL, seed: link.id, cornerRadius: 8)
                                        .frame(width: 44, height: 44)
                                    Text(verbatim: link.title).lineLimit(2)
                                    Spacer()
                                    Image(systemName: "chevron.right").foregroundStyle(.secondary)
                                }
                            }.buttonStyle(.plain)
                        }
                    }.padding(.horizontal, 16)
                }
            }
            .padding(.bottom, bottomInset + 24)
        }
        .titubeCanvasBackground()
        .navigationTitle(active.title)
        .titubeInlineNavigationTitle()
        .task(id: album.id) {
            guard active.tracks.isEmpty else { return }
            isLoading = true
            loaded = try? await catalog.album(id: album.id)
            isLoading = false
        }
    }
}

struct AddToMusicPlaylistSheet: View {
    let track: MusicTrack
    let musicLibrary: any MusicLibraryStore

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    var onSaved: (MusicPlaylist) -> Void = { _ in }
    @State private var showNewAlert = false
    @State private var title = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        title = ""
                        showNewAlert = true
                    } label: {
                        Label("New playlist…", systemImage: "plus.circle.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(TiTubeColors.accent(colorScheme: colorScheme))
                    }
                }

                let playlists = musicLibrary.playlists()
                if !playlists.isEmpty {
                    Section("Your playlists") {
                        ForEach(playlists) { playlist in
                            let alreadyIn = playlist.tracks.contains { $0.id == track.id }
                            Button {
                                musicLibrary.addTrack(track, toPlaylistID: playlist.id)
                                onSaved(playlist)
                                TiTubeHaptics.success()
                                dismiss()
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(verbatim: playlist.title)
                                            .foregroundStyle(.primary)
                                        Text(playlist.tracks.count == 1 ? String(localized: "1 track") : String(localized: "\(playlist.tracks.count) tracks"))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if alreadyIn {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(TiTubeColors.accent(colorScheme: colorScheme))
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
                    Button("Close") { dismiss() }
                }
            }
            .alert("New playlist", isPresented: $showNewAlert) {
                TextField("Playlist name", text: $title)
                Button("Create") {
                    onSaved(musicLibrary.createPlaylist(title: title, initialTracks: [track]))
                    TiTubeHaptics.success()
                    dismiss()
                }
                Button("Cancel", role: .cancel) {}
            }
        }
    }
}

private struct MusicDetailActions<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 8))
            : AnyLayout(HStackLayout(spacing: 8))
        layout { content() }
    }
}
