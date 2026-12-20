import Core
import CoreGraphics
import Foundation

enum PlayerExpandedMode: Equatable, Sendable {
    case compactPortrait
    case fullscreen
    case theaterTwoColumn
    case theaterStacked
}

/// Distances are in points of the viewport that hosts the overlay.
enum PlayerLayout {
    static let miniMaxWidth: CGFloat = 224
    static let miniMinWidth: CGFloat = 160
    static let miniWidthFraction: CGFloat = 0.56
    static let miniWideMaxWidth: CGFloat = 520
    static let miniWideMinWidth: CGFloat = 360
    static let miniWideWidthFraction: CGFloat = 0.54
    static let miniWideMaxViewportFraction: CGFloat = 0.62
    static let miniHorizontalMargin: CGFloat = 12
    static let miniWideMargin: CGFloat = 20
    static let miniFloatingGap: CGFloat = 10
    static let miniCornerRadius: CGFloat = 16
    static let theaterVideoCornerRadius: CGFloat = 14
    static let miniReservedHeight: CGFloat = 142
    static let miniWideReservedHeight: CGFloat = 290
    static let theaterTwoColumnThreshold: CGFloat = 840

    static func miniSize(for viewportWidth: CGFloat, isWide: Bool = false) -> CGSize {
        let margin = isWide ? miniWideMargin : miniHorizontalMargin
        let edgeLimit = max(0, viewportWidth - margin * 2)
        let targetWidth: CGFloat
        let maxAllowed: CGFloat
        if isWide {
            targetWidth = min(miniWideMaxWidth, max(miniWideMinWidth, round(viewportWidth * miniWideWidthFraction)))
            maxAllowed = min(edgeLimit, round(viewportWidth * miniWideMaxViewportFraction))
        } else {
            targetWidth = min(miniMaxWidth, max(miniMinWidth, round(viewportWidth * miniWidthFraction)))
            maxAllowed = edgeLimit
        }
        let width = min(targetWidth, maxAllowed)
        let height = round(width * 9 / 16)
        return CGSize(width: width, height: height)
    }

    static func miniBounds(
        in size: CGSize,
        topInset: CGFloat,
        bottomInset: CGFloat,
        isWide: Bool = false
    ) -> (size: CGSize, minX: CGFloat, maxX: CGFloat, minY: CGFloat, maxY: CGFloat) {
        let miniSize = miniSize(for: size.width, isWide: isWide)
        let horizontalMargin = isWide ? miniWideMargin : miniHorizontalMargin
        let minX = horizontalMargin
        let maxX = max(minX, size.width - horizontalMargin - miniSize.width)
        let topGap = isWide ? miniWideMargin : miniFloatingGap
        let minY = max(topInset + topGap, horizontalMargin)
        let bottomGap = bottomInset > 0 ? miniFloatingGap : (isWide ? miniWideMargin : 0)
        let maxY = max(minY, size.height - max(0, bottomInset) - bottomGap - miniSize.height)
        return (miniSize, minX, maxX, minY, maxY)
    }

    static func miniRect(
        in size: CGSize,
        topInset: CGFloat,
        bottomInset: CGFloat,
        isWide: Bool = false,
        corner: MiniPlayerCorner = .bottomTrailing
    ) -> CGRect {
        let bounds = miniBounds(in: size, topInset: topInset, bottomInset: bottomInset, isWide: isWide)
        let x = corner.isLeading ? bounds.minX : bounds.maxX
        let y = corner.isBottom ? bounds.maxY : bounds.minY
        return CGRect(origin: CGPoint(x: x, y: y), size: bounds.size)
    }

    static func nearestMiniCorner(
        forProjectedCenter center: CGPoint,
        in size: CGSize,
        topInset: CGFloat,
        bottomInset: CGFloat,
        isWide: Bool = false
    ) -> MiniPlayerCorner {
        let bounds = miniBounds(in: size, topInset: topInset, bottomInset: bottomInset, isWide: isWide)
        let midX = (bounds.minX + bounds.maxX + bounds.size.width) / 2
        let midY = (bounds.minY + bounds.maxY + bounds.size.height) / 2
        let isLeading = center.x < midX
        let isBottom = center.y >= midY
        switch (isLeading, isBottom) {
        case (true, false): return .topLeading
        case (false, false): return .topTrailing
        case (true, true): return .bottomLeading
        case (false, true): return .bottomTrailing
        }
    }

    static func rubberbandDistance(_ overshoot: CGFloat, limit: CGFloat = 48) -> CGFloat {
        guard overshoot > 0 else { return 0 }
        return (overshoot * limit * 0.55) / (limit + 0.55 * overshoot)
    }

    static func reservedHeight(for presentation: PlayerPresentation, isWide: Bool = false) -> CGFloat {
        presentation == .minimized ? (isWide ? miniWideReservedHeight : miniReservedHeight) : 0
    }

    static func clamp(_ progress: CGFloat) -> CGFloat {
        min(1, max(0, progress))
    }

    /// Apple's progressive rubber-banding resistance past boundary 0 or 1.
    static func rubberband(_ rawProgress: CGFloat, limit: CGFloat = 0.08) -> CGFloat {
        if rawProgress < 0 {
            let overshoot = -rawProgress
            return -((overshoot * limit * 0.55) / (limit + 0.55 * overshoot))
        }
        if rawProgress > 1 {
            let overshoot = rawProgress - 1
            return 1 + ((overshoot * limit * 0.55) / (limit + 0.55 * overshoot))
        }
        return rawProgress
    }

    /// Exponential deceleration momentum projection (Apple WWDC Designing Fluid Interfaces).
    static func project(velocity: CGFloat, decelerationRate: CGFloat = 0.996) -> CGFloat {
        (velocity / 1000) * decelerationRate / (1 - decelerationRate)
    }

    static func destination(start: PlayerPresentation, translation: CGFloat,
                            travel: CGFloat, velocity: CGFloat) -> PlayerPresentation {
        let direction: CGFloat = start == .minimized ? -1 : 1
        let shouldSwitch = direction * translation > 0.3 * travel || direction * velocity > 800
        return shouldSwitch ? (start == .minimized ? .expanded : .minimized) : start
    }

    static func acceptsPan(in presentation: PlayerPresentation, velocity: CGPoint,
                           beginsInDetails: Bool, detailsAtTop: Bool) -> Bool {
        switch presentation {
        case .hidden:
            return false
        case .expanded:
            return velocity.y > abs(velocity.x) && (!beginsInDetails || detailsAtTop)
        case .minimized:
            return true
        }
    }

    static func closesMiniFromBottom(
        startedAtBottom: Bool,
        downwardOvershoot: CGFloat,
        verticalVelocity: CGFloat = 0,
        horizontalVelocity: CGFloat = 0
    ) -> Bool {
        guard startedAtBottom, downwardOvershoot > 0 else { return false }
        guard abs(verticalVelocity) >= abs(horizontalVelocity) * 0.5 || downwardOvershoot > 72 else {
            return false
        }
        return downwardOvershoot > 68 || (downwardOvershoot > 24 && verticalVelocity > 500)
    }

    /// Computes target playback time for a horizontal swipe across the video (left→right advances, right→left rewinds).
    static func horizontalSeekTarget(
        start: TimeInterval,
        duration: TimeInterval,
        translationX: CGFloat,
        viewportWidth: CGFloat
    ) -> TimeInterval {
        guard start.isFinite, duration.isFinite, duration > 0, viewportWidth > 0 else {
            return max(0, start.isFinite ? start : 0)
        }
        let secondsPerFullWidth = min(max(duration * 0.25, 30), 120)
        let delta = TimeInterval(translationX / viewportWidth) * secondsPerFullWidth
        return min(duration, max(0, start + delta))
    }
}

struct PlayerFrames {
    let tray: CGRect
    let video: CGRect
    let details: CGRect
    let sidebar: CGRect
    /// The band above the video holding the tab strip, full width; empty when there is none.
    let tabStrip: CGRect
    let miniControls: CGRect
    let detailsOpacity: CGFloat
    let miniOpacity: CGFloat
    let backdropOpacity: CGFloat
    let trayCornerRadius: CGFloat
    let videoCornerRadius: CGFloat
    let travel: CGFloat
    let landscape: Bool
    let isFullscreen: Bool
    let expandedMode: PlayerExpandedMode

    init(
        size: CGSize,
        topInset: CGFloat,
        bottomInset: CGFloat,
        progress: CGFloat,
        isRegularWidth: Bool = false,
        useLargeMini: Bool? = nil,
        miniCorner: MiniPlayerCorner = .bottomTrailing,
        isFullscreen explicitFullscreen: Bool? = nil,
        tabStripHeight: CGFloat = 0
    ) {
        let clamped = PlayerLayout.clamp(progress)
        let overshoot = progress - clamped
        let width = size.width
        let height = size.height
        let largeMini = useLargeMini ?? isRegularWidth
        let miniBounds = PlayerLayout.miniBounds(
            in: size,
            topInset: topInset,
            bottomInset: bottomInset,
            isWide: largeMini
        )
        let miniSize = miniBounds.size
        let miniX = miniCorner.isLeading ? miniBounds.minX : miniBounds.maxX
        let miniY = miniCorner.isBottom ? miniBounds.maxY : miniBounds.minY

        landscape = width > height
        if isRegularWidth {
            let full = explicitFullscreen ?? false
            isFullscreen = full
            if full {
                expandedMode = .fullscreen
            } else if width >= PlayerLayout.theaterTwoColumnThreshold {
                expandedMode = .theaterTwoColumn
            } else {
                expandedMode = .theaterStacked
            }
        } else {
            let full = explicitFullscreen ?? landscape
            isFullscreen = full
            expandedMode = full ? .fullscreen : .compactPortrait
        }

        travel = max(0, miniBounds.maxY)

        let trayX = clamped * miniX
        let trayY = clamped * miniY + overshoot * 90
        let trayWidth = width + clamped * (miniSize.width - width)
        let trayHeight = height + clamped * (miniSize.height - height)
        tray = CGRect(x: trayX, y: trayY, width: trayWidth, height: trayHeight)

        let expandedVideoRect: CGRect
        let expandedVideoCornerRadius: CGFloat
        let expandedDetailsRect: CGRect
        let expandedSidebarRect: CGRect
        // The tab strip takes a full-width band between the top inset and the video, in every mode but fullscreen.
        let stripHeight = max(0, tabStripHeight)
        let stripGap: CGFloat = stripHeight > 0 ? 6 : 0
        var stripRect = CGRect.zero

        switch expandedMode {
        case .fullscreen:
            expandedVideoRect = CGRect(x: 0, y: 0, width: width, height: height)
            expandedVideoCornerRadius = 0
            expandedDetailsRect = CGRect(x: 0, y: height, width: width, height: 0)
            expandedSidebarRect = .zero

        case .compactPortrait:
            if stripHeight > 0 { stripRect = CGRect(x: 0, y: topInset, width: width, height: stripHeight) }
            let videoTop = topInset + stripHeight + stripGap
            let videoH = min(width * 9 / 16, max(0, height - videoTop))
            expandedVideoRect = CGRect(x: 0, y: videoTop, width: width, height: videoH)
            expandedVideoCornerRadius = 0
            expandedDetailsRect = CGRect(x: 0, y: expandedVideoRect.maxY, width: width, height: max(0, height - expandedVideoRect.maxY))
            expandedSidebarRect = .zero

        case .theaterStacked:
            let insetX: CGFloat = 20
            let videoW = max(0, width - insetX * 2)
            if stripHeight > 0 { stripRect = CGRect(x: 0, y: topInset + 8, width: width, height: stripHeight) }
            let videoTop = stripHeight > 0 ? stripRect.maxY + stripGap : topInset + 12
            let videoH = min(videoW * 9 / 16, max(200, (height - videoTop - 12) * 0.56))
            expandedVideoRect = CGRect(x: insetX, y: videoTop, width: videoW, height: videoH)
            expandedVideoCornerRadius = PlayerLayout.theaterVideoCornerRadius
            expandedDetailsRect = CGRect(
                x: 0,
                y: expandedVideoRect.maxY + 4,
                width: width,
                height: max(0, height - expandedVideoRect.maxY - 4)
            )
            expandedSidebarRect = .zero

        case .theaterTwoColumn:
            let margin: CGFloat = 20
            let gap: CGFloat = 20
            let sidebarW = min(368, max(316, round(width * 0.30)))
            let leftW = max(320, width - margin * 2 - gap - sidebarW)
            if stripHeight > 0 { stripRect = CGRect(x: 0, y: topInset + 8, width: width, height: stripHeight) }
            let contentTop = stripHeight > 0 ? stripRect.maxY + stripGap : topInset + 14
            let maxVideoH = max(240, (height - contentTop - 18) * 0.68)
            let videoH = min(round(leftW * 9 / 16), maxVideoH)
            expandedVideoRect = CGRect(x: margin, y: contentTop, width: leftW, height: videoH)
            expandedVideoCornerRadius = PlayerLayout.theaterVideoCornerRadius
            expandedDetailsRect = CGRect(
                x: margin,
                y: expandedVideoRect.maxY + 4,
                width: leftW,
                height: max(0, height - expandedVideoRect.maxY - 4)
            )
            expandedSidebarRect = CGRect(
                x: margin + leftW + gap,
                y: contentTop,
                width: sidebarW,
                height: max(0, height - contentTop)
            )
        }

        let miniVideoRect = CGRect(origin: .zero, size: miniSize)
        video = CGRect(
            x: expandedVideoRect.minX + clamped * (miniVideoRect.minX - expandedVideoRect.minX),
            y: expandedVideoRect.minY + clamped * (miniVideoRect.minY - expandedVideoRect.minY),
            width: expandedVideoRect.width + clamped * (miniVideoRect.width - expandedVideoRect.width),
            height: expandedVideoRect.height + clamped * (miniVideoRect.height - expandedVideoRect.height)
        )

        if expandedMode == .compactPortrait || expandedMode == .fullscreen {
            details = CGRect(x: 0, y: video.maxY, width: trayWidth, height: max(0, trayHeight - video.maxY))
        } else {
            details = expandedDetailsRect
        }
        sidebar = expandedSidebarRect
        tabStrip = stripRect
        miniControls = video

        detailsOpacity = max(0, 1 - 2 * clamped)
        miniOpacity = max(0, 2 * clamped - 1)
        backdropOpacity = max(0, (1 - clamped) * 0.45)
        trayCornerRadius = clamped * PlayerLayout.miniCornerRadius
        videoCornerRadius = expandedVideoCornerRadius + clamped * (PlayerLayout.miniCornerRadius - expandedVideoCornerRadius)
    }
}
