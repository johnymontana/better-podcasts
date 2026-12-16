import XCTest

@MainActor
extension XCTestCase {
    var atlasLights: String { "episode.65fb261ceebec19907ed14c272ed23d4bd3ffc202a2544cafffb96affbf48c1b" }
    var atlasNight: String { "episode.ee104b5016f1a3d16fa864152cb363d30780404b7f1e87a75c2dbe60461c5db9" }
    var portLights: String { "episode.5dee078a0e964e41e72bf9ba186ed3e0ddce7dceca9a99166763959b1d8118ac" }

    func capture(_ title: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = title
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func openDiscover(
        largeText: Bool = false, feed: String = "offline", download: String = "normal",
        discussion: String? = nil, model: String? = nil, transcript: String? = nil, speech: String? = nil,
        forbidRequests: Bool = false
    ) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = [
            "BP_TEST_MODE": "fixtures",
            "BP_TEST_LIBRARY": UUID().uuidString,
            "BP_TEST_FEED": feed,
            "BP_TEST_DOWNLOAD": download
        ]
        app.launchEnvironment["BP_TEST_DISCUSSION"] = discussion
        app.launchEnvironment["BP_TEST_MODEL"] = model
        app.launchEnvironment["BP_TEST_TRANSCRIPT"] = transcript
        app.launchEnvironment["BP_TEST_SPEECH"] = speech
        if forbidRequests { app.launchEnvironment["BP_TEST_FORBID_REQUESTS"] = "1" }
        if largeText {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        }
        app.launch()
        XCTAssertTrue(app.buttons["See all shows"].waitForExistence(timeout: 10))
        return app
    }

    func checkOfflineMode(_ app: XCUIApplication, on: Bool) {
        let status = on ? "Only downloads can play. Network activity is paused."
                        : "Turn on to prevent streaming and pause downloads."
        XCTAssertTrue(app.staticTexts[status].waitForExistence(timeout: 8))
        XCTAssertEqual(app.switches["Offline mode"].firstMatch.value as? String, on ? "1" : "0")
    }

    func openNewPlaylistPicker(_ app: XCUIApplication, named name: String) {
        app.buttons["Library"].firstMatch.tap()
        app.buttons["Playlists"].tap()
        app.buttons["New Playlist"].tap()
        let alert = app.alerts.firstMatch
        alert.textFields.firstMatch.typeText(name)
        alert.buttons["Create"].tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch.tap()
        app.buttons["Add episodes"].tap()
    }

    func tapSwitch(_ control: XCUIElement) {
        XCTAssertTrue(control.waitForExistence(timeout: 6))
        control.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
    }

    func toggleOfflineMode(_ app: XCUIApplication, on: Bool) {
        tapSwitch(app.switches["Offline mode"].firstMatch)
        checkOfflineMode(app, on: on)
    }

    func tap(_ element: XCUIElement, in app: XCUIApplication) {
        // At accessibility sizes a lazy row may not exist until its page scrolls.
        for _ in 0..<3 {
            if element.waitForExistence(timeout: 2), element.isHittable {
                element.tap()
                return
            }
            app.swipeUp()
        }
        XCTFail("Could not reach \(element)")
    }
}
