import CoreGraphics
import Testing
@testable import Features

struct WatchLaterLayoutTests {
    @Test func staysSingleColumnWhileVideosFitWithoutScrolling() {
        let iPhoneViewport = CGSize(width: 393, height: 614)
        for count in 0...4 {
            let layout = WatchLaterLayout.resolve(
                videoCount: count,
                viewportSize: iPhoneViewport,
                bottomInset: 0,
                isDesktop: false
            )
            #expect(layout.columns == 1)
        }

        let iPadViewport = CGSize(width: 820, height: 960)
        for count in 1...8 {
            let layout = WatchLaterLayout.resolve(
                videoCount: count,
                viewportSize: iPadViewport,
                bottomInset: 0,
                isDesktop: false
            )
            #expect(layout.columns == 1)
        }

        let macViewport = CGSize(width: 960, height: 700)
        for count in 1...6 {
            let layout = WatchLaterLayout.resolve(
                videoCount: count,
                viewportSize: macViewport,
                bottomInset: 0,
                isDesktop: true
            )
            #expect(layout.columns == 1)
        }
    }

    @Test func switchesToTwoColumnsOnCompactWidthAsSoonAsScrollingIsNeeded() {
        let iPhoneViewport = CGSize(width: 393, height: 614)
        let fits = WatchLaterLayout.resolve(
            videoCount: 4,
            viewportSize: iPhoneViewport,
            bottomInset: 0,
            isDesktop: false
        )
        let overflows = WatchLaterLayout.resolve(
            videoCount: 5,
            viewportSize: iPhoneViewport,
            bottomInset: 0,
            isDesktop: false
        )

        #expect(fits.columns == 1)
        #expect(overflows.columns == 2)
        #expect(overflows.usesCompactCards)
    }

    @Test func switchesToThreeColumnsOnWideScreensAndNeverExceedsThree() {
        let iPadLandscape = CGSize(width: 1180, height: 650)
        let fits = WatchLaterLayout.resolve(
            videoCount: 5,
            viewportSize: iPadLandscape,
            bottomInset: 0,
            isDesktop: false
        )
        let overflows = WatchLaterLayout.resolve(
            videoCount: 6,
            viewportSize: iPadLandscape,
            bottomInset: 0,
            isDesktop: false
        )
        #expect(fits.columns == 1)
        #expect(overflows.columns == 3)
        #expect(!overflows.usesCompactCards)

        let ultraWideMac = CGSize(width: 1800, height: 700)
        let wideOverflow = WatchLaterLayout.resolve(
            videoCount: 20,
            viewportSize: ultraWideMac,
            bottomInset: 0,
            isDesktop: true
        )
        #expect(wideOverflow.columns == 3)
        #expect(wideOverflow.maxGridWidth == 1160)
    }

    @Test func usesTwoColumnsOnMediumWideWindowsAndClampsToVideoCount() {
        let narrowMacDetail = CGSize(width: 600, height: 500)
        let layout = WatchLaterLayout.resolve(
            videoCount: 8,
            viewportSize: narrowMacDetail,
            bottomInset: 0,
            isDesktop: true
        )
        #expect(layout.columns == 2)
        #expect(!layout.usesCompactCards)

        let shortWideViewport = CGSize(width: 900, height: 220)
        let twoVideos = WatchLaterLayout.resolve(
            videoCount: 2,
            viewportSize: shortWideViewport,
            bottomInset: 0,
            isDesktop: true
        )
        #expect(twoVideos.columns == 2)

        let singleVideo = WatchLaterLayout.resolve(
            videoCount: 1,
            viewportSize: shortWideViewport,
            bottomInset: 0,
            isDesktop: true
        )
        #expect(singleVideo.columns == 1)
    }

    @Test func accountsForBottomInsetAndAccessibilityTypeSizes() {
        let iPhoneViewport = CGSize(width: 393, height: 614)
        let withoutMiniPlayer = WatchLaterLayout.resolve(
            videoCount: 4,
            viewportSize: iPhoneViewport,
            bottomInset: 0,
            isDesktop: false
        )
        let withMiniPlayer = WatchLaterLayout.resolve(
            videoCount: 4,
            viewportSize: iPhoneViewport,
            bottomInset: 110,
            isDesktop: false
        )
        #expect(withoutMiniPlayer.columns == 1)
        #expect(withMiniPlayer.columns == 2)

        let accessibilityWide = WatchLaterLayout.resolve(
            videoCount: 6,
            viewportSize: CGSize(width: 820, height: 900),
            bottomInset: 0,
            isDesktop: false,
            scaledTextHeight: 140,
            isAccessibilitySize: true
        )
        #expect(accessibilityWide.columns == 2)
    }

    @Test func swipeLeftThresholdsDistinguishCloseRevealAndFullSwipeRemove() {
        let compactWidth: CGFloat = 180
        #expect(WatchLaterSwipeAction.resolveEnd(offset: -15, predictedOffset: -20, cardWidth: compactWidth) == .close)
        #expect(WatchLaterSwipeAction.resolveEnd(offset: -50, predictedOffset: -55, cardWidth: compactWidth) == .reveal)
        #expect(WatchLaterSwipeAction.resolveEnd(offset: -105, predictedOffset: -115, cardWidth: compactWidth) == .remove)
        #expect(WatchLaterSwipeAction.resolveEnd(offset: -60, predictedOffset: -140, cardWidth: compactWidth) == .remove)

        let wideWidth: CGFloat = 320
        #expect(WatchLaterSwipeAction.resolveEnd(offset: -25, predictedOffset: -30, cardWidth: wideWidth) == .close)
        #expect(WatchLaterSwipeAction.resolveEnd(offset: -60, predictedOffset: -70, cardWidth: wideWidth) == .reveal)
        #expect(WatchLaterSwipeAction.resolveEnd(offset: -165, predictedOffset: -175, cardWidth: wideWidth) == .remove)
    }
}
