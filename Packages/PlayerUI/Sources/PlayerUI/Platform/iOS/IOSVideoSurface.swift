#if os(iOS)
import AVFoundation
import UIKit

/// The playback controller owns both renderers. The container only owns their frames.
final class VideoSurface: UIView {
    private(set) var videoLayer: AVPlayerLayer?
    private(set) var webView: UIView?
    var fillsScreen = false {
        didSet {
            guard fillsScreen != oldValue else { return }
            videoLayer?.videoGravity = fillsScreen ? .resizeAspectFill : .resizeAspect
        }
    }

    func attach(playerLayer: AVPlayerLayer?, webView newWebView: UIView?, useWeb: Bool) {
        if videoLayer !== playerLayer {
            videoLayer?.removeFromSuperlayer()
            videoLayer = playerLayer
            if let playerLayer {
                playerLayer.videoGravity = fillsScreen ? .resizeAspectFill : .resizeAspect
                layer.insertSublayer(playerLayer, at: 0)
            }
        }
        if webView !== newWebView {
            webView?.removeFromSuperview()
            webView = newWebView
            if let newWebView { addSubview(newWebView) }
        }
        videoLayer?.isHidden = useWeb
        webView?.isHidden = !useWeb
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
}
#endif
