import Core
import DesignSystem
import SwiftUI

public struct HomeView: View {
    private let catalog: any VideoCatalog
    private let library: any LibraryStore
    private let settings: PlaybackSettings
    private let onPlay: (VideoSummary) -> Void
    private let bottomInset: CGFloat
    private let onImport: () -> Void
    private let onConnect: (() -> Void)?
    private let beforeRefresh: () async -> Void
    @State private var feed = UploadFeed()
    @State private var selectedChannelID: String?
    @State private var navigatedChannel: ChannelSummary?
    @Environment(\.offlineLibrary) private var offline
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.pureBlackDarkMode) private var pureBlack
    @Environment(\.titubeLayoutMode) private var layoutMode

    public init(
        catalog: any VideoCatalog,
        library: any LibraryStore,
        settings: PlaybackSettings = PlaybackSettings(),
        onPlay: @escaping (VideoSummary) -> Void,
        bottomInset: CGFloat,
        onConnect: (() -> Void)? = nil,
        beforeRefresh: @escaping () async -> Void = {},
        onImport: @escaping () -> Void
    ) {
        self.catalog = catalog
        self.library = library
        self.settings = settings
        self.onPlay = onPlay
        self.bottomInset = bottomInset
        self.onImport = onImport
        self.onConnect = onConnect
        self.beforeRefresh = beforeRefresh
    }

    public var body: some View {
        let subscriptions = library.subscriptions()
        let subscriptionsByID = Dictionary(uniqueKeysWithValues: subscriptions.map { ($0.id, $0) })
        let ids = subscriptions.map(\.id).sorted()
        let activeChannels = activeFilterChannels(from: feed.items, lookup: subscriptionsByID)
        let displayedVideos = filteredVideos(from: feed.items)
        let grouped = groupByDate(displayedVideos)

        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                if ids.isEmpty {
                    emptyOnboarding
                        .frame(maxWidth: layoutMode.isWide ? 520 : .infinity)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 16)
                        .padding(.top, 28)
                } else {
                    if feed.failed {
                        RetryRow(message: String(localized: "Unable to load the latest videos.")) {
                            await feed.refresh(ids, catalog: catalog)
                        }
                        .padding(.horizontal, 16)
                    }

                    if feed.items.isEmpty {
                        if feed.isLoading {
                            loadingSkeletons
                                .padding(.horizontal, 16)
                        } else if !feed.failed {
                            ContentUnavailableView(
                                "No recent videos",
                                systemImage: "play.rectangle.on.rectangle",
                                description: Text("Pull down to refresh your subscriptions feed.")
                            )
                            .padding(.top, 48)
                        }
                    } else {
                        if activeChannels.count > 1 {
                            channelFilterBar(activeChannels)
                        }

                        ForEach(grouped, id: \.bucket) { group in
                            VStack(alignment: .leading, spacing: 10) {
                                Text(group.bucket.title)
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .textCase(.uppercase)
                                    .padding(.horizontal, 20)
                                    .padding(.top, 4)
                                    .accessibilityAddTraits(.isHeader)

                                if layoutMode.isWide {
                                    AdaptiveVideoGrid(group.videos, minColumnWidth: 260, maxColumnWidth: 360, spacing: 16) { video in
                                        let channel = subscriptionsByID[video.channelID]
                                            ?? ChannelSummary(id: video.channelID, name: video.channelName)
                                        videoItemView(video, channel: channel, forceCard: true)
                                    }
                                    .padding(.horizontal, 20)
                                } else {
                                    ForEach(group.videos) { video in
                                        let channel = subscriptionsByID[video.channelID]
                                            ?? ChannelSummary(id: video.channelID, name: video.channelName)
                                        videoItemView(video, channel: channel, forceCard: false)
                                            .padding(.horizontal, 16)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .padding(.top, 8)
            .padding(.bottom, 20)
        }
        .titubeCanvasBackground()
        .contentMargins(.bottom, bottomInset, for: .scrollContent)
        .navigationTitle("Subscriptions")
        .navigationDestination(item: $navigatedChannel) { channel in
            ChannelView(
                channel: channel,
                catalog: catalog,
                library: library,
                onPlay: onPlay,
                bottomInset: bottomInset
            )
        }
        .task(id: ids) {
            if let selectedChannelID, !ids.contains(selectedChannelID) {
                self.selectedChannelID = nil
            }
            await feed.refresh(ids, catalog: catalog)
        }
        .refreshable {
            await beforeRefresh()
            await feed.refresh(library.subscriptions().map(\.id).sorted(), catalog: catalog)
        }
    }

    @ViewBuilder
    private func videoItemView(_ video: VideoSummary, channel: ChannelSummary, forceCard: Bool = false) -> some View {
        if forceCard || settings.homeLayout == .cards {
            LibraryVideoCard(
                video: video,
                library: library,
                channelAvatarURL: channel.avatarURL,
                onPlay: { onPlay(video) },
                onOpenChannel: channel.id.isEmpty ? nil : { navigatedChannel = channel }
            )
        } else {
            let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
            VideoRow(
                video: video,
                library: library,
                onOpenChannel: channel.id.isEmpty ? nil : { navigatedChannel = channel }
            ) {
                onPlay(video)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(TiTubeColors.surface(colorScheme: colorScheme, pureBlack: pureBlack), in: shape)
            .overlay(shape.strokeBorder(TiTubeColors.hairline(colorScheme: colorScheme), lineWidth: 0.5))
        }
    }

    private func channelFilterBar(_ channels: [ChannelSummary]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                filterChip(title: String(localized: "All"), avatarURL: nil, showAvatar: false, isSelected: selectedChannelID == nil) {
                    TiTubeHaptics.selection()
                    selectedChannelID = nil
                }
                ForEach(channels) { channel in
                    filterChip(
                        title: channel.name.isEmpty ? channel.id : channel.name,
                        avatarURL: channel.avatarURL,
                        showAvatar: true,
                        isSelected: selectedChannelID == channel.id
                    ) {
                        TiTubeHaptics.selection()
                        selectedChannelID = selectedChannelID == channel.id ? nil : channel.id
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 2)
        }
    }

    private func filterChip(title: String, avatarURL: URL?, showAvatar: Bool, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if showAvatar {
                    ChannelAvatarView(url: avatarURL, name: title, size: 20)
                }
                Text(verbatim: title)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(
                isSelected
                    ? Color.accentColor
                    : TiTubeColors.surface(colorScheme: colorScheme, pureBlack: pureBlack),
                in: Capsule()
            )
            .foregroundStyle(isSelected ? Color.white : Color.primary)
            .overlay(
                Capsule().strokeBorder(
                    isSelected ? Color.clear : TiTubeColors.hairline(colorScheme: colorScheme),
                    lineWidth: 0.5
                )
            )
        }
        .buttonStyle(TiTubePressStyle(scale: 0.96))
    }

    private var loadingSkeletons: some View {
        Group {
            if layoutMode.isWide {
                AdaptiveVideoGrid(
                    (0..<6).map { SkeletonItem(id: $0) },
                    minColumnWidth: 260,
                    maxColumnWidth: 360,
                    spacing: 16
                ) { _ in
                    SkeletonVideoCard()
                }
            } else {
                VStack(spacing: 14) {
                    ForEach(0..<3, id: \.self) { _ in
                        if settings.homeLayout == .cards {
                            SkeletonVideoCard()
                        } else {
                            SkeletonVideoRow()
                                .padding(10)
                                .background(
                                    TiTubeColors.surface(colorScheme: colorScheme, pureBlack: pureBlack),
                                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                                )
                        }
                    }
                }
            }
        }
        .accessibilityLabel("Loading videos")
    }

    private struct SkeletonItem: Identifiable { let id: Int }

    private var emptyOnboarding: some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        return VStack(spacing: 18) {
            Image(systemName: "play.rectangle.on.rectangle.fill")
                .font(.system(size: 36, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 72, height: 72)
                .background(Color.accentColor.gradient, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .shadow(color: Color.accentColor.opacity(0.28), radius: 14, y: 6)

            VStack(spacing: 6) {
                Text("Your subscriptions")
                    .font(.title2.weight(.bold))
                    .accessibilityAddTraits(.isHeader)
                Text("Follow the latest videos from your favorite channels in a clean, native player.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            VStack(spacing: 10) {
                if let onConnect {
                    Button(action: onConnect) {
                        Label("Sync subscriptions", systemImage: "arrow.triangle.2.circlepath")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 40)
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.roundedRectangle(radius: 12))

                    Button(action: onImport) {
                        Text("Import subscriptions")
                            .font(.subheadline.weight(.medium))
                            .frame(maxWidth: .infinity, minHeight: 38)
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.roundedRectangle(radius: 12))
                } else {
                    Button(action: onImport) {
                        Label("Import subscriptions", systemImage: "square.and.arrow.down")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 40)
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.roundedRectangle(radius: 12))
                }
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .background(TiTubeColors.surface(colorScheme: colorScheme, pureBlack: pureBlack), in: shape)
        .overlay(shape.strokeBorder(TiTubeColors.hairline(colorScheme: colorScheme), lineWidth: 0.5))
    }

    private func activeFilterChannels(
        from videos: [VideoSummary],
        lookup: [String: ChannelSummary]
    ) -> [ChannelSummary] {
        var seen = Set<String>()
        var result: [ChannelSummary] = []
        for video in videos where !video.channelID.isEmpty && seen.insert(video.channelID).inserted {
            let channel = lookup[video.channelID] ?? ChannelSummary(id: video.channelID, name: video.channelName)
            result.append(channel)
            if result.count >= 20 { break }
        }
        return result
    }

    private func filteredVideos(from videos: [VideoSummary]) -> [VideoSummary] {
        guard let selectedChannelID else { return videos }
        return videos.filter { $0.channelID == selectedChannelID }
    }

    private func groupByDate(_ videos: [VideoSummary]) -> [(bucket: VideoDateBucket, videos: [VideoSummary])] {
        var buckets: [VideoDateBucket: [VideoSummary]] = [:]
        for video in videos {
            let bucket = VideoMetadataFormatter.timeBucket(for: video.publishedAt)
            buckets[bucket, default: []].append(video)
        }
        return VideoDateBucket.allCases.compactMap { bucket in
            guard let items = buckets[bucket], !items.isEmpty else { return nil }
            return (bucket, items)
        }
    }
}
