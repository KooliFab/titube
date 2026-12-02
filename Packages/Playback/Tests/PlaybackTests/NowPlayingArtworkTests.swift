#if os(iOS)
import MediaPlayer
import Testing
import UIKit
@testable import Playback

@MainActor
@Test func mediaPlayerCanRequestNowPlayingArtworkOffMainThread() async throws {
    let size = CGSize(width: 24, height: 24)
    let thumbnail = UIGraphicsImageRenderer(size: size).image { context in
        UIColor.systemTeal.setFill()
        context.fill(CGRect(origin: .zero, size: size))
    }
    // The artwork is immutable and the detached task only reads it.
    nonisolated(unsafe) let artwork = SystemPlaybackSession.makeArtwork(thumbnail)
    let returnedSize = await Task.detached {
        artwork.image(at: size)?.size
    }.value
    #expect(returnedSize == size)
}
#endif
