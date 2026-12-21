#if os(iOS) || os(macOS)
import Core
import DesignSystem
import SwiftUI

/// Full list of the open video tabs, for the sidebar's Tabs section: select, reorder, close.
@MainActor
public struct VideoTabsListView: View {
    private let player: any PlayerControlling
    private let tabs: VideoTabs
    private let library: (any LibraryStore)?
    private let bottomInset: CGFloat
    @Environment(\.presentTVReceiver) private var presentTVReceiver

    public init(player: any PlayerControlling, tabs: VideoTabs, library: (any LibraryStore)?, bottomInset: CGFloat = 0) {
        self.player = player
        self.tabs = tabs
        self.library = library
        self.bottomInset = bottomInset
    }

    public var body: some View {
        let actions = VideoTabActions(player: player, tabs: tabs, library: library, presentTVReceiver: presentTVReceiver)
        Group {
            if tabs.isEmpty {
                ContentUnavailableView {
                    Label("No Open Tabs", systemImage: "rectangle.on.rectangle")
                } description: {
                    Text("Open videos in tabs from their menu to watch them one after another.")
                }
            } else {
                List {
                    if actions.suggestsCleanup {
                        Section {
                            VideoTabCleanupBanner(actions: actions)
                        }
                    }
                    ForEach(tabs.tabs) { tab in
                        VideoTabListRow(tab: tab, isActive: tab.id == tabs.activeID, actions: actions)
                            .contextMenu { VideoTabMenuItems(tab: tab, actions: actions) }
                    }
                    .onMove { source, destination in
                        player.moveTabs(fromOffsets: source, toOffset: destination)
                    }
                    .onDelete { offsets in
                        for id in offsets.map({ tabs.tabs[$0].id }) { player.closeTab(id: id) }
                    }
                }
                .safeAreaPadding(.bottom, bottomInset)
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Menu {
                            VideoTabsMenuItems(actions: actions)
                        } label: {
                            Label("Tab Actions", systemImage: "ellipsis.circle")
                        }
                    }
                }
            }
        }
        .accessibilityIdentifier("videoTabs.list")
    }
}

/// Suggests closing the almost finished tabs once many are open.
private struct VideoTabCleanupBanner: View {
    let actions: VideoTabActions

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "rectangle.stack.badge.minus")
                .font(.title2)
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Many Tabs Open")
                    .font(.headline)
                Text("Close the tabs you have almost finished to keep switching fast.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button("Clean Up") { actions.closeAlmostFinished() }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("videoTabs.cleanUp")
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
    }
}

private struct VideoTabListRow: View {
    let tab: VideoTab
    let isActive: Bool
    let actions: VideoTabActions

    var body: some View {
        Button {
            actions.select(tab.id)
        } label: {
            HStack(spacing: 12) {
                ZStack(alignment: .bottom) {
                    VideoTabThumbnail(
                        tab: tab,
                        snapshot: (isActive || tab.id == actions.playingID) ? nil : actions.tabs.snapshots[tab.id]
                    )
                    VideoTabListProgress(tab: tab, actions: actions)
                }
                .frame(width: 112, height: 63)
                .clipShape(RoundedRectangle(cornerRadius: TiTubeRadius.compactThumbnail, style: .continuous))

                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: tab.video.title.isEmpty ? String(localized: "Untitled video") : tab.video.title)
                        .font(.subheadline.weight(isActive ? .semibold : .regular))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                    if !tab.video.channelName.isEmpty {
                        Text(verbatim: tab.video.channelName)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if actions.playingID == tab.id && actions.player.isPlaying {
                    Image(systemName: "speaker.wave.2.fill")
                        .foregroundStyle(Color.accentColor)
                        .accessibilityLabel("Playing")
                } else if isActive {
                    Image(systemName: "play.fill")
                        .foregroundStyle(Color.accentColor)
                        .accessibilityHidden(true)
                } else if tab.isWatched {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Watched")
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .accessibilityIdentifier("videoTabs.row." + tab.id)
    }
}

private struct VideoTabListProgress: View {
    let tab: VideoTab
    let actions: VideoTabActions

    var body: some View {
        if let fraction = actions.progress(of: tab), fraction > 0 {
            WatchProgressBar(fraction: fraction)
        }
    }
}
#endif
