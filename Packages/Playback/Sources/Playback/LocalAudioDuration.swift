import AudioToolbox
import AVFoundation
import Foundation

enum LocalAudioDuration {
    static func measure(_ url: URL) async -> TimeInterval? {
        // The container duration of some fragmented M4A files counts the same media twice.
        if let duration = packetDuration(url) { return duration }

        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first,
              let reader = try? AVAssetReader(asset: asset) else { return nil }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        guard reader.startReading() else { return nil }

        var end = CMTime.zero
        while !Task.isCancelled, let sample = output.copyNextSampleBuffer() {
            let sampleEnd = CMTimeAdd(sample.presentationTimeStamp, sample.duration)
            if sampleEnd.isNumeric, sampleEnd > end { end = sampleEnd }
        }
        guard reader.status == .completed else {
            reader.cancelReading()
            return nil
        }
        return end.seconds.isFinite && end.seconds > 0 ? end.seconds : nil
    }

    private static func packetDuration(_ url: URL) -> TimeInterval? {
        var audioFile: AudioFileID?
        guard AudioFileOpenURL(url as CFURL, .readPermission, 0, &audioFile) == noErr,
              let audioFile else { return nil }
        defer { AudioFileClose(audioFile) }

        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout.size(ofValue: format))
        guard AudioFileGetProperty(audioFile, kAudioFilePropertyDataFormat, &size, &format) == noErr,
              format.mSampleRate.isFinite, format.mSampleRate > 0 else { return nil }

        var table = AudioFilePacketTableInfo()
        size = UInt32(MemoryLayout.size(ofValue: table))
        if AudioFileGetProperty(audioFile, kAudioFilePropertyPacketTableInfo, &size, &table) == noErr,
           table.mNumberValidFrames > 0 {
            return Double(table.mNumberValidFrames) / format.mSampleRate
        }

        var packets: UInt64 = 0
        size = UInt32(MemoryLayout.size(ofValue: packets))
        guard format.mFramesPerPacket > 0,
              AudioFileGetProperty(audioFile, kAudioFilePropertyAudioDataPacketCount, &size, &packets) == noErr,
              packets > 0 else { return nil }
        return Double(packets) * Double(format.mFramesPerPacket) / format.mSampleRate
    }
}
