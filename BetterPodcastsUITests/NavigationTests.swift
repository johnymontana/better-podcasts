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
            XCTAssertTrue(app.buttons.matching(NSPredicate(
                format: "identifier BEGINSWITH 'episode.' AND label CONTAINS 'Morning ferry' AND label CONTAINS 'Downloaded'"
            )).firstMatch.exists)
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
            openOffline(app)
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
        openOffline(app)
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
        XCTAssertTrue(app.buttons["offline.open"].waitForExistence(timeout: 15))
        openOffline(app)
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
        if UIDevice.current.userInterfaceIdiom == .pad { XCUIDevice.shared.orientation = .landscapeLeft }
        for tab in ["Home", "Discover", "Library", "Search"] {
            XCTAssertTrue(destination(tab, in: app).isHittable)
        }
        XCTAssertTrue(app.buttons["show.1050462261"].isHittable)
        XCTAssertFalse(app.staticTexts["Continue listening"].exists)
        XCTAssertEqual(app.buttons["offline.open"].value as? String, "No audio downloaded")
        XCTAssertFalse(app.buttons["Open player"].exists)
        XCTAssertTrue(app.buttons["See all shows"].isHittable)
        XCTAssertGreaterThanOrEqual(app.buttons["See all shows"].frame.height, 44)
        XCTAssertEqual(app.staticTexts.matching(identifier: "Related Podcasts").count, 1)
        capture("First launch · Home")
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
        app.buttons["offline.open"].tap()
        XCTAssertTrue(app.staticTexts["No downloads"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Open player"].exists)
        app.navigationBars.buttons["BackButton"].tap()
        app.buttons["See all shows"].tap()
        XCTAssertTrue(app.buttons["Sort and layout"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Discover"].firstMatch.isSelected)
        app.navigationBars.buttons["BackButton"].tap()
        app.buttons["Settings"].tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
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
        openOffline(app)
        toggleOfflineMode(app, on: true)
        app.terminate()
        app.launchArguments = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launchEnvironment["BP_TEST_FORBID_REQUESTS"] = "1"
        app.launch()

        func stopNearTop(_ row: XCUIElement, in scroll: XCUIElement) {
            XCTAssertTrue(row.waitForExistence(timeout: 10))
            let viewport = scroll.frame
            XCTAssertGreaterThan(viewport.minY, app.frame.minY)
            if UIDevice.current.userInterfaceIdiom == .pad, app.tabBars.firstMatch.exists {
                XCTAssertGreaterThanOrEqual(viewport.minY, app.buttons["Discover"].firstMatch.frame.maxY)
            }
            for _ in 0..<3 where row.frame.minY > viewport.minY {
                let distance = row.frame.minY - viewport.minY + 30
                dragContent(in: scroll, by: min(distance, viewport.height * 0.65))
            }
            XCTAssertLessThan(row.frame.minY, viewport.minY)
            XCTAssertGreaterThan(row.frame.maxY, viewport.minY)
        }

        XCTAssertTrue(app.buttons["offline.open"].waitForExistence(timeout: 10))
        openOffline(app)
        XCTAssertTrue(app.staticTexts["Offline"].firstMatch.isHittable)
        let offline = app.scrollViews["offline.scroll"]
        stopNearTop(app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier == 'Offline audio' AND label CONTAINS '3 downloaded ·'")).firstMatch, in: offline)
        let motion = UIAccessibility.isReduceMotionEnabled
        let transparency = UIAccessibility.isReduceTransparencyEnabled
        capture("Scrolled Offline · Reduce Motion \(motion) · Reduce Transparency \(transparency)")
        let last = app.buttons["Play Local episode 3"]
        for _ in 0..<5 where !last.exists || !last.isHittable { offline.swipeUp(velocity: .fast) }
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
        let results = app.scrollViews["search.scroll"]
        if !first.waitForExistence(timeout: 2) { results.swipeUp() }
        stopNearTop(first, in: results)
        capture("Scrolled Search with player")
        let more = app.buttons["More results"]
        for _ in 0..<24 {
            if more.exists, more.isHittable { break }
            results.swipeUp(velocity: .fast)
        }
        XCTAssertTrue(more.isHittable)
        capture("End of results with player")
        XCTAssertTrue(app.buttons["Open player"].isHittable)
    }

    private func startReturningListener(arguments: [String] = []) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = [
            "BP_TEST_LIBRARY": UUID().uuidString, "BP_TEST_MODE": "baseline",
            "BP_TEST_FEED": "offline", "BP_TEST_FORBID_REQUESTS": "1",
            "BP_TEST_RETURNING_LISTENER": "legacy"
        ]
        app.launchArguments = arguments
        app.launch()
        if UIDevice.current.userInterfaceIdiom == .pad { XCUIDevice.shared.orientation = .landscapeLeft }
        return app
    }

    func testLargeTextNavigation() {
        let app = startReturningListener(arguments: [
            "-appearance", "dark", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"
        ])
        _ = waitForMiniPlayer(app, timeout: 15)
        capture("Home at maximum size · Reduce Motion \(UIAccessibility.isReduceMotionEnabled)")
        if UIDevice.current.userInterfaceIdiom == .pad {
            let showSidebar = app.buttons["Show Sidebar"]
            XCTAssertTrue(showSidebar.waitForExistence(timeout: 5))
            showSidebar.tap()
        }
        XCTAssertTrue(app.buttons["Home"].firstMatch.isSelected)
    }

    func testReturningHomeAndSharedOffline() {
        let app = startReturningListener()
        let mini = waitForMiniPlayer(app, timeout: 15)
        let toggle = app.buttons["Mini player play or pause"]
        XCTAssertEqual(toggle.label, "Play")
        XCTAssertEqual(mini.value as? String, "0:23")
        for button in [toggle, app.buttons["Forward 30 seconds"]] {
            let frame = button.frame
            XCTAssertGreaterThanOrEqual(min(frame.width, frame.height), 44)
        }
        XCTAssertTrue(app.staticTexts["Continue listening"].exists)
        let shortcut = app.buttons.matching(identifier: "offline.open")
            .matching(NSPredicate(format: "value == %@", "1 downloaded")).firstMatch
        XCTAssertTrue(shortcut.waitForExistence(timeout: 5))
        let home = app.scrollViews["home.scroll"]
        XCTAssertEqual(home.buttons.matching(identifier: "Play First").count, 1)
        XCTAssertEqual(home.buttons["Play First"].label, "Resume First")
        XCTAssertEqual(home.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH 'episode.' AND label CONTAINS 'First' AND label CONTAINS 'Downloaded'"
        )).count, 1)
        XCTAssertEqual(home.buttons.matching(identifier: "Download options").count, 2)
        let queue = home.buttons["Up Next"]
        XCTAssertEqual(queue.value as? String, "2")
        capture("Paused legacy listener · Home")
        shortcut.tap()
        checkOfflineMode(app, on: true)
        app.buttons["Prepare Up Next"].tap()
        app.buttons["Road"].tap()
        let selected = app.buttons["Prepare Road"]
        XCTAssertTrue(selected.waitForExistence(timeout: 5))
        app.navigationBars.buttons["BackButton"].tap()
        selectTab("Library", in: app, expecting: shortcut)
        shortcut.tap()
        XCTAssertTrue(selected.waitForExistence(timeout: 5))
        app.navigationBars.buttons["BackButton"].tap()
        XCTAssertTrue(app.buttons["Build a mix"].isHittable)
        selectTab("Home", in: app, expecting: queue)
        if app.buttons["sidebar.offline"].exists {
            app.buttons["sidebar.offline"].tap()
            XCTAssertTrue(selected.waitForExistence(timeout: 5))
            app.buttons["sidebar.queue"].tap()
            XCTAssertTrue(app.navigationBars["Up Next"].waitForExistence(timeout: 5))
            app.navigationBars["Up Next"].buttons["BackButton"].tap()
            XCTAssertTrue(selected.waitForExistence(timeout: 5))
            app.navigationBars.buttons["BackButton"].tap()
        }
        XCTAssertEqual(toggle.label, "Play")
        XCTAssertEqual(mini.value as? String, "0:23")
        XCTAssertEqual(queue.value as? String, "2")
        app.buttons["Play First"].tap()
        XCTAssertTrue(toggle.wait(for: \.label, toEqual: "Pause", timeout: 5))
        toggle.tap()
        mini.tap()
        XCTAssertTrue(app.navigationBars["Now Playing"].waitForExistence(timeout: 5))
        let player = app.scrollViews.containing(.button, identifier: "Player play or pause").firstMatch
        for title in ["Back 15 seconds", "Forward 30 seconds", "Next episode"] {
            let frame = player.buttons[title].frame
            XCTAssertGreaterThanOrEqual(min(frame.width, frame.height), 44)
        }
    }

    private func rotate(_ app: XCUIApplication, checking control: XCUIElement) {
        if UIDevice.current.userInterfaceIdiom == .pad {
            for orientation in [UIDeviceOrientation.portrait, .landscapeLeft] {
                XCUIDevice.shared.orientation = orientation
                XCTAssertTrue(control.waitForExistence(timeout: 5))
                XCTAssertEqual(app.frame.width > app.frame.height, orientation == .landscapeLeft)
            }
        }
    }

    func testPlayerSearchFiltersAcrossWidth() {
        let app = startReturningListener(arguments: [
            "-appearance", "dark", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXXXL"
        ])
        defer { XCUIDevice.shared.orientation = .portrait }
        let mini = waitForMiniPlayer(app, timeout: 15)
        let root = app.textFields["Shows, episodes, comments"]
        selectTab("Search", in: app, expecting: root)
        root.tap()
        root.typeText("Acquired\n")
        mini.tap()
        let player = app.navigationBars["Now Playing"]
        XCTAssertTrue(player.waitForExistence(timeout: 5))
        let playback = app.buttons["Player play or pause"]
        XCTAssertEqual(playback.label, "Play")
        XCTAssertEqual(app.staticTexts["Elapsed time"].label, "0:23")
        player.buttons["Episode options"].tap()
        app.buttons["More like this"].tap()
        let related = app.textFields["Filter similar episodes"]
        XCTAssertTrue(related.waitForExistence(timeout: 5))
        related.tap()
        related.typeText("Second\n")
        app.scrollViews.containing(.staticText, identifier: "First").buttons["Filters"].tap()
        let filters = app.navigationBars["Episode filters"]
        XCTAssertTrue(filters.waitForExistence(timeout: 5))
        changeSwitch("Require shared recommendation", in: app, on: true)
        rotate(app, checking: filters)
        XCTAssertEqual(app.buttons["seed.show"].value as? String, "Legacy")
        XCTAssertEqual(app.switches["Require shared recommendation"].firstMatch.value as? String, "1")
        capture("Now Playing · related episode filters · Reduce Motion \(UIAccessibility.isReduceMotionEnabled)")
        filters.buttons["Done"].tap()
        XCTAssertTrue(related.waitForExistence(timeout: 5))
        XCTAssertEqual(related.value as? String, "Second")
        XCTAssertTrue(app.staticTexts["Also recommended with Legacy"].exists)
        app.navigationBars["More like this"].buttons["BackButton"].tap()
        XCTAssertTrue(player.waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons.matching(identifier: "Player play or pause").count, 1)
        XCTAssertEqual(playback.label, "Play")
        XCTAssertEqual(app.staticTexts["Elapsed time"].label, "0:23")
        tap(app.buttons["player.queue"], in: app)
        XCTAssertTrue(app.staticTexts["2 queued"].waitForExistence(timeout: 5))
        let third = app.buttons["Play Third"]
        XCTAssertLessThan(third.frame.minY, app.buttons["Play Second"].frame.minY)
        app.navigationBars["Up Next"].buttons["BackButton"].tap()
        player.buttons["Close player"].tap()
        XCTAssertTrue(root.waitForExistence(timeout: 5))
        XCTAssertEqual(root.value as? String, "Acquired")
        XCTAssertFalse(app.buttons["Clear filters"].exists)
        XCTAssertEqual(app.buttons.matching(identifier: "Open player").count, 1)
        XCTAssertTrue(mini.label.contains("First, Legacy"))
        XCTAssertEqual(mini.value as? String, "0:23")
    }

    func testSearchAndMixAcrossWidth() {
        let app = start()
        let pad = UIDevice.current.userInterfaceIdiom == .pad
        if pad { XCUIDevice.shared.orientation = .landscapeLeft }
        defer { XCUIDevice.shared.orientation = .portrait }
        app.buttons["show.1050462261"].tap()
        let download = app.scrollViews["show.scroll"].buttons["Download episode"]
        tapShowControl(download, in: app)
        XCTAssertTrue(app.buttons["Remove download"].waitForExistence(timeout: 6))
        tapShowControl(app.scrollViews["show.scroll"].buttons["Play Morning ferry"], in: app)
        let mini = waitForMiniPlayer(app)
        mini.tap()
        let playback = app.buttons["Player play or pause"]
        XCTAssertTrue(playback.wait(for: \.label, toEqual: "Pause", timeout: 5))
        rotate(app, checking: playback)
        XCTAssertEqual(playback.label, "Pause")
        playback.tap()
        app.buttons["Close player"].tap()
        XCTAssertEqual(app.buttons.matching(identifier: "Open player").count, 1)
        let time = mini.value as? String

        let field = app.textFields["Shows, episodes, comments"]
        selectTab("Search", in: app, expecting: field)
        field.tap()
        field.typeText("ferry\n")
        let local = app.buttons["On this device"].firstMatch
        local.tap()
        tap(app.buttons["Filters"], in: app)
        tap(app.buttons["seed.show"], in: app)
        let seed = app.textFields["Title or creator"]
        seed.tap()
        seed.typeText("acqu\n")
        rotate(app, checking: seed)
        XCTAssertEqual(seed.value as? String, "acqu")
        app.navigationBars["Seed show"].buttons["Cancel"].tap()
        app.navigationBars["Episode filters"].buttons["Done"].tap()
        tap(app.buttons[ferry], in: app)
        let episode = app.navigationBars["Episode"]
        XCTAssertTrue(episode.waitForExistence(timeout: 5))
        rotate(app, checking: episode)
        capture("Filtered Search and selection with one paused player")
        selectTab("Library", in: app, expecting: app.buttons["Build a mix"])
        app.buttons["Build a mix"].tap()
        checkMixDuration(app, minutes: 90)
        tap(app.buttons["Replace Up Next"], in: app)
        let review = app.alerts["Replace Up Next?"]
        XCTAssertTrue(review.waitForExistence(timeout: 5))
        rotate(app, checking: review)
        review.buttons["Cancel"].tap()
        checkMixDuration(app, minutes: 90)
        app.navigationBars["Build a mix"].buttons["Cancel"].tap()
        selectTab("Search", in: app, expecting: episode)
        episode.buttons["BackButton"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "ferry")
        XCTAssertTrue(local.isSelected)
        XCTAssertTrue(app.buttons[ferry].waitForExistence(timeout: 5))
        XCTAssertLessThanOrEqual(app.buttons[ferry].frame.maxY, mini.frame.minY)
        XCTAssertEqual(mini.value as? String, time)
        XCTAssertEqual(app.buttons["Mini player play or pause"].label, "Play")
    }

    func testPlaylistDraftsAcrossWidth() {
        let app = start()
        if UIDevice.current.userInterfaceIdiom == .pad { XCUIDevice.shared.orientation = .landscapeLeft }
        defer { XCUIDevice.shared.orientation = .portrait }
        selectTab("Library", in: app, expecting: app.buttons["New Playlist"])
        app.buttons["New Playlist"].tap()
        let name = app.alerts.firstMatch.textFields.firstMatch
        name.typeText("Road")
        app.alerts.firstMatch.buttons["Create"].tap()
        let road = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Road'")).firstMatch
        tap(road, in: app)
        app.buttons["Playlist options"].tap()
        app.buttons["Rename"].tap()
        name.typeText(" trip")
        let draft = name.value as? String
        XCTAssertTrue(draft?.contains("trip") == true)
        rotate(app, checking: name)
        XCTAssertEqual(name.value as? String, draft)
        app.alerts.firstMatch.buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars["Road"].exists)
        app.buttons["Add episodes"].tap()
        let field = app.textFields["Episode or show"]
        field.tap()
        field.typeText("ferry\n")
        let row = app.buttons["Morning ferry"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        rotate(app, checking: field)
        XCTAssertEqual(field.value as? String, "ferry")
        XCTAssertTrue((row.value as? String)?.contains("Selected") == true)
        app.buttons["Add"].tap()
        XCTAssertTrue(app.buttons["Play Morning ferry"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons.matching(identifier: "Play Morning ferry").count, 1)
    }

    func testTripReviewAcrossWidth() {
        let app = start()
        if UIDevice.current.userInterfaceIdiom == .pad { XCUIDevice.shared.orientation = .landscapeLeft }
        defer { XCUIDevice.shared.orientation = .portrait }
        app.buttons["show.1050462261"].tap()
        tapShowControl(app.scrollViews["show.scroll"].buttons["Episode options"].firstMatch, in: app)
        app.buttons["Play Last"].tap()
        openOffline(app)
        app.buttons["Prepare Up Next"].tap()
        app.buttons["Shows"].tap()
        let field = app.textFields["Title or creator"]
        field.tap()
        field.typeText("acqu\n")
        let acquired = app.buttons["Acquired"]
        acquired.tap()
        rotate(app, checking: field)
        XCTAssertEqual(field.value as? String, "acqu")
        XCTAssertTrue(acquired.isSelected)
        app.navigationBars["Shows"].buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["Prepare Up Next"].exists)
        let offline = app.scrollViews["offline.scroll"]
        let prepare = offline.buttons["Make available offline"]
        if !prepare.isHittable { offline.swipeUp() }
        prepare.tap()
        let confirm = app.buttons["Prepare now"]
        rotate(app, checking: confirm)
        confirm.tap()
        waitForOfflineProgress(app, ready: 1, total: 1)
        let shuffle = offline.buttons["Shuffle"]
        if !shuffle.isHittable { offline.swipeUp() }
        shuffle.tap()
        let replacement = app.alerts["Replace Up Next?"]
        rotate(app, checking: replacement)
        replacement.buttons["Cancel"].tap()
        XCTAssertFalse(app.buttons["Open player"].exists)
        let remove = offline.buttons["Remove pin"]
        if !remove.isHittable { offline.swipeUp() }
        remove.tap()
        let removing = app.alerts["Remove the Up Next pin?"]
        rotate(app, checking: removing)
        removing.buttons["Cancel"].tap()
        waitForOfflineProgress(app, ready: 1, total: 1)
    }

    func testPagedDiscoverPositionAcrossWidth() throws {
        try checkPagedPosition(search: false)
    }

    func testPagedSearchPositionAcrossWidth() throws {
        try checkPagedPosition(search: true)
    }

    private func checkPagedPosition(search: Bool) throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = [
            "BP_TEST_LIBRARY": UUID().uuidString, "BP_TEST_MODE": "baseline",
            "BP_TEST_FEED": "offline", "BP_TEST_FORBID_REQUESTS": "1"
        ]
        app.launchArguments = ["-offlineMode", "YES", "-appearance", "dark"]
        app.launch()
        let pad = UIDevice.current.userInterfaceIdiom == .pad
        if pad { XCUIDevice.shared.orientation = .landscapeLeft }
        defer { XCUIDevice.shared.orientation = .portrait }
        waitForSnapshot(app)
        let destination = search ? "Search" : "Discover"
        let field = search ? app.textFields["Shows, episodes, comments"] : app.buttons["See all shows"]
        if search {
            selectTab(destination, in: app, expecting: field)
            field.tap()
            field.typeText("Local episode\n")
        }
        let results = app.scrollViews[search ? "search.scroll" : "discover.scroll"]
        let more = results.buttons[search ? "More results" : "More episodes"]
        for _ in 0..<10 where !more.exists || !more.isHittable { results.swipeUp(velocity: .fast) }
        XCTAssertTrue(more.isHittable)
        more.tap()
        for _ in 0..<10 where !more.exists || !more.isHittable { results.swipeUp(velocity: .fast) }
        XCTAssertTrue(more.isHittable)
        let rows = results.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'episode.'"))
        let anchor = try XCTUnwrap(rows.allElementsBoundByIndex.last { $0.isHittable })
        let id = anchor.identifier
        XCTAssertFalse(field.isHittable)
        anchor.tap()
        let detail = app.navigationBars["Episode"]
        XCTAssertTrue(detail.waitForExistence(timeout: 8))
        if pad {
            XCUIDevice.shared.orientation = .portrait
            XCTAssertTrue(detail.waitForExistence(timeout: 5))
            XCUIDevice.shared.orientation = .landscapeLeft
        }
        selectTab("Library", in: app, expecting: app.buttons["Build a mix"])
        selectTab(destination, in: app, expecting: detail)
        detail.buttons["BackButton"].tap()
        XCTAssertTrue(results.buttons[id].wait(for: \.isHittable, toEqual: true, timeout: 8))
        XCTAssertFalse(field.isHittable)
        capture("Dark · Return to the second page of \(destination)")
    }

    func testTabHistoryAndPlayer() {
        let app = start()
        if UIDevice.current.userInterfaceIdiom == .pad { XCUIDevice.shared.orientation = .landscapeLeft }
        showDiscover(app)
        app.buttons["show.1050462261"].tap()
        let details = app.scrollViews["show.scroll"]
        tapShowControl(details.buttons["Download episode"], in: app)
        XCTAssertTrue(details.buttons["Remove download"].waitForExistence(timeout: 5))
        selectTab("Library", in: app, expecting: app.buttons["Playlists"])
        capture("Library")
        app.buttons["Playlists"].tap()
        XCTAssertTrue(app.scrollViews["playlists.scroll"].buttons["New Playlist"].waitForExistence(timeout: 5))
        openOffline(app)
        XCTAssertTrue(app.buttons[ferry].waitForExistence(timeout: 5))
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
        selectTab("Discover", in: app, expecting: details.buttons["Play Morning ferry"])
        tapShowControl(details.buttons["Play Morning ferry"], in: app)

        let mini = app.buttons["Open player"]
        let toggle = app.buttons["Mini player play or pause"]
        XCTAssertTrue(mini.waitForExistence(timeout: 5))
        XCTAssertTrue(mini.label.contains("Morning ferry"))
        XCTAssertEqual(toggle.label, "Pause")
        selectTab("Library", in: app, expecting: app.scrollViews["playlists.scroll"].buttons["New Playlist"])
        XCTAssertTrue(app.scrollViews["playlists.scroll"].buttons["New Playlist"].isHittable)
        XCTAssertEqual(app.buttons.matching(identifier: "Open player").count, 1)
        XCTAssertEqual(toggle.label, "Pause")
        toggle.tap()
        XCTAssertEqual(toggle.label, "Play")
        selectTab("Home", in: app, expecting: app.navigationBars["Episode"])
        toggle.tap()
        XCTAssertEqual(toggle.label, "Pause")
        selectTab("Search", in: app, expecting: app.buttons["Play Crossing the bay"])
        toggle.tap()
        rotate(app, checking: app.buttons["Play Crossing the bay"])
        XCTAssertEqual(app.buttons.matching(identifier: "Open player").count, 1)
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
        let match = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Acquired'")).firstMatch
        XCTAssertTrue(match.wait(for: \.isHittable, toEqual: true, timeout: 5))
        capture("Search with keyboard and player")
        field.typeText("\n")
        XCTAssertTrue(mini.isHittable)
        capture("Search with paused player")
    }
}
