#if os(iOS) || os(macOS)
import AVFoundation
import AVKit
import Observation

@MainActor @Observable
final class PictureInPicture: NSObject, @preconcurrency AVPictureInPictureControllerDelegate {
    private(set) var possible = false
    private(set) var active = false
    @ObservationIgnored private var controller: AVPictureInPictureController?
    @ObservationIgnored private weak var layer: AVPlayerLayer?
    @ObservationIgnored private var observation: NSKeyValueObservation?
    @ObservationIgnored var onChange: (Bool) -> Void = { _ in }
    @ObservationIgnored var restore: () -> Bool = { false }
    @ObservationIgnored private var autoStart = true

    func setAutoStart(_ enabled: Bool) {
        autoStart = enabled
        #if os(iOS)
        controller?.canStartPictureInPictureAutomaticallyFromInline = enabled
        #endif
    }

    func attach(_ newLayer: AVPlayerLayer?) {
        guard layer !== newLayer else { return }
        controller?.delegate = nil
        controller?.stopPictureInPicture()
        observation = nil
        controller = nil
        possible = false
        if active { setActive(false) }
        layer = newLayer
        guard let newLayer, AVPictureInPictureController.isPictureInPictureSupported(),
              let pip = AVPictureInPictureController(playerLayer: newLayer) else { return }
        controller = pip
        pip.delegate = self
        #if os(iOS)
        pip.canStartPictureInPictureAutomaticallyFromInline = autoStart
        #endif
        observation = pip.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { [weak self] _, _ in
            Task { @MainActor in self?.refreshAvailability() }
        }
    }

    private func refreshAvailability() {
        possible = controller?.isPictureInPicturePossible == true
    }

    func toggle() {
        if active {
            controller?.stopPictureInPicture()
        } else if possible {
            controller?.startPictureInPicture()
        }
    }

    private func setActive(_ value: Bool) {
        active = value
        onChange(value)
    }

    func pictureInPictureControllerWillStartPictureInPicture(_ controller: AVPictureInPictureController) {
        setActive(true)
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        setActive(false)
    }

    func pictureInPictureController(_ controller: AVPictureInPictureController,
                                  failedToStartPictureInPictureWithError error: any Error) {
        setActive(false)
    }

    func pictureInPictureController(_ controller: AVPictureInPictureController,
                                  restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completion: @escaping (Bool) -> Void) {
        completion(restore())
    }
}
#endif
