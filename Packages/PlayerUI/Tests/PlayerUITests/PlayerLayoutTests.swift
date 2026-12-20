import Core
import Foundation
import Testing
@testable import PlayerUI

@Test func endpointsAndIntermediateFrames() {
    let size = CGSize(width: 390, height: 844)
    let full = PlayerFrames(size: size, topInset: 47, bottomInset: 83, progress: 0)
    #expect(full.video == CGRect(x: 0, y: 47, width: 390, height: 219.375))
    #expect(full.tray == CGRect(origin: .zero, size: size))
    #expect(full.trayCornerRadius == 0)
    let mini = PlayerFrames(size: size, topInset: 47, bottomInset: 83, progress: 1)
    let expectedMiniSize = PlayerLayout.miniSize(for: size.width)
    #expect(expectedMiniSize == CGSize(width: 218, height: 123))
    #expect(mini.tray == CGRect(x: 160, y: 628, width: 218, height: 123))
    #expect(mini.video == CGRect(x: 0, y: 0, width: 218, height: 123))
    #expect(mini.miniControls == mini.video)
    #expect(mini.trayCornerRadius == PlayerLayout.miniCornerRadius)
    for p: CGFloat in [0.25, 0.5, 0.75] {
        let f = PlayerFrames(size: size, topInset: 47, bottomInset: 83, progress: p)
        #expect(abs(f.tray.minY - p * mini.tray.minY) < 0.01)
        #expect(abs(f.video.width - (full.video.width * (1 - p) + mini.video.width * p)) < 0.01)
        #expect(f.detailsOpacity == max(0, 1 - 2 * p))
        #expect(f.miniOpacity == max(0, 2 * p - 1))
    }
}

@Test func landscapeVideoUsesTheViewport() {
    let size = CGSize(width: 844, height: 390)
    let f = PlayerFrames(size: size, topInset: 24, bottomInset: 50, progress: 0)
    #expect(f.landscape)
    #expect(f.video == CGRect(origin: .zero, size: size))
    #expect(f.details.height == 0)
    #expect(PlayerLayout.reservedHeight(for: .hidden) == 0)
    #expect(PlayerLayout.reservedHeight(for: .expanded) == 0)
    #expect(PlayerLayout.reservedHeight(for: .minimized) == PlayerLayout.miniReservedHeight)
}

@Test func distanceVelocityAndRubberbandAreDirectional() {
    func release(_ state: PlayerPresentation, _ translation: CGFloat, _ velocity: CGFloat) -> PlayerPresentation {
        PlayerLayout.destination(start: state, translation: translation, travel: 600, velocity: velocity)
    }
    #expect(release(.expanded, 180, 800) == .expanded)
    #expect(release(.expanded, 181, 0) == .minimized)
    #expect(release(.expanded, 10, 801) == .minimized)
    #expect(release(.expanded, 10, -900) == .expanded)
    #expect(release(.minimized, -180, -800) == .minimized)
    #expect(release(.minimized, -181, 0) == .expanded)
    #expect(release(.minimized, -10, -801) == .expanded)
    #expect(release(.minimized, -10, 900) == .minimized)
    #expect(!PlayerLayout.closesMiniFromBottom(startedAtBottom: false, downwardOvershoot: 120, verticalVelocity: 900))
    #expect(!PlayerLayout.closesMiniFromBottom(startedAtBottom: true, downwardOvershoot: 0, verticalVelocity: 900))
    #expect(!PlayerLayout.closesMiniFromBottom(startedAtBottom: true, downwardOvershoot: 60, verticalVelocity: 100))
    #expect(PlayerLayout.closesMiniFromBottom(startedAtBottom: true, downwardOvershoot: 75, verticalVelocity: 100))
    #expect(PlayerLayout.closesMiniFromBottom(startedAtBottom: true, downwardOvershoot: 30, verticalVelocity: 600))
    #expect(!PlayerLayout.closesMiniFromBottom(startedAtBottom: true, downwardOvershoot: 30, verticalVelocity: 600, horizontalVelocity: 1500))
    #expect(PlayerLayout.rubberband(-0.5) < 0 && PlayerLayout.rubberband(-0.5) > -0.08)
    #expect(PlayerLayout.rubberband(1.5) > 1 && PlayerLayout.rubberband(1.5) < 1.08)
}

@Test func miniPlayerSnapsToAllFourCorners() {
    let viewport = CGSize(width: 640, height: 900)
    #expect(PlayerLayout.nearestMiniCorner(forProjectedCenter: CGPoint(x: 100, y: 120), in: viewport, topInset: 24, bottomInset: 80, isWide: true) == .topLeading)
    #expect(PlayerLayout.nearestMiniCorner(forProjectedCenter: CGPoint(x: 540, y: 120), in: viewport, topInset: 24, bottomInset: 80, isWide: true) == .topTrailing)
    #expect(PlayerLayout.nearestMiniCorner(forProjectedCenter: CGPoint(x: 100, y: 780), in: viewport, topInset: 24, bottomInset: 80, isWide: true) == .bottomLeading)
    #expect(PlayerLayout.nearestMiniCorner(forProjectedCenter: CGPoint(x: 540, y: 780), in: viewport, topInset: 24, bottomInset: 80, isWide: true) == .bottomTrailing)

    let topLeft = PlayerFrames(size: viewport, topInset: 24, bottomInset: 80, progress: 1, isRegularWidth: false, useLargeMini: true, miniCorner: .topLeading)
    #expect(topLeft.tray.minX == PlayerLayout.miniWideMargin)
    #expect(topLeft.tray.minY == 24 + PlayerLayout.miniWideMargin)
}

@Test func scrollingWinsBelowTheTopAndWhenMovingUp() {
    func accepts(_ state: PlayerPresentation, _ x: CGFloat, _ y: CGFloat, inList: Bool, atTop: Bool) -> Bool {
        PlayerLayout.acceptsPan(in: state, velocity: CGPoint(x: x, y: y), beginsInDetails: inList, detailsAtTop: atTop)
    }
    #expect(!accepts(.expanded, 0, 100, inList: true, atTop: false))
    #expect(accepts(.expanded, 0, 100, inList: true, atTop: true))
    #expect(!accepts(.expanded, 0, -100, inList: true, atTop: true))
    #expect(!accepts(.expanded, 100, 5, inList: true, atTop: true))
    #expect(accepts(.expanded, 0, 100, inList: false, atTop: false))
    #expect(accepts(.minimized, 0, -100, inList: false, atTop: false))
    #expect(accepts(.minimized, -100, 2, inList: false, atTop: false))
    #expect(accepts(.minimized, 0, 100, inList: false, atTop: false))
}

@Test func horizontalSwipeSeekAdvancesRightRewindsLeftAndClamps() {
    // 600s video → 120s per full width
    let forwardPortrait = PlayerLayout.horizontalSeekTarget(start: 100, duration: 600, translationX: 195, viewportWidth: 390)
    #expect(abs(forwardPortrait - 160) < 0.01)

    let backwardLandscape = PlayerLayout.horizontalSeekTarget(start: 100, duration: 600, translationX: -211, viewportWidth: 844)
    #expect(abs(backwardLandscape - 70) < 0.01)

    // Clamps cleanly at start (0) and end (duration)
    #expect(PlayerLayout.horizontalSeekTarget(start: 10, duration: 600, translationX: -390, viewportWidth: 390) == 0)
    #expect(PlayerLayout.horizontalSeekTarget(start: 590, duration: 600, translationX: 390, viewportWidth: 390) == 600)

    // Short video (60s) uses minimum 30s full-width scale for fine control
    let shortForward = PlayerLayout.horizontalSeekTarget(start: 10, duration: 60, translationX: 195, viewportWidth: 390)
    #expect(abs(shortForward - 25) < 0.01)
}

@MainActor
@Test func horizontalSwipeHidesHUDChromeWhileActive() {
    let hud = PlayerHUDState()
    #expect(hud.showsChrome)

    let preview = PlayerHUDState.GestureSeekPreview(target: 45, delta: 15, duration: 300)
    #expect(preview.origin == 30)
    hud.updateGestureSeek(preview, reduceMotion: true)
    #expect(!hud.showsChrome)

    hud.updateGestureSeek(nil, reduceMotion: true)
    #expect(hud.showsChrome)

    // When controls are already hidden, swiping keeps chrome hidden throughout and after
    hud.controlsVisible = false
    hud.updateGestureSeek(preview, reduceMotion: true)
    #expect(!hud.showsChrome)
    hud.updateGestureSeek(nil, reduceMotion: true)
    #expect(!hud.showsChrome)
}

@Test func regularWidthUsesTheaterTwoColumnAndExplicitFullscreen() {
    let ipadLandscape = CGSize(width: 1194, height: 834)
    let theater = PlayerFrames(size: ipadLandscape, topInset: 24, bottomInset: 0, progress: 0, isRegularWidth: true, isFullscreen: false)
    #expect(theater.expandedMode == .theaterTwoColumn)
    #expect(!theater.isFullscreen)
    #expect(theater.sidebar.width >= 316 && theater.sidebar.width <= 368)
    #expect(theater.video.maxX < theater.sidebar.minX)
    #expect(theater.details.width == theater.video.width)
    #expect(theater.videoCornerRadius == PlayerLayout.theaterVideoCornerRadius)

    let fullscreen = PlayerFrames(size: ipadLandscape, topInset: 24, bottomInset: 0, progress: 0, isRegularWidth: true, isFullscreen: true)
    #expect(fullscreen.expandedMode == .fullscreen)
    #expect(fullscreen.isFullscreen)
    #expect(fullscreen.video == CGRect(origin: .zero, size: ipadLandscape))
    #expect(fullscreen.sidebar == .zero)

    let ipadPortrait = CGSize(width: 768, height: 1024)
    let stacked = PlayerFrames(size: ipadPortrait, topInset: 24, bottomInset: 0, progress: 0, isRegularWidth: true, isFullscreen: false)
    #expect(stacked.expandedMode == .theaterStacked)
    #expect(stacked.sidebar == .zero)
    #expect(stacked.details.height > 300)

    let wideMini = PlayerLayout.miniSize(for: ipadLandscape.width, isWide: true)
    #expect(wideMini.width >= PlayerLayout.miniWideMinWidth && wideMini.width <= PlayerLayout.miniWideMaxWidth)
    #expect(wideMini.width == PlayerLayout.miniWideMaxWidth)

    // iPad Stage Manager / compact-size-class window (~640pt wide) still gets large mini-player
    let stageManagerWindow = CGSize(width: 640, height: 900)
    let stageManagerMini = PlayerFrames(
        size: stageManagerWindow,
        topInset: 24,
        bottomInset: 80,
        progress: 1,
        isRegularWidth: false,
        useLargeMini: true
    )
    #expect(stageManagerMini.tray.width == 360)
    #expect(stageManagerMini.tray.height == 203)

    #expect(PlayerLayout.reservedHeight(for: .minimized, isWide: true) == PlayerLayout.miniWideReservedHeight)
    #expect(PlayerLayout.reservedHeight(for: .minimized, isWide: false) == PlayerLayout.miniReservedHeight)
}

@Test func timestampParserExtractsDeduplicatedMarksFromVideoDescriptions() {
    let description = """
    Chapters:
    00:00 - Introduction
    03:15 iPad Setup
    1:02:05 — macOS Tips
    03:15 Ignored duplicate
    Line without timestamp
    """
    let marks = TimestampParser.extract(from: description)
    #expect(marks.count == 3)
    #expect(marks[0].seconds == 0 && marks[0].title == "Introduction")
    #expect(marks[1].seconds == 195 && marks[1].title == "iPad Setup")
    #expect(marks[2].seconds == 3725 && marks[2].title == "macOS Tips")
}

@Test func tabStripRunsFullWidthAboveTheVideo() {
    let landscape = CGSize(width: 1194, height: 834)
    let portrait = CGSize(width: 744, height: 1133)
    let cases: [(CGSize, Bool, PlayerExpandedMode)] = [
        (landscape, true, .theaterTwoColumn),
        (portrait, true, .theaterStacked),
        (CGSize(width: 507, height: 1133), false, .compactPortrait)
    ]
    for (size, regular, mode) in cases {
        let plain = PlayerFrames(size: size, topInset: 24, bottomInset: 0, progress: 0, isRegularWidth: regular, isFullscreen: regular ? false : nil)
        let tabbed = PlayerFrames(
            size: size, topInset: 24, bottomInset: 0, progress: 0,
            isRegularWidth: regular, isFullscreen: regular ? false : nil, tabStripHeight: 52
        )
        #expect(tabbed.expandedMode == mode)
        #expect(plain.tabStrip == .zero)
        #expect(tabbed.tabStrip.minX == 0 && tabbed.tabStrip.width == size.width)
        #expect(tabbed.tabStrip.height == 52 && tabbed.tabStrip.minY >= 24)
        #expect(tabbed.video.minY >= tabbed.tabStrip.maxY)
        #expect(tabbed.details.minY >= tabbed.video.maxY)
        if mode == .theaterTwoColumn { #expect(tabbed.sidebar.minY >= tabbed.tabStrip.maxY) }
    }
    let fullscreen = PlayerFrames(
        size: landscape, topInset: 24, bottomInset: 0, progress: 0,
        isRegularWidth: true, isFullscreen: true, tabStripHeight: 52
    )
    #expect(fullscreen.tabStrip == .zero)
    #expect(fullscreen.video == CGRect(origin: .zero, size: landscape))
}
