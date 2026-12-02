import SwiftUI
#if os(iOS)
import UIKit
#endif

public struct TiTubeGlassModifier: ViewModifier {
    let cornerRadius: CGFloat
    let darkOverlay: Bool
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.pureBlackDarkMode) private var pureBlack

    public init(cornerRadius: CGFloat, darkOverlay: Bool = false) {
        self.cornerRadius = cornerRadius
        self.darkOverlay = darkOverlay
    }

    public func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if reduceTransparency {
            content
                .background(
                    darkOverlay
                        ? Color(red: 0.11, green: 0.12, blue: 0.14)
                        : TiTubeColors.surface(colorScheme: colorScheme, pureBlack: pureBlack),
                    in: shape
                )
                .overlay(
                    shape.strokeBorder(
                        darkOverlay ? Color.white.opacity(0.2) : TiTubeColors.hairline(colorScheme: colorScheme),
                        lineWidth: 0.75
                    )
                )
        } else if darkOverlay {
            #if os(iOS)
            if #available(iOS 26.0, *) {
                content
                    .background(Color.black.opacity(0.32), in: shape)
                    .glassEffect(.regular.interactive(), in: shape)
            } else {
                content
                    .background(.ultraThinMaterial, in: shape)
                    .background(Color.black.opacity(0.28), in: shape)
                    .overlay(shape.strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5))
            }
            #elseif os(macOS)
            if #available(macOS 26.0, *) {
                content
                    .background(Color.black.opacity(0.36), in: shape)
                    .glassEffect(.regular.interactive(), in: shape)
            } else {
                content
                    .background(.ultraThinMaterial, in: shape)
                    .background(Color.black.opacity(0.32), in: shape)
                    .overlay(shape.strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5))
            }
            #else
            content
                .background(.ultraThinMaterial, in: shape)
                .overlay(shape.strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5))
            #endif
        } else {
            #if os(iOS)
            if #available(iOS 26.0, *) {
                content
                    .glassEffect(.regular, in: shape)
            } else {
                content
                    .background(.regularMaterial, in: shape)
                    .overlay(shape.strokeBorder(TiTubeColors.hairline(colorScheme: colorScheme), lineWidth: 0.5))
            }
            #elseif os(macOS)
            if #available(macOS 26.0, *) {
                content
                    .glassEffect(.regular, in: shape)
            } else {
                content
                    .background(.regularMaterial, in: shape)
                    .overlay(shape.strokeBorder(TiTubeColors.hairline(colorScheme: colorScheme), lineWidth: 0.5))
            }
            #else
            content
                .background(.regularMaterial, in: shape)
                .overlay(shape.strokeBorder(TiTubeColors.hairline(colorScheme: colorScheme), lineWidth: 0.5))
            #endif
        }
    }
}

public extension View {
    func titubeGlass(cornerRadius: CGFloat = TiTubeRadius.control, darkOverlay: Bool = false) -> some View {
        modifier(TiTubeGlassModifier(cornerRadius: cornerRadius, darkOverlay: darkOverlay))
    }

    func titubeCanvasBackground() -> some View {
        modifier(TiTubeCanvasBackgroundModifier())
    }
}

private struct TiTubeCanvasBackgroundModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.pureBlackDarkMode) private var pureBlack

    func body(content: Content) -> some View {
        content
            .background(TiTubeColors.canvas(colorScheme: colorScheme, pureBlack: pureBlack).ignoresSafeArea())
    }
}

/// Immediate tactile press feedback following Apple's Designing Fluid Interfaces principles.
public struct TiTubePressStyle: ButtonStyle {
    let scale: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(scale: CGFloat = 0.97) {
        self.scale = scale
    }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? scale : 1)
            .opacity(configuration.isPressed ? 0.88 : 1)
            .animation(
                reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.86),
                value: configuration.isPressed
            )
    }
}

@MainActor
public enum TiTubeHaptics {
    public static func light() {
        #if os(iOS)
        let generator = UIImpactFeedbackGenerator(style: .light)
        generator.impactOccurred()
        #endif
    }

    public static func medium() {
        #if os(iOS)
        let generator = UIImpactFeedbackGenerator(style: .medium)
        generator.impactOccurred()
        #endif
    }

    public static func selection() {
        #if os(iOS)
        let generator = UISelectionFeedbackGenerator()
        generator.selectionChanged()
        #endif
    }

    public static func success() {
        #if os(iOS)
        let generator = UINotificationFeedbackGenerator()
        generator.notificationOccurred(.success)
        #endif
    }

    public static func warning() {
        #if os(iOS)
        let generator = UINotificationFeedbackGenerator()
        generator.notificationOccurred(.warning)
        #endif
    }
}
