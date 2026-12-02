#if os(macOS)
import AppKit
import Core
import Foundation
import SwiftUI

/// Bridges a SwiftUI view to its hosting `NSWindow` and keeps `PlayerViewportState` synchronized
/// when the user exits macOS native fullscreen via the window button or `⌃⌘F`.
@MainActor
final class MacWindowFullscreenController {
    private weak var window: NSWindow?
    var onDidExitFullscreen: (() -> Void)?
    nonisolated(unsafe) private var exitObserver: (any NSObjectProtocol)?

    deinit {
        if let exitObserver {
            NotificationCenter.default.removeObserver(exitObserver)
        }
    }

    func attach(window newWindow: NSWindow?) {
        guard window !== newWindow else { return }
        if let exitObserver {
            NotificationCenter.default.removeObserver(exitObserver)
            self.exitObserver = nil
        }
        window = newWindow
        guard let newWindow else { return }
        exitObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didExitFullScreenNotification,
            object: newWindow,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.onDidExitFullscreen?()
            }
        }
    }

    func sync(isFullscreen: Bool) {
        guard let target = window ?? NSApplication.shared.keyWindow ?? NSApplication.shared.mainWindow else { return }
        let windowIsFullscreen = target.styleMask.contains(.fullScreen)
        if isFullscreen != windowIsFullscreen {
            target.toggleFullScreen(nil)
        }
    }

    func detach() {
        if let exitObserver {
            NotificationCenter.default.removeObserver(exitObserver)
            self.exitObserver = nil
        }
        window = nil
        onDidExitFullscreen = nil
    }
}

/// Invisible AppKit anchor reporting the actual `NSWindow` hosting the SwiftUI player overlay.
struct MacWindowObserverView: NSViewRepresentable {
    let onWindowChange: (NSWindow?) -> Void

    func makeNSView(context: Context) -> WindowAnchorView {
        let view = WindowAnchorView()
        view.onWindowChange = onWindowChange
        return view
    }

    func updateNSView(_ nsView: WindowAnchorView, context: Context) {
        nsView.onWindowChange = onWindowChange
        nsView.reportCurrentWindow()
    }

    static func dismantleNSView(_ nsView: WindowAnchorView, coordinator: ()) {
        nsView.onWindowChange = nil
    }

    final class WindowAnchorView: NSView {
        var onWindowChange: ((NSWindow?) -> Void)?
        private weak var lastReportedWindow: NSWindow?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            reportCurrentWindow()
        }

        func reportCurrentWindow() {
            guard lastReportedWindow !== window else { return }
            lastReportedWindow = window
            onWindowChange?(window)
        }
    }
}

/// Single-responsibility keyboard shortcut monitor for the expanded macOS player.
/// Never intercepts keys while an `NSText` field has focus or when Command/Control/Option modifiers are pressed.
@MainActor
final class MacPlayerKeyboardMonitor {
    struct Handlers {
        var isExpandedAndActive: () -> Bool
        var seekStep: () -> SeekInterval
        var togglePlay: () -> Void
        var seekBy: (_ delta: TimeInterval, _ direction: PlayerHUDState.SeekDirection, _ stepSeconds: Int) -> Void
        var adjustVolume: (_ delta: Float) -> Void
        var toggleMute: () -> Void
        var toggleSubtitles: () -> Void
        var toggleFullscreen: () -> Void
        var togglePiP: () -> Void
        var stepSpeed: (_ delta: Int) -> Void
        var handleEscape: () -> Void
    }

    private struct MonitorBox: @unchecked Sendable {
        let raw: Any
    }

    private var handlers: Handlers?
    nonisolated(unsafe) private var monitorBox: MonitorBox?

    deinit {
        if let box = monitorBox {
            Task { @MainActor in
                NSEvent.removeMonitor(box.raw)
            }
        }
    }

    func start(_ handlers: Handlers) {
        self.handlers = handlers
        guard monitorBox == nil else { return }
        let installed = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let handlers = self.handlers,
                  handlers.isExpandedAndActive(),
                  event.modifierFlags.intersection([.command, .control, .option]).isEmpty else {
                return event
            }
            if let responder = NSApplication.shared.keyWindow?.firstResponder, responder is NSText {
                return event
            }
            let interval = handlers.seekStep()
            switch event.keyCode {
            case 49: // Space
                handlers.togglePlay()
                return nil
            case 53: // Escape
                handlers.handleEscape()
                return nil
            case 123: // Left arrow
                handlers.seekBy(-interval.seconds, .backward, interval.rawValue)
                return nil
            case 124: // Right arrow
                handlers.seekBy(interval.seconds, .forward, interval.rawValue)
                return nil
            case 126: // Up arrow
                handlers.adjustVolume(0.1)
                return nil
            case 125: // Down arrow
                handlers.adjustVolume(-0.1)
                return nil
            default:
                break
            }

            switch event.charactersIgnoringModifiers?.lowercased() {
            case "k":
                handlers.togglePlay()
                return nil
            case "j":
                handlers.seekBy(-10, .backward, 10)
                return nil
            case "l":
                handlers.seekBy(10, .forward, 10)
                return nil
            case "f":
                handlers.toggleFullscreen()
                return nil
            case "m":
                handlers.toggleMute()
                return nil
            case "c":
                handlers.toggleSubtitles()
                return nil
            case "p":
                handlers.togglePiP()
                return nil
            case "[":
                handlers.stepSpeed(-1)
                return nil
            case "]":
                handlers.stepSpeed(1)
                return nil
            default:
                return event
            }
        }
        monitorBox = installed.map(MonitorBox.init)
    }

    func update(_ handlers: Handlers) {
        self.handlers = handlers
    }

    func stop() {
        if let box = monitorBox {
            NSEvent.removeMonitor(box.raw)
            monitorBox = nil
        }
        handlers = nil
    }
}
#endif
