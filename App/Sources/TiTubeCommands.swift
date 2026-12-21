import Core
import DesignSystem
import Observation
import SwiftUI

enum SidebarDestination: String, CaseIterable, Identifiable, Hashable {
    case home
    case music
    case subscriptionsFeed
    case channels
    case search
    case history
    case watchLater
    case offline
    case settings
    case tv
    case tabs

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: String(localized: "Videos")
        case .music: String(localized: "Music")
        case .subscriptionsFeed: String(localized: "Subscriptions Feed")
        case .channels: String(localized: "Channels")
        case .search: String(localized: "Search")
        case .history: String(localized: "History")
        case .watchLater: String(localized: "Watch Later")
        case .offline: String(localized: "Downloads")
        case .tv: String(localized: "TV")
        case .tabs: String(localized: "Tabs")
        case .settings: String(localized: "Settings")
        }
    }

    var symbol: String {
        switch self {
        case .home: "play.rectangle"
        case .music: "music.note"
        case .subscriptionsFeed: "rectangle.stack"
        case .channels: "person.2"
        case .search: "magnifyingglass"
        case .history: "clock.arrow.circlepath"
        case .watchLater: "bookmark"
        case .offline: "arrow.down.circle"
        case .tv: "tv"
        case .tabs: "rectangle.on.rectangle"
        case .settings: "gearshape"
        }
    }
}

/// Scene-scoped navigation and player viewport state (safe for multi-window on iPadOS & macOS).
@MainActor
@Observable
final class AppNavigationState: TVReceiverPresenting {
    func callAsFunction(_ videos: [VideoSummary], _ fromPlayer: Bool) {
        tvSheet = TVSelection(videos: videos, fromPlayer: fromPlayer)
    }

    var selectedDestination: SidebarDestination = .home
    var homeResetTrigger = 0
    var musicResetTrigger = 0
    var searchFocusTrigger = 0
    var showSettings = false
    var tvSheet: TVSelection?
    var showDirectLinkPrompt = false
    var showYouTubeConnect = false
    var showImporter = false
    var channelToConfirm: String?
    let browserController: YouTubeBrowserController
    let playerViewport = PlayerViewportState()

    init() {
        browserController = YouTubeBrowserController(preferDesktop: TiTubeDevice.isMac || TiTubeDevice.isPad)
    }

    func select(_ destination: SidebarDestination) {
        if destination == .home && selectedDestination == .home {
            homeResetTrigger += 1
        }
        if destination == .music && selectedDestination == .music {
            musicResetTrigger += 1
        }
        if destination == .search {
            searchFocusTrigger += 1
        }
        selectedDestination = destination
    }
}

struct TiTubeCommands: Commands {
    let services: AppServices?
    let navigation: AppNavigationState

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("Open YouTube Link…") {
                navigation.showDirectLinkPrompt = true
            }
            .keyboardShortcut("l", modifiers: .command)

            // Listed before the window's Close item so ⌘W closes the tab while the player is expanded.
            if let services, let active = services.videoTabs?.activeID,
               services.player.presentation == .expanded, services.player.mode == .video {
                Button("Close Tab") { services.player.closeTab(id: active) }
                    .keyboardShortcut("w", modifiers: .command)
            }
        }

        if let services, let tabs = services.videoTabs {
            let player = services.player
            CommandMenu("Tabs") {
                // "}" and "{" are ⇧] and ⇧[: these menu items read ⇧⌘] and ⇧⌘[.
                Button("Next Tab") {
                    player.nextTab()
                    if player.presentation != .expanded { player.presentation = .expanded }
                }
                .keyboardShortcut("}", modifiers: .command)
                .disabled(tabs.nextID == nil)
                Button("Previous Tab") {
                    player.previousTab()
                    if player.presentation != .expanded { player.presentation = .expanded }
                }
                .keyboardShortcut("{", modifiers: .command)
                .disabled(tabs.previousID == nil)
                #if os(macOS)
                Button("Show All Tabs") {
                    if player.presentation == .expanded { player.presentation = .minimized }
                    navigation.select(.tabs)
                }
                #endif

                if !tabs.isEmpty {
                    Divider()
                    // ⌘1–⌘6 already switch sections, so tabs use ⌥⌘1–⌥⌘9.
                    ForEach(Array(tabs.tabs.prefix(9).enumerated()), id: \.element.id) { index, tab in
                        Button {
                            player.selectTab(id: tab.id)
                            if player.presentation != .expanded { player.presentation = .expanded }
                        } label: {
                            Text(verbatim: tab.video.title.isEmpty ? String(localized: "Untitled video") : tab.video.title)
                        }
                        .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: [.command, .option])
                    }
                }
            }
        }

        CommandMenu("Navigation") {
            Button("Videos") { navigation.select(.home) }
                .keyboardShortcut("1", modifiers: .command)
            // Not ⌘M: macOS reserves it for Minimize in the Window menu.
            Button("Music") { navigation.select(.music) }
                .keyboardShortcut("7", modifiers: .command)
            Button("Subscriptions Feed") { navigation.select(.subscriptionsFeed) }
                .keyboardShortcut("2", modifiers: .command)
            Button("Channels") { navigation.select(.channels) }
                .keyboardShortcut("3", modifiers: .command)
            Button("Search") { navigation.select(.search) }
                .keyboardShortcut("f", modifiers: .command)

            Divider()

            Button("History") { navigation.select(.history) }
                .keyboardShortcut("4", modifiers: .command)
            Button("Watch Later") { navigation.select(.watchLater) }
                .keyboardShortcut("5", modifiers: .command)
            if services?.offlineDownloads != nil {
                Button("Offline") { navigation.select(.offline) }
                    .keyboardShortcut("6", modifiers: .command)
            }

            Divider()

            Button("TV Remote") { navigation.tvSheet = TVSelection() }
                .keyboardShortcut("u", modifiers: .command)

            Button("Back") { navigation.browserController.goBack() }
                .keyboardShortcut("[", modifiers: .command)
                .disabled(!navigation.browserController.canGoBack)
            Button("Forward") { navigation.browserController.goForward() }
                .keyboardShortcut("]", modifiers: .command)
                .disabled(!navigation.browserController.canGoForward)
            Button("Reload YouTube") { navigation.browserController.reload() }
                .keyboardShortcut("r", modifiers: .command)
        }

        if let services {
            let player = services.player
            let isStandby = player.presentation == .expanded && player.standbyTab != nil
            let hasVideo = (player.current != nil || player.standbyTab != nil) && player.presentation != .hidden
            CommandMenu("Playback") {
                Button(!isStandby && player.isPlaying ? "Pause" : "Play") {
                    player.togglePlay()
                }
                .keyboardShortcut(.space, modifiers: .option)
                .disabled(!hasVideo)

                Button("Skip Back \(services.settings.seekInterval.rawValue)s") {
                    player.seek(to: max(0, player.position - services.settings.seekInterval.seconds))
                }
                .keyboardShortcut(.leftArrow, modifiers: .command)
                .disabled(!hasVideo || isStandby)

                Button("Skip Forward \(services.settings.seekInterval.rawValue)s") {
                    player.seek(to: player.position + services.settings.seekInterval.seconds)
                }
                .keyboardShortcut(.rightArrow, modifiers: .command)
                .disabled(!hasVideo || isStandby)

                if player.mode == .music {
                    Divider()

                    Button("Previous Track") {
                        player.previousTrack()
                    }
                    .disabled(!player.canPlayPrevious)

                    Button("Next Track") {
                        player.nextTrack()
                    }
                    .disabled(!player.canPlayNext)
                }

                Divider()

                Button(navigation.playerViewport.isFullscreen ? "Exit Video Full Screen" : "Enter Video Full Screen") {
                    navigation.playerViewport.toggleFullscreen()
                }
                .keyboardShortcut("f", modifiers: [.command, .shift])
                .disabled(player.presentation != .expanded)

                Button("Picture in Picture") {
                    navigation.playerViewport.togglePiP()
                }
                .keyboardShortcut("p", modifiers: [.command, .shift])
                .disabled(!hasVideo || isStandby || player.usingFallback)

                Button(player.presentation == .expanded ? "Minimize Player" : "Expand Player") {
                    if player.presentation == .expanded {
                        player.presentation = .minimized
                    } else {
                        player.expandCurrentPlayback()
                    }
                }
                .keyboardShortcut("m", modifiers: [.command, .shift])
                .disabled(!hasVideo)

                Divider()

                Button(player.subtitlesEnabled ? "Turn Subtitles Off" : "Turn Subtitles On") {
                    player.setSubtitlesEnabled(!player.subtitlesEnabled)
                }
                .disabled(!hasVideo)

                #if os(macOS)
                Button(player.isMuted ? "Unmute" : "Mute") {
                    player.toggleMute()
                }
                .keyboardShortcut("m", modifiers: .option)
                .disabled(!hasVideo)
                #endif

                Divider()

                Button("Close Player") {
                    player.close()
                }
                .disabled(!hasVideo)
            }
        }
    }
}

struct TVSelection: Identifiable {
    let id = UUID()
    var videos: [VideoSummary] = []
    var fromPlayer = false
}

struct AppToolbar: ToolbarContent {
    let services: AppServices
    let navigation: AppNavigationState

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            if services.remoteTV != nil && services.remoteTV?.hasReceiverActivity != true {
                Button("TV", systemImage: "tv") { navigation.tvSheet = TVSelection() }
                    .accessibilityIdentifier("navigation.tv")
            }
            #if os(iOS)
            Button("Settings", systemImage: "gearshape") { navigation.showSettings = true }
                .accessibilityIdentifier("navigation.settings")
            #else
            SettingsLink { Label("Settings", systemImage: "gearshape") }
            #endif
        }
    }
}
