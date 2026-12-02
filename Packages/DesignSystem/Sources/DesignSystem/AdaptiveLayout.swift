import SwiftUI
#if os(iOS)
import UIKit
#endif

@MainActor
public enum TiTubeDevice {
    public static var isMac: Bool {
        #if os(macOS)
        true
        #else
        false
        #endif
    }

    public static var isPad: Bool {
        #if os(iOS)
        UIDevice.current.userInterfaceIdiom == .pad
        #else
        false
        #endif
    }

    public static var isPhone: Bool {
        #if os(iOS)
        UIDevice.current.userInterfaceIdiom == .phone
        #else
        false
        #endif
    }
}

public enum TiTubeLayoutMode: Equatable, Sendable {
    case compact
    case regular
    case desktop

    public var isWide: Bool { self != .compact }
}

/// Capability & layout policy injected into the SwiftUI environment (OCP).
/// `PlatformPolicy.iPhone` is strictly fixed so iPad/macOS evolutions cannot regress iPhone.
public struct PlatformPolicy: Equatable, Sendable {
    public let layoutMode: TiTubeLayoutMode
    public let usesSidebarNavigation: Bool
    public let usesPadBottomBar: Bool
    public let usesDesktopYouTube: Bool
    public let usesMacSettingsScene: Bool
    public let showsInlineVolume: Bool
    public let availableMaxHeights: [Int]
    public let onThisDeviceTitle: String
    public let removeFromDeviceTitle: String

    public var isWide: Bool { layoutMode.isWide }
    public var isDesktop: Bool { layoutMode == .desktop }

    public static let iPhone = PlatformPolicy(
        layoutMode: .compact,
        usesSidebarNavigation: false,
        usesPadBottomBar: false,
        usesDesktopYouTube: false,
        usesMacSettingsScene: false,
        showsInlineVolume: false,
        availableMaxHeights: [360, 480, 720, 1080],
        onThisDeviceTitle: String(localized: "On this iPhone"),
        removeFromDeviceTitle: String(localized: "Remove from iPhone")
    )

    public static let iPadCompact = PlatformPolicy(
        layoutMode: .compact,
        usesSidebarNavigation: false,
        usesPadBottomBar: true,
        usesDesktopYouTube: false,
        usesMacSettingsScene: false,
        showsInlineVolume: false,
        availableMaxHeights: [360, 480, 720, 1080, 1440, 2160],
        onThisDeviceTitle: String(localized: "On this iPad"),
        removeFromDeviceTitle: String(localized: "Remove from iPad")
    )

    public static let iPadRegular = PlatformPolicy(
        layoutMode: .regular,
        usesSidebarNavigation: false,
        usesPadBottomBar: true,
        usesDesktopYouTube: true,
        usesMacSettingsScene: false,
        showsInlineVolume: false,
        availableMaxHeights: [360, 480, 720, 1080, 1440, 2160],
        onThisDeviceTitle: String(localized: "On this iPad"),
        removeFromDeviceTitle: String(localized: "Remove from iPad")
    )

    public static let mac = PlatformPolicy(
        layoutMode: .desktop,
        usesSidebarNavigation: true,
        usesPadBottomBar: false,
        usesDesktopYouTube: true,
        usesMacSettingsScene: true,
        showsInlineVolume: true,
        availableMaxHeights: [360, 480, 720, 1080, 1440, 2160],
        onThisDeviceTitle: String(localized: "On this Mac"),
        removeFromDeviceTitle: String(localized: "Remove from this Mac")
    )

    @MainActor
    public static func resolve(isRegularHorizontalClass: Bool) -> PlatformPolicy {
        if TiTubeDevice.isMac { return .mac }
        if TiTubeDevice.isPad {
            return isRegularHorizontalClass ? .iPadRegular : .iPadCompact
        }
        return .iPhone
    }
}

public extension EnvironmentValues {
    @Entry var titubeLayoutMode: TiTubeLayoutMode = .compact
    @Entry var platformPolicy: PlatformPolicy = .iPhone
}

public struct AdaptiveVideoGrid<Data: RandomAccessCollection, Content: View>: View where Data.Element: Identifiable {
    private let data: Data
    private let minColumnWidth: CGFloat
    private let maxColumnWidth: CGFloat
    private let spacing: CGFloat
    private let content: (Data.Element) -> Content

    public init(
        _ data: Data,
        minColumnWidth: CGFloat = 260,
        maxColumnWidth: CGFloat = 360,
        spacing: CGFloat = 16,
        @ViewBuilder content: @escaping (Data.Element) -> Content
    ) {
        self.data = data
        self.minColumnWidth = minColumnWidth
        self.maxColumnWidth = maxColumnWidth
        self.spacing = spacing
        self.content = content
    }

    public var body: some View {
        let columns = [
            GridItem(.adaptive(minimum: minColumnWidth, maximum: maxColumnWidth), spacing: spacing, alignment: .top)
        ]
        LazyVGrid(columns: columns, alignment: .leading, spacing: spacing) {
            ForEach(data) { item in
                content(item)
            }
        }
    }
}
