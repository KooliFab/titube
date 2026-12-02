import Core
import DesignSystem
import SwiftUI

/// Pure, deterministic layout policy for Watch Later:
/// displays 1 video per row while the single column fits without scrolling,
/// and switches to 2–3 videos per row as soon as the single column overflows.
struct WatchLaterLayout: Equatable, Sendable {
    let columns: Int
    let horizontalPadding: CGFloat
    let spacing: CGFloat
    let usesCompactCards: Bool
    let maxGridWidth: CGFloat?

    static let singleColumnThumbnailHeight: CGFloat = 144 * 9 / 16
    static let threeColumnMinWidth: CGFloat = 680
    static let regularCardMinWidth: CGFloat = 260

    static func resolve(
        videoCount: Int,
        viewportSize: CGSize,
        bottomInset: CGFloat,
        isDesktop: Bool,
        scaledTextHeight: CGFloat = 76,
        isAccessibilitySize: Bool = false
    ) -> WatchLaterLayout {
        let single = WatchLaterLayout(
            columns: 1,
            horizontalPadding: 16,
            spacing: 12,
            usesCompactCards: false,
            maxGridWidth: nil
        )

        let usableHeight = max(0, viewportSize.height - bottomInset)
        guard videoCount > 1, viewportSize.width > 0, usableHeight > 0 else {
            return single
        }

        let estimatedSingleColumnHeight = singleColumnContentHeight(
            videoCount: videoCount,
            viewportWidth: viewportSize.width,
            isDesktop: isDesktop,
            scaledTextHeight: scaledTextHeight,
            isAccessibilitySize: isAccessibilitySize
        )

        guard estimatedSingleColumnHeight > usableHeight else {
            return single
        }

        let preferredColumns = (viewportSize.width >= threeColumnMinWidth && !isAccessibilitySize) ? 3 : 2
        let columns = min(preferredColumns, videoCount)
        let isNarrow = viewportSize.width < 520
        let horizontalPadding: CGFloat = isNarrow ? 12 : 20
        let spacing: CGFloat = isNarrow ? 10 : 16
        let maxGridWidth: CGFloat? = switch columns {
        case 3: 1160
        case 2 where viewportSize.width >= threeColumnMinWidth: 820
        default: nil
        }

        let effectiveWidth = maxGridWidth.map { min(viewportSize.width, $0) } ?? viewportSize.width
        let columnWidth = (effectiveWidth - 2 * horizontalPadding - CGFloat(columns - 1) * spacing) / CGFloat(columns)

        return WatchLaterLayout(
            columns: columns,
            horizontalPadding: horizontalPadding,
            spacing: spacing,
            usesCompactCards: columnWidth < regularCardMinWidth,
            maxGridWidth: maxGridWidth
        )
    }

    static func singleColumnContentHeight(
        videoCount: Int,
        viewportWidth: CGFloat,
        isDesktop: Bool,
        scaledTextHeight: CGFloat = 76,
        isAccessibilitySize: Bool = false
    ) -> CGFloat {
        guard videoCount > 0 else { return 0 }
        let verticalChrome: CGFloat = isDesktop ? 44 : 76
        let rowHeight: CGFloat
        if isAccessibilitySize {
            let innerWidth = max(120, viewportWidth - (isDesktop ? 48 : 72))
            let thumbnailHeight = innerWidth * 9 / 16
            rowHeight = thumbnailHeight + 10 + max(110, scaledTextHeight) + (isDesktop ? 20 : 28)
        } else {
            let contentHeight = max(singleColumnThumbnailHeight, scaledTextHeight) + 6
            let listRowInsets: CGFloat = isDesktop ? 14 : 22
            rowHeight = contentHeight + listRowInsets
        }
        return verticalChrome + CGFloat(videoCount) * rowHeight
    }
}

/// Pure threshold logic for swipe-left removal on grid cards.
enum WatchLaterSwipeAction: Equatable, Sendable {
    case close
    case reveal
    case remove

    static func revealWidth(for cardWidth: CGFloat) -> CGFloat {
        cardWidth < 220 ? 76 : 84
    }

    static func fullSwipeThreshold(for cardWidth: CGFloat) -> CGFloat {
        guard cardWidth > 0 else { return 110 }
        return min(160, max(96, cardWidth * 0.52))
    }

    static func resolveEnd(
        offset: CGFloat,
        predictedOffset: CGFloat,
        cardWidth: CGFloat
    ) -> WatchLaterSwipeAction {
        let reveal = revealWidth(for: cardWidth)
        let full = fullSwipeThreshold(for: cardWidth)
        let currentDistance = max(0, -offset)
        let predictedDistance = max(0, -predictedOffset)

        if currentDistance >= full || (currentDistance >= reveal * 0.7 && predictedDistance >= full * 1.15) {
            return .remove
        }
        if currentDistance >= reveal * 0.45 || (currentDistance >= 20 && predictedDistance >= reveal * 0.85) {
            return .reveal
        }
        return .close
    }
}

/// Watch Later collection switching automatically between a 1-column list
/// and a 2–3 column grid once the single column would require scrolling.
struct WatchLaterCollectionView: View {
    let videos: [VideoSummary]
    let library: any LibraryStore
    let headerTitle: String
    let bottomInset: CGFloat
    let onPlay: (VideoSummary) -> Void
    let onOpenChannel: ((ChannelSummary) -> Void)?
    let onDeleteBatch: (Set<String>) -> Void

    @State private var viewportSize: CGSize = .zero
    @State private var revealedVideoID: String?
    @ScaledMetric(relativeTo: .subheadline) private var scaledTextHeight: CGFloat = 76
    @Environment(\.titubeLayoutMode) private var layoutMode
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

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
        let layout = WatchLaterLayout.resolve(
            videoCount: videos.count,
            viewportSize: viewportSize,
            bottomInset: bottomInset,
            isDesktop: layoutMode == .desktop,
            scaledTextHeight: scaledTextHeight,
            isAccessibilitySize: dynamicTypeSize.isAccessibilitySize
        )

        Group {
            if layout.columns == 1 {
                singleColumnList(subscriptionsByID: subscriptionsByID)
            } else {
                multiColumnGrid(layout: layout, subscriptionsByID: subscriptionsByID)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: CGSize.self) { proxy in
            proxy.size
        } action: { newSize in
            if abs(viewportSize.width - newSize.width) > 0.5 || abs(viewportSize.height - newSize.height) > 0.5 {
                viewportSize = newSize
            }
        }
    }

    private func singleColumnList(subscriptionsByID: [String: ChannelSummary]) -> some View {
        List {
            Section {
                ForEach(videos) { video in
                    VideoRow(
                        video: video,
                        library: library,
                        onOpenChannel: channelCallback(for: video, subscriptionsByID: subscriptionsByID)
                    ) {
                        onPlay(video)
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button("Remove", systemImage: "bookmark.slash", role: .destructive) {
                            TiTubeHaptics.warning()
                            onDeleteBatch([video.id])
                        }
                    }
                }
                .onDelete { offsets in
                    let ids = Set(offsets.map { videos[$0].id })
                    TiTubeHaptics.warning()
                    onDeleteBatch(ids)
                }
            } header: {
                Text(verbatim: headerTitle)
            }
        }
        .titubeCollectionListStyle()
        .contentMargins(.bottom, bottomInset, for: .scrollContent)
    }

    private func multiColumnGrid(
        layout: WatchLaterLayout,
        subscriptionsByID: [String: ChannelSummary]
    ) -> some View {
        let gridColumns = Array(
            repeating: GridItem(.flexible(), spacing: layout.spacing, alignment: .top),
            count: layout.columns
        )

        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(verbatim: headerTitle)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)

                LazyVGrid(columns: gridColumns, alignment: .leading, spacing: layout.spacing) {
                    ForEach(videos) { video in
                        SwipeableWatchLaterCard(
                            videoID: video.id,
                            cornerRadius: layout.usesCompactCards ? TiTubeRadius.control : TiTubeRadius.card,
                            revealedVideoID: $revealedVideoID,
                            onRemove: {
                                TiTubeHaptics.warning()
                                withAnimation(.snappy(duration: 0.25)) {
                                    onDeleteBatch([video.id])
                                }
                            }
                        ) {
                            LibraryVideoCard(
                                video: video,
                                library: library,
                                channelAvatarURL: subscriptionsByID[video.channelID]?.avatarURL,
                                compact: layout.usesCompactCards,
                                onPlay: { onPlay(video) },
                                onOpenChannel: channelCallback(for: video, subscriptionsByID: subscriptionsByID)
                            )
                        }
                    }
                }
            }
            .padding(.horizontal, layout.horizontalPadding)
            .padding(.top, 14)
            .padding(.bottom, 24)
            .frame(maxWidth: layout.maxGridWidth ?? .infinity, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .contentMargins(.bottom, bottomInset, for: .scrollContent)
    }
}

private struct SwipeableWatchLaterCard<Content: View>: View {
    private enum DragAxis { case horizontal, vertical }

    let videoID: String
    let cornerRadius: CGFloat
    @Binding var revealedVideoID: String?
    let onRemove: () -> Void
    @ViewBuilder let content: () -> Content

    @State private var cardWidth: CGFloat = 0
    @State private var offset: CGFloat = 0
    @State private var dragAxis: DragAxis?
    @State private var crossedFullSwipe = false

    private var isRevealed: Bool { revealedVideoID == videoID }
    private var revealWidth: CGFloat { WatchLaterSwipeAction.revealWidth(for: cardWidth) }
    private var fullSwipeThreshold: CGFloat { WatchLaterSwipeAction.fullSwipeThreshold(for: cardWidth) }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let actionWidth = max(revealWidth, -offset)

        content()
            .overlay {
                if isRevealed {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture {
                            closeCard()
                        }
                }
            }
            .offset(x: offset)
            .simultaneousGesture(swipeGesture)
            .background(alignment: .trailing) {
                if offset < -1 {
                    Button(role: .destructive) {
                        triggerRemove()
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: "bookmark.slash.fill")
                                .font(.system(size: 16, weight: .semibold))
                            Text("Remove")
                                .font(.caption2.weight(.semibold))
                        }
                        .foregroundStyle(.white)
                        .frame(width: actionWidth)
                        .frame(maxHeight: .infinity)
                        .background(Color.red)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Remove from Watch Later")
                    .accessibilityIdentifier("watchLater.remove." + videoID)
                }
            }
            .clipShape(shape)
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { newWidth in
            if abs(cardWidth - newWidth) > 0.5 {
                cardWidth = newWidth
            }
        }
        .onChange(of: revealedVideoID) { _, activeID in
            if activeID != videoID && offset != 0 {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                    offset = 0
                }
            }
        }
        .accessibilityAction(named: Text("Remove from Watch Later")) {
            triggerRemove()
        }
    }

    private var swipeGesture: some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .local)
            .onChanged { value in
                let dx = value.translation.width
                let dy = value.translation.height

                if dragAxis == nil {
                    guard max(abs(dx), abs(dy)) > 8 else { return }
                    if abs(dx) > abs(dy) * 1.15 && (dx < 0 || isRevealed) {
                        dragAxis = .horizontal
                        if revealedVideoID != nil && revealedVideoID != videoID {
                            revealedVideoID = nil
                        }
                    } else {
                        dragAxis = .vertical
                        return
                    }
                }

                guard dragAxis == .horizontal else { return }
                let baseOffset: CGFloat = isRevealed ? -revealWidth : 0
                let raw = baseOffset + dx
                let clamped = min(0, max(-(cardWidth > 0 ? cardWidth : 240), raw))
                offset = clamped

                let nowCrossed = -clamped >= fullSwipeThreshold
                if nowCrossed != crossedFullSwipe {
                    crossedFullSwipe = nowCrossed
                    TiTubeHaptics.light()
                }
            }
            .onEnded { value in
                let axis = dragAxis
                dragAxis = nil
                crossedFullSwipe = false
                guard axis == .horizontal else { return }

                let baseOffset: CGFloat = isRevealed ? -revealWidth : 0
                let predicted = baseOffset + value.predictedEndTranslation.width
                switch WatchLaterSwipeAction.resolveEnd(
                    offset: offset,
                    predictedOffset: predicted,
                    cardWidth: cardWidth
                ) {
                case .remove:
                    triggerRemove()
                case .reveal:
                    revealedVideoID = videoID
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                        offset = -revealWidth
                    }
                case .close:
                    closeCard()
                }
            }
    }

    private func closeCard() {
        if revealedVideoID == videoID {
            revealedVideoID = nil
        }
        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
            offset = 0
        }
    }

    private func triggerRemove() {
        if revealedVideoID == videoID {
            revealedVideoID = nil
        }
        onRemove()
    }
}
