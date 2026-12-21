#if os(iOS) || os(macOS)
import Core
import DesignSystem
import SwiftUI

/// Tab operations shared by the tab strip, the tab list and their menus.
@MainActor
struct VideoTabActions {
    let player: any PlayerControlling
    let tabs: VideoTabs
    let library: (any LibraryStore)?
    let presentTVReceiver: (any TVReceiverPresenting)?

    /// The open tab currently loaded in the playback engine, if any.
    var playingID: String? {
        guard player.mode == .video, let id = player.current?.id, tabs.contains(videoID: id) else { return nil }
        return id
    }

    func select(_ id: String) {
        player.selectTab(id: id)
        if player.presentation != .expanded { player.presentation = .expanded }
    }

    func close(_ id: String) {
        player.closeTab(id: id)
    }

    func closeOthers(keeping id: String) {
        if tabs.activeID != id { player.selectTab(id: id) }
        for other in tabs.tabs.map(\.id) where other != id {
            player.closeTab(id: other)
        }
    }

    func closeWatched() {
        let watched = tabs.tabs.filter(\.isWatched).map(\.id)
        // Close the playing tab last so playback moves straight to a tab that stays open.
        for id in watched where id != playingID { player.closeTab(id: id) }
        if let playingID, watched.contains(playingID) { player.closeTab(id: playingID) }
    }

    /// Tabs other than the active or currently playing one that are watched or almost finished.
    var almostFinishedIDs: [String] {
        tabs.almostFinishedIDs { progress(of: $0) }.filter { $0 != playingID }
    }

    /// Whether so many tabs are open that closing the almost finished ones is worth suggesting.
    var suggestsCleanup: Bool {
        tabs.suggestsCleanup && !almostFinishedIDs.isEmpty
    }

    func closeAlmostFinished() {
        for id in almostFinishedIDs { player.closeTab(id: id) }
    }

    func closeAll() {
        let last = playingID ?? tabs.activeID
        for id in tabs.tabs.map(\.id) where id != last { player.closeTab(id: id) }
        if let last { player.closeTab(id: last) }
    }

    func moveToWatchLater(_ tab: VideoTab) {
        library?.setWatchLater(true, video: tab.video)
        player.closeTab(id: tab.id)
    }

    func setWatched(_ watched: Bool, _ tab: VideoTab) {
        tabs.setWatched(watched, id: tab.id)
    }

    /// Moves the dragged tab to the place of `targetID`.
    func move(_ draggedID: String, onto targetID: String) {
        guard draggedID != targetID,
              let from = tabs.tabs.firstIndex(where: { $0.id == draggedID }),
              let to = tabs.tabs.firstIndex(where: { $0.id == targetID }) else { return }
        player.moveTabs(fromOffsets: IndexSet(integer: from), toOffset: from < to ? to + 1 : to)
    }

    func sendAllToTV() {
        presentTVReceiver?(tabs.tabs.map(\.video), false)
    }

    /// Watch progress of a tab: live for the playing tab, saved position for the others.
    func progress(of tab: VideoTab) -> Double? {
        if tab.id == playingID, player.duration > 0 {
            return min(1, max(0, player.position / player.duration))
        }
        if tab.isWatched { return nil }
        return VideoMetadataFormatter.watchFraction(
            position: library?.position(videoID: tab.id),
            duration: tab.video.duration
        )
    }
}

/// Menu items for one tab, used by context menus.
struct VideoTabMenuItems: View {
    let tab: VideoTab
    let actions: VideoTabActions

    var body: some View {
        Button("Close Tab", systemImage: "xmark") { actions.close(tab.id) }
        if actions.tabs.tabs.count > 1 {
            Button("Close Other Tabs", systemImage: "xmark.square") { actions.closeOthers(keeping: tab.id) }
        }
        if actions.library != nil {
            Button("Move to Watch Later", systemImage: "bookmark") { actions.moveToWatchLater(tab) }
        }
        if tab.isWatched {
            Button("Mark as Unwatched", systemImage: "circle") { actions.setWatched(false, tab) }
        } else {
            Button("Mark as Watched", systemImage: "checkmark.circle") { actions.setWatched(true, tab) }
        }
        if actions.presentTVReceiver != nil {
            Divider()
            Button("Send All Tabs to TV…", systemImage: "play.tv") { actions.sendAllToTV() }
        }
    }
}

/// Menu items that act on every tab.
struct VideoTabsMenuItems: View {
    let actions: VideoTabActions

    var body: some View {
        if let active = actions.tabs.activeID, actions.tabs.tabs.count > 1 {
            Button("Close Other Tabs", systemImage: "xmark.square") { actions.closeOthers(keeping: active) }
        }
        if actions.tabs.tabs.contains(where: \.isWatched) {
            Button("Close Watched Tabs", systemImage: "checkmark.circle") { actions.closeWatched() }
        }
        if !actions.almostFinishedIDs.isEmpty {
            Button("Close Almost-Finished Tabs", systemImage: "rectangle.stack.badge.minus") {
                actions.closeAlmostFinished()
            }
        }
        Button("Close All Tabs", systemImage: "xmark.circle", role: .destructive) { actions.closeAll() }
        if actions.presentTVReceiver != nil {
            Divider()
            Button("Send All Tabs to TV…", systemImage: "play.tv") { actions.sendAllToTV() }
        }
    }
}

/// Horizontal strip of the open video tabs: thumbnail, title, progress and close button per tab.
/// Tap selects, drag reorders, the context menu holds the other tab actions.
@MainActor
public struct VideoTabStrip: View {
    private let player: any PlayerControlling
    private let tabs: VideoTabs
    private let library: (any LibraryStore)?
    private let tabWidth: CGFloat
    private let isHomeToolbar: Bool
    @Environment(\.presentTVReceiver) private var presentTVReceiver
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.pureBlackDarkMode) private var pureBlack
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(
        player: any PlayerControlling, tabs: VideoTabs, library: (any LibraryStore)?,
        tabWidth: CGFloat = 220, isHomeToolbar: Bool = false
    ) {
        self.player = player
        self.tabs = tabs
        self.library = library
        self.tabWidth = tabWidth
        self.isHomeToolbar = isHomeToolbar
    }

    public var body: some View {
        let actions = VideoTabActions(player: player, tabs: tabs, library: library, presentTVReceiver: presentTVReceiver)
        HStack(spacing: 6) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(tabs.tabs) { tab in
                            VideoTabChip(
                                tab: tab,
                                isActive: tab.id == tabs.activeID,
                                actions: actions,
                                width: tabWidth,
                                isHomeToolbar: isHomeToolbar
                            )
                            .id(tab.id)
                        }
                    }
                    .padding(.vertical, 2)
                    .padding(.horizontal, 1)
                }
                .onChange(of: tabs.activeID, initial: true) { _, id in
                    guard let id else { return }
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                        proxy.scrollTo(id, anchor: .center)
                    }
                }
            }

            if !isHomeToolbar && actions.suggestsCleanup {
                Button {
                    actions.closeAlmostFinished()
                } label: {
                    Label("Clean Up", systemImage: "rectangle.stack.badge.minus")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(TiTubeColors.accentTint(colorScheme: colorScheme), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("Close Almost-Finished Tabs")
                .accessibilityLabel("Close Almost-Finished Tabs")
                .accessibilityIdentifier("videoTabs.cleanUp")
            }

            if !isHomeToolbar {
                Menu {
                    VideoTabsMenuItems(actions: actions)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 30, height: 44)
                        .contentShape(Rectangle())
                }
                .titubeBorderlessMenu()
                .accessibilityLabel("Tab Actions")
                .accessibilityIdentifier("videoTabs.menu")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Tabs")
        .accessibilityIdentifier("videoTabs.strip")
    }
}

private struct VideoTabChip: View {
    let tab: VideoTab
    let isActive: Bool
    let actions: VideoTabActions
    let width: CGFloat
    let isHomeToolbar: Bool
    @State private var hovered = false
    @State private var dropTargeted = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.pureBlackDarkMode) private var pureBlack

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        let title = tab.video.title.isEmpty ? String(localized: "Untitled video") : tab.video.title
        let isPlayingInBackground = tab.id == actions.playingID && actions.player.isPlaying && !isActive
        Button {
            if isHomeToolbar {
                actions.player.play(tab.video)
            } else {
                actions.select(tab.id)
            }
        } label: {
            HStack(spacing: 8) {
                ZStack(alignment: .bottom) {
                    VideoTabThumbnail(
                        tab: tab,
                        snapshot: (isActive || tab.id == actions.playingID) ? nil : actions.tabs.snapshots[tab.id]
                    )
                    VideoTabProgress(tab: tab, actions: actions)
                }
                .frame(width: isHomeToolbar ? 48 : 64, height: isHomeToolbar ? 27 : 36)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(alignment: .topLeading) {
                    if isPlayingInBackground {
                        Image(systemName: "speaker.wave.2.fill")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(3)
                            .background(Color.accentColor, in: Circle())
                            .padding(3)
                            .accessibilityLabel("Playing")
                    } else if tab.isWatched {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white, Color.accentColor)
                            .padding(3)
                            .accessibilityLabel("Watched")
                    }
                }

                Text(verbatim: title)
                    .font(.caption.weight(isActive ? .semibold : .regular))
                    .foregroundStyle(isActive ? .primary : .secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(maxHeight: isHomeToolbar ? 28 : nil)
            }
            .padding(.leading, 5)
            .padding(.trailing, isHomeToolbar ? 30 : 24)
            .padding(.vertical, isHomeToolbar ? 4 : 5)
            .frame(width: width, alignment: .leading)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .background(background, in: shape)
        .overlay(
            shape.strokeBorder(
                dropTargeted ? Color.accentColor : (isActive ? Color.accentColor.opacity(0.7) : TiTubeColors.hairline(colorScheme: colorScheme)),
                lineWidth: dropTargeted || isActive ? 1.5 : 0.5
            )
        )
        .overlay(alignment: .trailing) {
            Button {
                actions.close(tab.id)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .background(.thinMaterial, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .opacity(showsClose ? 1 : 0)
            .padding(.trailing, 4)
            .accessibilityLabel("Close tab \(title)")
            .accessibilityIdentifier("videoTabs.close." + tab.id)
        }
        .opacity(tab.isWatched && !isActive ? 0.72 : 1)
        .onHover { hovered = $0 }
        .contextMenu { VideoTabMenuItems(tab: tab, actions: actions) }
        .draggable(tab.id) {
            Text(verbatim: title)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .padding(8)
                .frame(width: width)
                .background(background, in: shape)
        }
        .dropDestination(for: String.self) { items, _ in
            guard let dragged = items.first else { return false }
            actions.move(dragged, onto: tab.id)
            return true
        } isTargeted: { dropTargeted = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isActive ? [.isSelected, .isButton] : .isButton)
        .accessibilityIdentifier("videoTabs.tab." + tab.id)
        .accessibilityAction(named: Text("Close Tab")) { actions.close(tab.id) }
    }

    private var showsClose: Bool {
        #if os(macOS)
        hovered || isActive
        #else
        true
        #endif
    }

    private var background: Color {
        isActive
            ? TiTubeColors.accentTint(colorScheme: colorScheme)
            : TiTubeColors.surface(colorScheme: colorScheme, pureBlack: pureBlack)
    }
}

/// The frame a tab stopped on when there is one, its video thumbnail otherwise.
struct VideoTabThumbnail: View {
    let tab: VideoTab
    let snapshot: CGImage?

    var body: some View {
        if let snapshot {
            Color.black.overlay {
                Image(decorative: snapshot, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            }
            .clipped()
        } else {
            CachedArtwork(url: tab.video.thumbnailURL, symbol: "play.rectangle")
        }
    }
}

/// Isolated so the playing tab's live position only redraws its progress bar.
private struct VideoTabProgress: View {
    let tab: VideoTab
    let actions: VideoTabActions

    var body: some View {
        if let fraction = actions.progress(of: tab), fraction > 0 {
            WatchProgressBar(fraction: fraction)
        }
    }
}
#endif
