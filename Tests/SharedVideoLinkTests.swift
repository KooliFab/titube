import XCTest

final class SharedVideoLinkTests: XCTestCase {
    func testYouTubeBrowserOnlyHandsOffSecureVideoLinks() throws {
        let video = try XCTUnwrap(URL(string: "https://m.youtube.com/watch?v=M7lc1UVf-VE&t=62"))
        XCTAssertEqual(SharedVideoLink.fromYouTubeBrowser(video)?.startSeconds, 62)
        let short = try XCTUnwrap(URL(string: "https://m.youtube.com/shorts/M7lc1UVf-VE"))
        XCTAssertEqual(SharedVideoLink.fromYouTubeBrowser(short)?.videoID, "M7lc1UVf-VE")
        for value in [
            "https://accounts.google.com/ServiceLogin",
            "https://accounts.google.com:443/CheckCookie",
            "https://accounts.google.ca/accounts/SetSID",
            "https://accounts.google.fr/accounts/SetSID",
            "https://www.google.ca/accounts/SetOSID",
            "https://google.fr/",
            "https://myaccount.google.ca/",
            "https://challenges.google.com/",
            "https://accounts.googleusercontent.com/",
            "https://consent.youtube.com/",
            "https://myaccount.google.com/",
            "https://m.youtube.com/results?search_query=lofi",
            "https://m.youtube.com/channel/UCexample",
            "https://m.youtube.com/signin?action_handle_signin=true&app=m&authuser=0&pageid=111111111111111111112&next=https%3A%2F%2Fm.youtube.com%2F",
            "https://www.youtube.com/channel_switcher",
        ] {
            let url = try XCTUnwrap(URL(string: value))
            XCTAssertTrue(SharedVideoLink.allowsBrowsing(url), value)
            XCTAssertNil(SharedVideoLink.fromYouTubeBrowser(url))
        }
        for value in [
            "https://youtube.com.invalid/watch?v=M7lc1UVf-VE",
            "https://accounts.google.com.evil.com/ServiceLogin",
            "https://accounts.google.com:8443/ServiceLogin",
            "http://m.youtube.com/watch?v=M7lc1UVf-VE",
            "titube://watch?v=M7lc1UVf-VE",
        ] {
            let url = try XCTUnwrap(URL(string: value))
            XCTAssertFalse(SharedVideoLink.allowsBrowsing(url), value)
            XCTAssertNil(SharedVideoLink.fromYouTubeBrowser(url))
        }
    }

    @MainActor
    func testYouTubeHomeWebViewPlaysSelectedVideosAndStaysUsable() {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--ui-testing-youtube-browser"]
        app.launch()
        let page = app.webViews.firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 6))
        for title in ["Sign In", "Search", "Channel"] {
            let link = page.links[title]
            XCTAssertTrue(link.waitForExistence(timeout: 5))
            link.tap()
            XCTAssertTrue(page.exists)
        }
        page.links["Timestamped Video"].doubleTap()
        let minimize = app.buttons["player.minimize"]
        XCTAssertTrue(minimize.waitForExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts["player.elapsed"].label, "01:02")

        minimize.tap()
        app.buttons["player.close"].tap()
        let classic = page.links["Classic Video"]
        XCTAssertTrue(classic.waitForExistence(timeout: 5))
        classic.tap()
        XCTAssertTrue(minimize.waitForExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts["player.elapsed"].label, "00:00")
    }

    func testExtractsYouTubeVideosFromSharedURLsAndText() throws {
        for url in [
            "https://youtube.com/watch?v=M7lc1UVf-VE&t=62",
            "https://m.youtube.com/shorts/M7lc1UVf-VE#t=1m2s",
            "https://www.youtube.com/live/M7lc1UVf-VE?start=62",
            "Check out this video: https://youtu.be/M7lc1UVf-VE?t=1m2s",
            "https://www.youtube-nocookie.com/embed/M7lc1UVf-VE?start=62",
            "titube://watch?v=M7lc1UVf-VE&t=62"
        ] {
            let link = try XCTUnwrap(SharedVideoLink(sharedText: url), url)
            XCTAssertEqual(link.videoID, "M7lc1UVf-VE")
            XCTAssertEqual(link.startSeconds, 62)
        }
        for invalid in [
            "https://youtube.com.example.org/watch?v=M7lc1UVf-VE",
            "https://youtube.com@other.example/watch?v=M7lc1UVf-VE",
            "https://youtu.be/M7lc1UVf-V!",
            "https://youtube.com/playlist?list=M7lc1UVf-VE",
            "titube://watch?v=M7lc1UVf-VE-extra"
        ] {
            XCTAssertNil(SharedVideoLink(sharedText: invalid), invalid)
        }
    }

    @MainActor
    func testOpeningVideoURLExpandsPlayerAndAppliesTimestamp() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing"]
        app.launch()
        app.open(try XCTUnwrap(URL(string: "titube://watch?v=M7lc1UVf-VE&t=62")))
        XCTAssertTrue(app.buttons["player.minimize"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts["player.elapsed"].label, "01:02")
        XCTAssertTrue(app.staticTexts["Lofi — Morning Coffee"].exists)
    }
}
