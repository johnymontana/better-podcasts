import XCTest

@MainActor
final class NavigationTests: XCTestCase {
    private func start(live: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["BP_TEST_LIBRARY"] = UUID().uuidString
        app.launchEnvironment["BP_TEST_MODE"] = live ? "live" : "fixtures"
        app.launch()
        XCTAssertTrue(app.buttons["Search podcasts"].waitForExistence(timeout: 15))
        return app
    }

    private func capture(_ title: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = title
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testBrowseFollowAndMakePlaylist() {
        let app = start()
        app.buttons["History"].tap()
        XCTAssertFalse(app.staticTexts["Acquired"].isHittable)
        app.buttons["Search podcasts"].tap()
        app.textFields["Shows or creators"].typeText("Roman Mars")
        let link = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '99% Invisible'")).firstMatch
        XCTAssertTrue(link.waitForExistence(timeout: 5))
        link.tap()
        XCTAssertTrue(app.buttons["Follow"].waitForExistence(timeout: 5))
        app.buttons["Follow"].tap()
        XCTAssertTrue(app.buttons["Following"].waitForExistence(timeout: 5))
        capture("Show")
        app.tabBars.buttons["Library"].tap()
        XCTAssertTrue(link.waitForExistence(timeout: 5))
        app.tabBars.buttons["Playlists"].tap()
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
        app.tabBars.buttons["Playlists"].tap()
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
        app.tabBars.buttons["Playlists"].tap()
        XCTAssertTrue(playlist.waitForExistence(timeout: 5))
        playlist.tap()
        XCTAssertTrue(app.buttons["Shuffle"].waitForExistence(timeout: 5))
        if !live {
            XCTAssertTrue(app.buttons["Play Morning ferry"].exists)
            app.tabBars.buttons["Library"].tap()
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Saved'")).firstMatch.tap()
            XCTAssertTrue(app.buttons["Play Morning ferry"].waitForExistence(timeout: 5))
            XCTAssertTrue(app.buttons["Remove download"].exists)
        }
    }
}
