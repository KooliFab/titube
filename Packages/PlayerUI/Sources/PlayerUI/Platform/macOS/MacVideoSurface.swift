#if os(macOS)
import AppKit
import AVFoundation
import SwiftUI

final class MacVideoContainerView: NSView {
    private(set) var videoLayer: AVPlayerLayer?
    private(set) var webView: NSView?
    var fillsScreen = false {
        didSet {
            guard fillsScreen != oldValue else { return }
            videoLayer?.videoGravity = fillsScreen ? .resizeAspectFill : .resizeAspect
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        layer?.masksToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func attach(playerLayer: AVPlayerLayer?, webView newWebView: NSView?, useWeb: Bool) {
        if videoLayer !== playerLayer {
            videoLayer?.removeFromSuperlayer()
            videoLayer = playerLayer
            if let playerLayer {
                playerLayer.videoGravity = fillsScreen ? .resizeAspectFill : .resizeAspect
                layer?.insertSublayer(playerLayer, at: 0)
            }
        }
        if webView !== newWebView {
            webView?.removeFromSuperview()
            webView = newWebView
            if let newWebView {
                addSubview(newWebView)
            }
        }
        videoLayer?.isHidden = useWeb
        webView?.isHidden = !useWeb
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
        nsView.attach(playerLayer: nil, webView: nil, useWeb: false)
    }
}
#endif
