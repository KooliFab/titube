import Core
import DesignSystem
import SwiftUI

enum PlayerInfoSectionMode: Equatable, Sendable {
    case combined
    case detailsOnly
    case relatedOnly
}

/// Shared player metadata & related suggestions view (reuses `ChannelActionCard` from `DesignSystem` — zero `#if os`).
struct PlayerInformation: View {
    let video: VideoSummary
    let player: any PlaybackTransportControlling & VideoTabControlling
    let catalog: any VideoCatalog
    let channel: ChannelSummary
    let library: (any LibraryStore)?
    let offline: (any OfflineLibrary)?
    let onOpenChannel: ((ChannelSummary) -> Void)?
    var sectionMode: PlayerInfoSectionMode = .combined
    var useGridForRelated: Bool = false
    var inlineExpandDescription: Bool = false
    var sharedLoader: VideoDetailsLoader? = nil
    var sharedCommentsLoader: VideoCommentsLoader? = nil

    @Environment(\.presentTVReceiver) private var presentTVReceiver
    @State private var localLoader = VideoDetailsLoader()
    @State private var localCommentsLoader = VideoCommentsLoader()
    @State private var showDescriptionSheet = false
    @State private var showCommentsSheet = false
    @State private var isDescriptionExpanded = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.pureBlackDarkMode) private var pureBlack
    @Environment(\.platformPolicy) private var policy

    private var loader: VideoDetailsLoader {
        sharedLoader ?? localLoader
    }

    private var commentsLoader: VideoCommentsLoader {
        sharedCommentsLoader ?? localCommentsLoader
    }

    private var commentsDurationLimit: TimeInterval? {
        if let duration = enrichedVideo.duration, duration > 0 { return duration }
        if player.current?.id == video.id, player.duration > 0 { return player.duration }
        return nil
    }

    private var commentsSyncID: String {
        guard let details else { return "" }
        return "\(video.id)|\(details.comments.effectiveInitialToken ?? "")|\(details.comments.isDisabled)|\(details.comments.countText ?? "")"
    }

    private var details: VideoDetails? {
        loader.videoID == video.id ? loader.details : nil
    }

    private var failed: Bool {
        loader.videoID == video.id && loader.failed
    }

    private var enrichedVideo: VideoSummary {
        guard let summary = details?.summary else { return video }
        return VideoSummary(
            id: video.id,
            title: video.title.isEmpty ? summary.title : video.title,
            channelID: video.channelID.isEmpty ? summary.channelID : video.channelID,
            channelName: video.channelName.isEmpty ? summary.channelName : video.channelName,
            thumbnailURL: video.thumbnailURL ?? summary.thumbnailURL,
            duration: video.duration ?? summary.duration,
            publishedAt: video.publishedAt ?? summary.publishedAt,
            viewCount: video.viewCount ?? summary.viewCount
        )
    }

    private var resolvedChannel: ChannelSummary {
        let id = !channel.id.isEmpty ? channel.id : enrichedVideo.channelID
        let name = !channel.name.isEmpty ? channel.name : enrichedVideo.channelName
        let avatar = channel.avatarURL
            ?? library?.subscriptions().first(where: { $0.id == id })?.avatarURL
        return ChannelSummary(id: id, name: name, avatarURL: avatar)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if sectionMode == .combined || sectionMode == .detailsOnly {
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: enrichedVideo.title.isEmpty ? String(localized: "Untitled video") : enrichedVideo.title)
                        .font(inlineExpandDescription ? .title2.weight(.bold) : .title3.weight(.bold))
                        .foregroundStyle(.primary)
                        .accessibilityAddTraits(.isHeader)

                    let metadata = VideoMetadataFormatter.metadata(enrichedVideo)
                    if !metadata.isEmpty {
                        Text(verbatim: metadata)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                ChannelActionCard(
                    channel: resolvedChannel,
                    library: library,
                    onOpenChannel: onOpenChannel,
                    subscribeAccessibilityID: "player.subscribe"
                )

                actionRail

                if let description = details?.description, !description.isEmpty {
                    descriptionCard(description)
                }

                if details != nil, commentsLoader.shouldDisplaySection {
                    if sectionMode == .detailsOnly {
                        VideoCommentsInlineSection(
                            loader: commentsLoader,
                            catalog: catalog,
                            maxDuration: commentsDurationLimit,
                            onSeek: { seconds in seekInVideo(seconds) },
                            onOpenChannel: onOpenChannel
                        )
                    } else {
                        VideoCommentsPreviewCard(
                            loader: commentsLoader,
                            catalog: catalog,
                            onOpen: { showCommentsSheet = true }
                        )
                    }
                }
            }

            if sectionMode == .combined || sectionMode == .relatedOnly {
                relatedSection
                    .padding(.top, sectionMode == .combined ? 4 : 0)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, sectionMode == .detailsOnly ? 0 : (sectionMode == .relatedOnly ? 2 : 16))
        .padding(.top, sectionMode == .relatedOnly ? 0 : 14)
        .padding(.bottom, 24)
        .sheet(isPresented: $showDescriptionSheet) {
            if let description = details?.description {
                VideoDescriptionSheet(
                    video: enrichedVideo,
                    description: description,
                    onSeek: { seconds in seekInVideo(seconds) }
                )
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
        }
        .sheet(isPresented: $showCommentsSheet) {
            VideoCommentsSheet(
                loader: commentsLoader,
                catalog: catalog,
                maxDuration: commentsDurationLimit,
                onSeek: { seconds in seekInVideo(seconds) },
                onOpenChannel: onOpenChannel
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .environment(\.videoTitleCatalog, catalog)
        .task(id: video.id) {
            isDescriptionExpanded = false
            showCommentsSheet = false
            loader.load(videoID: video.id, catalog: catalog)
        }
        .onChange(of: commentsSyncID, initial: true) { _, _ in
            guard sectionMode != .relatedOnly, let metadata = details?.comments else { return }
            commentsLoader.configure(videoID: video.id, metadata: metadata, catalog: catalog)
        }
        .onChange(of: details?.summary) { _, summary in
            if let summary { player.videoTabs?.updateMetadata(summary) }
        }
    }

    private func seekInVideo(_ seconds: TimeInterval) {
        if player.standbyTab?.id == video.id {
            player.playSelectedTab(at: seconds)
        } else {
            player.seek(to: seconds)
        }
    }

    private var relatedSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Up Next")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)

            if let details {
                if details.related.isEmpty {
                    Text("No suggestions available.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 8)
                } else if useGridForRelated {
                    AdaptiveVideoGrid(details.related, minColumnWidth: 280, maxColumnWidth: 420, spacing: 12) { suggestion in
                        WithOriginalVideoTitle(suggestion) { relatedRow($0) }
                    }
                } else {
                    LazyVStack(spacing: 10) {
                        ForEach(details.related) { suggestion in
                            WithOriginalVideoTitle(suggestion) { relatedRow($0) }
                        }
                    }
                }
            } else if failed {
                HStack(spacing: 12) {
                    Text("Could not load suggestions.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Retry") {
                        loader.load(videoID: video.id, catalog: catalog, force: true)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityIdentifier("player.related.retry")
                }
                .padding(14)
                .background(
                    TiTubeColors.surface(colorScheme: colorScheme, pureBlack: pureBlack),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                )
            } else {
                VStack(spacing: 12) {
                    ForEach(0..<4, id: \.self) { _ in
                        SkeletonVideoRow()
                    }
                }
                .accessibilityLabel("Loading suggestions")
            }
        }
    }

    private var actionRail: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if let library {
                    let saved = library.isInWatchLater(videoID: video.id)
                    Button {
                        TiTubeHaptics.light()
                        library.setWatchLater(!saved, video: enrichedVideo)
                    } label: {
                        Label(
                            saved ? "Remove from Watch Later" : "Watch Later",
                            systemImage: saved ? "bookmark.fill" : "bookmark"
                        )
                        .font(.subheadline.weight(.medium))
                        .contentTransition(.symbolEffect(.replace))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(
                            saved
                                ? TiTubeColors.accentTint(colorScheme: colorScheme)
                                : TiTubeColors.surface(colorScheme: colorScheme, pureBlack: pureBlack),
                            in: Capsule()
                        )
                        .foregroundStyle(saved ? Color.accentColor : Color.primary)
                        .overlay(
                            Capsule().strokeBorder(
                                saved ? Color.accentColor.opacity(0.35) : TiTubeColors.hairline(colorScheme: colorScheme),
                                lineWidth: 0.75
                            )
                        )
                    }
                    .buttonStyle(TiTubePressStyle(scale: 0.96))
                    .accessibilityIdentifier("player.watchLater")
                }

                if let offline {
                    offlinePill(offline)
                }

                if let shareURL = URL(string: "https://youtu.be/\(video.id)") {
                    ShareLink(item: shareURL, subject: Text(enrichedVideo.title)) {
                        Label("Share", systemImage: "square.and.arrow.up")
                            .font(.subheadline.weight(.medium))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 9)
                            .background(
                                TiTubeColors.surface(colorScheme: colorScheme, pureBlack: pureBlack),
                                in: Capsule()
                            )
                            .foregroundStyle(.primary)
                            .overlay(
                                Capsule().strokeBorder(TiTubeColors.hairline(colorScheme: colorScheme), lineWidth: 0.75)
                            )
                    }
                    .buttonStyle(TiTubePressStyle(scale: 0.96))
                    .accessibilityIdentifier("player.share")
                }
            }
        }
    }

    @ViewBuilder
    private func offlinePill(_ offline: any OfflineLibrary) -> some View {
        if let saved = offline.savedVideos.first(where: { $0.id == video.id }) {
            Menu {
                DownloadReplacementAction(saved: saved, offline: offline)
            } label: {
                Label("Saved offline", systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(TiTubeColors.accentTint(colorScheme: colorScheme), in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.accentColor.opacity(0.35), lineWidth: 0.75))
            }
            .accessibilityIdentifier("player.offline")
        } else if let job = offline.jobs.first(where: { $0.id == video.id }), !job.state.canRetry {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.down.circle")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                    Text(verbatim: job.state.message)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.primary)
                    Button {
                        TiTubeHaptics.light()
                        offline.cancel(videoID: video.id)
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Cancel download")
                }
                if job.state.isDownloading {
                    ProgressView(value: job.state.fractionCompleted)
                        .progressViewStyle(.linear)
                        .frame(width: 140)
                        .accessibilityLabel("Download progress")
                        .accessibilityIdentifier("player.offline.progress")
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(
                TiTubeColors.surface(colorScheme: colorScheme, pureBlack: pureBlack),
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(TiTubeColors.hairline(colorScheme: colorScheme), lineWidth: 0.75)
            )
        } else if policy.isDesktop {
            Menu {
                DownloadFormatActions(video: enrichedVideo, offline: offline)
            } label: {
                Label("Download", systemImage: "arrow.down.circle")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
            }
            .titubePillMenu()
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(
                TiTubeColors.surface(colorScheme: colorScheme, pureBlack: pureBlack),
                in: Capsule()
            )
            .overlay(
                Capsule()
                    .strokeBorder(TiTubeColors.hairline(colorScheme: colorScheme), lineWidth: 0.75)
                    .allowsHitTesting(false)
            )
            .accessibilityIdentifier("player.offline")
        } else {
            Menu {
                DownloadFormatActions(video: enrichedVideo, offline: offline)
            } label: {
                Label("Download", systemImage: "arrow.down.circle")
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(
                        TiTubeColors.surface(colorScheme: colorScheme, pureBlack: pureBlack),
                        in: Capsule()
                    )
                    .foregroundStyle(.primary)
                    .overlay(
                        Capsule()
                            .strokeBorder(TiTubeColors.hairline(colorScheme: colorScheme), lineWidth: 0.75)
                            .allowsHitTesting(false)
                    )
                    .contentShape(Capsule())
            }
            .tint(.primary)
            .accessibilityIdentifier("player.offline")
        }
    }

    private func descriptionCard(_ description: String) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let timestamps = inlineExpandDescription ? TimestampParser.extract(from: description) : []

        return VStack(alignment: .leading, spacing: 10) {
            if inlineExpandDescription && !timestamps.isEmpty {
                TimestampChipsStrip(timestamps: timestamps) { seconds in
                    seekInVideo(seconds)
                }
            }

            Text(verbatim: description)
                .font(.subheadline)
                .foregroundStyle(isDescriptionExpanded ? .primary : .secondary)
                .lineLimit(inlineExpandDescription && isDescriptionExpanded ? nil : 2)
                .multilineTextAlignment(.leading)
                .textSelection(.enabled)

            Button {
                TiTubeHaptics.selection()
                if inlineExpandDescription {
                    withAnimation(.easeOut(duration: 0.2)) {
                        isDescriptionExpanded.toggle()
                    }
                } else {
                    showDescriptionSheet = true
                }
            } label: {
                Text(inlineExpandDescription && isDescriptionExpanded ? "Show less" : "Show more")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(inlineExpandDescription && isDescriptionExpanded ? "Collapse description" : "Show full description")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(13)
        .background(TiTubeColors.surface(colorScheme: colorScheme, pureBlack: pureBlack), in: shape)
        .overlay(shape.strokeBorder(TiTubeColors.hairline(colorScheme: colorScheme), lineWidth: 0.5))
    }

    private func relatedRow(_ suggestion: VideoSummary) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let savedLater = library?.isInWatchLater(videoID: suggestion.id) ?? false
        let savedOffline = offline?.savedVideos.contains(where: { $0.id == suggestion.id }) ?? false
        let watchProgress = VideoMetadataFormatter.watchFraction(
            position: library?.position(videoID: suggestion.id),
            duration: suggestion.duration
        )
        return VideoCompactRow(
            video: suggestion,
            watchProgress: watchProgress,
            isSavedOffline: savedOffline,
            isInWatchLater: savedLater,
            showTrailingMenu: library != nil || offline != nil || player.videoTabs != nil,
            accessibilityID: "player.related.\(suggestion.id)"
        ) {
            player.play(suggestion)
        } actionsMenu: {
            if player.videoTabs != nil {
                Button("Open in Tab", systemImage: "plus.rectangle.on.rectangle") { player.openInTab(suggestion) }
                Button("Open in Background Tab", systemImage: "rectangle.stack.badge.plus") {
                    player.openInBackgroundTab(suggestion)
                }
            }
            if let presentTVReceiver {
                Button("Stream to TV…", systemImage: "tv") { presentTVReceiver([suggestion], false) }
            }
            if let library {
                Button {
                    TiTubeHaptics.light()
                    library.setWatchLater(!savedLater, video: suggestion)
                } label: {
                    Label(
                        savedLater ? "Remove from Watch Later" : "Watch Later",
                        systemImage: savedLater ? "bookmark.slash" : "bookmark"
                    )
                }
            }
            if let offline {
                if let saved = offline.savedVideos.first(where: { $0.id == suggestion.id }) {
                    DownloadReplacementAction(saved: saved, offline: offline)
                } else {
                    Menu("Download", systemImage: "arrow.down.circle") {
                        DownloadFormatActions(video: suggestion, offline: offline)
                    }
                }
            }
        }
        .padding(8)
        .background(TiTubeColors.surface(colorScheme: colorScheme, pureBlack: pureBlack), in: shape)
        .overlay(shape.strokeBorder(TiTubeColors.hairline(colorScheme: colorScheme), lineWidth: 0.5))
        .titubeHoverSurface(cornerRadius: 14)
    }
}
