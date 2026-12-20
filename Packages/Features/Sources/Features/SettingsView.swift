import Core
import DesignSystem
import SwiftUI
import UniformTypeIdentifiers

public struct SettingsView<AccountSection: View>: View {
    private let catalog: (any VideoCatalog)?
    private let library: any LibraryStore
    private let settings: PlaybackSettings
    private let onPlay: ((VideoSummary) -> Void)?
    private let bottomInset: CGFloat
    private let isEmbeddedTab: Bool
    private let accountSection: AccountSection
    @Binding private var showImporter: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.offlineLibrary) private var offline
    @Environment(\.videoCache) private var videoCache
    @Environment(\.platformPolicy) private var policy
    @State private var viewModel = SettingsViewModel()

    public init(
        catalog: (any VideoCatalog)? = nil,
        library: any LibraryStore,
        settings: PlaybackSettings,
        onPlay: ((VideoSummary) -> Void)? = nil,
        bottomInset: CGFloat = 0,
        isEmbeddedTab: Bool = false,
        showImporter: Binding<Bool>,
        @ViewBuilder accountSection: () -> AccountSection
    ) {
        self.catalog = catalog
        self.library = library
        self.settings = settings
        self.onPlay = onPlay
        self.bottomInset = bottomInset
        self.isEmbeddedTab = isEmbeddedTab
        _showImporter = showImporter
        self.accountSection = accountSection()
    }

    public var body: some View {
        if isEmbeddedTab {
            settingsContent
        } else {
            NavigationStack {
                settingsContent
            }
        }
    }

    private var settingsContent: some View {
        @Bindable var settings = settings
        let subscriptionCount = library.subscriptions().count
        let offlineBytes = SettingsViewModel.offlineTotalBytes(offline)

        return List {
            Section {
                AppearanceSettingsRows(settings: settings, showIcons: true)
            } header: {
                Text("Appearance")
            } footer: {
                Text("By default, Dark Mode uses a soft graphite tone to better separate cards and the player.")
            }

            Section("Playback") {
                PlaybackSettingsRows(
                    settings: settings,
                    availableMaxHeights: policy.availableMaxHeights,
                    showIcons: true
                )
            }

            RemoteTVSettingsSection(showIcons: true)

            Section {
                Toggle(isOn: $settings.sponsorBlockEnabled) {
                    HStack(spacing: 12) {
                        SettingsRowIcon(symbol: "forward.end.fill", color: .green)
                        Text("Skip segments")
                    }
                }

                if settings.sponsorBlockEnabled {
                    NavigationLink {
                        SponsorBlockSettingsView(settings: settings)
                    } label: {
                        LabeledContent("Skipped categories") {
                            Text("\(settings.sponsorBlockCategories.count)/\(SponsorBlockCategory.allCases.count)")
                                .foregroundStyle(.secondary)
                        }
                    }

                    Toggle("Show Undo notification", isOn: $settings.showSponsorSkipToast)
                }
            } header: {
                Text("SponsorBlock")
            } footer: {
                Text("Skip sponsored segments automatically using community-submitted SponsorBlock timestamps.")
            }

            accountSection

            Section {
                Toggle(isOn: $settings.syncYouTubeWatchHistory) {
                    HStack(spacing: 12) {
                        SettingsRowIcon(symbol: "arrow.triangle.2.circlepath", color: .blue)
                        Text("Sync YouTube watch history")
                    }
                }
            } footer: {
                Text("Silently reports watched videos to your signed-in YouTube account so your Home feed stays up to date.")
            }

            Section {
                if let catalog, let onPlay {
                    NavigationLink {
                        SubscriptionsView(
                            catalog: catalog,
                            library: library,
                            onPlay: onPlay,
                            bottomInset: bottomInset
                        )
                    } label: {
                        HStack(spacing: 12) {
                            SettingsRowIcon(symbol: "person.2.fill", color: .indigo)
                            Text("Subscribed channels")
                            Spacer()
                            Text("\(subscriptionCount)")
                                .foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityIdentifier("settings.subscriptions")

                    if subscriptionCount > 0 {
                        NavigationLink {
                            HomeView(
                                catalog: catalog,
                                library: library,
                                settings: settings,
                                onPlay: onPlay,
                                bottomInset: bottomInset
                            ) {
                                showImporter = true
                            }
                        } label: {
                            HStack(spacing: 12) {
                                SettingsRowIcon(symbol: "rectangle.stack.fill", color: .teal)
                                Text("Subscriptions feed")
                            }
                        }
                        .accessibilityIdentifier("settings.subscriptionsFeed")
                    }
                }

                Button {
                    showImporter = true
                } label: {
                    HStack(spacing: 12) {
                        SettingsRowIcon(symbol: "square.and.arrow.down.fill", color: .teal)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Import subscriptions")
                                .foregroundStyle(.primary)
                            Text("subscriptions.csv file (Google Takeout)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .disabled(viewModel.importing)
                .accessibilityIdentifier("settings.importCSV")

                if viewModel.importing {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Importing…")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                if let message = viewModel.importMessage {
                    Label(message, systemImage: viewModel.importSucceeded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(viewModel.importSucceeded ? Color.accentColor : Color.red)
                }
            } header: {
                Text("Subscriptions")
            } footer: {
                Text("Optional: import your Google Takeout subscriptions or sync your account to browse your channels offline.")
            }

            Section("Offline & Storage") {
                Picker(selection: $settings.defaultOfflineQuality) {
                    ForEach(OfflineQuality.allCases, id: \.self) { quality in
                        Text(quality.shortLabel).tag(quality)
                    }
                } label: {
                    HStack(spacing: 12) {
                        SettingsRowIcon(symbol: "arrow.down.circle.fill", color: .blue)
                        Text("Offline quality")
                    }
                }

                if offline != nil {
                    Toggle(isOn: $settings.downloadLikedMusicOnWiFi) {
                        HStack(spacing: 12) {
                            SettingsRowIcon(symbol: "heart.circle.fill", color: .pink)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Download liked songs on Wi-Fi")
                                Text("Saves the audio of each song you like, never over cellular data.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .accessibilityIdentifier("settings.downloadLikedMusic")

                    if let onPlay {
                        NavigationLink {
                            MyVideosView(
                                library: library,
                                onPlay: onPlay,
                                bottomInset: bottomInset,
                                lockedSegment: .offline
                            )
                        } label: {
                            LabeledContent("Offline videos", value: SettingsViewModel.formattedBytes(offlineBytes))
                        }
                        .accessibilityIdentifier("settings.offlineVideos")
                    } else {
                        LabeledContent("Offline videos", value: SettingsViewModel.formattedBytes(offlineBytes))
                    }
                }

                LabeledContent("Thumbnail cache", value: SettingsViewModel.formattedBytes(viewModel.cacheBytes))

                Button {
                    viewModel.clearThumbnailCache()
                } label: {
                    Label(
                        viewModel.cacheCleared ? String(localized: "Cache cleared") : String(localized: "Clear thumbnail cache"),
                        systemImage: viewModel.cacheCleared ? "checkmark.circle" : "trash"
                    )
                }

                if let videoCache {
                    LabeledContent("Tab video cache", value: SettingsViewModel.formattedBytes(viewModel.videoCacheBytes))

                    Button {
                        viewModel.clearVideoCache(videoCache)
                    } label: {
                        Label(
                            viewModel.videoCacheCleared ? String(localized: "Cache cleared") : String(localized: "Clear tab video cache"),
                            systemImage: viewModel.videoCacheCleared ? "checkmark.circle" : "trash"
                        )
                    }
                    .accessibilityIdentifier("settings.clearVideoCache")
                }

                if !library.watchHistory().isEmpty {
                    Button("Clear watch history", role: .destructive) {
                        viewModel.confirmClearHistory = true
                    }
                }
            }

            Section {
                NavigationLink {
                    AdvancedSettingsView(settings: settings)
                } label: {
                    HStack(spacing: 12) {
                        SettingsRowIcon(symbol: "wrench.and.screwdriver.fill", color: .gray)
                        Text("Advanced & Troubleshooting")
                    }
                }
                .accessibilityIdentifier("settings.advanced")
            }
        }
        .titubeCollectionListStyle()
        .titubeCanvasBackground()
        .contentMargins(.bottom, bottomInset, for: .scrollContent)
        .navigationTitle("Settings")
        .titubeInlineNavigationTitle()
        .toolbar {
            if !isEmbeddedTab {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("settings.done")
                }
            }
        }
        .confirmationDialog(
            "Clear all watch history?",
            isPresented: $viewModel.confirmClearHistory,
            titleVisibility: .visible
        ) {
            Button("Clear history", role: .destructive) {
                library.clearHistory()
                TiTubeHaptics.warning()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes the list of recently watched videos on this device.")
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.commaSeparatedText, .plainText]) { result in
            Task { await viewModel.importTakeoutSelection(result, into: library) }
        }
        .onAppear {
            viewModel.refreshCacheMetrics()
            viewModel.refreshVideoCacheMetrics(videoCache)
        }
    }
}

private struct SponsorBlockSettingsView: View {
    let settings: PlaybackSettings

    var body: some View {
        List {
            Section {
                SponsorBlockCategoryToggles(settings: settings)
            } header: {
                Text("Categories to skip")
            } footer: {
                Text("Choose which segment types to skip automatically during playback.")
            }

            Section {
                Link(destination: URL(string: "https://sponsor.ajay.app/")!) {
                    Label("Learn more about SponsorBlock", systemImage: "arrow.up.right.square")
                }
            }
        }
        .titubeCollectionListStyle()
        .titubeCanvasBackground()
        .navigationTitle("SponsorBlock")
        .titubeInlineNavigationTitle()
    }
}

private struct AdvancedSettingsView: View {
    let settings: PlaybackSettings

    var body: some View {
        @Bindable var settings = settings
        List {
            Section {
                Toggle("Allow remote server", isOn: $settings.allowRemote)
            } header: {
                Text("Stream extraction")
            } footer: {
                Text("If local extraction fails, YouTubeKit's remote server may receive the video ID to resolve the stream.")
            }

            Section {
                Toggle("Force web player", isOn: $settings.forceWeb)
            } header: {
                Text("Troubleshooting")
            } footer: {
                Text("Always use the web player fallback instead of AVPlayer. Only enable this if native extraction temporarily fails.")
            }

            Section("About TiTube") {
                AboutTiTubeRows(storageLabel: String(localized: "Local on this device"))
            }
        }
        .titubeCollectionListStyle()
        .titubeCanvasBackground()
        .navigationTitle("Advanced & Troubleshooting")
        .titubeInlineNavigationTitle()
    }
}
