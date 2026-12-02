import Core
import Foundation
import Observation

/// Shared single-flight loader so two-column Theater mode fetches `catalog.details(videoID:)` only once per video.
@MainActor
@Observable
final class VideoDetailsLoader {
    private(set) var videoID: String?
    private(set) var details: VideoDetails?
    private(set) var failed = false
    @ObservationIgnored private var task: Task<Void, Never>?

    func load(videoID: String, catalog: any VideoCatalog, force: Bool = false) {
        if !force, self.videoID == videoID, details != nil || task != nil {
            return
        }
        task?.cancel()
        self.videoID = videoID
        details = nil
        failed = false
        task = Task { [weak self] in
            do {
                let result = try await catalog.details(videoID: videoID)
                guard !Task.isCancelled, let self, self.videoID == videoID else { return }
                self.details = result
                self.task = nil
            } catch {
                guard !Task.isCancelled, let self, self.videoID == videoID else { return }
                self.failed = true
                self.task = nil
            }
        }
    }

    func reset() {
        task?.cancel()
        task = nil
        videoID = nil
        details = nil
        failed = false
    }
}

struct TimestampMark: Identifiable, Equatable, Sendable {
    let id = UUID()
    let label: String
    let seconds: TimeInterval
    let title: String
}

enum TimestampParser {
    static func extract(from text: String) -> [TimestampMark] {
        var result: [TimestampMark] = []
        var seen = Set<TimeInterval>()
        let pattern = #"(?:^|\s)((?:\d{1,2}:)?\d{1,2}:\d{2})\s*[-–—:]?\s*(.*)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        for line in text.components(separatedBy: .newlines) {
            let nsLine = line as NSString
            let range = NSRange(location: 0, length: nsLine.length)
            guard let match = regex.firstMatch(in: line, range: range),
                  match.numberOfRanges >= 3 else { continue }
            let token = nsLine.substring(with: match.range(at: 1))
            guard let seconds = PlaybackDurationFormat.parseTimestamp(token),
                  seen.insert(seconds).inserted else { continue }
            let title = nsLine.substring(with: match.range(at: 2)).trimmingCharacters(in: .whitespacesAndNewlines)
            result.append(TimestampMark(label: token, seconds: seconds, title: title))
            if result.count >= 25 { break }
        }
        return result
    }
}
