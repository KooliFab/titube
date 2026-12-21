import Core
import DesignSystem
import SwiftUI

/// Compact comments entry card for single-column layouts (iPhone, portrait iPad, narrow macOS).
struct VideoCommentsPreviewCard: View {
    let loader: VideoCommentsLoader
    let catalog: any VideoCatalog
    let onOpen: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.pureBlackDarkMode) private var pureBlack

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let isInteractive = !loader.isDisabled && !loader.failed
            && (!loader.comments.isEmpty || loader.isLoadingInitial || loader.hasSortOptions)

        Group {
            if isInteractive {
                Button {
                    TiTubeHaptics.selection()
                    onOpen()
                } label: {
                    cardContent(showDisclosure: true)
                }
                .buttonStyle(TiTubePressStyle(scale: 0.99))
            } else {
                cardContent(showDisclosure: false)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(13)
        .background(TiTubeColors.surface(colorScheme: colorScheme, pureBlack: pureBlack), in: shape)
        .overlay(shape.strokeBorder(TiTubeColors.hairline(colorScheme: colorScheme), lineWidth: 0.5))
        .accessibilityIdentifier("player.comments.preview")
    }

    private func cardContent(showDisclosure: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("Comments")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)

                if let countText = loader.countText, !countText.isEmpty, !loader.isDisabled {
                    Text(verbatim: countText)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 8)

                if showDisclosure {
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
            }

            if loader.isDisabled {
                Text("Comments are turned off.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else if let top = loader.comments.first {
                HStack(alignment: .top, spacing: 10) {
                    ChannelAvatarView(url: top.authorAvatarURL, name: top.authorName, size: 24)
                    Text(verbatim: top.text.isEmpty ? String(localized: "Image attachment") : top.text)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else if loader.isLoadingInitial {
                HStack(spacing: 10) {
                    Circle()
                        .fill(TiTubeColors.secondarySurface(colorScheme: colorScheme, pureBlack: pureBlack))
                        .frame(width: 24, height: 24)
                    VStack(alignment: .leading, spacing: 5) {
                        Capsule()
                            .fill(TiTubeColors.secondarySurface(colorScheme: colorScheme, pureBlack: pureBlack))
                            .frame(maxWidth: .infinity, maxHeight: 10)
                        Capsule()
                            .fill(TiTubeColors.secondarySurface(colorScheme: colorScheme, pureBlack: pureBlack))
                            .frame(width: 160, height: 10)
                    }
                }
                .accessibilityLabel("Loading comments")
            } else if loader.failed {
                HStack(spacing: 12) {
                    Text("Could not load comments.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Retry") {
                        loader.retry(catalog: catalog)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityIdentifier("player.comments.retry")
                }
            } else {
                Text("No comments yet.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// Modal sheet showing the full comments list in compact / single-column layouts.
struct VideoCommentsSheet: View {
    let loader: VideoCommentsLoader
    let catalog: any VideoCatalog
    let maxDuration: TimeInterval?
    let onSeek: (TimeInterval) -> Void
    let onOpenChannel: ((ChannelSummary) -> Void)?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.platformPolicy) private var policy

    var body: some View {
        NavigationStack {
            ScrollView {
                VideoCommentsListContent(
                    loader: loader,
                    catalog: catalog,
                    maxDuration: maxDuration,
                    onSeek: onSeek,
                    onOpenChannel: onOpenChannel.map { open in
                        { channel in
                            dismiss()
                            open(channel)
                        }
                    }
                )
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .titubeCanvasBackground()
            .navigationTitle(navigationTitleText)
            .titubeInlineNavigationTitle()
            .toolbar {
                if loader.hasSortOptions {
                    ToolbarItem(placement: .automatic) {
                        CommentsSortMenu(loader: loader, catalog: catalog)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .frame(
            minWidth: policy.isDesktop ? 480 : nil,
            minHeight: policy.isDesktop ? 460 : nil
        )
    }

    private var navigationTitleText: String {
        if let countText = loader.countText, !countText.isEmpty, !loader.isDisabled {
            return String(localized: "Comments (\(countText))")
        }
        return String(localized: "Comments")
    }
}

/// Inline comments section for two-column Theater layouts (macOS & iPad landscape).
struct VideoCommentsInlineSection: View {
    let loader: VideoCommentsLoader
    let catalog: any VideoCatalog
    let maxDuration: TimeInterval?
    let onSeek: (TimeInterval) -> Void
    let onOpenChannel: ((ChannelSummary) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("Comments")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)

                if let countText = loader.countText, !countText.isEmpty, !loader.isDisabled {
                    Text(verbatim: countText)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 8)

                if loader.hasSortOptions {
                    CommentsSortMenu(loader: loader, catalog: catalog)
                }
            }

            VideoCommentsListContent(
                loader: loader,
                catalog: catalog,
                maxDuration: maxDuration,
                onSeek: onSeek,
                onOpenChannel: onOpenChannel
            )
        }
        .padding(.top, 6)
    }
}

private struct CommentsSortMenu: View {
    let loader: VideoCommentsLoader
    let catalog: any VideoCatalog

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.pureBlackDarkMode) private var pureBlack
    @Environment(\.platformPolicy) private var policy

    private var selectedTitle: String {
        loader.selectedSortOption?.title ?? String(localized: "Sort")
    }

    var body: some View {
        let menu = Menu {
            ForEach(loader.sortOptions) { option in
                Button {
                    TiTubeHaptics.selection()
                    loader.selectSort(option, catalog: catalog)
                } label: {
                    if option.token == loader.selectedSortOption?.token {
                        Label(option.title, systemImage: "checkmark")
                    } else {
                        Text(verbatim: option.title)
                    }
                }
            }
        } label: {
            Label(selectedTitle, systemImage: "arrow.up.arrow.down")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    TiTubeColors.surface(colorScheme: colorScheme, pureBlack: pureBlack),
                    in: Capsule()
                )
                .overlay(
                    Capsule()
                        .strokeBorder(TiTubeColors.hairline(colorScheme: colorScheme), lineWidth: 0.75)
                        .allowsHitTesting(false)
                )
        }
        .accessibilityLabel("Sort comments")
        .accessibilityIdentifier("player.comments.sort")

        if policy.isDesktop {
            menu.titubePillMenu()
        } else {
            menu.tint(.primary)
        }
    }
}

private struct VideoCommentsListContent: View {
    let loader: VideoCommentsLoader
    let catalog: any VideoCatalog
    let maxDuration: TimeInterval?
    let onSeek: (TimeInterval) -> Void
    let onOpenChannel: ((ChannelSummary) -> Void)?

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.pureBlackDarkMode) private var pureBlack

    var body: some View {
        let cardShape = RoundedRectangle(cornerRadius: 14, style: .continuous)

        if loader.isDisabled {
            Text("Comments are turned off.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(TiTubeColors.surface(colorScheme: colorScheme, pureBlack: pureBlack), in: cardShape)
        } else if loader.isLoadingInitial {
            VStack(spacing: 14) {
                ForEach(0..<4, id: \.self) { _ in
                    CommentSkeletonRow()
                }
            }
            .accessibilityLabel("Loading comments")
        } else if loader.failed {
            HStack(spacing: 12) {
                Text("Could not load comments.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Retry") {
                    loader.retry(catalog: catalog)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityIdentifier("player.comments.retry")
            }
            .padding(14)
            .background(TiTubeColors.surface(colorScheme: colorScheme, pureBlack: pureBlack), in: cardShape)
        } else if loader.comments.isEmpty {
            Text("No comments yet.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .padding(.vertical, 8)
        } else {
            LazyVStack(alignment: .leading, spacing: 14) {
                ForEach(loader.comments) { comment in
                    CommentThreadView(
                        comment: comment,
                        loader: loader,
                        catalog: catalog,
                        maxDuration: maxDuration,
                        onSeek: onSeek,
                        onOpenChannel: onOpenChannel
                    )
                }

                if loader.isLoadingMore {
                    HStack {
                        Spacer()
                        ProgressView()
                            .controlSize(.small)
                        Spacer()
                    }
                    .padding(.vertical, 10)
                } else if loader.loadMoreFailed {
                    HStack(spacing: 12) {
                        Text("Could not load more comments.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Retry") {
                            loader.loadMore(catalog: catalog)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    .padding(12)
                    .background(TiTubeColors.surface(colorScheme: colorScheme, pureBlack: pureBlack), in: cardShape)
                } else if loader.nextToken != nil {
                    Button {
                        TiTubeHaptics.light()
                        loader.loadMore(catalog: catalog)
                    } label: {
                        Text("Load more comments")
                            .font(.subheadline.weight(.medium))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(TiTubeColors.surface(colorScheme: colorScheme, pureBlack: pureBlack), in: cardShape)
                            .overlay(cardShape.strokeBorder(TiTubeColors.hairline(colorScheme: colorScheme), lineWidth: 0.5))
                    }
                    .buttonStyle(TiTubePressStyle(scale: 0.99))
                    .accessibilityIdentifier("player.comments.loadMore")
                }
            }
        }
    }
}

private struct CommentThreadView: View {
    let comment: VideoComment
    let loader: VideoCommentsLoader
    let catalog: any VideoCatalog
    let maxDuration: TimeInterval?
    let onSeek: (TimeInterval) -> Void
    let onOpenChannel: ((ChannelSummary) -> Void)?

    @Environment(\.colorScheme) private var colorScheme

    private var repliesState: VideoCommentsLoader.RepliesState {
        loader.repliesByCommentID[comment.id] ?? VideoCommentsLoader.RepliesState()
    }

    private var hasReplies: Bool {
        comment.repliesToken != nil || comment.replyCount > 0
    }

    private var repliesButtonTitle: String {
        if let raw = comment.replyCountText, !raw.isEmpty {
            return raw
        }
        if comment.replyCount == 1 {
            return String(localized: "1 reply")
        }
        if comment.replyCount > 1 {
            return String(localized: "\(comment.replyCount) replies")
        }
        return String(localized: "View replies")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            CommentRowView(
                comment: comment,
                isReply: false,
                maxDuration: maxDuration,
                onSeek: onSeek,
                onOpenChannel: onOpenChannel
            )

            if hasReplies {
                VStack(alignment: .leading, spacing: 10) {
                    Button {
                        TiTubeHaptics.selection()
                        loader.toggleReplies(for: comment, catalog: catalog)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: repliesState.isExpanded ? "chevron.up" : "chevron.down")
                                .font(.caption2.weight(.bold))
                            Text(verbatim: repliesButtonTitle)
                                .font(.caption.weight(.semibold))
                        }
                        .foregroundStyle(Color.accentColor)
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if repliesState.isExpanded {
                        VStack(alignment: .leading, spacing: 12) {
                            ForEach(repliesState.items) { reply in
                                CommentRowView(
                                    comment: reply,
                                    isReply: true,
                                    maxDuration: maxDuration,
                                    onSeek: onSeek,
                                    onOpenChannel: onOpenChannel
                                )
                            }

                            if repliesState.isLoading {
                                HStack(spacing: 8) {
                                    ProgressView()
                                        .controlSize(.small)
                                    Text("Loading replies…")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.vertical, 4)
                            } else if repliesState.failed {
                                HStack(spacing: 10) {
                                    Text("Could not load replies.")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Button("Retry") {
                                        loader.retryReplies(for: comment, catalog: catalog)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)
                                }
                            } else if repliesState.nextToken != nil {
                                Button {
                                    TiTubeHaptics.light()
                                    loader.loadMoreReplies(for: comment, catalog: catalog)
                                } label: {
                                    Label("Show more replies", systemImage: "arrow.turn.down.right")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(Color.accentColor)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.leading, 12)
                        .overlay(alignment: .leading) {
                            Rectangle()
                                .fill(TiTubeColors.hairline(colorScheme: colorScheme))
                                .frame(width: 1.5)
                        }
                    }
                }
                .padding(.leading, 42)
            }
        }
    }
}

private struct CommentRowView: View {
    let comment: VideoComment
    let isReply: Bool
    let maxDuration: TimeInterval?
    let onSeek: (TimeInterval) -> Void
    let onOpenChannel: ((ChannelSummary) -> Void)?

    @State private var isExpanded = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.pureBlackDarkMode) private var pureBlack

    private var avatarSize: CGFloat { isReply ? 24 : 32 }
    private var bodyFont: Font { isReply ? .footnote : .subheadline }
    private var timestampFont: Font {
        isReply ? .footnote.weight(.semibold).monospacedDigit() : .subheadline.weight(.semibold).monospacedDigit()
    }

    private var isLongComment: Bool {
        comment.text.count > 260 || comment.text.components(separatedBy: .newlines).count > 4
    }

    private var authorChannel: ChannelSummary? {
        guard let id = comment.authorChannelID, !id.isEmpty else { return nil }
        return ChannelSummary(id: id, name: comment.authorName, avatarURL: comment.authorAvatarURL)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            avatarView

            VStack(alignment: .leading, spacing: 5) {
                if comment.isPinned {
                    Label("Pinned", systemImage: "pin.fill")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }

                authorHeader

                if !comment.text.isEmpty {
                    let formatted = CommentTimestampFormatter.attributedText(
                        comment.text,
                        maxDuration: maxDuration,
                        accentColor: TiTubeColors.accent(colorScheme: colorScheme),
                        linkFont: timestampFont
                    )
                    Text(formatted)
                        .font(bodyFont)
                        .foregroundStyle(.primary)
                        .lineLimit(isExpanded || !isLongComment ? nil : 4)
                        .multilineTextAlignment(.leading)
                        .textSelection(.enabled)
                        .environment(\.openURL, OpenURLAction { url in
                            if let seconds = CommentTimestampFormatter.seekSeconds(from: url) {
                                TiTubeHaptics.selection()
                                onSeek(seconds)
                                return .handled
                            }
                            return .systemAction
                        })

                    if isLongComment {
                        Button {
                            TiTubeHaptics.selection()
                            withAnimation(.easeOut(duration: 0.18)) {
                                isExpanded.toggle()
                            }
                        } label: {
                            Text(isExpanded ? "Show less" : "Read more")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }

                if let imageURL = comment.imageAttachmentURL {
                    CachedArtwork(url: imageURL, symbol: "photo")
                        .frame(maxWidth: 220)
                        .frame(height: 150)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(TiTubeColors.hairline(colorScheme: colorScheme), lineWidth: 0.5)
                        )
                        .padding(.top, 2)
                }

                if comment.likeCountText != nil || comment.isHeartedByCreator {
                    HStack(spacing: 12) {
                        if let likeCountText = comment.likeCountText {
                            Label(likeCountText, systemImage: "hand.thumbsup")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        if comment.isHeartedByCreator {
                            Image(systemName: "heart.fill")
                                .font(.caption2)
                                .foregroundStyle(.pink)
                                .accessibilityLabel("Hearted by creator")
                        }
                    }
                    .padding(.top, 1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var avatarView: some View {
        let avatar = ChannelAvatarView(url: comment.authorAvatarURL, name: comment.authorName, size: avatarSize)
        if let channel = authorChannel, let onOpenChannel {
            Button {
                TiTubeHaptics.light()
                onOpenChannel(channel)
            } label: {
                avatar
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open channel \(comment.authorName)")
        } else {
            avatar
        }
    }

    private var authorHeader: some View {
        HStack(spacing: 5) {
            authorNameView

            if comment.isAuthorVerified {
                Image(systemName: "checkmark.circle.fill")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }

            if let published = comment.publishedTimeText, !published.isEmpty {
                Text(verbatim: published)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    @ViewBuilder
    private var authorNameView: some View {
        let label = Group {
            if comment.isAuthorCreator {
                Text(verbatim: comment.authorName)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(TiTubeColors.accentTint(colorScheme: colorScheme), in: Capsule())
            } else {
                Text(verbatim: comment.authorName)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
            }
        }
        .lineLimit(1)

        if let channel = authorChannel, let onOpenChannel {
            Button {
                TiTubeHaptics.light()
                onOpenChannel(channel)
            } label: {
                label
            }
            .buttonStyle(.plain)
        } else {
            label
        }
    }
}

private struct CommentSkeletonRow: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.pureBlackDarkMode) private var pureBlack

    var body: some View {
        let fill = TiTubeColors.secondarySurface(colorScheme: colorScheme, pureBlack: pureBlack)
        HStack(alignment: .top, spacing: 10) {
            Circle()
                .fill(fill)
                .frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 6) {
                Capsule()
                    .fill(fill)
                    .frame(width: 110, height: 10)
                Capsule()
                    .fill(fill)
                    .frame(maxWidth: .infinity, maxHeight: 11)
                Capsule()
                    .fill(fill)
                    .frame(width: 210, height: 11)
            }
        }
    }
}
