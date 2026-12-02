import CoreGraphics
import SwiftUI
#if os(iOS)
import UIKit
#endif

enum HorizontalSeekPhase {
    case began
    case changed(translationX: CGFloat, width: CGFloat)
    case ended(translationX: CGFloat, width: CGFloat)
    case cancelled
}

/// Platform-isolated video surface interaction adapter (touch gestures on iOS/iPadOS, pointer & click on macOS).
struct VideoInteractionSurface: View {
    let isFullscreen: Bool
    let onSingleTap: () -> Void
    let onDesktopPlayToggle: () -> Void
    let onDesktopDoubleTapFullscreen: () -> Void
    let onDoubleTapSeek: (PlayerHUDState.SeekDirection) -> Void
    let onLongPressChanged: (Bool) -> Void
    let onPinchZoom: (Bool) -> Void
    let onHorizontalSeek: (HorizontalSeekPhase) -> Void
    let onPointerActivity: () -> Void

    var body: some View {
        #if os(iOS)
        IOSTouchGestureSurface(
            isFullscreen: isFullscreen,
            onSingleTap: onSingleTap,
            onDoubleTap: onDoubleTapSeek,
            onLongPressChanged: onLongPressChanged,
            onPinchZoom: onPinchZoom,
            onHorizontalSeek: onHorizontalSeek
        )
        .accessibilityElement()
        .accessibilityLabel("Video surface")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("player.videoSurface")
        #elseif os(macOS)
        Color.clear
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                if case .active = phase {
                    onPointerActivity()
                }
            }
            .onTapGesture(count: 2, perform: onDesktopDoubleTapFullscreen)
            .onTapGesture(count: 1, perform: onDesktopPlayToggle)
            .accessibilityLabel("Video surface")
            .accessibilityIdentifier("player.videoSurface")
        #endif
    }
}

#if os(iOS)
private struct IOSTouchGestureSurface: UIViewRepresentable {
    let isFullscreen: Bool
    let onSingleTap: () -> Void
    let onDoubleTap: (PlayerHUDState.SeekDirection) -> Void
    let onLongPressChanged: (Bool) -> Void
    let onPinchZoom: (Bool) -> Void
    let onHorizontalSeek: (HorizontalSeekPhase) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(
            isFullscreen: isFullscreen,
            onSingleTap: onSingleTap,
            onDoubleTap: onDoubleTap,
            onLongPressChanged: onLongPressChanged,
            onPinchZoom: onPinchZoom,
            onHorizontalSeek: onHorizontalSeek
        )
    }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        let single = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleSingleTap))
        let double = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleDoubleTap(_:)))
        double.numberOfTapsRequired = 2
        single.require(toFail: double)

        let press = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleLongPress(_:)))
        press.minimumPressDuration = 0.35

        let pinch = UIPinchGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePinch(_:)))

        let horizontalPan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleHorizontalPan(_:)))
        horizontalPan.maximumNumberOfTouches = 1
        horizontalPan.delegate = context.coordinator
        single.require(toFail: horizontalPan)

        view.addGestureRecognizer(single)
        view.addGestureRecognizer(double)
        view.addGestureRecognizer(press)
        view.addGestureRecognizer(pinch)
        view.addGestureRecognizer(horizontalPan)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.isFullscreen = isFullscreen
        context.coordinator.onSingleTap = onSingleTap
        context.coordinator.onDoubleTap = onDoubleTap
        context.coordinator.onLongPressChanged = onLongPressChanged
        context.coordinator.onPinchZoom = onPinchZoom
        context.coordinator.onHorizontalSeek = onHorizontalSeek
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var isFullscreen: Bool
        var onSingleTap: () -> Void
        var onDoubleTap: (PlayerHUDState.SeekDirection) -> Void
        var onLongPressChanged: (Bool) -> Void
        var onPinchZoom: (Bool) -> Void
        var onHorizontalSeek: (HorizontalSeekPhase) -> Void
        private var pinchHandled = false

        init(
            isFullscreen: Bool,
            onSingleTap: @escaping () -> Void,
            onDoubleTap: @escaping (PlayerHUDState.SeekDirection) -> Void,
            onLongPressChanged: @escaping (Bool) -> Void,
            onPinchZoom: @escaping (Bool) -> Void,
            onHorizontalSeek: @escaping (HorizontalSeekPhase) -> Void
        ) {
            self.isFullscreen = isFullscreen
            self.onSingleTap = onSingleTap
            self.onDoubleTap = onDoubleTap
            self.onLongPressChanged = onLongPressChanged
            self.onPinchZoom = onPinchZoom
            self.onHorizontalSeek = onHorizontalSeek
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer, let view = pan.view else {
                return true
            }
            let velocity = pan.velocity(in: view)
            return abs(velocity.x) > abs(velocity.y) * 1.15
        }

        @objc func handleSingleTap() {
            onSingleTap()
        }

        @objc func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
            guard let view = gesture.view, view.bounds.width > 0 else { return }
            let x = gesture.location(in: view).x
            let ratio = x / view.bounds.width
            if ratio < 0.42 {
                onDoubleTap(.backward)
            } else if ratio > 0.58 {
                onDoubleTap(.forward)
            } else {
                onSingleTap()
            }
        }

        @objc func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
            switch gesture.state {
            case .began:
                onLongPressChanged(true)
            case .ended, .cancelled, .failed:
                onLongPressChanged(false)
            default:
                break
            }
        }

        @objc func handlePinch(_ gesture: UIPinchGestureRecognizer) {
            guard isFullscreen else { return }
            switch gesture.state {
            case .began:
                pinchHandled = false
            case .changed:
                guard !pinchHandled else { return }
                if gesture.scale > 1.15 {
                    pinchHandled = true
                    onPinchZoom(true)
                } else if gesture.scale < 0.85 {
                    pinchHandled = true
                    onPinchZoom(false)
                }
            default:
                break
            }
        }

        @objc func handleHorizontalPan(_ gesture: UIPanGestureRecognizer) {
            guard let view = gesture.view, view.bounds.width > 0 else { return }
            let tx = gesture.translation(in: view).x
            let width = view.bounds.width
            switch gesture.state {
            case .began:
                onHorizontalSeek(.began)
            case .changed:
                onHorizontalSeek(.changed(translationX: tx, width: width))
            case .ended:
                onHorizontalSeek(.ended(translationX: tx, width: width))
            case .cancelled, .failed:
                onHorizontalSeek(.cancelled)
            default:
                break
            }
        }
    }
}
#endif
