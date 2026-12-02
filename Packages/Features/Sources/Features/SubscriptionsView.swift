import Core
import DesignSystem
import SwiftUI

public struct SubscriptionsView: View {
    private let catalog: any VideoCatalog
    private let library: any LibraryStore
    private let onPlay: (VideoSummary) -> Void
    private let bottomInset: CGFloat
    private let onOpenSettings: (() -> Void)?
    @State private var query = ""
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.pureBlackDarkMode) private var pureBlack
    @Environment(\.titubeLayoutMode) private var layoutMode

    public init(
        catalog: any VideoCatalog,
        library: any LibraryStore,
        onPlay: @escaping (VideoSummary) -> Void,
        bottomInset: CGFloat,
        onOpenSettings: (() -> Void)? = nil
    ) {
        self.catalog = catalog
        self.library = library
        self.onPlay = onPlay
        self.bottomInset = bottomInset
        self.onOpenSettings = onOpenSettings
    }

    public var body: some View {
        let allChannels = library.subscriptions()
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = trimmed.isEmpty
            ? allChannels
            : allChannels.filter { $0.name.localizedStandardContains(trimmed) }

        Group {
            if layoutMode.isWide {
                wideBody(allChannels: allChannels, filtered: filtered, trimmed: trimmed)
            } else {
                compactBody(allChannels: allChannels, filtered: filtered, trimmed: trimmed)
            }
        }
        .titubeCanvasBackground()
        .navigationTitle("Subscriptions")
        .titubeInlineNavigationTitle()
        .searchable(text: $query, prompt: "Filter channels")
    }

    private func compactBody(allChannels: [ChannelSummary], filtered: [ChannelSummary], trimmed: String) -> some View {
        List {
            if allChannels.isEmpty {
                emptyView
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            } else if filtered.isEmpty {
                ContentUnavailableView.search(text: trimmed)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            } else {
                Section {
                    ForEach(filtered) { channel in
                        let synced = library.isYouTubeSubscription(channelID: channel.id)
                        NavigationLink {
                            ChannelView(
                                channel: channel,
                                catalog: catalog,
                                library: library,
                                onPlay: onPlay,
                                bottomInset: bottomInset
                            )
                        } label: {
                            HStack(spacing: 12) {
                                ChannelAvatarView(url: channel.avatarURL, name: channel.name, size: 40)
                                Text(channel.name.isEmpty ? channel.id : channel.name)
                                    .font(.body.weight(.medium))
                                    .lineLimit(1)
                                Spacer(minLength: 8)
                                if synced {
                                    Text("YouTube")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(
                                            TiTubeColors.secondarySurface(colorScheme: colorScheme, pureBlack: pureBlack),
                                            in: Capsule()
                                        )
                                }
                            }
                            .padding(.vertical, 2)
                        }
                        .swipeActions {
                            if !synced {
                                Button("Unsubscribe", role: .destructive) {
                                    TiTubeHaptics.warning()
                                    library.unsubscribe(channelID: channel.id)
                                }
                            }
                        }
                    }
                } header: {
                    Text(filtered.count == 1 ? String(localized: "1 channel") : String(localized: "\(filtered.count) channels"))
                }
            }
        }
        .titubeCollectionListStyle()
        .contentMargins(.bottom, bottomInset, for: .scrollContent)
    }

    @ViewBuilder
    private func wideBody(allChannels: [ChannelSummary], filtered: [ChannelSummary], trimmed: String) -> some View {
        if allChannels.isEmpty {
            emptyView
                .padding(.bottom, bottomInset)
        } else if filtered.isEmpty {
            ContentUnavailableView.search(text: trimmed)
                .padding(.bottom, bottomInset)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(filtered.count == 1 ? String(localized: "1 channel") : String(localized: "\(filtered.count) channels"))
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .textCase(.uppercase)

                    AdaptiveVideoGrid(filtered, minColumnWidth: 210, maxColumnWidth: 280, spacing: 14) { channel in
                        let synced = library.isYouTubeSubscription(channelID: channel.id)
                        NavigationLink {
                            ChannelView(
                                channel: channel,
                                catalog: catalog,
                                library: library,
                                onPlay: onPlay,
                                bottomInset: bottomInset
                            )
                        } label: {
                            ChannelGridCard(
                                channel: channel,
                                badgeText: synced ? "YouTube" : nil,
                                subtitle: synced ? nil : String(localized: "Local subscription")
                            )
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            if !synced {
                                Button("Unsubscribe", systemImage: "person.badge.minus", role: .destructive) {
                                    TiTubeHaptics.warning()
                                    library.unsubscribe(channelID: channel.id)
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
        }
    }

    private var emptyView: some View {
        ContentUnavailableView {
            Label("No subscriptions", systemImage: "person.2")
        } description: {
            Text("Sync your YouTube account or import your subscriptions from Settings.")
        } actions: {
            if let onOpenSettings {
                Button("Open Settings", action: onOpenSettings)
                    .buttonStyle(.borderedProminent)
            }
        }
    }
}
