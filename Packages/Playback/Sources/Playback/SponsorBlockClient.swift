import Core
import CryptoKit
import Foundation

public struct SponsorBlockClient: Sendable {
    private static let defaultCategories = SponsorBlockCategory.videoDefaults
    private let fetch: @Sendable (URL) async throws -> (Data, URLResponse)

    public init() {
        let session = URLSession(configuration: .ephemeral)
        fetch = { try await session.data(from: $0) }
    }

    init(fetch: @escaping @Sendable (URL) async throws -> (Data, URLResponse)) {
        self.fetch = fetch
    }

    func segments(for videoID: String) async throws -> [Range<TimeInterval>] {
        let detailed = try await detailedSegments(for: videoID, categories: Set(Self.defaultCategories))
        var merged: [Range<TimeInterval>] = []
        for range in detailed.map(\.range).sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let last = merged.last, range.lowerBound <= last.upperBound {
                merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, range.upperBound)
            } else {
                merged.append(range)
            }
        }
        return merged
    }

    func detailedSegments(
        for videoID: String,
        categories: Set<SponsorBlockCategory>
    ) async throws -> [SponsorBlockSegment] {
        let ordered = SponsorBlockCategory.allCases.filter { categories.contains($0) }
        guard !ordered.isEmpty else { return [] }
        let prefix = SHA256.hash(data: Data(videoID.utf8)).prefix(2)
            .map { String(format: "%02x", $0) }.joined()
        var url = URLComponents()
        url.scheme = "https"
        url.host = "sponsor.ajay.app"
        url.path = "/api/skipSegments/\(prefix)"
        url.queryItems = ordered.map { URLQueryItem(name: "category", value: $0.rawValue) }
            + [URLQueryItem(name: "actionType", value: "skip")]
        guard let endpoint = url.url else { throw URLError(.badURL) }
        let (data, response) = try await fetch(endpoint)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        if http.statusCode == 404 { return [] }
        guard http.statusCode == 200 else { throw URLError(.badServerResponse) }

        let videos = try JSONDecoder().decode([Video].self, from: data)
        guard let video = videos.first(where: { $0.videoID == videoID }) else { return [] }
        let allowed = Set(ordered.map(\.rawValue))
        let items = video.segments.compactMap { entry -> SponsorBlockSegment? in
            guard entry.actionType == "skip", allowed.contains(entry.category),
                  let category = SponsorBlockCategory(rawValue: entry.category),
                  entry.segment.count == 2 else { return nil }
            let start = entry.segment[0], end = entry.segment[1]
            guard start.isFinite, end.isFinite, start >= 0, end > start else { return nil }
            return SponsorBlockSegment(category: category, range: start..<end)
        }.sorted { $0.range.lowerBound < $1.range.lowerBound }

        var merged: [SponsorBlockSegment] = []
        for item in items {
            if let last = merged.last, item.range.lowerBound <= last.range.upperBound {
                merged[merged.count - 1] = SponsorBlockSegment(
                    category: last.category,
                    range: last.range.lowerBound..<max(last.range.upperBound, item.range.upperBound)
                )
            } else {
                merged.append(item)
            }
        }
        return merged
    }

    private struct Video: Decodable {
        let videoID: String
        let segments: [Entry]
    }

    private struct Entry: Decodable {
        let category: String
        let actionType: String
        let segment: [TimeInterval]
    }
}
