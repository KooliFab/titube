#if os(iOS)
import AVFoundation
import UIKit

/// The playback controller owns both renderers. The container only owns their frames.
///
/// Every player surface (the player container and the music player's inline video) is handed the
/// same shared `AVPlayerLayer` and web view. A surface only ever removes what it still hosts,
/// takes the shared views back when another surface moved them away, and hands them to the newest
/// remaining surface when it goes away, so closing one surface never blanks another.
final class VideoSurface: UIView {
    private static var hosts: [Weak] = []
    private static var claimCounter: UInt64 = 0

    private(set) var videoLayer: AVPlayerLayer?
    private(set) var webView: UIView?
    var fillsScreen = false {
        didSet {
            guard fillsScreen != oldValue else { return }
            videoLayer?.videoGravity = fillsScreen ? .resizeAspectFill : .resizeAspect
        }
    }
    private var usesWeb = false
    private var claimOrder: UInt64 = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        Self.hosts.append(Weak(self))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func attach(playerLayer: AVPlayerLayer?, webView newWebView: UIView?, useWeb: Bool) {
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
    /// still shows the same content.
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
        if let videoLayer, videoLayer.superlayer !== layer {
            layer.insertSublayer(videoLayer, at: 0)
        }
        videoLayer?.videoGravity = fillsScreen ? .resizeAspectFill : .resizeAspect
        if let webView, webView.superview !== self {
            addSubview(webView)
        }
        videoLayer?.isHidden = usesWeb
        webView?.isHidden = !usesWeb
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        videoLayer?.frame = bounds
        CATransaction.commit()
        webView?.frame = bounds
    }

    private struct Weak {
        weak var value: VideoSurface?
        init(_ value: VideoSurface) { self.value = value }
    }
}
#endif
