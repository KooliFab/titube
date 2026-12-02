import Foundation
import Testing
@testable import Playback

extension SponsorBlockClient {
    static func fixture(_ json: String, status: Int = 200) -> Self {
        Self { url in
            let response = try #require(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil))
            return (Data(json.utf8), response)
        }
    }
}

@Test func sponsorBlockRequestsOnlyTheHashPrefixAndFiltersItsBucket() async throws {
    let body = """
    [
      {"videoID":"another","segments":[{"category":"sponsor","actionType":"skip","segment":[0,200]}]},
      {"videoID":"first","segments":[
        {"category":"selfpromo","actionType":"skip","segment":[20,30]},
        {"category":"sponsor","actionType":"skip","segment":[10.5,21]},
        {"category":"intro","actionType":"skip","segment":[0,2]},
        {"category":"outro","actionType":"skip","segment":[30,50]},
        {"category":"intro","actionType":"mute","segment":[0,100]},
        {"category":"interaction","actionType":"skip","segment":[0,200]},
        {"category":"sponsor","actionType":"skip","segment":[-3,5]},
        {"category":"sponsor","actionType":"skip","segment":[5,4]},
        {"category":"sponsor","actionType":"skip","segment":[]}
      ]}
    ]
    """
    let client = SponsorBlockClient { url in
        #expect(url.scheme == "https")
        #expect(url.host == "sponsor.ajay.app")
        #expect(url.path == "/api/skipSegments/a793")
        let query = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(query.filter { $0.name == "category" }.compactMap(\.value) == ["sponsor", "selfpromo", "intro", "outro"])
        #expect(query.last == URLQueryItem(name: "actionType", value: "skip"))
        #expect(!url.absoluteString.contains("first"))
        let response = try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
        return (Data(body.utf8), response)
    }
    let ranges = try await client.segments(for: "first")
    #expect(ranges == [0..<2, 10.5..<50])
    #expect(try await SponsorBlockClient.fixture(body).segments(for: "absent").isEmpty)
    #expect(try await SponsorBlockClient.fixture("", status: 404).segments(for: "first").isEmpty)
}
