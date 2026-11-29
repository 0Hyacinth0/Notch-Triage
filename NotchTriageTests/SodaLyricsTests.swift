import XCTest

@testable import NotchTriage

final class SodaLyricsTests: XCTestCase {
    private let media = MediaSnapshot(
        sourceName: "Fixture", bundleIdentifier: nil, title: "Title", artist: "Artist",
        duration: 200, elapsed: 0, isPlaying: true, album: "Album"
    )

    func testWebSearchUsesSecondsAndDetailPreservesWordTiming() async throws {
        var requested: [String] = []
        let document = try await SodaLyrics.lookup(media) { url in
            requested.append(url.path)
            if url.path == "/v2/search/type" {
                let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
                XCTAssertEqual(query?.first(where: { $0.name == "keyword" })?.value, "Title Artist")
                return ["errno": 0, "data": ["list": [
                    ["item_id": "10", "title": "Title (Cover)", "duration": 200, "author_info": ["name": "Artist"]],
                    ["item_id": "11", "title": "Title", "duration": 200, "author_info": ["name": "Artist"]]
                ]]]
            }
            XCTAssertEqual(url.host, "beta-luna.douyin.com")
            XCTAssertEqual(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "track_id" })?.value, "11")
            return detailResponse()
        }
        XCTAssertEqual(requested, ["/v2/search/type", "/luna/h5/seo_track"])
        XCTAssertEqual(document?.trackIdentifier, "soda:11")
        XCTAssertEqual(document?.matchedAlbum, "Album")
        XCTAssertEqual(document?.matchedDuration, 200.35)
        XCTAssertTrue(document?.hasWordTiming ?? false)
    }

    func testFallsBackWhenSearchAndDetailReturnUnusableResponses() async throws {
        var requests: [String] = []
        let document = try await SodaLyrics.lookup(media) { url in
            let host = try XCTUnwrap(url.host)
            requests.append(host + url.path)
            switch (host, url.path) {
            case ("api-vehicle.volcengine.com", "/v2/search/type"):
                throw SodaLyrics.LookupError.emptyResponse
            case ("api.qishui.com", "/luna/search/track"):
                return ["status_code": 0, "result_groups": [["data": [["entity": ["track": trackMetadata()]]]]]]
            case ("beta-luna.douyin.com", "/luna/h5/seo_track"):
                return ["status_code": 1000091]
            default:
                return detailResponse()
            }
        }
        XCTAssertEqual(requests, [
            "api-vehicle.volcengine.com/v2/search/type",
            "api.qishui.com/luna/search/track",
            "beta-luna.douyin.com/luna/h5/seo_track",
            "api.qishui.com/luna/h5/seo_track"
        ])
        XCTAssertEqual(document?.trackIdentifier, "soda:11")
    }

    func testSuccessfulEmptySearchIsNotAConnectionFailure() async throws {
        let document = try await SodaLyrics.lookup(media) { url in
            XCTAssertEqual(url.path, "/v2/search/type")
            return ["errno": 0, "data": ["list": []]]
        }
        XCTAssertNil(document)
    }

    private func trackMetadata() -> [String: Any] {
        ["id": 11, "name": "Title", "artists": [["name": "Artist"]], "album": ["name": "Album"], "duration": 200_350]
    }

    private func detailResponse() -> [String: Any] {
        ["seo_track": ["track": trackMetadata()],
         "lyric": ["content": "[500,1000]<0,500,0>Test <500,500,0>words"]]
    }
}
