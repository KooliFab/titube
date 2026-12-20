import DesignSystem
import Features
import SwiftUI
#if os(iOS)
import UIKit
#endif

@main
struct TiTubeApp: App {
    #if os(iOS)
    @UIApplicationDelegateAdaptor(OfflineDownloadAppDelegate.self) private var appDelegate
    #endif
    @State private var launch: Result<AppServices, any Error>
    @State private var navigation = AppNavigationState()
    @State private var invalidLink = false
    #if os(macOS)
    @State private var showSettingsYouTubeConnect = false
    #endif

    init() {
        #if os(iOS)
        if let accent = UIColor(named: "AccentColor") {
            UIView.appearance().tintColor = accent
            UIWindow.appearance().tintColor = accent
        }
        #endif
        _launch = State(initialValue: Result { try AppServices() })
    }

    private var activeServices: AppServices? {
        if case let .success(services) = launch { return services }
        return nil
    }

    var body: some Scene {
        WindowGroup {
            switch launch {
            case .success(let services):
                let requests = services.requests
                let request = requests.pending
                let settings = services.settings
                RootView(services: services, navigation: navigation)
                    .tint(Color("AccentColor"))
                    .preferredColorScheme(settings.appearanceMode.colorScheme)
                    .environment(\.pureBlackDarkMode, settings.pureBlackDarkMode)
                    .onOpenURL { url in
                        if let link = SharedVideoLink(url: url) {
                            requests.open(link)
                        } else if url.scheme?.lowercased() == "titube" {
                            invalidLink = true
                        } else {
                            services.googleSubscriptions.handle(url)
                        }
                    }
                    .alert("Invalid Video Link", isPresented: $invalidLink) {
                        Button("OK") {}
                    } message: {
                        Text("This link does not point to a supported YouTube video.")
                    }
                    .overlay {
                        if request != nil {
                            OpeningSharedVideoOverlay { requests.pending = nil }
                        }
                    }
                    .task(id: request?.id) {
                        guard let request else { return }
                        await services.openSharedVideo(request)
                        if request.id == requests.pending?.id { requests.pending = nil }
                    }
            case .failure:
                ContentUnavailableView(
                    "Storage Unavailable",
                    systemImage: "externaldrive.badge.exclamationmark",
                    description: Text("Restart TiTube to try opening your library again.")
                )
            }
        }
        #if os(macOS)
        .defaultSize(width: 1240, height: 820)
        .windowToolbarStyle(.unified)
        #endif
        .commands {
            TiTubeCommands(services: activeServices, navigation: navigation)
        }

        #if os(macOS)
        Settings {
            if let services = activeServices {
                MacSettingsView(library: services.library, settings: services.settings) {
                    GoogleSubscriptionSection(sync: services.googleSubscriptions, musicImport: services.youTubeMusicImport) {
                        showSettingsYouTubeConnect = true
                    }
                }
                .environment(\.offlineLibrary, services.offlineDownloads)
                .environment(\.remoteTVCaster, services.remoteTV)
                .environment(\.videoCache, services.videoCache)
                .environment(\.platformPolicy, .mac)
                .preferredColorScheme(services.settings.appearanceMode.colorScheme)
                .environment(\.pureBlackDarkMode, services.settings.pureBlackDarkMode)
                .sheet(isPresented: $showSettingsYouTubeConnect) {
                    YouTubeConnectSheet(
                        sync: services.googleSubscriptions,
                        onConnected: { channelName in
                            navigation.channelToConfirm = channelName
                            showSettingsYouTubeConnect = false
                            navigation.select(.home)
                        },
                        onSkip: {
                            showSettingsYouTubeConnect = false
                            navigation.select(.home)
                        }
                    )
                    .environment(\.platformPolicy, .mac)
                    .preferredColorScheme(services.settings.appearanceMode.colorScheme)
                    .environment(\.pureBlackDarkMode, services.settings.pureBlackDarkMode)
                }
            }
        }
        #endif
    }
}

private struct OpeningSharedVideoOverlay: View {
    let onCancel: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.32)
                .ignoresSafeArea()
            VStack(spacing: 14) {
                ProgressView()
                    .controlSize(.regular)
                Text("Opening video…")
                    .font(.subheadline.weight(.medium))
                Button("Cancel", role: .cancel, action: onCancel)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
            .titubeGlass(cornerRadius: 18)
            .shadow(color: .black.opacity(0.22), radius: 20, y: 10)
        }
        .transition(.opacity)
    }
}
