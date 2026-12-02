import Core
import DesignSystem
import SwiftUI

public struct SearchView: View {
    private enum ResultFilter: String, CaseIterable, Identifiable {
        case all = "All"
        case videos = "Videos"
        case channels = "Channels"

        var id: String { rawValue }
        var localizedTitle: LocalizedStringKey { LocalizedStringKey(rawValue) }
    }

    private let catalog: any VideoCatalog
    private let library: any LibraryStore
    private let settings: PlaybackSettings
    private let onPlay: (VideoSummary) -> Void
    private let onOpenDirectLink: ((String) -> Bool)?
    private let bottomInset: CGFloat
    private let externalQuery: Binding<String>?
    private let usesEmbeddedSearchBar: Bool
    private let focusTrigger: Int
    @State private var internalQuery = ""
    @State private var filter: ResultFilter = .all
    @State private var results = CatalogResults<SearchResult>(id: { $0.featureID })
    @FocusState private var embeddedFieldFocused: Bool
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.pureBlackDarkMode) private var pureBlack
    @Environment(\.titubeLayoutMode) private var layoutMode

    public init(
        catalog: any VideoCatalog,
        library: any LibraryStore,
        settings: PlaybackSettings = PlaybackSettings(),
        onPlay: @escaping (VideoSummary) -> Void,
        onOpenDirectLink: ((String) -> Bool)? = nil,
        bottomInset: CGFloat,
        externalQuery: Binding<String>? = nil,
        usesEmbeddedSearchBar: Bool = false,
        focusTrigger: Int = 0
    ) {
        self.catalog = catalog
        self.library = library
        self.settings = settings
        self.onPlay = onPlay
        self.onOpenDirectLink = onOpenDirectLink
        self.bottomInset = bottomInset
        self.externalQuery = externalQuery
        self.usesEmbeddedSearchBar = usesEmbeddedSearchBar
        self.focusTrigger = focusTrigger
    }

    private var activeQuery: String {
        externalQuery?.wrappedValue ?? internalQuery
    }

    private var queryBinding: Binding<String> {
        externalQuery ?? $internalQuery
    }

    private func updateQuery(_ value: String) {
        if let externalQuery {
            externalQuery.wrappedValue = value
        } else {
            internalQuery = value
        }
    }

    private var looksLikeYouTubeURL: Bool {
        let lower = activeQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lower.contains("youtube.com/") || lower.contains("youtu.be/")
    }

    private func matchingRecentSearches(for term: String) -> [String] {
        guard !term.isEmpty else { return [] }
        return settings.recentSearches.filter {
            $0.localizedCaseInsensitiveContains(term)
                && $0.caseInsensitiveCompare(term) != .orderedSame
        }.prefix(5).map { $0 }
    }

    private func submitActiveQuery() {
        let trimmed = activeQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if looksLikeYouTubeURL, let onOpenDirectLink, onOpenDirectLink(trimmed) {
            TiTubeHaptics.medium()
            updateQuery("")
            embeddedFieldFocused = false
            return
        }
        settings.recordSearch(trimmed)
        embeddedFieldFocused = false
    }

    public var body: some View {
        let term = activeQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasVideos = results.items.contains { if case .video = $0 { return true }; return false }
        let hasChannels = results.items.contains { if case .channel = $0 { return true }; return false }
        let filteredItems = results.items.filter { item in
            switch filter {
            case .all: return true
            case .videos:
                if case .video = item { return true }
                return false
            case .channels:
                if case .channel = item { return true }
                return false
            }
        }

        let resultsContent = Group {
            if usesEmbeddedSearchBar || layoutMode.isWide {
                if term.isEmpty {
                    dedicatedSearchHistoryView
                } else {
                    wideSearchResults(term: term, hasVideos: hasVideos, hasChannels: hasChannels, filteredItems: filteredItems)
                }
            } else {
                compactSearchList(term: term, hasVideos: hasVideos, hasChannels: hasChannels, filteredItems: filteredItems)
            }
        }
        .titubeCanvasBackground()
        .scrollDismissesKeyboard(.interactively)
        .contentMargins(.bottom, bottomInset, for: .scrollContent)
        .task(id: term) {
            filter = .all
            guard !term.isEmpty else { results.clear(); return }
            await results.reload(debounce: .milliseconds(300)) { token in
                try await catalog.search(term, token: token)
            }
        }

        if usesEmbeddedSearchBar {
            VStack(spacing: 0) {
                embeddedSearchHeader
                Divider().opacity(0.4)
                resultsContent
            }
            .titubeCanvasBackground()
            .navigationTitle("Search")
            .titubeInlineNavigationTitle()
            .onAppear {
                if activeQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    embeddedFieldFocused = true
                }
            }
            .onChange(of: focusTrigger) { _, _ in
                embeddedFieldFocused = true
            }
        } else if externalQuery == nil {
            resultsContent
                .navigationTitle("Search")
                .titubeAlwaysSearchable(text: $internalQuery, prompt: "Videos, channels, or YouTube link")
                .onSubmit(of: .search) {
                    submitActiveQuery()
                }
        } else {
            resultsContent
        }
    }

    private var embeddedSearchHeader: some View {
        let barShape = Capsule(style: .continuous)

        return HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(embeddedFieldFocused ? Color.accentColor : .secondary)

                TextField("Search videos, channels, or paste a YouTube link", text: queryBinding)
                    .textFieldStyle(.plain)
                    .font(.subheadline)
                    .submitLabel(.search)
                    .focused($embeddedFieldFocused)
                    .accessibilityIdentifier("search.dedicatedField")
                    .onSubmit {
                        submitActiveQuery()
                    }

                if !activeQuery.isEmpty {
                    Button {
                        TiTubeHaptics.light()
                        updateQuery("")
                        embeddedFieldFocused = true
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .frame(width: 28, height: 28)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                    .accessibilityIdentifier("search.clear")
                }
            }
            .padding(.leading, 14)
            .padding(.trailing, activeQuery.isEmpty ? 14 : 6)
            .frame(height: 42)
            .background(
                TiTubeColors.surface(colorScheme: colorScheme, pureBlack: pureBlack),
                in: barShape
            )
            .overlay(
                barShape.strokeBorder(
                    embeddedFieldFocused
                        ? Color.accentColor.opacity(0.65)
                        : TiTubeColors.hairline(colorScheme: colorScheme),
                    lineWidth: embeddedFieldFocused ? 1.2 : 0.7
                )
            )
        }
        .frame(maxWidth: 720)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    private var dedicatedSearchHistoryView: some View {
        let cardShape = RoundedRectangle(cornerRadius: TiTubeRadius.card, style: .continuous)

        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if !settings.recentSearches.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Label("Recent searches", systemImage: "clock.arrow.circlepath")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .textCase(.uppercase)
                            Spacer()
                            Button("Clear all") {
                                TiTubeHaptics.light()
                                settings.clearRecentSearches()
                            }
                            .font(.caption.weight(.semibold))
                            .buttonStyle(.plain)
                            .foregroundStyle(Color.accentColor)
                            .accessibilityIdentifier("search.history.clearAll")
                        }

                        VStack(spacing: 0) {
                            ForEach(Array(settings.recentSearches.enumerated()), id: \.element) { index, recent in
                                HStack(spacing: 10) {
                                    Button {
                                        TiTubeHaptics.selection()
                                        settings.recordSearch(recent)
                                        updateQuery(recent)
                                        embeddedFieldFocused = false
                                    } label: {
                                        HStack(spacing: 12) {
                                            Image(systemName: "clock")
                                                .font(.subheadline)
                                                .foregroundStyle(.secondary)
                                                .frame(width: 20)
                                            Text(verbatim: recent)
                                                .font(.subheadline)
                                                .foregroundStyle(.primary)
                                                .lineLimit(1)
                                            Spacer(minLength: 8)
                                        }
                                        .padding(.vertical, 11)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)

                                    Button {
                                        TiTubeHaptics.selection()
                                        updateQuery(recent)
                                        embeddedFieldFocused = true
                                    } label: {
                                        Image(systemName: "arrow.up.left")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.secondary)
                                            .frame(width: 32, height: 32)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .help("Edit this search")
                                    .accessibilityLabel("Fill in \"\(recent)\"")

                                    Button {
                                        TiTubeHaptics.light()
                                        settings.removeSearch(recent)
                                    } label: {
                                        Image(systemName: "xmark")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.tertiary)
                                            .frame(width: 32, height: 32)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .help("Remove from history")
                                    .accessibilityLabel("Delete \"\(recent)\"")
                                }
                                .padding(.leading, 14)
                                .padding(.trailing, 6)

                                if index < settings.recentSearches.count - 1 {
                                    Divider()
                                        .padding(.leading, 46)
                                }
                            }
                        }
                        .background(TiTubeColors.surface(colorScheme: colorScheme, pureBlack: pureBlack), in: cardShape)
                        .overlay(cardShape.strokeBorder(TiTubeColors.hairline(colorScheme: colorScheme), lineWidth: 0.5))
                    }
                } else {
                    ContentUnavailableView(
                        "Search YouTube",
                        systemImage: "magnifyingglass",
                        description: Text("Enter a video title, channel name, or paste a YouTube link. Your previous searches will appear here.")
                    )
                    .frame(maxWidth: .infinity)
                    .padding(.top, 48)
                }
            }
            .frame(maxWidth: 720, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 24)
        }
    }

    private func wideSearchResults(
        term: String,
        hasVideos: Bool,
        hasChannels: Bool,
        filteredItems: [SearchResult]
    ) -> some View {
        let channels: [ChannelSummary] = filteredItems.compactMap {
            if case let .channel(c) = $0 { return c }
            return nil
        }
        let videos: [VideoSummary] = filteredItems.compactMap {
            if case let .video(v) = $0 { return v }
            return nil
        }
        let matchingHistory = matchingRecentSearches(for: term)
        let cardShape = RoundedRectangle(cornerRadius: TiTubeRadius.card, style: .continuous)
        let subscriptionsByID = Dictionary(
            library.subscriptions().map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if looksLikeYouTubeURL, let onOpenDirectLink {
                    directLinkBanner(term: term, action: onOpenDirectLink)
                        .padding(14)
                        .background(TiTubeColors.surface(colorScheme: colorScheme, pureBlack: pureBlack), in: cardShape)
                        .overlay(cardShape.strokeBorder(TiTubeColors.hairline(colorScheme: colorScheme), lineWidth: 0.5))
                }

                if !matchingHistory.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(matchingHistory, id: \.self) { recent in
                                Button {
                                    TiTubeHaptics.selection()
                                    settings.recordSearch(recent)
                                    updateQuery(recent)
                                    embeddedFieldFocused = false
                                } label: {
                                    Label(recent, systemImage: "clock")
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(.primary)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 7)
                                        .background(
                                            TiTubeColors.surface(colorScheme: colorScheme, pureBlack: pureBlack),
                                            in: Capsule()
                                        )
                                        .overlay(
                                            Capsule().strokeBorder(
                                                TiTubeColors.hairline(colorScheme: colorScheme),
                                                lineWidth: 0.6
                                            )
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                if hasVideos && hasChannels {
                    filterPicker
                        .frame(maxWidth: 360)
                }

                if !channels.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Channels")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .textCase(.uppercase)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 12) {
                                ForEach(channels) { channel in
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
                                            subtitle: library.isSubscribed(channelID: channel.id) ? String(localized: "Subscribed") : nil
                                        )
                                        .frame(width: 240)
                                    }
                                    .buttonStyle(.plain)
                                    .simultaneousGesture(TapGesture().onEnded {
                                        settings.recordSearch(term)
                                    })
                                }
                            }
                        }
                    }
                }

                if !videos.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        if !channels.isEmpty {
                            Text("Videos")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .textCase(.uppercase)
                        }
                        AdaptiveVideoGrid(videos, minColumnWidth: 260, maxColumnWidth: 350, spacing: 16) { video in
                            LibraryVideoCard(
                                video: video,
                                library: library,
                                channelAvatarURL: subscriptionsByID[video.channelID]?.avatarURL,
                                onPlay: {
                                    settings.recordSearch(term)
                                    onPlay(video)
                                }
                            )
                        }
                    }
                }

                ResultsGridFooter(
                    results: results,
                    emptyMessage: String(localized: "No results for \"\(term)\""),
                    errorMessage: String(localized: "Search failed.")
                ) { token in
                    try await catalog.search(term, token: token)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)
            .padding(.bottom, 24)
        }
    }

    private func compactSearchList(
        term: String,
        hasVideos: Bool,
        hasChannels: Bool,
        filteredItems: [SearchResult]
    ) -> some View {
        List {
            if term.isEmpty {
                if !settings.recentSearches.isEmpty {
                    Section {
                        ForEach(settings.recentSearches, id: \.self) { recent in
                            HStack {
                                Button {
                                    TiTubeHaptics.selection()
                                    settings.recordSearch(recent)
                                    updateQuery(recent)
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: "clock")
                                            .font(.subheadline)
                                            .foregroundStyle(.secondary)
                                        Text(verbatim: recent)
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        Spacer()
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                Button {
                                    TiTubeHaptics.light()
                                    settings.removeSearch(recent)
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.tertiary)
                                        .frame(width: 28, height: 28)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Delete \"\(recent)\"")
                            }
                        }
                    } header: {
                        HStack {
                            Text("Recent searches")
                            Spacer()
                            Button("Clear") {
                                TiTubeHaptics.light()
                                settings.clearRecentSearches()
                            }
                            .font(.caption.weight(.medium))
                            .textCase(nil)
                        }
                    }
                } else {
                    ContentUnavailableView(
                        "Search YouTube",
                        systemImage: "magnifyingglass",
                        description: Text("Enter a video title, channel name, or paste a YouTube link.")
                    )
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }
            } else {
                if looksLikeYouTubeURL, let onOpenDirectLink {
                    Section {
                        directLinkBanner(term: term, action: onOpenDirectLink)
                            .padding(.vertical, 2)
                    }
                }

                if hasVideos && hasChannels {
                    Section {
                        filterPicker
                            .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                            .listRowBackground(Color.clear)
                    }
                }

                if !filteredItems.isEmpty {
                    Section {
                        ForEach(filteredItems, id: \.featureID) { result in
                            switch result {
                            case let .video(video):
                                VideoRow(video: video, library: library) {
                                    settings.recordSearch(term)
                                    onPlay(video)
                                }
                            case let .channel(channel):
                                NavigationLink {
                                    ChannelView(
                                        channel: channel,
                                        catalog: catalog,
                                        library: library,
                                        onPlay: onPlay,
                                        bottomInset: bottomInset
                                    )
                                } label: {
                                    ChannelLabel(
                                        channel: channel,
                                        isSubscribed: library.isSubscribed(channelID: channel.id)
                                    )
                                }
                                .simultaneousGesture(TapGesture().onEnded {
                                    settings.recordSearch(term)
                                })
                            }
                        }
                    }
                }

                ResultsFooter(
                    results: results,
                    emptyMessage: String(localized: "No results for \"\(term)\""),
                    errorMessage: String(localized: "Search failed.")
                ) { token in
                    try await catalog.search(term, token: token)
                }
            }
        }
        .titubeCollectionListStyle()
    }

    private var filterPicker: some View {
        Picker("Filter results", selection: $filter) {
            ForEach(ResultFilter.allCases) { option in
                Text(option.localizedTitle).tag(option)
            }
        }
        .pickerStyle(.segmented)
    }

    private func directLinkBanner(term: String, action: @escaping (String) -> Bool) -> some View {
        Button {
            if action(term) {
                TiTubeHaptics.medium()
                updateQuery("")
            }
        } label: {
            HStack(spacing: 12) {
                SettingsRowIcon(symbol: "link", color: .teal)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Open this YouTube link")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(verbatim: term)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Image(systemName: "play.circle.fill")
                    .font(.title3)
                    .foregroundStyle(Color.accentColor)
            }
        }
        .buttonStyle(.plain)
    }
}
