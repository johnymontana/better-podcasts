import XCTest

@MainActor
final class NavigationTests: XCTestCase {
    func testBrowseFollowAndMakePlaylist() {
        let app = start()
        app.buttons["See all shows"].tap()
        app.buttons["Filter shows, All topics"].tap()
        app.buttons["Arts"].tap()
        XCTAssertFalse(app.buttons["show.1050462261"].exists)
        app.buttons["Search"].firstMatch.tap()
        app.textFields["Shows, episodes, comments"].tap()
        app.textFields["Shows, episodes, comments"].typeText("Roman Mars")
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
        let acquired = app.buttons["show.1050462261"]
        XCTAssertTrue(acquired.waitForExistence(timeout: 10))
        acquired.tap()
        if live {
            // A cached row can be replaced while the publisher refresh is running.
            let publisher = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Publisher ·'")).firstMatch
            guard publisher.waitForExistence(timeout: 45) else {
                XCTFail("Publisher unavailable or feed changed (Acquired)")
                return
            }
        }
        let options = app.buttons["Episode options"].firstMatch
        revealFirstEpisode(options, in: app)
        XCTAssertTrue(options.wait(for: \.isHittable, toEqual: true, timeout: 5), "Missing episode controls")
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
        waitForMiniPlayer(app, timeout: live ? 35 : 10).tap()
        XCTAssertTrue(app.navigationBars["Now Playing"].waitForExistence(timeout: 35))
        let elapsed = app.staticTexts["Elapsed time"]
        XCTAssertTrue(elapsed.waitForExistence(timeout: 5))
        expectation(for: NSPredicate(format: "label != '0:00'"), evaluatedWith: elapsed)
        waitForExpectations(timeout: 15)
        capture("Now Playing")
        let toggle = app.buttons["Player play or pause"]
        XCTAssertTrue(toggle.wait(for: \.label, toEqual: "Pause", timeout: 5))
        toggle.tap()
        XCTAssertTrue(toggle.wait(for: \.label, toEqual: "Play", timeout: 5))
        let position = elapsed.label
        app.buttons["Close player"].tap()

        // Only this relaunch reuses the library UUID.
        app.terminate()
        app.launch()
        waitForMiniPlayer(app).tap()
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertTrue(toggle.wait(for: \.label, toEqual: "Play", timeout: 5))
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
            let play = app.buttons["Play Morning ferry"]
            revealFirstEpisode(play, in: app)
            XCTAssertTrue(play.wait(for: \.isHittable, toEqual: true, timeout: 5))
            XCTAssertEqual(app.buttons.matching(identifier: "Remove download").count, 1)
            capture("On this device")
        }
    }
}

@MainActor
final class PostcardShellTests: XCTestCase {
    private let unavailable = "Saved episodes and playlists are unavailable. Related Podcasts hasn’t reset your library."

    private func startWithOpenFailures(_ failures: String, largestText: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = [
            "BP_TEST_MODE": "fixtures",
            "BP_TEST_LIBRARY": UUID().uuidString,
            "BP_TEST_OPEN": failures
        ]
        if largestText {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        }
        app.launch()
        XCTAssertTrue(app.staticTexts["Can’t open your library"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts[unavailable].exists)
        XCTAssertEqual(app.buttons.matching(identifier: "Try again").count, 1)
        XCTAssertFalse(app.buttons["Copy code"].exists)
        return app
    }

    func testLibraryOpenRetryAndSafeSupportCodes() {
        let app = startWithOpenFailures("mismatch,mismatch,unknown,full,newer")
        let retry = app.buttons["Try again"]
        let space = app.staticTexts["Free some space on this device, then try again."]
        let update = app.staticTexts["Update Related Podcasts to open this newer library."]
        XCTAssertFalse(space.exists)
        XCTAssertFalse(app.debugDescription.contains("SecretTrip"))
        capture("Library unavailable")
        for code in ["STORE", "OPEN", "SPACE", "UPDATE"] {
            retry.tap()
            if code == "STORE" {
                let opening = app.descendants(matching: .any)["Opening library…"].firstMatch
                XCTAssertTrue(opening.waitForExistence(timeout: 3))
                XCTAssertFalse(retry.exists)
            }
            let support = app.staticTexts["For help, open a Related Podcasts issue on GitHub. Share only the code \(code)."]
            XCTAssertTrue(support.waitForExistence(timeout: 8))
            XCTAssertEqual(app.buttons["Copy code"].value as? String, code)
            XCTAssertEqual(space.exists, code == "SPACE")
            XCTAssertEqual(update.exists, code == "UPDATE")
            let screen = app.debugDescription
            for privateText in ["/private/SecretTrip.rl", "SecretTrip", "Relate mismatch", "delete schema"] {
                XCTAssertFalse(screen.contains(privateText))
            }
            if code == "STORE" { capture("Support after retry") }
        }
        retry.tap()
        XCTAssertTrue(app.buttons["Library"].firstMatch.waitForExistence(timeout: 15))
        XCTAssertFalse(retry.exists)
        app.buttons["Library"].firstMatch.tap()
        XCTAssertTrue(app.buttons["New Playlist"].exists)
        capture("Library after retry")
        app.buttons["Offline"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["No downloads"].waitForExistence(timeout: 5))
        capture("Offline after retry")
    }

    func testLibraryOpenRetryAtLargestText() {
        let app = startWithOpenFailures("mismatch,mismatch", largestText: true)
        XCTAssertGreaterThan(app.staticTexts[unavailable].frame.height, 150)
        capture("Library error · largest text · Reduce Motion \(UIAccessibility.isReduceMotionEnabled)")
        let retry = app.buttons["Try again"]
        tap(retry, in: app)
        let copy = app.buttons["Copy code"]
        // A sliver above the iPad home indicator can already be hittable.
        XCTAssertTrue(copy.waitForExistence(timeout: 8))
        if copy.frame.maxY > app.frame.maxY { app.swipeUp() }
        tap(copy, in: app)
        XCTAssertLessThanOrEqual(copy.frame.maxY, app.frame.maxY)
        let copied = app.buttons.matching(NSPredicate(format: "label == 'Copy code' AND value == 'Copied STORE'"))
        XCTAssertTrue(copied.firstMatch.waitForExistence(timeout: 5))
        capture("Support code · largest text")
        if !retry.isHittable { app.swipeDown() }
        tap(retry, in: app)
        XCTAssertTrue(app.buttons["Offline"].firstMatch.waitForExistence(timeout: 15))
        app.buttons["Offline"].firstMatch.tap()
        let audio = app.descendants(matching: .any)["Offline audio"].firstMatch
        XCTAssertTrue(audio.waitForExistence(timeout: 5))
        XCTAssertTrue(audio.label.contains("No audio downloaded"))
    }

    func testAppearancePersistence() {
        let app = start()
        let picker = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'appearance.'")).firstMatch

        func check(_ value: String) {
            XCTAssertTrue(picker.waitForExistence(timeout: 5))
            XCTAssertTrue(picker.label.contains(value) || picker.value as? String == value, picker.debugDescription)
        }

        func reopen(_ value: String, rendered: String, arguments: [String] = []) {
            app.terminate()
            app.launchArguments = arguments
            app.launch()
            XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 12))
            app.buttons["Settings"].tap()
            check(value)
            XCTAssertEqual(picker.identifier, rendered)
        }

        func choose(_ value: String, rendered: String) {
            picker.tap()
            app.buttons[value].tap()
            XCTAssertTrue(app.buttons[rendered].waitForExistence(timeout: 5))
            check(value)
        }

        app.buttons["Settings"].tap()
        check("System")
        let system = picker.identifier
        reopen("System", rendered: system, arguments: ["-appearance", "unknown"])
        reopen("System", rendered: system)
        choose("Light", rendered: "appearance.light")
        reopen("Light", rendered: "appearance.light")
        choose("Dark", rendered: "appearance.dark")
        capture("Dark Settings")
        reopen("Dark", rendered: "appearance.dark")
        choose("System", rendered: system)
        reopen("System", rendered: system)
    }

    func testAppearancePreservesQueueEditSearchAndPlayer() {
        let app = localQueue()
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 12))
        let field = app.textFields["Shows, episodes, comments"]
        selectTab("Search", in: app, expecting: field)
        field.tap()
        field.typeText("Acquired\n")
        let queue = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Up Next'")).firstMatch
        selectTab("Library", in: app, expecting: queue)
        queue.tap()
        tap(app.buttons["Play Local episode 1"], in: app)
        let mini = waitForMiniPlayer(app)
        let toggle = app.buttons["Mini player play or pause"]
        XCTAssertTrue(toggle.wait(for: \.label, toEqual: "Pause", timeout: 5))
        toggle.tap()
        XCTAssertTrue(toggle.wait(for: \.label, toEqual: "Play", timeout: 5))
        let position = mini.value as? String
        app.buttons["Edit"].tap()
        let move = app.buttons["Move Local episode 3 up"]
        XCTAssertTrue(move.waitForExistence(timeout: 5))
        selectTab("Discover", in: app, expecting: app.buttons["Settings"])
        app.buttons["Settings"].tap()
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'appearance.'")).firstMatch.tap()
        app.buttons["Dark"].tap()
        XCTAssertTrue(app.buttons["appearance.dark"].waitForExistence(timeout: 5))
        app.buttons["Done"].tap()
        selectTab("Library", in: app, expecting: move)
        XCTAssertTrue(move.isEnabled)
        selectTab("Search", in: app, expecting: field)
        XCTAssertEqual(field.value as? String, "Acquired")
        XCTAssertTrue(mini.label.contains("Local episode 1"))
        XCTAssertEqual(toggle.label, "Play")
        XCTAssertEqual(mini.value as? String, position)
    }

    func testFirstLaunchAndSettings() {
        let app = start()
        for tab in ["Discover", "Library", "Offline", "Search"] {
            XCTAssertTrue(app.buttons[tab].firstMatch.isHittable)
        }
        XCTAssertFalse(app.buttons["Open player"].exists)
        XCTAssertTrue(app.buttons["See all shows"].isHittable)
        XCTAssertEqual(app.staticTexts.matching(identifier: "Related Podcasts").count, 1)
        capture("Discover")
        app.buttons["Settings"].tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        app.swipeUp()
        XCTAssertTrue(app.staticTexts["Related Podcasts"].exists)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label MATCHES 'Version [0-9].*'")).firstMatch.exists)
        XCTAssertTrue(app.staticTexts["Powered by Relate"].exists)
        XCTAssertTrue(app.staticTexts["Relate connects shows, episodes and recommendations on this device."].exists)
        XCTAssertTrue(app.staticTexts["2 shows"].exists)
        capture("Settings and About")
        app.buttons["Done"].tap()
        app.buttons["Offline"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["No downloads"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Open player"].exists)
    }

    func testScrolledSearchAndOffline() {
        // Prepare all three recordings in one operation. This test needs the
        // downloads, and querying each lazy row while editing Up Next can stall XCTest.
        let app = openBaselineCatalog(largeText: false)
        app.buttons["show.1050462261"].tap()
        tap(app.buttons["Make available offline"], in: app)
        waitForOfflineProgress(app, ready: 0, total: 3)
        let trip = app.scrollViews.containing(.progressIndicator, identifier: "Available offline").firstMatch
        tap(trip.buttons["Make available offline"], in: app)
        app.buttons["Prepare now"].tap()
        waitForOfflineProgress(app, ready: 3, total: 3)
        app.navigationBars["Prepare for a trip"].buttons["Done"].tap()
        app.buttons["Offline"].firstMatch.tap()
        toggleOfflineMode(app, on: true)
        app.terminate()
        app.launchArguments = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launchEnvironment["BP_TEST_FORBID_REQUESTS"] = "1"
        app.launch()

        func stopNearTop(_ row: XCUIElement) {
            XCTAssertTrue(row.waitForExistence(timeout: 10))
            let viewport = app.scrollViews.firstMatch.frame
            XCTAssertGreaterThan(viewport.minY, app.frame.minY)
            if UIDevice.current.userInterfaceIdiom == .pad {
                XCTAssertGreaterThanOrEqual(viewport.minY, app.buttons["Discover"].firstMatch.frame.maxY)
            }
            for _ in 0..<3 where row.frame.minY > viewport.minY {
                let distance = row.frame.minY - viewport.minY + 30
                dragContent(in: app, by: min(distance, app.frame.height * 0.65))
            }
            XCTAssertLessThan(row.frame.minY, viewport.minY)
            XCTAssertGreaterThan(row.frame.maxY, viewport.minY)
        }

        let offline = app.buttons["Offline"].firstMatch
        XCTAssertTrue(offline.waitForExistence(timeout: 10))
        offline.tap()
        XCTAssertTrue(app.staticTexts["Offline"].firstMatch.isHittable)
        stopNearTop(app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier == 'Offline audio' AND label CONTAINS '3 downloaded ·'")).firstMatch)
        let motion = UIAccessibility.isReduceMotionEnabled
        let transparency = UIAccessibility.isReduceTransparencyEnabled
        capture("Scrolled Offline · Reduce Motion \(motion) · Reduce Transparency \(transparency)")
        let last = app.buttons["Play Local episode 3"]
        for _ in 0..<5 where !last.exists || !last.isHittable { app.swipeUp(velocity: .fast) }
        XCTAssertTrue(last.isHittable)
        capture("Last download")
        last.tap()
        _ = waitForMiniPlayer(app)
        app.buttons["Mini player play or pause"].tap()
        app.buttons["Search"].firstMatch.tap()
        let field = app.textFields["Shows, episodes, comments"]
        field.tap()
        field.typeText("Local episode\n")
        let first = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'episode.'")).firstMatch
        if !first.waitForExistence(timeout: 2) { app.swipeUp() }
        stopNearTop(first)
        capture("Scrolled Search with player")
        let more = app.buttons["More results"]
        for _ in 0..<24 {
            if more.exists, more.isHittable { break }
            app.swipeUp(velocity: .fast)
        }
        XCTAssertTrue(more.isHittable)
        capture("End of results with player")
        XCTAssertTrue(app.buttons["Open player"].isHittable)
    }

    func testTabHistoryAndPlayer() {
        let app = start()
        app.buttons["show.1050462261"].tap()
        app.buttons["Download episode"].tap()
        XCTAssertTrue(app.buttons["Remove download"].waitForExistence(timeout: 5))
        selectTab("Library", in: app, expecting: app.buttons["Playlists"])
        capture("Library")
        app.buttons["Playlists"].tap()
        XCTAssertTrue(app.buttons["New Playlist"].waitForExistence(timeout: 5))
        selectTab("Offline", in: app, expecting: app.buttons[ferry])
        capture("Offline")
        app.buttons[ferry].tap()
        XCTAssertTrue(app.navigationBars["Episode"].waitForExistence(timeout: 5))

        let field = app.textFields["Shows, episodes, comments"]
        selectTab("Search", in: app, expecting: field)
        field.tap()
        field.typeText("Roman Mars")
        capture("Search by creator")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH '99% Invisible'")).firstMatch.tap()
        XCTAssertTrue(app.buttons["Play Crossing the bay"].waitForExistence(timeout: 5))
        selectTab("Discover", in: app, expecting: app.buttons["Play Morning ferry"])
        app.buttons["Play Morning ferry"].tap()

        let mini = app.buttons["Open player"]
        let toggle = app.buttons["Mini player play or pause"]
        XCTAssertTrue(mini.waitForExistence(timeout: 5))
        XCTAssertTrue(mini.label.contains("Morning ferry"))
        XCTAssertEqual(toggle.label, "Pause")
        selectTab("Library", in: app, expecting: app.buttons["New Playlist"])
        XCTAssertTrue(app.buttons["New Playlist"].isHittable)
        XCTAssertEqual(app.buttons.matching(identifier: "Open player").count, 1)
        XCTAssertEqual(toggle.label, "Pause")
        toggle.tap()
        XCTAssertEqual(toggle.label, "Play")
        selectTab("Offline", in: app, expecting: app.navigationBars["Episode"])
        toggle.tap()
        XCTAssertEqual(toggle.label, "Pause")
        selectTab("Search", in: app, expecting: app.buttons["Play Crossing the bay"])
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
