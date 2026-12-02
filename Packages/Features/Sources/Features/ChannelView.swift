import Core
import DesignSystem
import SwiftUI

public struct ChannelView: View {
    private let channel: ChannelSummary
    private let catalog: any VideoCatalog
    private let library: any LibraryStore
    private let onPlay: (VideoSummary) -> Void
    private let bottomInset: CGFloat
    @State private var videos = CatalogResults<VideoSummary>(id: { $0.id })
    @Environment(\.titubeLayoutMode) private var layoutMode

    public init(
        channel: ChannelSummary,
        catalog: any VideoCatalog,
        library: any LibraryStore,
        onPlay: @escaping (VideoSummary) -> Void,
        bottomInset: CGFloat
    ) {
        self.channel = channel
        self.catalog = catalog
        self.library = library
        self.onPlay = onPlay
        self.bottomInset = bottomInset
    }

    private var displayName: String {
        channel.name.isEmpty ? channel.id : channel.name
    }

    private var loadedSubtitle: String? {
        guard !videos.items.isEmpty else { return nil }
        if videos.items.count == 1 && videos.nextToken == nil {
            return String(localized: "1 video loaded")
        }
        let countText = "\(videos.items.count)\(videos.nextToken != nil ? "+" : "")"
        return String(localized: "\(countText) videos loaded")
    }

    public var body: some View {
        Group {
            if layoutMode.isWide {
                wideBody
            } else {
                compactBody
            }
        }
        .titubeCanvasBackground()
        .navigationTitle(displayName)
        .titubeInlineNavigationTitle()
        .task(id: channel.id) {
            await videos.reload { token in try await catalog.channelVideos(channelID: channel.id, token: token) }
        }
    }

    private var compactBody: some View {
        List {
            Section {
                ChannelHeroBanner(channel: channel, library: library, isWide: false)
                    .listRowInsets(EdgeInsets())
            }

            if !videos.items.isEmpty {
                Section("Videos") {
                    ForEach(videos.items) { video in
                        VideoRow(video: video, library: library) { onPlay(video) }
                    }
                }
            }

            ResultsFooter(
                results: videos,
                emptyMessage: String(localized: "No videos available"),
                errorMessage: String(localized: "Unable to load videos for this channel.")
            ) { token in
                try await catalog.channelVideos(channelID: channel.id, token: token)
            }
        }
        .titubeCollectionListStyle()
        .contentMargins(.bottom, bottomInset, for: .scrollContent)
    }

    private var wideBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                ChannelHeroBanner(
                    channel: channel,
                    library: library,
                    subtitle: loadedSubtitle,
                    isWide: true
                )

                if !videos.items.isEmpty {
                    Text("Videos")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .textCase(.uppercase)

                    AdaptiveVideoGrid(videos.items, minColumnWidth: 260, maxColumnWidth: 350, spacing: 16) { video in
                        LibraryVideoCard(
                            video: video,
                            library: library,
                            channelAvatarURL: channel.avatarURL,
                            onPlay: { onPlay(video) }
                        )
                    }
                }

                ResultsGridFooter(
                    results: videos,
                    emptyMessage: String(localized: "No videos available"),
                    errorMessage: String(localized: "Unable to load videos for this channel.")
                ) { token in
                    try await catalog.channelVideos(channelID: channel.id, token: token)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 24)
        }
        .contentMargins(.bottom, bottomInset, for: .scrollContent)
    }
}
