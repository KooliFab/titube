import Core
import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// Centralizes platform-specific SwiftUI modifiers so Feature and Player views stay 100% free of `#if os(...)`.
public struct TiTubeHoverSurfaceModifier: ViewModifier {
    let cornerRadius: CGFloat
    @State private var hovered = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(cornerRadius: CGFloat = TiTubeRadius.card) {
        self.cornerRadius = cornerRadius
    }

    public func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .overlay {
                if hovered {
                    shape.strokeBorder(
                        colorScheme == .dark ? Color.white.opacity(0.22) : Color.accentColor.opacity(0.32),
                        lineWidth: 1
                    )
                    .allowsHitTesting(false)
                }
            }
            .shadow(
                color: hovered ? Color.black.opacity(colorScheme == .dark ? 0.34 : 0.1) : .clear,
                radius: hovered ? 12 : 0,
                y: hovered ? 4 : 0
            )
            .onHover { active in
                if reduceMotion {
                    hovered = active
                } else {
                    withAnimation(.easeOut(duration: 0.16)) {
                        hovered = active
                    }
                }
            }
            #if os(iOS)
            .hoverEffect(.highlight)
            #endif
    }
}

public extension View {
    func titubeHoverSurface(cornerRadius: CGFloat = TiTubeRadius.card) -> some View {
        modifier(TiTubeHoverSurfaceModifier(cornerRadius: cornerRadius))
    }

    func titubeCollectionListStyle() -> some View {
        #if os(iOS)
        self
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
        #else
        self
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
        #endif
    }

    func titubeInlineNavigationTitle() -> some View {
        #if os(iOS)
        self.navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }

    func titubeBorderlessMenu() -> some View {
        #if os(macOS)
        self
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
        #else
        self
        #endif
    }

    func titubePillMenu() -> some View {
        #if os(macOS)
        self
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        #else
        self
        #endif
    }

    func titubeMenuControl() -> some View {
        #if os(macOS)
        self
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
        #else
        self.buttonStyle(.plain)
        #endif
    }

    func titubeURLInput() -> some View {
        #if os(iOS)
        self
            .textInputAutocapitalization(.never)
            .keyboardType(.URL)
            .autocorrectionDisabled()
        #else
        self.autocorrectionDisabled()
        #endif
    }

    func titubeAlwaysSearchable(text: Binding<String>, prompt: LocalizedStringKey) -> some View {
        #if os(iOS)
        self.searchable(text: text, placement: .navigationBarDrawer(displayMode: .always), prompt: prompt)
        #else
        self.searchable(text: text, prompt: prompt)
        #endif
    }
}

/// Whether the click being handled asks for a background tab (⌘-click on macOS).
@MainActor
public var platformOpensInBackground: Bool {
    #if os(macOS)
    // The click's own modifiers, which outlast the key being released before the action runs.
    (NSApp.currentEvent?.modifierFlags ?? NSEvent.modifierFlags).contains(.command)
    #else
    false
    #endif
}

/// Plays `video`, or opens it in a background tab on ⌘-click when tabs are available.
@MainActor
public func playOrOpenInBackground(_ video: VideoSummary, opener: (any VideoTabOpening)?, play: () -> Void) {
    dismissPlatformKeyboard()
    if let opener, platformOpensInBackground {
        opener(video, inBackground: true)
    } else {
        play()
    }
}

@MainActor
public func dismissPlatformKeyboard() {
    #if os(iOS)
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    #endif
}
