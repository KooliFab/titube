import Core
import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

@MainActor public protocol TVReceiverPresenting: AnyObject, Sendable {
    func callAsFunction(_ videos: [VideoSummary], _ fromPlayer: Bool)
}

/// Opens videos in player tabs from any list or menu.
@MainActor public protocol VideoTabOpening: AnyObject, Sendable {
    /// Opens `video` in a tab: selected and playing, or added last without interrupting playback.
    func callAsFunction(_ video: VideoSummary, inBackground: Bool)
}

public extension EnvironmentValues {
    @Entry var pureBlackDarkMode: Bool = false
    @Entry var presentTVReceiver: (any TVReceiverPresenting)? = nil
    @Entry var remoteTVCaster: (any RemoteTVCasting)? = nil
    @Entry var openVideoTab: (any VideoTabOpening)? = nil
    @Entry var videoCache: (any VideoCacheManaging)? = nil
}

public enum TiTubeRadius {
    public static let card: CGFloat = 16
    public static let thumbnail: CGFloat = 14
    public static let compactThumbnail: CGFloat = 10
    public static let miniThumbnail: CGFloat = 10
    public static let miniPlayer: CGFloat = 18
    public static let control: CGFloat = 12
    public static let badge: CGFloat = 6
    public static let settingsIcon: CGFloat = 7
}

public enum TiTubeColors {
    public static func canvas(colorScheme: ColorScheme, pureBlack: Bool) -> Color {
        switch colorScheme {
        case .light:
            #if os(iOS)
            Color(uiColor: .systemGroupedBackground)
            #else
            Color(red: 0.949, green: 0.949, blue: 0.969)
            #endif
        case .dark:
            pureBlack ? Color.black : Color(red: 0.059, green: 0.067, blue: 0.078)
        @unknown default:
            Color.black
        }
    }

    public static func surface(colorScheme: ColorScheme, pureBlack: Bool) -> Color {
        switch colorScheme {
        case .light:
            #if os(iOS)
            Color(uiColor: .secondarySystemGroupedBackground)
            #else
            Color.white
            #endif
        case .dark:
            pureBlack ? Color(red: 0.086, green: 0.086, blue: 0.094) : Color(red: 0.106, green: 0.118, blue: 0.133)
        @unknown default:
            Color(red: 0.106, green: 0.118, blue: 0.133)
        }
    }

    public static func secondarySurface(colorScheme: ColorScheme, pureBlack: Bool) -> Color {
        switch colorScheme {
        case .light:
            #if os(iOS)
            Color(uiColor: .tertiarySystemFill)
            #else
            Color.black.opacity(0.06)
            #endif
        case .dark:
            pureBlack ? Color(red: 0.145, green: 0.145, blue: 0.157) : Color(red: 0.153, green: 0.169, blue: 0.192)
        @unknown default:
            Color.white.opacity(0.12)
        }
    }

    public static func hairline(colorScheme: ColorScheme) -> Color {
        colorScheme == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.06)
    }

    public static func accent(colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? Color(red: 0.35, green: 0.88, blue: 0.76)
            : Color(red: 0.04, green: 0.45, blue: 0.40)
    }

    public static func accentTint(colorScheme: ColorScheme) -> Color {
        accent(colorScheme: colorScheme).opacity(colorScheme == .dark ? 0.18 : 0.12)
    }

    #if os(iOS)
    public static func uiCanvas(traits: UITraitCollection, pureBlack: Bool) -> UIColor {
        if traits.userInterfaceStyle == .dark {
            return pureBlack ? .black : UIColor(red: 0.059, green: 0.067, blue: 0.078, alpha: 1)
        }
        return .systemGroupedBackground
    }

    public static func uiSurface(traits: UITraitCollection, pureBlack: Bool) -> UIColor {
        if traits.userInterfaceStyle == .dark {
            return pureBlack
                ? UIColor(red: 0.086, green: 0.086, blue: 0.094, alpha: 1)
                : UIColor(red: 0.106, green: 0.118, blue: 0.133, alpha: 1)
        }
        return .secondarySystemGroupedBackground
    }
    #elseif os(macOS)
    public static func nsCanvas(isDark: Bool, pureBlack: Bool) -> NSColor {
        if isDark {
            return pureBlack ? .black : NSColor(red: 0.059, green: 0.067, blue: 0.078, alpha: 1)
        }
        return NSColor(red: 0.949, green: 0.949, blue: 0.969, alpha: 1)
    }

    public static func nsSurface(isDark: Bool, pureBlack: Bool) -> NSColor {
        if isDark {
            return pureBlack
                ? NSColor(red: 0.086, green: 0.086, blue: 0.094, alpha: 1)
                : NSColor(red: 0.106, green: 0.118, blue: 0.133, alpha: 1)
        }
        return .windowBackgroundColor
    }
    #endif

    public static let videoTopScrim = LinearGradient(
        colors: [Color.black.opacity(0.68), Color.black.opacity(0.28), Color.clear],
        startPoint: .top,
        endPoint: .bottom
    )

    public static let videoBottomScrim = LinearGradient(
        colors: [Color.clear, Color.black.opacity(0.32), Color.black.opacity(0.76)],
        startPoint: .top,
        endPoint: .bottom
    )
}

public extension AppearanceMode {
    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

@MainActor
public enum VideoMetadataFormatter {
    private static let relativeDateFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = .autoupdatingCurrent
        formatter.unitsStyle = .full
        return formatter
    }()

    public static func durationText(_ seconds: TimeInterval?) -> String? {
        PlaybackDurationFormat.compact(seconds)
    }

    public static func viewCountText(_ count: Int?) -> String? {
        guard let count, count > 0 else { return nil }
        let number = count.formatted(.number.notation(.compactName).locale(.current))
        return count < 2
            ? String(localized: "\(number) view")
            : String(localized: "\(number) views")
    }

    public static func relativeDateText(_ date: Date?, now: Date = .now) -> String? {
        guard let date else { return nil }
        return relativeDateFormatter.localizedString(for: date, relativeTo: now)
    }

    public static func metadata(_ video: VideoSummary, includeChannel: Bool = false, now: Date = .now) -> String {
        var parts: [String] = []
        if includeChannel, !video.channelName.isEmpty {
            parts.append(video.channelName)
        }
        if let views = viewCountText(video.viewCount) {
            parts.append(views)
        }
        if let relative = relativeDateText(video.publishedAt, now: now) {
            parts.append(relative)
        }
        return parts.joined(separator: " · ")
    }

    public static func watchFraction(position: TimeInterval?, duration: TimeInterval?) -> Double? {
        guard let position, let duration,
              position.isFinite, duration.isFinite,
              duration > 10, position > 5 else { return nil }
        let ratio = position / duration
        if ratio >= 0.96 { return 1 }
        return min(1, max(0.02, ratio))
    }

    public static func timeBucket(for date: Date?, now: Date = .now) -> VideoDateBucket {
        guard let date else { return .older }
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return .today }
        if calendar.isDateInYesterday(date) { return .yesterday }
        if let weekAgo = calendar.date(byAdding: .day, value: -7, to: now), date >= weekAgo {
            return .thisWeek
        }
        return .older
    }
}

public enum VideoDateBucket: Int, CaseIterable, Identifiable, Sendable {
    case today = 0
    case yesterday = 1
    case thisWeek = 2
    case older = 3

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .today: String(localized: "Today")
        case .yesterday: String(localized: "Yesterday")
        case .thisWeek: String(localized: "This week")
        case .older: String(localized: "Earlier")
        }
    }
}
