import AVFoundation
import Core
import Foundation

enum OfflineMediaExporter {
    private struct ExportProfile {
        let preset: String
        let maxDimensions: (long: CGFloat, short: CGFloat)?
        let requiresLowResolutionComposition: Bool

        init(quality: OfflineQuality) {
            switch quality {
            case .original:
                preset = AVAssetExportPresetPassthrough
                maxDimensions = nil
                requiresLowResolutionComposition = false
            case .standard:
                preset = AVAssetExportPreset1280x720
                maxDimensions = (1280, 720)
                requiresLowResolutionComposition = false
            case .compact:
                preset = AVAssetExportPreset640x480
                maxDimensions = (640, 480)
                requiresLowResolutionComposition = false
            case .veryLow:
                preset = AVAssetExportPreset640x480
                let limit = CGFloat(quality.maximumHeight ?? 144)
                maxDimensions = (.greatestFiniteMagnitude, limit)
                requiresLowResolutionComposition = true
            case .audioOnly:
                preset = AVAssetExportPresetPassthrough
                maxDimensions = nil
                requiresLowResolutionComposition = false
            }
        }
    }

    static func prepare(
        videoInput: URL,
        audioInput: URL?,
        output: URL,
        quality: OfflineQuality
    ) async throws -> Int64 {
        let files = FileManager.default
        if files.fileExists(atPath: output.path) { try files.removeItem(at: output) }

        if quality.isAudioOnly {
            try files.linkItem(at: videoInput, to: output)
            try Task.checkCancellation()
            let outputAsset = AVURLAsset(url: output)
            try await validateAudioOnly(outputAsset)
            try Task.checkCancellation()
            return try fileSize(output)
        }

        let profile = ExportProfile(quality: quality)
        let asset = AVURLAsset(url: videoInput)
        if let audioInput {
            let media = try await combine(video: asset, audio: AVURLAsset(url: audioInput))
            try await export(media, to: output, profile: profile)
        } else if quality == .original {
            try files.linkItem(at: videoInput, to: output)
        } else {
            try await export(asset, to: output, profile: profile)
            if try fileSize(videoInput) <= fileSize(output), try await fitsQuality(asset, profile: profile) {
                try files.removeItem(at: output)
                try files.linkItem(at: videoInput, to: output)
            }
        }

        try Task.checkCancellation()
        let outputAsset = AVURLAsset(url: output)
        try await validate(outputAsset)
        if profile.requiresLowResolutionComposition, try await !fitsQuality(outputAsset, profile: profile) {
            throw OfflineError.exportUnavailable
        }
        try Task.checkCancellation()
        return try fileSize(output)
    }

    static func fileSize(_ url: URL) throws -> Int64 {
        Int64(try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
    }

    private static func combine(video: AVURLAsset, audio: AVURLAsset) async throws -> AVMutableComposition {
        guard let sourceVideo = try await video.loadTracks(withMediaType: .video).first,
              let sourceAudio = try await audio.loadTracks(withMediaType: .audio).first else {
            throw OfflineError.invalidMedia
        }
        let composition = AVMutableComposition()
        guard let videoTrack = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let audioTrack = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw OfflineError.invalidMedia
        }
        let videoRange = try await sourceVideo.load(.timeRange)
        let audioRange = try await sourceAudio.load(.timeRange)
        let duration = CMTimeMinimum(videoRange.duration, audioRange.duration)
        guard duration.isNumeric, duration.seconds > 0 else { throw OfflineError.invalidMedia }
        try videoTrack.insertTimeRange(CMTimeRange(start: videoRange.start, duration: duration), of: sourceVideo, at: .zero)
        try audioTrack.insertTimeRange(CMTimeRange(start: audioRange.start, duration: duration), of: sourceAudio, at: .zero)
        videoTrack.preferredTransform = try await sourceVideo.load(.preferredTransform)
        return composition
    }

    private static func export(_ asset: AVAsset, to url: URL, profile: ExportProfile) async throws {
        let videoComposition: AVVideoComposition?
        let preset: String
        if profile.requiresLowResolutionComposition, let limit = profile.maxDimensions?.short {
            videoComposition = try await makeLowResolutionComposition(asset, shortEdgeLimit: limit)
            preset = videoComposition == nil ? AVAssetExportPresetPassthrough : profile.preset
        } else {
            videoComposition = nil
            preset = profile.preset
        }
        guard let exporter = AVAssetExportSession(asset: asset, presetName: preset),
              exporter.supportedFileTypes.contains(.mp4) else { throw OfflineError.exportUnavailable }
        exporter.videoComposition = videoComposition
        try await exporter.export(to: url, as: .mp4)
    }

    private static func makeLowResolutionComposition(_ asset: AVAsset, shortEdgeLimit: CGFloat) async throws -> AVVideoComposition? {
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw OfflineError.invalidMedia
        }
        let (size, orientation, frameRate) = try await track.load(.naturalSize, .preferredTransform, .nominalFrameRate)
        let bounds = CGRect(origin: .zero, size: size).applying(orientation).standardized
        let shortEdge = min(bounds.width, bounds.height)
        guard shortEdge.isFinite, shortEdge > 0, max(bounds.width, bounds.height).isFinite else {
            throw OfflineError.invalidMedia
        }
        guard shortEdge > shortEdgeLimit else { return nil }

        let reduction = shortEdgeLimit / shortEdge
        let renderSize = CGSize(width: (bounds.width * reduction / 2).rounded() * 2,
                                height: (bounds.height * reduction / 2).rounded() * 2)
        let scale = min(renderSize.width / bounds.width, renderSize.height / bounds.height)
        let transform = orientation
            .concatenating(CGAffineTransform(translationX: -bounds.minX, y: -bounds.minY))
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(translationX: (renderSize.width - bounds.width * scale) / 2,
                                             y: (renderSize.height - bounds.height * scale) / 2))

        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
        layer.setTransform(transform, at: .zero)
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: try await asset.load(.duration))
        instruction.layerInstructions = [layer]
        let composition = AVMutableVideoComposition()
        composition.renderSize = renderSize
        composition.frameDuration = CMTime(seconds: 1 / Double(frameRate.isFinite && frameRate > 0 ? frameRate : 30),
                                           preferredTimescale: 60_000)
        composition.instructions = [instruction]
        return composition
    }

    private static func validate(_ asset: AVURLAsset) async throws {
        let duration = try await asset.load(.duration)
        guard duration.isNumeric, duration.seconds > 0,
              try await !asset.loadTracks(withMediaType: .video).isEmpty,
              try await !asset.loadTracks(withMediaType: .audio).isEmpty else { throw OfflineError.invalidMedia }
    }

    private static func validateAudioOnly(_ asset: AVURLAsset) async throws {
        let duration = try await asset.load(.duration)
        guard duration.isNumeric, duration.seconds > 0,
              try await !asset.loadTracks(withMediaType: .audio).isEmpty else { throw OfflineError.invalidMedia }
    }

    private static func fitsQuality(_ asset: AVURLAsset, profile: ExportProfile) async throws -> Bool {
        guard let limits = profile.maxDimensions,
              let track = try await asset.loadTracks(withMediaType: .video).first else { return false }
        let size = try await track.load(.naturalSize)
        let longEdge = max(abs(size.width), abs(size.height))
        let shortEdge = min(abs(size.width), abs(size.height))
        return longEdge <= limits.long && shortEdge <= limits.short
    }
}
