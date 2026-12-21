import Core
import DesignSystem
import SwiftUI

/// Single reusable card binding a `VideoSummary` to `LibraryStore`, `OfflineLibrary`, and quick actions.
struct LibraryVideoCard<ExtraActions: View>: View {
    let video: VideoSummary
    let library: any LibraryStore
    let channelAvatarURL: URL?
    let compact: Bool
    let onPlay: () -> Void
    let onOpenChannel: (() -> Void)?
    let extraActions: () -> ExtraActions
    @Environment(\.offlineLibrary) private var offline

    init(
        video: VideoSummary,
        library: any LibraryStore,
        channelAvatarURL: URL? = nil,
        compact: Bool = false,
        onPlay: @escaping () -> Void,
        onOpenChannel: (() -> Void)? = nil,
        @ViewBuilder extraActions: @escaping () -> ExtraActions = { EmptyView() }
    ) {
        self.video = video
        self.library = library
        self.channelAvatarURL = channelAvatarURL
        self.compact = compact
        self.onPlay = onPlay
        self.onOpenChannel = onOpenChannel
        self.extraActions = extraActions
    }

    var body: some View {
        WithOriginalVideoTitle(video) { card($0) }
    }

    @ViewBuilder private func card(_ video: VideoSummary) -> some View {
        let savedLater = library.isInWatchLater(videoID: video.id)
        let savedOffline = offline?.savedVideos.contains(where: { $0.id == video.id }) ?? false
        let progress = VideoMetadataFormatter.watchFraction(
            position: library.position(videoID: video.id),
            duration: video.duration
        )

        VideoCardView(
            video: video,
            channelAvatarURL: channelAvatarURL,
            watchProgress: progress,
            isSavedOffline: savedOffline,
            isInWatchLater: savedLater,
            compact: compact,
            onPlay: onPlay,
            onOpenChannel: onOpenChannel
        ) {
            VideoQuickActionsMenu(
                video: video,
                library: library,
                offline: offline,
                onOpenChannel: onOpenChannel
            )
            extraActions()
        }
    }
}

/// Polymorphic video collection: renders `List` + `VideoRow` on compact/iPhone and `AdaptiveVideoGrid` + `LibraryVideoCard` on wide screens.
struct AdaptiveVideoCollection: View {
    struct DestructiveAction {
        let title: String
        let symbol: String
        let perform: (VideoSummary) -> Void
    }

    let videos: [VideoSummary]
    let library: any LibraryStore
    let headerTitle: String?
    let useGrid: Bool
    let bottomInset: CGFloat
    let onPlay: (VideoSummary) -> Void
    let onOpenChannel: ((ChannelSummary) -> Void)?
    let destructiveAction: DestructiveAction?
    let onDeleteBatch: ((Set<String>) -> Void)?

    init(
        videos: [VideoSummary],
        library: any LibraryStore,
        headerTitle: String? = nil,
        useGrid: Bool,
        bottomInset: CGFloat,
        onPlay: @escaping (VideoSummary) -> Void,
        onOpenChannel: ((ChannelSummary) -> Void)? = nil,
        destructiveAction: DestructiveAction? = nil,
        onDeleteBatch: ((Set<String>) -> Void)? = nil
    ) {
        self.videos = videos
        self.library = library
        self.headerTitle = headerTitle
        self.useGrid = useGrid
        self.bottomInset = bottomInset
        self.onPlay = onPlay
        self.onOpenChannel = onOpenChannel
        self.destructiveAction = destructiveAction
        self.onDeleteBatch = onDeleteBatch
    }

    private func channelCallback(
        for video: VideoSummary,
        subscriptionsByID: [String: ChannelSummary]
    ) -> (() -> Void)? {
        guard let onOpenChannel, !video.channelID.isEmpty else { return nil }
        let target = subscriptionsByID[video.channelID]
            ?? ChannelSummary(id: video.channelID, name: video.channelName)
        return { onOpenChannel(target) }
    }

    var body: some View {
        let subscriptionsByID = Dictionary(
            library.subscriptions().map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        if useGrid {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let headerTitle {
                        Text(verbatim: headerTitle)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .textCase(.uppercase)
                    }

                    AdaptiveVideoGrid(videos, minColumnWidth: 260, maxColumnWidth: 350, spacing: 16) { video in
                        LibraryVideoCard(
                            video: video,
                            library: library,
                            channelAvatarURL: subscriptionsByID[video.channelID]?.avatarURL,
                            onPlay: { onPlay(video) },
                            onOpenChannel: channelCallback(for: video, subscriptionsByID: subscriptionsByID)
                        ) {
                            if let destructiveAction {
                                Divider()
                                Button(destructiveAction.title, systemImage: destructiveAction.symbol, role: .destructive) {
                                    TiTubeHaptics.warning()
                                    destructiveAction.perform(video)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 14)
                .padding(.bottom, 24)
            }
            .contentMargins(.bottom, bottomInset, for: .scrollContent)
        } else {
            List {
                Section {
                    if let onDeleteBatch {
                        ForEach(videos) { video in
                            VideoRow(
                                video: video,
                                library: library,
                                onOpenChannel: channelCallback(for: video, subscriptionsByID: subscriptionsByID)
                            ) {
                                onPlay(video)
                            }
                        }
                        .onDelete { offsets in
                            let ids = Set(offsets.map { videos[$0].id })
                            TiTubeHaptics.warning()
                            onDeleteBatch(ids)
                        }
                    } else {
                        ForEach(videos) { video in
                            VideoRow(
                                video: video,
                                library: library,
                                onOpenChannel: channelCallback(for: video, subscriptionsByID: subscriptionsByID)
                            ) {
                                onPlay(video)
                            }
                        }
                    }
                } header: {
                    if let headerTitle {
                        Text(verbatim: headerTitle)
                    }
                }
            }
            .titubeCollectionListStyle()
            .contentMargins(.bottom, bottomInset, for: .scrollContent)
        }
    }
}
