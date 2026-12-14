import XCTest

@MainActor
private extension XCTestCase {
    func start(live: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["BP_TEST_LIBRARY"] = UUID().uuidString
        app.launchEnvironment["BP_TEST_MODE"] = live ? "live" : "fixtures"
        app.launch()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 15))
        return app
    }

    func capture(_ title: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = title
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

@MainActor
final class NavigationTests: XCTestCase {
    func testBrowseFollowAndMakePlaylist() {
        let app = start()
        app.buttons["History"].tap()
        XCTAssertFalse(app.staticTexts["Acquired"].isHittable)
        app.buttons["Search"].firstMatch.tap()
        app.textFields["Shows or creators"].tap()
        app.textFields["Shows or creators"].typeText("Roman Mars")
        let link = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '99% Invisible'")).firstMatch
        XCTAssertTrue(link.waitForExistence(timeout: 5))
        link.tap()
        XCTAssertTrue(app.buttons["Follow"].waitForExistence(timeout: 5))
        app.buttons["Follow"].tap()
        XCTAssertTrue(app.buttons["Following"].waitForExistence(timeout: 5))
        capture("Show")
        app.buttons["Library"].firstMatch.tap()
        XCTAssertTrue(link.waitForExistence(timeout: 5))
        app.buttons["Playlists"].tap()
        app.buttons["New Playlist"].tap()
        let alert = app.alerts.firstMatch
        alert.textFields.firstMatch.typeText("Morning walk")
        alert.buttons["Create"].tap()
        let playlist = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Morning walk'")).firstMatch
        XCTAssertTrue(playlist.waitForExistence(timeout: 5))
        playlist.tap()
        XCTAssertTrue(app.staticTexts["No episodes yet"].waitForExistence(timeout: 5))
    }

    func testAddLiveEpisodeToPlaylist() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["BP_LIVE_TESTS"] == "1")
        exercisePlaylist(live: true)
    }

    func testSaveDownloadPlayAndRelaunch() {
        exercisePlaylist(live: false)
    }

    private func exercisePlaylist(live: Bool) {
        let app = start(live: live)
        XCTAssertFalse(app.buttons["Open player"].exists)
        let acquired = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Acquired'")).firstMatch
        acquired.tap()
        let options = app.buttons["Episode options"].firstMatch
        guard options.waitForExistence(timeout: live ? 45 : 5) else {
            if live && app.buttons["Try again"].exists {
                XCTFail("Publisher unavailable or feed changed (Acquired)")
            } else {
                XCTFail("Missing episode controls")
            }
            return
        }
        if !live {
            XCTAssertTrue(app.buttons["Play Morning ferry"].exists)
            options.tap()
            app.buttons["Save Episode"].tap()
            app.buttons["Download episode"].tap()
            XCTAssertTrue(app.buttons["Remove download"].waitForExistence(timeout: 5))
        }
        capture("Episodes")
        options.tap()
        app.buttons["Add to Playlist"].tap()
        app.buttons["New Playlist"].tap()
        let alert = app.alerts.firstMatch
        alert.textFields.firstMatch.typeText("Weekend")
        alert.buttons["Create"].tap()
        app.buttons["Library"].firstMatch.tap()
        app.buttons["Playlists"].tap()
        let playlist = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Weekend'")).firstMatch
        XCTAssertTrue(playlist.waitForExistence(timeout: 5))
        playlist.tap()
        XCTAssertTrue(app.buttons["Shuffle"].waitForExistence(timeout: 5))
        capture("Playlist")
        app.buttons["Play"].tap()
        let mini = app.buttons["Open player"]
        XCTAssertTrue(mini.waitForExistence(timeout: 6))
        mini.tap()
        XCTAssertTrue(app.navigationBars["Now Playing"].waitForExistence(timeout: 35))
        let elapsed = app.staticTexts["Elapsed time"]
        XCTAssertTrue(elapsed.waitForExistence(timeout: 5))
        expectation(for: NSPredicate(format: "label != '0:00'"), evaluatedWith: elapsed)
        waitForExpectations(timeout: 15)
        capture("Now Playing")
        let toggle = app.buttons["Player play or pause"]
        XCTAssertEqual(toggle.label, "Pause")
        toggle.tap()
        XCTAssertEqual(toggle.label, "Play")
        let position = elapsed.label
        app.buttons["Close player"].tap()

        // Only this relaunch reuses the library UUID.
        app.terminate()
        app.launch()
        XCTAssertTrue(mini.waitForExistence(timeout: 10))
        mini.tap()
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.label, "Play")
        XCTAssertEqual(elapsed.label, position)
        app.buttons["Close player"].tap()
        app.buttons["Library"].firstMatch.tap()
        app.buttons["Playlists"].tap()
        XCTAssertTrue(playlist.waitForExistence(timeout: 5))
        playlist.tap()
        XCTAssertTrue(app.buttons["Shuffle"].waitForExistence(timeout: 5))
        if !live {
            XCTAssertTrue(app.buttons["Play Morning ferry"].exists)
            app.navigationBars.buttons.firstMatch.tap()
            app.navigationBars.buttons.firstMatch.tap()
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Saved'")).firstMatch.tap()
            XCTAssertTrue(app.buttons["Play Morning ferry"].waitForExistence(timeout: 5))
            XCTAssertTrue(app.buttons["Remove download"].exists)
            app.buttons["Offline"].firstMatch.tap()
            XCTAssertTrue(app.buttons["Play Morning ferry"].waitForExistence(timeout: 5))
            XCTAssertEqual(app.buttons.matching(identifier: "Remove download").count, 1)
            capture("On this device")
        }
    }
}

@MainActor
final class PostcardShellTests: XCTestCase {
    func testFirstLaunchAndSettings() {
        let app = start()
        for tab in ["Discover", "Library", "Offline", "Search"] {
            XCTAssertTrue(app.buttons[tab].firstMatch.isHittable)
        }
        XCTAssertFalse(app.buttons["Open player"].exists)
        XCTAssertTrue(app.buttons["Sort and layout"].isHittable)
        capture("Discover")
        app.buttons["Settings"].tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["2 shows"].exists)
        app.buttons["Done"].tap()
        app.buttons["Offline"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["No downloads"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Open player"].exists)
    }

    func testTabHistoryAndPlayer() {
        let app = start()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Acquired'")).firstMatch.tap()
        app.buttons["Download episode"].tap()
        XCTAssertTrue(app.buttons["Remove download"].waitForExistence(timeout: 5))
        app.buttons["Library"].firstMatch.tap()
        capture("Library")
        app.buttons["Playlists"].tap()
        XCTAssertTrue(app.buttons["New Playlist"].waitForExistence(timeout: 5))
        app.buttons["Offline"].firstMatch.tap()
        capture("Offline")
        app.buttons["Acquired, Morning ferry"].tap()
        XCTAssertTrue(app.navigationBars["Episode"].waitForExistence(timeout: 5))

        app.buttons["Search"].firstMatch.tap()
        let field = app.textFields["Shows or creators"]
        field.tap()
        field.typeText("Roman Mars")
        capture("Search by creator")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH '99% Invisible'")).firstMatch.tap()
        XCTAssertTrue(app.buttons["Play Crossing the bay"].waitForExistence(timeout: 5))
        app.buttons["Discover"].firstMatch.tap()
        app.buttons["Play Morning ferry"].tap()

        let mini = app.buttons["Open player"]
        let toggle = app.buttons["Mini player play or pause"]
        XCTAssertTrue(mini.waitForExistence(timeout: 5))
        XCTAssertTrue(mini.label.contains("Morning ferry"))
        XCTAssertEqual(toggle.label, "Pause")
        app.buttons["Library"].firstMatch.tap()
        XCTAssertTrue(app.buttons["New Playlist"].isHittable)
        XCTAssertEqual(app.buttons.matching(identifier: "Open player").count, 1)
        XCTAssertEqual(toggle.label, "Pause")
        toggle.tap()
        XCTAssertEqual(toggle.label, "Play")
        app.buttons["Offline"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Episode"].exists)
        toggle.tap()
        XCTAssertEqual(toggle.label, "Pause")
        app.buttons["Search"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Play Crossing the bay"].exists)
        toggle.tap()
        capture("Search with player")
        app.buttons["Forward 30 seconds"].tap()
        mini.tap()
        XCTAssertTrue(app.navigationBars["Now Playing"].waitForExistence(timeout: 5))
        // The 30-second AAC fixture may report its final frame just before 0:30.
        XCTAssertTrue(["0:29", "0:30"].contains(app.staticTexts["Elapsed time"].label))
        app.buttons["Close player"].tap()
        XCTAssertTrue(app.buttons["Play Crossing the bay"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertEqual(field.value as? String, "Roman Mars")
        field.tap()
        app.buttons["Clear search"].tap()
        field.typeText("Acquired")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Acquired'")).firstMatch.isHittable)
        capture("Search with keyboard and player")
        field.typeText("\n")
        XCTAssertTrue(mini.isHittable)
        capture("Search with paused player")
    }
}
