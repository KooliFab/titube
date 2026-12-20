import DesignSystem
import SwiftUI
import YTData

struct GoogleSubscriptionSection: View {
    let sync: YouTubeSubscriptionSync
    var musicImport: YouTubeMusicImport?
    let connect: () -> Void
    @State private var showMusicImport = false

    var body: some View {
        Section {
            if let channel = sync.channel {
                HStack(spacing: 12) {
                    ChannelAvatarView(url: channel.avatarURL, name: channel.name, size: 42)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: channel.name)
                            .font(.subheadline.weight(.semibold))
                        if let updatedAt = sync.updatedAt {
                            HStack(spacing: 4) {
                                Text("Synced")
                                Text(updatedAt, style: .relative)
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        } else {
                            Text("Active Channel")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Image(systemName: sync.requiresSignIn ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(sync.requiresSignIn ? .orange : Color.accentColor)
                }
                .padding(.vertical, 2)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Active Channel")
                .accessibilityValue(channel.name)
                .accessibilityIdentifier("youtube.activeChannel")
            }

            if sync.isConfigured {
                if sync.needsSignIn {
                    Button(action: connect) {
                        HStack(spacing: 12) {
                            SettingsRowIcon(symbol: "person.crop.circle.fill", color: .red)
                            Text(sync.requiresSignIn ? "Reconnect Your YouTube Channel" : "Connect a YouTube Channel")
                                .foregroundStyle(.primary)
                        }
                    }
                    .disabled(sync.isWorking)
                    .accessibilityIdentifier("youtube.signIn")
                }

                if sync.isConnected {
                    Button {
                        TiTubeHaptics.light()
                        Task { await sync.refresh(force: true) }
                    } label: {
                        HStack(spacing: 12) {
                            SettingsRowIcon(symbol: "arrow.clockwise", color: .teal)
                            Text("Sync Now")
                                .foregroundStyle(.primary)
                        }
                    }
                    .disabled(sync.isWorking || sync.requiresSignIn)

                    if let musicImport, musicImport.isAvailable {
                        Button {
                            TiTubeHaptics.light()
                            showMusicImport = true
                        } label: {
                            HStack(spacing: 12) {
                                SettingsRowIcon(symbol: "music.note.list", color: .pink)
                                Text("Import YouTube Music Library…")
                                    .foregroundStyle(.primary)
                            }
                        }
                        .disabled(sync.isWorking)
                        .accessibilityIdentifier("youtube.importMusic")
                        .sheet(isPresented: $showMusicImport) {
                            YouTubeMusicImportSheet(musicImport: musicImport)
                        }
                    }

                    if !sync.requiresSignIn {
                        Button(action: connect) {
                            HStack(spacing: 12) {
                                SettingsRowIcon(symbol: "person.2.fill", color: .blue)
                                Text("Switch YouTube Channel")
                                    .foregroundStyle(.primary)
                            }
                        }
                        .disabled(sync.isWorking)
                    }

                    Button(role: .destructive) {
                        TiTubeHaptics.warning()
                        sync.signOut()
                    } label: {
                        Label("Sign Out", systemImage: "rectangle.portrait.and.arrow.right")
                    }
                    .disabled(sync.isWorking)
                }

                if sync.isConnected || sync.message != nil {
                    Link(destination: URL(string: "https://support.google.com/youtube/answer/6019090")!) {
                        Label("Change Default Channel on YouTube", systemImage: "arrow.up.right.square")
                            .font(.footnote)
                    }
                }
            } else {
                Text("Google sign-in must be configured for this build of TiTube.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            if sync.isWorking {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Syncing…")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            if let failure = sync.failure {
                Label(failure, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.red)
            } else if let message = sync.message {
                Label(message, systemImage: "info.circle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("YouTube Account")
        }
    }
}

/// Lets the user pick which of their YouTube playlists, and whether their liked music, to copy into the music library.
struct YouTubeMusicImportSheet: View {
    let musicImport: YouTubeMusicImport
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<String> = []
    @State private var includeLiked = true
    @State private var preselected = false

    var body: some View {
        NavigationStack {
            List { content }
                .navigationTitle("Import from YouTube")
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(isFinished ? "Done" : "Cancel") { dismiss() }
                            .disabled(musicImport.isBusy)
                    }
                    if musicImport.state == .ready {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Import") {
                                TiTubeHaptics.light()
                                Task { await musicImport.importSelection(playlistIDs: selected, includeLiked: includeLiked) }
                            }
                            .disabled(selected.isEmpty && !includeLiked)
                            .accessibilityIdentifier("youtube.importMusic.confirm")
                        }
                    }
                }
        }
        .interactiveDismissDisabled(musicImport.isBusy)
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 460)
        #endif
        .task {
            musicImport.reset()
            await musicImport.loadPlaylists()
        }
        .onChange(of: musicImport.state) { _, state in
            guard state == .ready, !preselected else { return }
            preselected = true
            selected = Set(musicImport.playlists.map(\.id))
        }
    }

    private var isFinished: Bool {
        if case .finished = musicImport.state { true } else { false }
    }

    @ViewBuilder
    private var content: some View {
        switch musicImport.state {
        case .idle, .loading:
            HStack(spacing: 10) {
                ProgressView()
                Text("Loading your playlists…")
                    .foregroundStyle(.secondary)
            }
        case .ready:
            Section {
                Toggle(isOn: $includeLiked) {
                    Label("Liked Music", systemImage: "heart.fill")
                }
            } footer: {
                Text("Videos you liked on YouTube or YouTube Music that YouTube files under Music.")
            }
            Section {
                if musicImport.playlists.isEmpty {
                    Text("This channel has no playlists of its own.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(musicImport.playlists) { playlist in
                        Toggle(isOn: binding(for: playlist.id)) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: playlist.title)
                                Text("\(playlist.itemCount) items")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            } header: {
                HStack {
                    Text("Playlists")
                    Spacer()
                    if !musicImport.playlists.isEmpty {
                        let allSelected = selected.count == musicImport.playlists.count
                        Button(allSelected ? "Select None" : "Select All") {
                            selected = allSelected ? [] : Set(musicImport.playlists.map(\.id))
                        }
                        .font(.caption)
                        .textCase(nil)
                    }
                }
            } footer: {
                Text("Only playlists created by this channel are listed. Importing again adds new tracks to playlists imported before.")
            }
        case let .importing(completed, total):
            VStack(alignment: .leading, spacing: 10) {
                ProgressView(value: Double(completed), total: Double(max(total, 1)))
                Text("Imported \(completed) of \(total)…")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
        case let .finished(result):
            Section {
                Label("Import complete", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Color.accentColor)
                LabeledContent("Liked songs added", value: result.likedAdded.formatted())
                LabeledContent("Playlists created", value: result.playlistsCreated.formatted())
                LabeledContent("Playlists updated", value: result.playlistsUpdated.formatted())
                LabeledContent("Tracks added", value: result.tracksAdded.formatted())
            } footer: {
                Text("Find them in Music, under Library.")
            }
        case let .failed(message):
            Section {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                Button("Try Again") {
                    musicImport.reset()
                    Task { await musicImport.loadPlaylists() }
                }
            }
        }
    }

    private func binding(for id: String) -> Binding<Bool> {
        Binding(
            get: { selected.contains(id) },
            set: { isOn in
                if isOn { selected.insert(id) } else { selected.remove(id) }
            }
        )
    }
}
