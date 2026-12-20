import Core
import DesignSystem
import SwiftUI
import UniformTypeIdentifiers

/// Native macOS Settings window (`⌘,`) composing the shared `SettingsViewModel` and `SettingsSections`.
public struct MacSettingsView<AccountSection: View>: View {
    private let library: any LibraryStore
    private let settings: PlaybackSettings
    private let accountSection: AccountSection
    @State private var showImporter = false
    @State private var viewModel = SettingsViewModel()
    @Environment(\.offlineLibrary) private var offline
    @Environment(\.videoCache) private var videoCache

    public init(
        library: any LibraryStore,
        settings: PlaybackSettings,
        @ViewBuilder accountSection: () -> AccountSection
    ) {
        self.library = library
        self.settings = settings
        self.accountSection = accountSection()
    }

    public var body: some View {
        @Bindable var settings = settings
        let offlineBytes = SettingsViewModel.offlineTotalBytes(offline)

        TabView {
            Form {
                Section("Appearance") {
                    AppearanceSettingsRows(settings: settings, showIcons: false)
                }
                Section("Storage & Cache") {
                    if offline != nil {
                        LabeledContent("Offline videos", value: SettingsViewModel.formattedBytes(offlineBytes))
                    }
                    if let videoCache {
                        LabeledContent("Tab video cache", value: SettingsViewModel.formattedBytes(viewModel.videoCacheBytes))
                        Button(viewModel.videoCacheCleared ? String(localized: "Cache cleared") : String(localized: "Clear tab video cache")) {
                            viewModel.clearVideoCache(videoCache)
                        }
                    }
                    LabeledContent("Thumbnail cache", value: SettingsViewModel.formattedBytes(viewModel.cacheBytes))
                    HStack {
                        Button(viewModel.cacheCleared ? String(localized: "Cache cleared") : String(localized: "Clear thumbnail cache")) {
                            viewModel.clearThumbnailCache()
                        }
                        Spacer()
                        if !library.watchHistory().isEmpty {
                            Button("Clear history", role: .destructive) {
                                viewModel.confirmClearHistory = true
                            }
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .tabItem { Label("General", systemImage: "gearshape") }

            Form {
                Section("Playback") {
                    PlaybackSettingsRows(
                        settings: settings,
                        availableMaxHeights: PlatformPolicy.mac.availableMaxHeights,
                        showIcons: false
                    )
                    Picker("Default offline quality", selection: $settings.defaultOfflineQuality) {
                        ForEach(OfflineQuality.allCases, id: \.self) { quality in
                            Text(quality.shortLabel).tag(quality)
                        }
                    }
                    if offline != nil {
                        Toggle("Download liked songs on Wi-Fi", isOn: $settings.downloadLikedMusicOnWiFi)
                    }
                }
                RemoteTVSettingsSection(showIcons: false)
            }
            .formStyle(.grouped)
            .tabItem { Label("Playback", systemImage: "play.rectangle") }

            Form {
                Section {
                    Toggle("Skip sponsored segments", isOn: $settings.sponsorBlockEnabled)
                    if settings.sponsorBlockEnabled {
                        Toggle("Show Undo notification", isOn: $settings.showSponsorSkipToast)
                    }
                } header: {
                    Text("SponsorBlock")
                } footer: {
                    Text("Skip sponsored segments automatically using community-submitted SponsorBlock timestamps.")
                }

                if settings.sponsorBlockEnabled {
                    Section("Skipped categories") {
                        SponsorBlockCategoryToggles(settings: settings)
                    }
                }
            }
            .formStyle(.grouped)
            .tabItem { Label("SponsorBlock", systemImage: "forward.end") }

            Form {
                accountSection

                Section {
                    Toggle("Sync watch history with YouTube", isOn: $settings.syncYouTubeWatchHistory)
                } header: {
                    Text("Home Feed")
                } footer: {
                    Text("Silently reports watched videos to your signed-in YouTube account so your Home feed stays up to date.")
                }

                Section("Google Takeout Import") {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Import subscriptions")
                            Text("subscriptions.csv file (Google Takeout)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Choose file…") { showImporter = true }
                            .disabled(viewModel.importing)
                    }
                    if let message = viewModel.importMessage {
                        Label(message, systemImage: viewModel.importSucceeded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(viewModel.importSucceeded ? Color.accentColor : Color.red)
                    }
                }
            }
            .formStyle(.grouped)
            .tabItem { Label("Account", systemImage: "person.crop.circle") }

            Form {
                Section("Extraction & Troubleshooting") {
                    Toggle("Allow remote server (YouTubeKit)", isOn: $settings.allowRemote)
                    Toggle("Force web player fallback", isOn: $settings.forceWeb)
                }
                Section("About TiTube") {
                    AboutTiTubeRows(storageLabel: String(localized: "Local on this Mac"))
                }
            }
            .formStyle(.grouped)
            .tabItem { Label("Advanced", systemImage: "wrench.and.screwdriver") }
        }
        .frame(width: 560, height: 440)
        .confirmationDialog("Clear all watch history?", isPresented: $viewModel.confirmClearHistory) {
            Button("Clear history", role: .destructive) { library.clearHistory() }
            Button("Cancel", role: .cancel) {}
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
