import Foundation

enum StreamDuration {
    /// The length a media server states in the stream URL (`dur`, in seconds).
    ///
    /// The player reports about twice the real length of some fragmented M4A streams, and keeps going in silence
    /// after the audio has ended.
    static func stated(in url: URL) -> TimeInterval? {
        guard let value = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "dur" })?.value,
              let seconds = TimeInterval(value), seconds.isFinite, seconds > 0 else { return nil }
        return seconds
    }
}
