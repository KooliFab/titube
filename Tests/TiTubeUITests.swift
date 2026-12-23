import XCTest

#if os(macOS)
final class TiTubeMacUITests: XCTestCase {
    @MainActor
    private func launchApp(arguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing"] + arguments + ["-AppleLanguages", "(en)"]
        app.launch()
        app.activate()
        if !app.windows.firstMatch.waitForExistence(timeout: 3) {
            app.typeKey("n", modifierFlags: .command)
        }
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 6))
        return app
    }

    @MainActor
    func testHomeReloadButtonAndShortcut() {
        let app = launchApp()
        let page = app.webViews.firstMatch
        let menu = page.buttons["Video Menu"]
        let save = page.buttons["Save to Watch Later"]
        XCTAssertTrue(menu.waitForExistence(timeout: 6))

        func verifyReload(_ reload: () -> Void) {
            menu.click()
            XCTAssertTrue(save.waitForExistence(timeout: 3))
            reload()
            XCTAssertTrue(save.waitForNonExistence(timeout: 5))
            XCTAssertTrue(menu.waitForExistence(timeout: 5))
        }

        verifyReload { app.buttons["Reload"].click() }
        verifyReload { app.typeKey("r", modifierFlags: .command) }
    }

    @MainActor
    func testKeyboardNavigationOpensTVAndDownloads() {
        let app = launchApp(arguments: ["--ui-testing-offline", "--ui-testing-tv"])
        app.typeKey("u", modifierFlags: .command)
        XCTAssertTrue(app.staticTexts["TV is idle"].waitForExistence(timeout: 8))
        app.buttons["Close"].click()
        app.typeKey("6", modifierFlags: .command)
        XCTAssertTrue(app.staticTexts["No downloads"].waitForExistence(timeout: 6))
    }
}
#else

final class TiTubeUITests: XCTestCase {
    @MainActor
    func testLaunchShowsVideoMusicLibraryAndToolbar() {
        let app = makeApp()
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Videos"].exists)
        XCTAssertTrue(app.tabBars.buttons["Music"].exists)
        XCTAssertTrue(app.tabBars.buttons["Library"].exists)
        XCTAssertTrue(app.buttons["navigation.settings"].exists)
        XCTAssertFalse(app.tabBars.buttons["TV"].exists)
        XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: 6))
        XCTAssertTrue(app.navigationBars.staticTexts["Videos"].exists)
    }

    @MainActor
    func testHomeRestoresTabsAndPlaysOnTap() {
        let app = makeApp()
        app.launchArguments += ["--ui-testing-home-tabs", "--ui-testing-tv"]
        app.launch()
        let bar = app.navigationBars
        let last = bar.buttons["videoTabs.tab.home-7"]
        XCTAssertTrue(last.waitForExistence(timeout: 6))
        XCTAssertTrue(last.isSelected)
        XCTAssertFalse(bar.staticTexts["Videos"].exists)
        XCTAssertFalse(app.buttons["player.minimize"].exists)
        XCTAssertTrue(app.buttons["navigation.tv"].isHittable)
        XCTAssertTrue(app.buttons["navigation.settings"].isHittable)
        XCTAssertTrue(last.isHittable)
        let first = bar.buttons["videoTabs.tab.home-1"]
        for _ in 0..<6 {
            if first.exists && first.isHittable { break }
            bar.scrollViews.firstMatch.swipeRight()
        }
        first.tap()
        XCTAssertTrue(app.buttons["player.minimize"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["player.playPause"].label, "Pause")
        minimizePlayer(app)
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertTrue(first.isSelected)
    }

    @MainActor
    func testClosingLastHomeTabRestoresTitle() {
        let app = openMockVideo()
        XCTAssertTrue(app.buttons["player.minimize"].waitForExistence(timeout: 5))
        minimizePlayer(app)
        let chip = app.navigationBars.buttons["videoTabs.tab.M7lc1UVf-VE"]
        XCTAssertTrue(chip.waitForExistence(timeout: 5))
        // The tab and its trailing close button form a single VoiceOver element.
        chip.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertTrue(app.navigationBars.staticTexts["Videos"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.webViews.firstMatch.exists)
    }

    @MainActor
    func testFeedActionsStartTVAndAppendWithoutOpeningLocalPlayer() {
        let app = makeApp()
        app.launchArguments += ["--ui-testing-tv", "--ui-testing-offline"]
        app.launch()
        let options = app.webViews.buttons.matching(identifier: "TiTube Actions")
        XCTAssertTrue(options.firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["navigation.tv"].exists)
        options.element(boundBy: 0).tap()
        app.buttons["Stream to TV…"].tap()
        let play = app.buttons["Play on TV"]
        XCTAssertTrue(play.waitForExistence(timeout: 5))
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true AND isHittable == true"), object: play)
        XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 5), .completed)
        play.tap()
        XCTAssertTrue(app.staticTexts["Video sent to TV."].waitForExistence(timeout: 6))
        app.buttons["Close"].tap()
        options.element(boundBy: 1).tap()
        app.buttons["Stream to TV…"].tap()
        app.buttons["Add to end of queue"].tap()
        XCTAssertTrue(app.staticTexts["Added to TV queue."].waitForExistence(timeout: 6))
        app.buttons["Close"].tap()

        let destination = app.buttons["ipad.tab.tv"].exists ? app.buttons["ipad.tab.tv"] : app.tabBars.buttons["TV"]
        destination.tap()
        let first = app.descendants(matching: .any)["tv.queue.0"].firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertTrue(first.label.contains("Home Menu Video"))
        XCTAssertFalse(app.buttons["player.minimize"].exists)
        app.buttons["Resume on this device"].tap()
        XCTAssertTrue(app.buttons["player.minimize"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testPartialPlaylistAndInterruptedTVTransfer() {
        let app = makeApp()
        app.launchArguments += ["--ui-testing-tv", "--ui-testing-offline", "--ui-testing-playlist"]
        app.launch()
        let music = app.buttons["ipad.tab.music"].exists ? app.buttons["ipad.tab.music"] : app.tabBars.buttons["Music"]
        music.tap()
        app.buttons["My Music"].tap()
        let playlist = app.buttons.containing(.staticText, identifier: "Walk").firstMatch
        XCTAssertTrue(playlist.waitForExistence(timeout: 5))
        playlist.tap()
        let download = app.buttons["music.download"]
        XCTAssertTrue(download.waitForExistence(timeout: 5))
        XCTAssertEqual(download.label, "Download 1 remaining")
        XCTAssertTrue(app.buttons["Play offline (2)"].exists)
        let send = app.buttons["Send playlist to TV…"]
        scrollToElement(send, in: app)
        send.tap()
        app.buttons["Play playlist on TV"].tap()
        XCTAssertTrue(app.staticTexts["Send interrupted · 1 of 3 confirmed."].waitForExistence(timeout: 8))
        app.buttons["Already received · continue"].tap()
        XCTAssertTrue(app.staticTexts["3 of 3 received."].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["tv.queue.0"].firstMatch.label.contains("Track 2"))
        XCTAssertTrue(app.descendants(matching: .any)["tv.queue.1"].firstMatch.label.contains("Track 3"))
        XCTAssertFalse(app.descendants(matching: .any)["tv.queue.2"].exists)
        app.buttons["Close"].tap()
        let tab = app.buttons["ipad.tab.tv"].exists ? app.buttons["ipad.tab.tv"] : app.tabBars.buttons["TV"]
        tab.tap()
        XCTAssertTrue(app.staticTexts["Playing on TV"].waitForExistence(timeout: 5))
        XCUIDevice.shared.press(.home)
        app.activate()
        let stop = app.buttons["Stop"]
        XCTAssertTrue(stop.waitForExistence(timeout: 5))
        scrollToElement(stop, in: app)
        stop.tap()
        let resume = app.buttons["Resume queue"]
        XCTAssertTrue(resume.waitForExistence(timeout: 5))
        resume.tap()
        XCTAssertTrue(app.staticTexts["Playing on TV"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["tv.queue.0"].firstMatch.label.contains("Track 3"))
    }

    @MainActor
    func testDownloadedPodcastOpensInMusicPlayer() {
        let app = makeApp()
        app.launchArguments.append("--ui-testing-offline")
        app.launch()
        let menu = app.webViews.buttons.matching(identifier: "TiTube Actions").firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 6))
        menu.tap()
        app.buttons["Download Audio Only"].tap()
        let library = app.buttons["ipad.tab.myVideos"].exists ? app.buttons["ipad.tab.myVideos"] : app.tabBars.buttons["Library"]
        library.tap()
        app.buttons["video.dQw4w9WgXcQ"].tap()
        XCTAssertTrue(app.buttons["music.player.playPause"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testTVActionsAtAccessibilityTextSize() throws {
        let app = makeApp()
        app.launchArguments += ["--ui-testing-tv", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        let menu = app.webViews.buttons.matching(identifier: "TiTube Actions").firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 8))
        menu.tap()
        let send = app.buttons["Stream to TV…"]
        scrollToElement(send, in: app)
        send.tap()
        let play = app.buttons["Play on TV"]
        XCTAssertTrue(play.waitForExistence(timeout: 5))
        scrollToElement(play, in: app)
        play.tap()
        XCTAssertTrue(app.staticTexts["Video sent to TV."].waitForExistence(timeout: 5))
        try app.performAccessibilityAudit(for: .sufficientElementDescription)
    }

    @MainActor
    func testTVPickerKeepsLocalPlaybackUntilHandoff() {
        let app = openMockVideo(extraArgs: ["--ui-testing-tv"])
        let cast = app.buttons["player.remoteTV"]
        XCTAssertTrue(cast.waitForExistence(timeout: 5))
        cast.tap()
        app.buttons["Close"].tap()
        XCTAssertEqual(app.buttons["player.playPause"].label, "Pause")
        cast.tap()
        app.buttons["Play on TV"].tap()
        XCTAssertTrue(app.staticTexts["Playback started on TV."].waitForExistence(timeout: 6))
        app.buttons["Close"].tap()
        XCTAssertEqual(app.buttons["player.playPause"].label, "Play")
    }

    @MainActor
    func testFrenchMusicLibraryAndOfflineAccess() {
        let app = makeApp()
        app.launchArguments = ["--ui-testing", "--ui-testing-tv", "--ui-testing-offline",
                               "-AppleLanguages", "(fr)", "-AppleLocale", "fr_FR", "-AppleInterfaceStyle", "Dark"]
        app.launch()
        app.tabBars.buttons["Musique"].tap()
        app.buttons["Ma musique"].tap()
        let card = app.buttons["music.library.downloads"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        XCTAssertTrue(card.label.contains("Hors connexion"))
        capture(app, name: "music-library-fr")
        card.tap()
        XCTAssertTrue(app.buttons["music.downloads.manage"].waitForExistence(timeout: 5))
        capture(app, name: "music-offline-fr")
    }

    @MainActor
    func testMusicOfflineCardAndSearchOverlay() {
        let app = makeApp()
        app.launchArguments += ["--ui-testing-tv", "--ui-testing-offline", "--ui-testing-playlist"]
        app.launch()
        app.tabBars.buttons["Music"].tap()
        app.buttons["My Music"].tap()
        let card = app.buttons["music.library.downloads"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        let search = app.buttons["music.searchButton"]
        let settings = app.buttons["navigation.settings"]
        XCTAssertTrue(search.isHittable && settings.isHittable)
        XCTAssertLessThan(search.frame.midX, settings.frame.midX)
        capture(app, name: "music-library-en")
        app.buttons["music.offline.play"].tap()
        XCTAssertTrue(app.buttons["music.miniExpand"].waitForExistence(timeout: 5))
        app.buttons["music.searchButton"].tap()
        let field = app.textFields["music.search.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("Neon Pulse\n")
        app.buttons["Artists"].tap()
        let artist = app.buttons.containing(.staticText, identifier: "Neon Pulse").firstMatch
        XCTAssertTrue(artist.waitForExistence(timeout: 5))
        artist.tap()
        let follow = app.buttons["music.artist.follow"]
        XCTAssertTrue(follow.waitForExistence(timeout: 5))
        follow.tap()
        XCTAssertTrue(app.buttons["Following"].exists || follow.label == "Following")
        let album = app.buttons.containing(.staticText, identifier: "Nightcall Sessions").firstMatch
        XCTAssertTrue(album.waitForExistence(timeout: 5))
        album.tap()
        XCTAssertTrue(app.staticTexts["Nightcall Sessions"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(follow.waitForExistence(timeout: 5))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertEqual(field.value as? String, "Neon Pulse")
        capture(app, name: "music-search-return")
        app.buttons["music.search.close"].tap()
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        card.tap()
        capture(app, name: "music-offline-en")
        app.buttons["music.downloads.manage"].tap()
        XCTAssertTrue(app.buttons["Select all"].waitForExistence(timeout: 5))
        capture(app, name: "music-management")
    }

    @MainActor
    func testMusicTabPlaysTrackShowsMiniBarAndExpandsToFullPlayer() {
        let app = makeApp()
        app.launch()
        if app.buttons["ipad.tab.music"].waitForExistence(timeout: 3) {
            app.buttons["ipad.tab.music"].tap()
        } else {
            app.tabBars.buttons["Music"].tap()
        }

        app.buttons["Discover"].tap()
        let playAll = app.buttons["music.quickPicks.playAll"]
        XCTAssertTrue(playAll.waitForExistence(timeout: 5))
        playAll.tap()

        let miniExpand = app.buttons["music.miniExpand"]
        XCTAssertTrue(miniExpand.waitForExistence(timeout: 5))
        miniExpand.tap()

        let minimize = app.buttons["music.player.minimize"]
        XCTAssertTrue(minimize.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["music.player.mode.song"].exists)
        XCTAssertTrue(app.buttons["music.player.mode.video"].exists)
        capture(app, name: "music-player")

        minimize.tap()
        XCTAssertTrue(miniExpand.waitForExistence(timeout: 5))
    }

    @MainActor
    func testMusicPlayerMarginsLeaveRoomForRoutingAndControls() {
        let app = makeApp()
        app.launchArguments += ["--ui-testing-tv", "--ui-testing-offline", "--ui-testing-playlist"]
        app.launch()
        let pad = app.buttons["ipad.tab.music"]
        (pad.exists ? pad : app.tabBars.buttons["Music"]).tap()
        app.buttons["My Music"].tap()
        let playlist = app.buttons.containing(.staticText, identifier: "Walk").firstMatch
        XCTAssertTrue(playlist.waitForExistence(timeout: 8))
        playlist.tap()
        let play = app.buttons["Play offline (2)"]
        XCTAssertTrue(play.waitForExistence(timeout: 5))
        play.tap()
        app.buttons["music.miniExpand"].tap()
        let videoMode = app.buttons["music.player.mode.video"]
        XCTAssertTrue(videoMode.waitForExistence(timeout: 5))
        let route = app.buttons["Stream to TV"]
        XCTAssertTrue(route.exists)
        XCTAssertFalse(videoMode.frame.insetBy(dx: -4, dy: -4).intersects(route.frame))
        XCTAssertEqual(app.buttons["music.player.minimize"].frame.width, route.frame.width, accuracy: 2)
        let window = app.windows.firstMatch.frame
        for id in ["music.player.moreOptions", "music.player.playPause", "music.drawer.Up Next"] {
            let control = app.buttons[id]
            XCTAssertTrue(control.isHittable, id)
            XCTAssertTrue(window.contains(control.frame), id)
        }
        videoMode.tap()
        let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true"), object: videoMode)
        XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 5), .completed)
    }

    @MainActor
    func testMusicOptionsRemainReachableAtAccessibilityTextSize() {
        let app = makeApp()
        app.launchArguments += ["--ui-testing-offline", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        let music = app.buttons["ipad.tab.music"].exists ? app.buttons["ipad.tab.music"] : app.tabBars.buttons["Music"]
        music.tap()
        app.buttons["Discover"].tap()
        let play = app.buttons["music.quickPicks.playAll"]
        scrollToElement(play, in: app)
        play.tap()
        app.buttons["music.miniExpand"].tap()

        let options = app.buttons["music.player.moreOptions"]
        scrollToElement(options, in: app)
        XCTAssertTrue(options.isHittable)
        XCTAssertTrue(app.buttons["music.player.offlineAudio"].exists)
        XCTAssertTrue(app.buttons["music.player.addPlaylist"].exists)
        options.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Speed")).firstMatch.waitForExistence(timeout: 5))
    }

    @MainActor
    func testSettingsOpensTakeoutPicker() {
        let app = makeApp()
        app.launch()
        app.buttons["navigation.settings"].tap()
        let importButton = app.buttons["settings.importCSV"].firstMatch
        if !importButton.exists { app.swipeUp() }
        XCTAssertTrue(importButton.waitForExistence(timeout: 5))
        importButton.tap()
        let cancel = app.buttons.matching(NSPredicate(format: "label IN %@", ["Cancel", "Annuler"])).firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 8))
        cancel.tap()
        XCTAssertTrue(app.navigationBars["Settings"].exists)
    }

    @MainActor
    func testEmptyWatchLaterAndSegmentsNeverFreeze() {
        let app = makeApp()
        app.launchArguments.append("--ui-testing-offline")
        app.launch()
        app.tabBars.buttons["Library"].tap()
        XCTAssertTrue(app.staticTexts["No downloads"].waitForExistence(timeout: 5))

        app.buttons["Watch Later"].tap()
        XCTAssertTrue(app.staticTexts["No saved videos"].waitForExistence(timeout: 5))

        app.buttons["Downloads"].tap()
        XCTAssertTrue(app.staticTexts["No downloads"].waitForExistence(timeout: 5))

        app.buttons["History"].tap()
        XCTAssertTrue(app.staticTexts["No watched videos"].waitForExistence(timeout: 5))

        app.tabBars.buttons["Videos"].tap()
        XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: 5))
    }

    @MainActor
    func testPlaybackAddsHistoryAndVideoCanBeSavedForLater() {
        let app = openMockVideo()
        let videoID = "video.M7lc1UVf-VE"

        let bookmark = app.buttons["player.watchLater"]
        XCTAssertTrue(bookmark.waitForExistence(timeout: 5))
        bookmark.tap()
        XCTAssertTrue(bookmark.label.contains("Remove"))
        minimizePlayer(app)
        app.buttons["player.close"].tap()
        app.tabBars.buttons["Library"].tap()

        XCTAssertTrue(app.buttons[videoID].waitForExistence(timeout: 5))
        app.buttons["Watch Later"].tap()
        XCTAssertTrue(app.buttons[videoID].waitForExistence(timeout: 5))
        app.buttons[videoID].tap()
        XCTAssertTrue(bookmark.waitForExistence(timeout: 5))
        bookmark.tap()
        minimizePlayer(app)
        app.buttons["player.close"].tap()
        XCTAssertTrue(app.staticTexts["No saved videos"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testWatchLaterShowsAllVideosWhenSwitchingToGrid() throws {
        let app = makeApp()
        app.launch()
        let isPad = app.buttons["ipad.tab.myVideos"].waitForExistence(timeout: 3)
        let ids = isPad
            ? [
                "M7lc1UVf-VE", "dQw4w9WgXcQ", "9bZkp7q19f0",
                "kJQP7kiw5Fk", "JGwWNGJdvx8", "OPf0YbXqDm0",
                "fJ9rUzIMcZQ", "YQHsXMglC9A", "RgKAFK5djSk",
                "60ItHLz5WEA"
            ]
            : [
                "M7lc1UVf-VE", "dQw4w9WgXcQ", "9bZkp7q19f0",
                "kJQP7kiw5Fk", "JGwWNGJdvx8", "OPf0YbXqDm0"
            ]

        if isPad {
            app.buttons["ipad.tab.search"].tap()
        } else {
            app.tabBars.buttons["Library"].tap()
            app.buttons["Watch Later"].tap()
        }

        for id in ids {
            if isPad {
                let field = app.textFields["search.dedicatedField"]
                XCTAssertTrue(field.waitForExistence(timeout: 5))
                field.tap()
                field.typeText("https://youtu.be/\(id)\n")
            } else {
                let openLink = app.buttons["myVideos.openLink"]
                XCTAssertTrue(openLink.waitForExistence(timeout: 5))
                openLink.tap()
                let field = app.alerts.textFields.firstMatch
                XCTAssertTrue(field.waitForExistence(timeout: 5))
                field.typeText("https://youtu.be/\(id)")
                app.alerts.buttons["Open"].tap()
            }

            let bookmark = app.buttons["player.watchLater"]
            XCTAssertTrue(bookmark.waitForExistence(timeout: 6), "Bookmark missing for \(id)")
            bookmark.tap()
            minimizePlayer(app)
            let close = app.buttons["player.close"]
            XCTAssertTrue(close.waitForExistence(timeout: 5))
            close.tap()
        }

        if isPad {
            app.buttons["ipad.tab.myVideos"].tap()
            app.buttons["Watch Later"].tap()
        }

        let first = app.buttons["video.\(ids.last!)"]
        XCTAssertTrue(first.waitForExistence(timeout: 5), "Watch Later videos should remain visible after switching to grid.")
        for id in ids {
            XCTAssertTrue(app.buttons["video.\(id)"].exists, "Missing video in Watch Later: \(id)")
        }

        // Swipe left on a grid card to remove it from Watch Later
        let targetID = ids.last!
        let targetCard = app.buttons["video.\(targetID)"]
        let start = targetCard.coordinate(withNormalizedOffset: CGVector(dx: 0.90, dy: 0.5))
        let end = targetCard.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: end)
        let removeButton = app.buttons["watchLater.remove.\(targetID)"]
        if removeButton.waitForExistence(timeout: 1.5) {
            removeButton.tap()
        }
        let removed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"),
            object: targetCard
        )
        XCTAssertEqual(XCTWaiter.wait(for: [removed], timeout: 5), .completed, "Swiping left should remove the video from the grid.")
    }

    @MainActor
    func testHomeWatchLaterActionsSaveVideosToWatchLaterTab() {
        let app = makeApp()
        app.launch()
        let page = app.webViews.firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 6))

        // 1) Hover Watch Later button nested inside a video link must save without opening the player
        let hoverSave = page.buttons["Watch Later"]
        XCTAssertTrue(hoverSave.waitForExistence(timeout: 5))
        hoverSave.tap()
        let confirmation = app.staticTexts["Added to Watch Later"]
        XCTAssertTrue(confirmation.waitForExistence(timeout: 4))
        XCTAssertTrue(confirmation.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.buttons["player.minimize"].exists)

        // 2) Detached 3-dot menu Watch Later action must resolve the card opened before the sheet
        let menuButton = page.buttons["Video Menu"]
        XCTAssertTrue(menuButton.waitForExistence(timeout: 5))
        menuButton.tap()
        let sheetSave = page.buttons["Save to Watch Later"]
        XCTAssertTrue(sheetSave.waitForExistence(timeout: 5))
        sheetSave.tap()

        let isPad = app.buttons["ipad.tab.myVideos"].exists
        let libraryTab = isPad ? app.buttons["ipad.tab.myVideos"] : app.tabBars.buttons["Library"]
        let videoTab = isPad ? app.buttons["ipad.tab.home"] : app.tabBars.buttons["Videos"]
        libraryTab.tap()
        videoTab.tap()
        XCTAssertTrue(page.waitForExistence(timeout: 5))
        XCTAssertTrue(confirmation.waitForNonExistence(timeout: 5))

        libraryTab.tap()
        app.segmentedControls["myVideos.segment"].buttons["Watch Later"].tap()

        XCTAssertTrue(app.buttons["video.dQw4w9WgXcQ"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["video.9bZkp7q19f0"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testSelectedVideoCanBeSavedAt144pAndOpenedFromOfflineLibrary() {
        let app = openMockVideo(extraArgs: ["--ui-testing-offline"])
        let video = app.buttons["video.M7lc1UVf-VE"]

        let save = app.buttons["player.offline"]
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        save.tap()
        app.buttons["Very compact · 144p max"].tap()
        XCTAssertTrue(app.staticTexts["Saved offline"].waitForExistence(timeout: 5))
        minimizePlayer(app)
        app.buttons["player.close"].tap()

        app.tabBars.buttons["Library"].tap()
        app.buttons["Downloads"].tap()
        XCTAssertTrue(video.waitForExistence(timeout: 5))
        video.tap()
        XCTAssertTrue(app.buttons["player.minimize"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testDownloadProgressIsVisibleInThePlayerAndOfflineLibrary() {
        let app = openMockVideo(extraArgs: ["--ui-testing-offline", "--ui-testing-offline-progress"])
        let save = app.buttons["player.offline"]
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        save.tap()
        app.buttons["Compact · 480p max"].tap()
        XCTAssertTrue(app.progressIndicators["player.offline.progress"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Downloading · 45%"].exists)

        minimizePlayer(app)
        app.tabBars.buttons["Library"].tap()
        app.buttons["Downloads"].tap()
        XCTAssertTrue(app.progressIndicators["offline.progress"].waitForExistence(timeout: 5))
        app.buttons["Cancel"].tap()
        XCTAssertFalse(app.progressIndicators["offline.progress"].exists)
    }

    @MainActor
    func testVideoControlsAutoHideAndRevealOnTap() {
        let app = openMockVideo()
        let minimize = app.buttons["player.minimize"]
        XCTAssertTrue(minimize.waitForExistence(timeout: 5))

        let hidden = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"),
            object: minimize
        )
        XCTAssertEqual(XCTWaiter.wait(for: [hidden], timeout: 6), .completed, "Playback controls should auto-hide.")

        let surface = app.buttons["player.videoSurface"]
        XCTAssertTrue(surface.exists)
        surface.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(minimize.waitForExistence(timeout: 3), "Tapping the video should reveal controls.")
    }

    @MainActor
    func testHorizontalSwipeOnVideoSeeksForwardAndBackward() {
        let app = openMockVideo()
        let surface = app.buttons["player.videoSurface"]
        let elapsed = app.staticTexts["player.elapsed"]
        XCTAssertTrue(surface.waitForExistence(timeout: 5))
        XCTAssertTrue(elapsed.waitForExistence(timeout: 5))
        XCTAssertEqual(elapsed.label, "00:00")

        // Swipe left-to-right on the middle of the video to advance
        let left = surface.coordinate(withNormalizedOffset: CGVector(dx: 0.20, dy: 0.50))
        let right = surface.coordinate(withNormalizedOffset: CGVector(dx: 0.80, dy: 0.50))
        left.press(forDuration: 0.05, thenDragTo: right)
        let afterForward = elapsedSeconds(elapsed.label)
        XCTAssertGreaterThanOrEqual(afterForward, 15, "Left-to-right swipe should seek forward: \(elapsed.label)")

        // Swipe right-to-left to rewind
        right.press(forDuration: 0.05, thenDragTo: surface.coordinate(withNormalizedOffset: CGVector(dx: 0.40, dy: 0.50)))
        let afterBackward = elapsedSeconds(elapsed.label)
        XCTAssertLessThan(afterBackward, afterForward - 5, "Right-to-left swipe should seek backward: \(elapsed.label)")
    }

    @MainActor
    func testYouTubeSubscriptionsSyncFromSettings() {
        let app = makeApp()
        app.launchArguments += ["--ui-testing-google", "--ui-testing-youtube-browser"]
        app.launch()
        let connect = app.buttons["youtube.connection.continue"]
        let webPage = app.webViews.firstMatch
        let signIn = app.buttons["youtube.signIn"]
        let activeChannel = app.descendants(matching: .any)["youtube.activeChannel"]

        XCTAssertTrue(webPage.waitForExistence(timeout: 6))

        app.buttons["navigation.settings"].tap()
        scrollToElement(signIn, in: app)
        signIn.tap()
        XCTAssertTrue(connect.waitForExistence(timeout: 5))
        connect.tap()
        XCTAssertTrue(webPage.waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["In YouTube, sign in with the same Google account and select \"Personal Channel\"."].exists)

        app.buttons["navigation.settings"].tap()
        scrollToElement(activeChannel, in: app)
        XCTAssertEqual(activeChannel.value as? String, "Personal Channel")
        let disconnect = app.buttons["Sign Out"]
        scrollToElement(disconnect, in: app)
        disconnect.tap()
        XCTAssertTrue(signIn.waitForExistence(timeout: 5))
    }

    @MainActor
    func testKeepPlayerWhileBrowsingTabs() {
        let app = openMockVideo()
        let minimize = app.buttons["player.minimize"]
        XCTAssertTrue(minimize.waitForExistence(timeout: 5))
        capture(app, name: "Full-screen player")
        minimize.tap()

        let expand = app.buttons["player.expand"]
        XCTAssertTrue(expand.waitForExistence(timeout: 5))
        capture(app, name: "Floating mini-player")
        app.tabBars.buttons["Library"].tap()
        XCTAssertTrue(expand.exists)
        app.tabBars.buttons["Music"].tap()
        XCTAssertTrue(expand.exists)
        app.tabBars.buttons["Videos"].tap()
        expand.tap()

        XCTAssertTrue(minimize.waitForExistence(timeout: 5))
        minimize.tap()
        let close = app.buttons["player.close"]
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        close.tap()
        XCTAssertTrue(NSPredicate(format: "exists == false").evaluate(with: close) ||
                      XCTWaiter.wait(for: [XCTNSPredicateExpectation(
                          predicate: NSPredicate(format: "exists == false"), object: close
                      )], timeout: 4) == .completed)
    }

    @MainActor
    func testPlaybackTimelineSeeksWithTapAndDrag() {
        let app = openMockVideo()
        let slider = app.sliders["player.position"]
        let elapsed = app.staticTexts["player.elapsed"]
        XCTAssertTrue(slider.waitForExistence(timeout: 5))
        XCTAssertEqual(elapsed.label, "00:00")

        let middle = slider.coordinate(withNormalizedOffset: CGVector(dx: 0.60, dy: 0.5))
        middle.tap()
        let afterTap = elapsedSeconds(elapsed.label)
        XCTAssertTrue((70...115).contains(afterTap), "Tapping the timeline should seek playback: \(elapsed.label)")

        let start = afterTap > 70 ? middle : slider.coordinate(withNormalizedOffset: CGVector(dx: 0.04, dy: 0.5))
        start.press(forDuration: 0.08, thenDragTo: slider.coordinate(withNormalizedOffset: CGVector(dx: 0.30, dy: 0.5)))
        let afterDrag = elapsedSeconds(elapsed.label)
        XCTAssertTrue((20...65).contains(afterDrag) && afterDrag < afterTap - 20,
                      "Dragging should seek backward: \(elapsed.label)")
    }

    @MainActor
    func testPlaybackSettingsChangeSpeedAndLanguage() {
        let app = openMockVideo()
        let settings = app.buttons["player.settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        settings.tap()
        app.buttons["Speed"].tap()
        app.buttons["2×"].tap()
        XCTAssertTrue((settings.value as? String)?.contains("2×") == true)

        settings.tap()
        app.buttons["Audio track"].tap()
        app.buttons["French"].tap()
        let switched = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS 'French'"), object: settings)
        XCTAssertEqual(XCTWaiter.wait(for: [switched], timeout: 3), .completed, "Settings: \(settings.value as? String ?? "")")
    }

    @MainActor
    func testDirectSpeedAndLanguageControlsAndRemovedSkipButtons() {
        let app = openMockVideo()
        let settings = app.buttons["player.settings"]
        let speed1x = app.buttons["player.speed.1x"]
        let speed2x = app.buttons["player.speed.2x"]
        let audioOG = app.buttons["player.audio.og"]
        let audioFR = app.buttons["player.audio.fr"]

        XCTAssertTrue(speed1x.waitForExistence(timeout: 5))
        XCTAssertTrue(speed2x.exists)
        XCTAssertTrue(audioOG.exists)
        XCTAssertTrue(audioFR.exists)
        XCTAssertFalse(app.buttons["player.back"].exists)
        XCTAssertFalse(app.buttons["player.forward"].exists)

        speed2x.tap()
        XCTAssertTrue((settings.value as? String)?.contains("2×") == true)
        speed1x.tap()
        XCTAssertTrue((settings.value as? String)?.contains("1×") == true)

        audioFR.tap()
        XCTAssertTrue((settings.value as? String)?.contains("French") == true)
        audioOG.tap()
        XCTAssertTrue((settings.value as? String)?.contains("English") == true)
    }

    @MainActor
    func testPlaybackSettingsTurnSubtitlesOffAndRestoreAutomatic() {
        let app = openMockVideo()
        let settings = app.buttons["player.settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        settings.tap()
        app.buttons["Subtitles"].tap()
        app.buttons["Off"].tap()
        XCTAssertTrue((settings.value as? String)?.contains("Subtitles off") == true)

        settings.tap()
        app.buttons["Subtitles"].tap()
        app.buttons["Auto"].tap()
        XCTAssertTrue((settings.value as? String)?.contains("Auto subtitles") == true)
    }

    @MainActor
    private func scrollToElement(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<5 where !element.exists || !element.isHittable {
            app.swipeUp()
        }
    }

    @MainActor
    private func minimizePlayer(_ app: XCUIApplication) {
        let minimize = app.buttons["player.minimize"]
        if !minimize.exists || !minimize.isHittable {
            app.buttons["player.videoSurface"]
                .coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .tap()
            XCTAssertTrue(minimize.waitForExistence(timeout: 3))
        }
        minimize.tap()
    }

    @MainActor
    private func openMockVideo(extraArgs: [String] = []) -> XCUIApplication {
        let app = makeApp()
        app.launchArguments += extraArgs
        app.launch()
        let page = app.webViews.firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 6))
        let classic = page.links["Classic Video"]
        XCTAssertTrue(classic.waitForExistence(timeout: 6))
        classic.tap()
        return app
    }

    @MainActor
    func testLiveAppAuditTour() throws {
        guard ProcessInfo.processInfo.environment["TITUBE_LIVE_AUDIT"] != nil else {
            throw XCTSkip("Set TITUBE_LIVE_AUDIT=1 to run the live device audit.")
        }

        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        defer { app.terminate() }

        let isPad = app.buttons["ipad.tab.music"].waitForExistence(timeout: 5)
        var logs: [String] = []
        func log(_ line: String) {
            logs.append(line)
            print("[AUDIT] \(line)")
        }
        func snap(_ name: String) {
            RunLoop.current.run(until: Date().addingTimeInterval(0.8))
            if isPad {
                let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
                attachment.name = name
                attachment.lifetime = .keepAlways
                add(attachment)
            } else {
                capture(app, name: name)
            }
        }

        log("Device shell: \(isPad ? "iPad Floating Capsule" : "iPhone Compact TabBar")")
        log("Window frame: \(app.windows.firstMatch.frame)")

        // 01. Home
        let webLoaded = app.webViews.firstMatch.waitForExistence(timeout: 8)
        log("01 Home webView exists: \(webLoaded)")
        if isPad {
            let ids = ["ipad.tab.home", "ipad.tab.music", "ipad.tab.search", "ipad.tab.myVideos", "navigation.settings"]
            for id in ids {
                let b = app.buttons[id]
                log("  Tab \(id): exists=\(b.exists) frame=\(b.exists ? "\(b.frame)" : "n/a")")
            }
        } else {
            for title in ["Videos", "Music", "Library"] {
                let b = app.tabBars.buttons[title]
                log("  Tab \(title): exists=\(b.exists) frame=\(b.exists ? "\(b.frame)" : "n/a")")
            }
        }
        RunLoop.current.run(until: Date().addingTimeInterval(2.5))
        snap("01_home")

        // 02. Music Tab — Discover
        if isPad {
            app.buttons["ipad.tab.music"].tap()
        } else {
            app.tabBars.buttons["Music"].tap()
        }
        app.buttons["Discover"].tap()
        let playAll = app.buttons["music.quickPicks.playAll"]
        let loadedQuickPicks = playAll.waitForExistence(timeout: 12)
        log("02 Music Discover QuickPicks loaded: \(loadedQuickPicks)")
        let errorBanner = app.staticTexts["Online catalog unavailable"]
        if errorBanner.exists {
            log("  [BUG] Music home error banner visible!")
        }
        let trackButtons = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'music.track.'"))
        log("  Visible music.track.* count: \(trackButtons.count)")
        let moodButtons = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'music.mood.'"))
        log("  Visible music.mood.* count: \(moodButtons.count)")
        snap("02_music_discover_top")

        // 03. Scroll down on Discover
        app.swipeUp()
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        snap("03_music_discover_scrolled")
        app.swipeDown()
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))

        // 04. Tap a mood chip (2nd mood chip if present)
        if moodButtons.count > 1 {
            let secondMood = moodButtons.element(boundBy: 1)
            log("04 Tapping mood chip: \(secondMood.label) (\(secondMood.identifier))")
            secondMood.tap()
            RunLoop.current.run(until: Date().addingTimeInterval(4.0))
            log("  After mood switch — errorBanner=\(errorBanner.exists), tracks=\(trackButtons.count)")
            snap("04_music_mood")
            // Return to "All"
            if app.buttons["music.mood.all"].exists {
                app.buttons["music.mood.all"].tap()
                RunLoop.current.run(until: Date().addingTimeInterval(2.0))
            }
        }

        // 05. Music Search + Artist Detail + Launch Track
        let searchBtn = app.buttons["music.searchButton"]
        if searchBtn.waitForExistence(timeout: 4) {
            searchBtn.tap()
            let field = app.textFields["music.search.field"]
            if field.waitForExistence(timeout: 5) {
                field.tap()
                field.typeText("Daft Punk\n")
                RunLoop.current.run(until: Date().addingTimeInterval(4.5))
                let searchTracks = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'music.track.'"))
                log("05 Music Search 'Daft Punk' tracks found: \(searchTracks.count)")
                snap("05_music_search")

                // Launch a real song (e.g., "Within" or first track)
                if searchTracks.count > 0 {
                    let firstTrack = searchTracks.element(boundBy: 0)
                    log("  Launching search track: \(firstTrack.identifier) label=\(firstTrack.label)")
                    firstTrack.tap()
                    RunLoop.current.run(until: Date().addingTimeInterval(3.5))
                }
            } else {
                log("  [BUG] music.search.field did not appear")
            }
            // Go back to Music root
            let backBtn = app.navigationBars.buttons.element(boundBy: 0)
            if backBtn.exists && backBtn.isHittable { backBtn.tap() }
            RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        } else {
            log("  [BUG] music.searchButton not found")
        }

        // 06. Docked Mini-Player diagnostic + tap to expand!
        let miniExpand = app.buttons["music.miniExpand"]
        let miniContainer = app.descendants(matching: .any).matching(identifier: "music.miniPlayer")
        log("06 miniExpand exists=\(miniExpand.exists), miniPlayer descendants count=\(miniContainer.count)")
        for i in 0..<min(miniContainer.count, 8) {
            let el = miniContainer.element(boundBy: i)
            log("  miniPlayer[\(i)]: type=\(el.elementType.rawValue) id=\(el.identifier) label=\(el.label) frame=\(el.frame)")
        }
        snap("06_music_mini_bar")

        // Expand Full-Screen Music Player (using miniExpand, or miniPlayer button, or direct tap on bar)
        var didTapExpand = false
        if miniExpand.exists && miniExpand.isHittable {
            miniExpand.tap()
            didTapExpand = true
        } else {
            let expandByLabel = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Expand music player'")).firstMatch
            if expandByLabel.exists && expandByLabel.isHittable {
                log("  [BUG] music.miniExpand ID missing, had to match by label: \(expandByLabel.identifier) / \(expandByLabel.label)")
                expandByLabel.tap()
                didTapExpand = true
            } else {
                log("  [BUG] Could not find miniExpand by ID or label — tapping coordinate on mini bar")
                let win = app.windows.firstMatch
                let yRatio: CGFloat = isPad ? 0.855 : 0.825
                win.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: yRatio)).tap()
                didTapExpand = true
            }
        }

        // 07. Full-Screen Music Player (Song mode)
        if didTapExpand {
            let minimize = app.buttons["music.player.minimize"]
            let expanded = minimize.waitForExistence(timeout: 5)
            log("07 Full-screen music player expanded: \(expanded)")
            if !expanded {
                let anyFull = app.descendants(matching: .any).matching(identifier: "music.fullPlayer")
                log("  music.fullPlayer descendants count: \(anyFull.count)")
                for i in 0..<min(anyFull.count, 10) {
                    let el = anyFull.element(boundBy: i)
                    log("    fullPlayer[\(i)]: type=\(el.elementType.rawValue) label=\(el.label) frame=\(el.frame)")
                }
            }
            let scrubber = app.sliders["music.player.scrubber"].exists
                ? app.sliders["music.player.scrubber"]
                : app.sliders.firstMatch
            let valBefore = scrubber.exists ? (scrubber.value as? String ?? "nil") : "missing"
            let songDurationText = app.staticTexts["music.player.duration"].exists ? app.staticTexts["music.player.duration"].label : "missing"
            RunLoop.current.run(until: Date().addingTimeInterval(4.5))
            let valAfter = scrubber.exists ? (scrubber.value as? String ?? "nil") : "missing"
            log("  Playback progress check: before=\(valBefore) after4.5s=\(valAfter) songDuration=\(songDurationText)")
            snap("07_music_full_song")

            // Like current track
            let likeBtn = app.buttons["music.player.like"].exists
                ? app.buttons["music.player.like"]
                : app.buttons.matching(NSPredicate(format: "label CONTAINS 'Like' OR label CONTAINS 'liked tracks'")).firstMatch
            if likeBtn.exists && likeBtn.isHittable {
                likeBtn.tap()
                RunLoop.current.run(until: Date().addingTimeInterval(0.4))
            }

            // 08. Switch Song -> Video mode
            let videoModeBtn = app.buttons["music.player.mode.video"].exists
                ? app.buttons["music.player.mode.video"]
                : app.buttons["Video"]
            if videoModeBtn.exists && videoModeBtn.isHittable {
                videoModeBtn.tap()
                RunLoop.current.run(until: Date().addingTimeInterval(5.5))
                let videoDurationText = app.staticTexts["music.player.duration"].exists ? app.staticTexts["music.player.duration"].label : "missing"
                log("08 Switched to Video mode inside music player (videoDuration=\(videoDurationText))")
                snap("08_music_full_video")
                let songModeBtn = app.buttons["music.player.mode.song"].exists
                    ? app.buttons["music.player.mode.song"]
                    : app.buttons["Track"]
                if songModeBtn.exists && songModeBtn.isHittable {
                    songModeBtn.tap()
                    RunLoop.current.run(until: Date().addingTimeInterval(1.5))
                }
            }

            // 09-11. Drawer: Up Next / Lyrics / Related
            let queueTab = app.buttons["music.drawer.Up Next"].exists
                ? app.buttons["music.drawer.Up Next"]
                : app.buttons["UP NEXT"]
            if queueTab.exists && queueTab.isHittable {
                queueTab.tap()
                RunLoop.current.run(until: Date().addingTimeInterval(1.5))
                snap("09_music_drawer_queue")

                if app.buttons["Lyrics"].exists {
                    app.buttons["Lyrics"].tap()
                    RunLoop.current.run(until: Date().addingTimeInterval(4.5))
                    snap("10_music_drawer_lyrics")
                }
                if app.buttons["Related"].exists {
                    app.buttons["Related"].tap()
                    RunLoop.current.run(until: Date().addingTimeInterval(4.5))
                    snap("11_music_drawer_related")
                }
                if app.buttons["Close"].exists {
                    app.buttons["Close"].tap()
                    RunLoop.current.run(until: Date().addingTimeInterval(0.6))
                }
            } else {
                log("  [BUG] Drawer tab Up Next not found")
            }

            // Minimize back to mini bar
            let minBtn = minimize.exists
                ? minimize
                : app.buttons["Minimize music player"]
            if minBtn.exists && minBtn.isHittable {
                minBtn.tap()
                RunLoop.current.run(until: Date().addingTimeInterval(0.8))
            }
        }

        // 11b. Open a real featured playlist from Discover
        let playlists = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'music.playlist.'"))
        log("11b Featured playlists visible: \(playlists.count)")
        if playlists.count > 0 && playlists.element(boundBy: 0).isHittable {
            let pl = playlists.element(boundBy: 0)
            log("  Opening playlist: \(pl.identifier) label=\(pl.label)")
            pl.tap()
            RunLoop.current.run(until: Date().addingTimeInterval(4.0))
            let plTracks = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'music.track.'"))
            log("  Playlist tracks loaded: \(plTracks.count)")
            snap("11b_music_playlist_detail")
            let backBtn = app.navigationBars.buttons.element(boundBy: 0)
            if backBtn.exists && backBtn.isHittable { backBtn.tap() }
            RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        }

        // 12. Music Library
        if app.buttons["Library"].exists {
            app.buttons["Library"].tap()
            RunLoop.current.run(until: Date().addingTimeInterval(1.0))
            log("12 Music Library opened")
            snap("12_music_library")
        }

        // 13. Library (with mini-player still active!)
        if isPad {
            app.buttons["ipad.tab.myVideos"].tap()
        } else {
            app.tabBars.buttons["Library"].tap()
        }
        RunLoop.current.run(until: Date().addingTimeInterval(1.2))
        log("13 Library with music mini-player active")
        snap("13_my_videos_with_mini")

        // 14. Settings
        app.buttons["navigation.settings"].tap()
        RunLoop.current.run(until: Date().addingTimeInterval(1.2))
        log("14 Settings")
        snap("14_settings")
        app.buttons["Done"].tap()

        // 15. iPad dedicated Search tab check
        if isPad {
            app.buttons["ipad.tab.search"].tap()
            RunLoop.current.run(until: Date().addingTimeInterval(1.2))
            log("15 iPad Search tab")
            snap("15_ipad_search")
        }

        // Attach audit log
        let reportAttachment = XCTAttachment(string: logs.joined(separator: "\n"))
        reportAttachment.name = "audit_log.txt"
        reportAttachment.lifetime = .keepAlways
        add(reportAttachment)
    }

    @MainActor
    func testLiveOriginalTitleInPlayerAndMiniPlayer() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let id = environment["TITUBE_LIVE_TITLE_VIDEO"],
              let title = environment["TITUBE_LIVE_ORIGINAL_TITLE"] else {
            throw XCTSkip("Set TITUBE_LIVE_TITLE_VIDEO and TITUBE_LIVE_ORIGINAL_TITLE to test title translation.")
        }
        let app = makeLiveApp(id, forceWeb: false)
        if let secondID = environment["TITUBE_LIVE_BACKGROUND_VIDEO"] {
            app.launchArguments += ["--ui-testing-background-video", secondID]
        }
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.staticTexts[title].firstMatch.waitForExistence(timeout: 16))
        if let secondID = environment["TITUBE_LIVE_BACKGROUND_VIDEO"],
           let secondTitle = environment["TITUBE_LIVE_BACKGROUND_TITLE"] {
            for (videoID, expected) in [(id, title), (secondID, secondTitle)] {
                let tab = app.buttons["videoTabs.tab." + videoID]
                let named = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", expected), object: tab)
                XCTAssertEqual(XCTWaiter.wait(for: [named], timeout: 8), .completed)
            }
        }
        minimizePlayer(app)
        let expand = app.buttons["player.expand"]
        XCTAssertTrue(expand.waitForExistence(timeout: 5))
        XCTAssertTrue(expand.label.contains(title), expand.label)
    }

    @MainActor
    func testLiveFrenchOriginalStartsInFrench() throws {
        guard let id = ProcessInfo.processInfo.environment["TITUBE_LIVE_FRENCH_ORIGINAL_VIDEO"] else {
            throw XCTSkip("Set TITUBE_LIVE_FRENCH_ORIGINAL_VIDEO to a French video with an English dub.")
        }
        let app = makeLiveApp(id, forceWeb: false)
        app.launch()
        defer { app.terminate() }

        let settings = app.buttons["player.settings"]
        let french = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value CONTAINS[cd] 'French' OR value CONTAINS[cd] 'Français'"),
            object: settings
        )
        XCTAssertEqual(XCTWaiter.wait(for: [french], timeout: 20), .completed)
        XCTAssertTrue(app.buttons["player.pip"].exists)
        XCTAssertFalse(app.buttons["player.audio.og"].exists)
        XCTAssertFalse(app.buttons["player.audio.fr"].exists)
    }

    @MainActor
    func testLiveNativePlayback() throws {
        guard let id = ProcessInfo.processInfo.environment["TITUBE_LIVE_NATIVE_VIDEO"] else {
            throw XCTSkip("Set TITUBE_LIVE_NATIVE_VIDEO to verify a real YouTube video.")
        }
        verifyLivePlayback(id, forceWeb: false)
    }

    @MainActor
    func testLiveNativePlaybackContinuesInBackground() throws {
        guard let id = ProcessInfo.processInfo.environment["TITUBE_LIVE_NATIVE_VIDEO"] else {
            throw XCTSkip("Set TITUBE_LIVE_NATIVE_VIDEO to verify background playback.")
        }
        let app = makeLiveApp(id, forceWeb: false)
        app.launch()
        defer { app.terminate() }

        let elapsed = app.staticTexts["player.elapsed"]
        XCTAssertTrue(elapsed.waitForExistence(timeout: 8))
        let firstTick = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label != %@", elapsed.label), object: elapsed
        )
        XCTAssertEqual(XCTWaiter.wait(for: [firstTick], timeout: 15), .completed)
        XCTAssertTrue(app.buttons["player.pip"].exists)
        let before = elapsedSeconds(elapsed.label)
        XCUIDevice.shared.press(.home)
        RunLoop.current.run(until: Date().addingTimeInterval(5))
        app.activate()
        XCTAssertTrue(elapsed.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(elapsedSeconds(elapsed.label) - before, 4)
    }

    @MainActor
    func testLiveNativePictureInPicture() throws {
        #if targetEnvironment(simulator)
        throw XCTSkip("Picture in Picture is verified on a physical iPhone.")
        #else
        guard let id = ProcessInfo.processInfo.environment["TITUBE_LIVE_NATIVE_VIDEO"] else {
            throw XCTSkip("Set TITUBE_LIVE_NATIVE_VIDEO to verify Picture in Picture.")
        }
        let app = makeLiveApp(id, forceWeb: false)
        app.launch()
        defer { app.terminate() }

        let button = app.buttons["player.pip"]
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: button)
        guard XCTWaiter.wait(for: [ready], timeout: 15) == .completed else {
            XCTFail("Picture in Picture did not become available.")
            return
        }
        let minimizedLabel = "Return to app"
        button.tap()
        let started = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@", minimizedLabel), object: button
        )
        XCTAssertEqual(XCTWaiter.wait(for: [started], timeout: 8), .completed)
        #endif
    }

    @MainActor
    func testLiveWebPlayback() throws {
        guard let value = ProcessInfo.processInfo.environment["TITUBE_LIVE_WEB_VIDEOS"] else {
            throw XCTSkip("Set TITUBE_LIVE_WEB_VIDEOS to verify the live web fallback player.")
        }
        let ids = value.split(separator: ",").map(String.init)
        XCTAssertFalse(ids.isEmpty)
        let runs = Int(ProcessInfo.processInfo.environment["TITUBE_LIVE_WEB_RUNS"] ?? "1") ?? 1
        for id in ids {
            for _ in 0..<max(1, runs) {
                verifyLivePlayback(id, forceWeb: true)
            }
        }
    }

    @MainActor
    func testLiveWebAudioAndSpeed() throws {
        guard let id = ProcessInfo.processInfo.environment["TITUBE_LIVE_DUBBED_VIDEO"] else {
            throw XCTSkip("Set TITUBE_LIVE_DUBBED_VIDEO to test a dubbed video.")
        }
        let app = makeLiveApp(id, forceWeb: true)
        app.launch()
        defer { app.terminate() }

        let elapsed = app.staticTexts["player.elapsed"]
        XCTAssertTrue(elapsed.waitForExistence(timeout: 8))
        let started = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label != %@", "00:00"), object: elapsed
        )
        XCTAssertEqual(XCTWaiter.wait(for: [started], timeout: 34), .completed)

        let settings = app.buttons["player.settings"]
        settings.tap()
        app.buttons["Speed"].tap()
        app.buttons["2×"].tap()
        let start = elapsedSeconds(elapsed.label)
        RunLoop.current.run(until: Date().addingTimeInterval(3))
        XCTAssertGreaterThanOrEqual(elapsedSeconds(elapsed.label) - start, 5)

        let previous = settings.value as? String ?? ""
        settings.tap()
        app.buttons["Audio track"].tap()
        let french = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@ OR label CONTAINS[c] %@", "français", "French")).firstMatch
        guard french.waitForExistence(timeout: 5) else {
            XCTFail("French track missing: \(app.buttons.allElementsBoundByIndex.map(\.label))")
            return
        }
        let target = previous.localizedStandardContains(french.label)
            ? app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@ OR label CONTAINS[c] %@", "anglais", "English")).firstMatch
            : french
        XCTAssertTrue(target.exists)
        let name = target.label
        XCTAssertFalse(previous.localizedStandardContains(name))
        target.tap()
        let switched = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS[c] %@", name), object: settings)
        XCTAssertEqual(XCTWaiter.wait(for: [switched], timeout: 12), .completed)
    }

    @MainActor
    private func verifyLivePlayback(_ id: String, forceWeb: Bool) {
        let app = makeLiveApp(id, forceWeb: forceWeb)
        app.launch()
        defer { app.terminate() }

        let elapsed = app.staticTexts["player.elapsed"]
        guard elapsed.waitForExistence(timeout: 8) else {
            XCTFail("Elapsed playback time unreachable for \(id).")
            return
        }
        let initialTime = elapsed.label
        let failure = app.staticTexts["player.error"]
        let deadline = Date().addingTimeInterval(34)
        while Date() < deadline {
            if failure.exists {
                XCTFail("Playback \(id): \(failure.label)")
                return
            }
            if elapsed.label != initialTime {
                XCTAssertEqual(app.buttons["player.pip"].exists, !forceWeb)
                return
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }
        XCTFail("Elapsed playback time did not advance for \(id).")
    }

    @MainActor
    private func makeLiveApp(_ id: String, forceWeb: Bool) -> XCUIApplication {
        let app = makeApp()
        app.launchArguments.removeAll { $0 == "--ui-testing" }
        app.launchArguments += ["--ui-testing-live-video", id]
        if forceWeb { app.launchArguments += ["--ui-testing-live-web"] }
        return app
    }

    @MainActor
    private func capture(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func elapsedSeconds(_ value: String) -> Int {
        value.split(separator: ":").compactMap { Int($0) }.reduce(0) { $0 * 60 + $1 }
    }

    @MainActor
    private func makeApp() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        return app
    }
}

#endif
