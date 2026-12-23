#if os(iOS)
import CarPlay
import Core
import DesignSystem
import Features
import UIKit

/// The car's screen. It shares its services, and so the one player, with the phone's window, and works when the car
/// starts the app without the phone ever showing it.
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {
    private var interface: CarPlayInterface?

    func templateApplicationScene(
        _ templateApplicationScene: CPTemplateApplicationScene,
        didConnect interfaceController: CPInterfaceController
    ) {
        switch AppServices.shared {
        case .success(let services):
            interface = CarPlayInterface(services: services, controller: interfaceController)
        case .failure:
            let message = CPListTemplate(title: "TiTube", sections: [])
            message.emptyViewTitleVariants = [String(localized: "Storage Unavailable")]
            message.emptyViewSubtitleVariants = [String(localized: "Restart TiTube to try opening your library again.")]
            interfaceController.setRootTemplate(message, animated: false, completion: nil)
        }
    }

    func templateApplicationScene(
        _ templateApplicationScene: CPTemplateApplicationScene,
        didDisconnectInterfaceController interfaceController: CPInterfaceController
    ) {
        interface?.close()
        interface = nil
    }
}

/// Draws the pages of `CarMusicMenu` with the car's templates and keeps the ones on the stack up to date.
@MainActor
private final class CarPlayInterface: NSObject {
    /// An audio app may stack this many templates, the root included.
    private static let maximumDepth = 5

    private let controller: CPInterfaceController
    private let player: any PlayerControlling
    private let library: any MusicLibraryStore
    private let menu: CarMusicMenu
    private var tabs: [CarPlayList] = []
    private var pushed: [CarPlayList] = []
    private var nowPlaying: CPNowPlayingTemplate { .shared }
    private var shownButtons: NowPlayingButtons?

    private struct NowPlayingButtons: Equatable {
        var isMusic: Bool
        var isLiked: Bool
    }

    init(services: AppServices, controller: CPInterfaceController) {
        self.controller = controller
        player = services.player
        library = services.musicLibrary
        menu = CarMusicMenu(
            player: services.player,
            library: services.musicLibrary,
            offline: services.offlineDownloads,
            catalog: services.musicCatalog
        )
        super.init()
        controller.delegate = self
        tabs = menu.tabs.prefix(CPTabBarTemplate.maximumTabCount).map(makeList)
        let root = CPTabBarTemplate(templates: tabs.map(\.template))
        root.delegate = self
        controller.setRootTemplate(root, animated: false, completion: nil)

        nowPlaying.add(self)
        nowPlaying.upNextTitle = String(localized: "Up Next")
        updateNowPlaying()
    }

    func close() {
        (tabs + pushed).forEach { $0.close() }
        tabs = []
        pushed = []
        nowPlaying.remove(self)
        controller.delegate = nil
    }

    // MARK: Navigation

    private func makeList(_ page: CarMusicPage) -> CarPlayList {
        CarPlayList(page: page, menu: menu, scale: controller.carTraitCollection.displayScale) { [weak self] action in
            guard let self else { return }
            switch await menu.select(action, on: page) {
            case .open(let destination): show(destination)
            case .showPlayer: showNowPlaying()
            case .stay: break
            }
        }
    }

    private func show(_ page: CarMusicPage) {
        let list = makeList(page)
        pushed.append(list)
        push(list.template)
    }

    private func showNowPlaying() {
        guard controller.topTemplate !== nowPlaying else { return }
        if controller.templates.contains(where: { $0 === nowPlaying }) {
            controller.pop(to: nowPlaying, animated: true, completion: nil)
        } else {
            push(nowPlaying)
        }
    }

    private func push(_ template: CPTemplate) {
        guard controller.templates.count >= Self.maximumDepth else {
            controller.pushTemplate(template, animated: true, completion: nil)
            return
        }
        controller.popToRootTemplate(animated: false) { [weak self] _, _ in
            self?.controller.pushTemplate(template, animated: true, completion: nil)
        }
    }

    // MARK: Now Playing

    private func updateNowPlaying() {
        let state = withObservationTracking {
            let track = player.mode == .music ? player.currentTrack : nil
            return NowPlayingButtons(
                isMusic: track != nil,
                isLiked: track.map { library.isTrackLiked(videoID: $0.id) } ?? false
            )
        } onChange: { [weak self] in
            Task { @MainActor in self?.updateNowPlaying() }
        }
        guard state != shownButtons else { return }
        shownButtons = state
        nowPlaying.isUpNextButtonEnabled = state.isMusic
        nowPlaying.updateNowPlayingButtons(state.isMusic ? buttons(isLiked: state.isLiked) : [])
    }

    private func buttons(isLiked: Bool) -> [CPNowPlayingButton] {
        let shuffle = CPNowPlayingShuffleButton { [weak self] _ in self?.player.toggleShuffle() }
        let repetition = CPNowPlayingRepeatButton { [weak self] _ in self?.player.cycleRepeatMode() }
        guard let heart = UIImage(systemName: isLiked ? "heart.fill" : "heart") else { return [shuffle, repetition] }
        heart.accessibilityLabel = isLiked ? String(localized: "Unlike") : String(localized: "Like")
        let like = CPNowPlayingImageButton(image: heart) { [weak self] _ in
            guard let self, let track = player.currentTrack else { return }
            library.toggleLike(track)
        }
        return [shuffle, like, repetition]
    }
}

extension CarPlayInterface: CPTabBarTemplateDelegate {
    func tabBarTemplate(_ tabBarTemplate: CPTabBarTemplate, didSelect selectedTemplate: CPTemplate) {
        tabs.first { $0.template === selectedTemplate }?.load()
    }
}

extension CarPlayInterface: @preconcurrency CPNowPlayingTemplateObserver {
    func nowPlayingTemplateUpNextButtonTapped(_ nowPlayingTemplate: CPNowPlayingTemplate) {
        show(.queue)
    }
}

extension CarPlayInterface: CPInterfaceControllerDelegate {
    func templateDidDisappear(_ aTemplate: CPTemplate, animated: Bool) {
        // Covered pages stay on the stack; the ones the driver left for good stop following the player.
        let stack = controller.templates
        pushed.removeAll { list in
            guard list.template === aTemplate, !stack.contains(where: { $0 === aTemplate }) else { return false }
            list.close()
            return true
        }
    }
}

/// One list on the car's screen, redrawn when its page changes.
@MainActor
private final class CarPlayList {
    let template: CPListTemplate
    private let page: CarMusicPage
    private let menu: CarMusicMenu
    private let scale: CGFloat
    private let onSelect: (CarMusicAction) async -> Void
    private var shown: CarMusicScreen?
    private var items: [CPListItem] = []
    private var artworkTask: Task<Void, Never>?
    private var isClosed = false

    init(page: CarMusicPage, menu: CarMusicMenu, scale: CGFloat, onSelect: @escaping (CarMusicAction) async -> Void) {
        self.page = page
        self.menu = menu
        self.scale = max(1, scale)
        self.onSelect = onSelect
        template = CPListTemplate(title: menu.screen(for: page, limits: Self.limits).title, sections: [])
        template.tabTitle = template.title
        template.tabImage = UIImage(systemName: Self.tabSymbol(page))
        refresh()
        load()
    }

    private static var limits: CarMusicMenu.Limits {
        .init(rows: Int(CPListTemplate.maximumItemCount), sections: Int(CPListTemplate.maximumSectionCount))
    }

    private static func tabSymbol(_ page: CarMusicPage) -> String {
        switch page {
        case .offline: "arrow.down.circle.fill"
        case .discover: "sparkles"
        default: "music.note.list"
        }
    }

    func load() {
        Task { [menu, page] in await menu.load(page) }
    }

    func close() {
        isClosed = true
        artworkTask?.cancel()
    }

    private func refresh() {
        guard !isClosed else { return }
        let screen = withObservationTracking {
            menu.screen(for: page, limits: Self.limits)
        } onChange: { [weak self] in
            Task { @MainActor in self?.refresh() }
        }
        guard screen != shown else { return }
        defer { shown = screen }
        // Moving to another track only moves the playing mark: replacing the rows would lose the driver's place.
        if let shown, Self.withoutPlayingMark(shown) == Self.withoutPlayingMark(screen) {
            for (item, row) in zip(items, screen.sections.flatMap(\.rows)) where item.isPlaying != row.isCurrent {
                item.isPlaying = row.isCurrent
            }
            return
        }
        draw(screen)
    }

    private static func withoutPlayingMark(_ screen: CarMusicScreen) -> CarMusicScreen {
        var screen = screen
        for section in screen.sections.indices {
            for row in screen.sections[section].rows.indices { screen.sections[section].rows[row].isCurrent = false }
        }
        return screen
    }

    private func draw(_ screen: CarMusicScreen) {
        template.emptyViewTitleVariants = [screen.isLoading ? String(localized: "Loading…") : screen.emptyTitle]
        template.emptyViewSubtitleVariants = screen.isLoading || screen.emptyMessage.isEmpty ? [] : [screen.emptyMessage]
        if #available(iOS 18.4, *) { template.showsSpinnerWhileEmpty = screen.isLoading }

        items = []
        var artwork: [(CPListItem, URL)] = []
        let sections = screen.sections.map { section in
            let rows = section.rows.map { row in
                let item = makeItem(row)
                if let url = row.artworkURL {
                    if let image = ArtworkCache.shared.cachedImage(for: url) {
                        item.setImage(CarArtwork.square(image, scale: scale))
                    } else {
                        artwork.append((item, url))
                    }
                }
                return item
            }
            items += rows
            return CPListSection(items: rows, header: section.title, sectionIndexTitle: nil)
        }
        template.updateSections(sections)
        loadArtwork(artwork)
    }

    private func makeItem(_ row: CarMusicRow) -> CPListItem {
        let item = CPListItem(
            text: row.title,
            detailText: row.detail,
            image: CarArtwork.symbol(row.symbol, scale: scale),
            accessoryImage: nil,
            accessoryType: row.opensPage ? .disclosureIndicator : .none
        )
        item.isPlaying = row.isCurrent
        item.isExplicitContent = row.isExplicit
        item.handler = { [weak self] _, completion in
            // The car shows the row as busy until the completion runs.
            Task { @MainActor in
                await self?.onSelect(row.action)
                completion()
            }
        }
        return item
    }

    /// Fills in the artwork from the top of the list, one image at a time to leave the connection to the music.
    private func loadArtwork(_ missing: [(CPListItem, URL)]) {
        artworkTask?.cancel()
        guard !missing.isEmpty else { return }
        artworkTask = Task { [scale] in
            for (item, url) in missing {
                guard !Task.isCancelled else { return }
                guard let image = await ArtworkCache.shared.image(for: url), !Task.isCancelled else { continue }
                item.setImage(CarArtwork.square(image, scale: scale))
            }
        }
    }
}

/// Row pictures at the size and density of the car's screen, not the phone's.
@MainActor
private enum CarArtwork {
    private static func render(scale: CGFloat, _ draw: (CGRect) -> Void) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        let bounds = CGRect(origin: .zero, size: CPListItem.maximumImageSize)
        return UIGraphicsImageRenderer(bounds: bounds, format: format).image { _ in draw(bounds) }
    }

    /// Crops to a square: video thumbnails are wide, and their middle is what matters.
    static func square(_ image: UIImage, scale: CGFloat) -> UIImage {
        guard image.size.width > 0, image.size.height > 0 else { return image }
        return render(scale: scale) { bounds in
            let ratio = max(bounds.width / image.size.width, bounds.height / image.size.height)
            let size = CGSize(width: image.size.width * ratio, height: image.size.height * ratio)
            image.draw(in: CGRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2,
                                  width: size.width, height: size.height))
        }
    }

    /// A symbol on a tinted tile, readable in the car's light and dark appearances.
    static func symbol(_ name: String, scale: CGFloat) -> UIImage {
        render(scale: scale) { bounds in
            (UIColor(named: "AccentColor") ?? .systemRed).setFill()
            UIRectFill(bounds)
            let configuration = UIImage.SymbolConfiguration(pointSize: bounds.height * 0.42, weight: .semibold)
            guard let symbol = UIImage(systemName: name, withConfiguration: configuration)?
                .withTintColor(.white, renderingMode: .alwaysOriginal) else { return }
            symbol.draw(at: CGPoint(x: bounds.midX - symbol.size.width / 2, y: bounds.midY - symbol.size.height / 2))
        }
    }
}
#endif
