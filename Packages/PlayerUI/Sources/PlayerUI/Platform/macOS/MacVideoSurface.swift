#if os(macOS)
import AppKit
import AVFoundation
import SwiftUI

/// Hosts the app's single shared `AVPlayerLayer` and fallback web view.
///
/// Every player surface (expanded stage, mini card, music player) is handed the same layer and
/// web view. SwiftUI can build the next surface before it dismantles the previous one (for example
/// during the mini ↔ expanded transition or when Picture in Picture restores the player), so a
/// surface only ever removes what it still hosts, takes the shared views back when another surface
/// moved them away, and hands them to the newest remaining surface when it goes away.
final class MacVideoContainerView: NSView {
    private static var hosts: [Weak] = []
    private static var claimCounter: UInt64 = 0

    private(set) var videoLayer: AVPlayerLayer?
    private(set) var webView: NSView?
    var fillsScreen = false
    private var usesWeb = false
    private var claimOrder: UInt64 = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        layer?.masksToBounds = true
        Self.hosts.append(Weak(self))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func attach(playerLayer: AVPlayerLayer?, webView newWebView: NSView?, useWeb: Bool) {
        usesWeb = useWeb
        if videoLayer !== playerLayer {
            if let videoLayer, videoLayer.superlayer === layer {
                videoLayer.removeFromSuperlayer()
            }
            videoLayer = playerLayer
        }
        if webView !== newWebView {
            if let webView, webView.superview === self {
                webView.removeFromSuperview()
            }
            webView = newWebView
        }
        guard videoLayer != nil || webView != nil else { return }
        Self.claimCounter &+= 1
        claimOrder = Self.claimCounter
        host()
    }

    /// Releases the shared views and passes them to the most recently attached surface that
    /// still shows the same content, so removing an old surface never blanks the new one.
    func detach() {
        let ownedLayer = videoLayer.flatMap { $0.superlayer === layer ? $0 : nil }
        let ownedWeb = webView.flatMap { $0.superview === self ? $0 : nil }
        attach(playerLayer: nil, webView: nil, useWeb: false)
        Self.hosts.removeAll { $0.value == nil || $0.value === self }
        guard ownedLayer != nil || ownedWeb != nil else { return }
        let successor = Self.hosts
            .compactMap(\.value)
            .filter { ($0.videoLayer != nil && $0.videoLayer === ownedLayer) || ($0.webView != nil && $0.webView === ownedWeb) }
            .max { $0.claimOrder < $1.claimOrder }
        successor?.host()
    }

    private func host() {
        if let videoLayer, let hostLayer = layer, videoLayer.superlayer !== hostLayer {
            hostLayer.insertSublayer(videoLayer, at: 0)
        }
        videoLayer?.videoGravity = fillsScreen ? .resizeAspectFill : .resizeAspect
        if let webView, webView.superview !== self {
            addSubview(webView)
        }
        videoLayer?.isHidden = usesWeb
        webView?.isHidden = !usesWeb
        needsLayout = true
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        videoLayer?.frame = bounds
        CATransaction.commit()
        webView?.frame = bounds
    }

    private struct Weak {
        weak var value: MacVideoContainerView?
        init(_ value: MacVideoContainerView) { self.value = value }
    }
}

struct MacVideoSurface: NSViewRepresentable {
    let playerLayer: AVPlayerLayer?
    let webView: NSView?
    let useWeb: Bool
    let fillsScreen: Bool

    func makeNSView(context: Context) -> MacVideoContainerView {
        MacVideoContainerView(frame: .zero)
    }

    func updateNSView(_ nsView: MacVideoContainerView, context: Context) {
        nsView.fillsScreen = fillsScreen
        nsView.attach(playerLayer: playerLayer, webView: webView, useWeb: useWeb)
    }

    static func dismantleNSView(_ nsView: MacVideoContainerView, coordinator: ()) {
        nsView.detach()
    }
}
#endif
