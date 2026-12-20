import AVFoundation
import CoreGraphics

/// Grabs a small still of where a video stopped, for the tab it was playing in.
enum TabSnapshotter {
    /// Snapshots are drawn as tab thumbnails, so they never need more than this width.
    static let maximumSize = CGSize(width: 320, height: 180)

    /// A frame of `asset` near `time`, or `nil` when the asset cannot provide one (live streams, for instance).
    /// Snaps to a nearby keyframe so it stays cheap.
    static func image(of asset: AVAsset, at time: CMTime) async -> CGImage? {
        guard time.isValid, time.isNumeric else { return nil }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = maximumSize
        generator.requestedTimeToleranceBefore = CMTime(seconds: 2, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 2, preferredTimescale: 600)
        return try? await generator.image(at: time).image
    }
}
