import Core
import DesignSystem
import SwiftUI

public struct MyVideosView: View {
    public enum Segment: String, CaseIterable, Identifiable {
        case offline = "Downloads"
        case watchLater = "Watch Later"
        case history = "History"

        public var id: String { rawValue }
    }

    private let library: any LibraryStore
    private let onPlay: (VideoSummary) -> Void
    private let onPlayDownload: (OfflineVideo) -> Void
    private let onOpenChannel: ((ChannelSummary) -> Void)?
    private let onOpenDirectLink: ((String) -> Bool)?
    private let bottomInset: CGFloat
    private let lockedSegment: Segment?

    @State private var segment: Segment
    @State private var preferListOnWide = false
    @State private var confirmClearHistory = false
    @State private var showLinkPrompt = false
    @State private var linkText = ""
    @State private var invalidLink = false
    @Environment(\.offlineLibrary) private var offline
    @Environment(\.titubeLayoutMode) private var layoutMode

    public init(
        library: any LibraryStore,
        onPlay: @escaping (VideoSummary) -> Void,
        onPlayDownload: ((OfflineVideo) -> Void)? = nil,
        onOpenChannel: ((ChannelSummary) -> Void)? = nil,
        onOpenDirectLink: ((String) -> Bool)? = nil,
        bottomInset: CGFloat,
        lockedSegment: Segment? = nil
    ) {
        self.library = library
        self.onPlay = onPlay
        self.onPlayDownload = onPlayDownload ?? { onPlay($0.video) }
        self.onOpenChannel = onOpenChannel
        self.onOpenDirectLink = onOpenDirectLink
        self.bottomInset = bottomInset
        self.lockedSegment = lockedSegment
        _segment = State(initialValue: lockedSegment ?? .offline)
    }

    private var activeSegment: Segment { lockedSegment ?? (offline == nil && segment == .offline ? .history : segment) }

    private var availableSegments: [Segment] {
        offline == nil ? [.history, .watchLater] : Segment.allCases
    }

    private var useGridLayout: Bool {
        layoutMode.isWide && !preferListOnWide
    }

    public var body: some View {
        VStack(spacing: 0) {
            if lockedSegment == nil {
                Picker("Section", selection: Binding(get: { activeSegment }, set: { segment = $0 })) {
                    ForEach(availableSegments) { item in
                        Text(LocalizedStringKey(item.rawValue)).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 420)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .accessibilityIdentifier("myVideos.segment")
            }

            Group {
                switch activeSegment {
                case .history:
                    historyContent
                case .watchLater:
                    watchLaterContent
                case .offline:
                    if let offline {
                        OfflineCollectionContent(
                            offline: offline,
                            library: library,
                            useGrid: useGridLayout,
                            bottomInset: bottomInset,
                            onPlay: onPlayDownload,
                            onOpenChannel: onOpenChannel
                        )
                    } else {
                        watchLaterContent
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .titubeCanvasBackground()
        .navigationTitle(lockedSegment.map { LocalizedStringKey($0.rawValue) } ?? LocalizedStringKey("Library"))
        .titubeInlineNavigationTitle()
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if layoutMode.isWide && activeSegment != .watchLater {
                    Button {
                        TiTubeHaptics.selection()
                        preferListOnWide.toggle()
                    } label: {
                        Image(systemName: preferListOnWide ? "square.grid.2x2" : "list.bullet")
                    }
                    .help(preferListOnWide ? String(localized: "Show as grid") : String(localized: "Show as list"))
                    .accessibilityLabel(preferListOnWide ? String(localized: "Show as grid") : String(localized: "Show as list"))
                }

                if onOpenDirectLink != nil {
                    Button {
                        TiTubeHaptics.light()
                        linkText = ""
                        showLinkPrompt = true
                    } label: {
                        Image(systemName: "link.badge.plus")
                    }
                    .help("Open a YouTube link")
                    .accessibilityLabel("Open a YouTube link")
                    .accessibilityIdentifier("myVideos.openLink")
                }

                if activeSegment == .history && !library.watchHistory().isEmpty {
                    Button("Clear", role: .destructive) {
                        confirmClearHistory = true
                    }
                    .accessibilityIdentifier("myVideos.clearHistory")
                }
            }
        }
        .confirmationDialog(
            "Clear all history?",
            isPresented: $confirmClearHistory,
            titleVisibility: .visible
        ) {
            Button("Clear all", role: .destructive) {
                library.clearHistory()
                TiTubeHaptics.warning()
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Open YouTube link", isPresented: $showLinkPrompt) {
            TextField("https://youtu.be/…", text: $linkText)
                .titubeURLInput()
            Button("Open") {
                if let onOpenDirectLink, onOpenDirectLink(linkText) {
                    TiTubeHaptics.medium()
                    linkText = ""
                } else {
                    invalidLink = true
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Paste a YouTube video link to play it directly in the native player.")
        }
        .alert("Invalid link", isPresented: $invalidLink) {
            Button("OK") {}
        } message: {
            Text("This link does not match a supported YouTube video.")
        }
        .onChange(of: segment) { _, _ in
            TiTubeHaptics.selection()
        }
    }

    @ViewBuilder
    private var historyContent: some View {
        let videos = library.watchHistory()
        if videos.isEmpty {
            ContentUnavailableView(
                "No watched videos",
                systemImage: "clock.arrow.circlepath",
                description: Text("Videos you play will appear here automatically.")
            )
            .padding(.bottom, bottomInset)
        } else {
            AdaptiveVideoCollection(
                videos: videos,
                library: library,
                headerTitle: videos.count == 1 ? String(localized: "1 video") : String(localized: "\(videos.count) videos"),
                useGrid: useGridLayout,
                bottomInset: bottomInset,
                onPlay: onPlay,
                onOpenChannel: onOpenChannel,
                destructiveAction: .init(
                    title: String(localized: "Remove from history"),
                    symbol: "trash",
                    perform: { library.removeFromHistory(videoIDs: [$0.id]) }
                ),
                onDeleteBatch: { library.removeFromHistory(videoIDs: $0) }
            )
        }
    }

    @ViewBuilder
    private var watchLaterContent: some View {
        let videos = library.watchLater()
        if videos.isEmpty {
            ContentUnavailableView(
                "No saved videos",
                systemImage: "bookmark",
                description: Text("Tap the bookmark icon on any video to save it here for later.")
            )
            .padding(.bottom, bottomInset)
        } else {
            WatchLaterCollectionView(
                videos: videos,
                library: library,
                headerTitle: videos.count == 1 ? String(localized: "1 video") : String(localized: "\(videos.count) videos"),
                bottomInset: bottomInset,
                onPlay: onPlay,
                onOpenChannel: onOpenChannel,
                onDeleteBatch: { library.removeFromWatchLater(videoIDs: $0) }
            )
        }
    }
}
