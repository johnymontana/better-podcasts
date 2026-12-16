import XCTest

@MainActor
extension XCTestCase {
    func revealFirstEpisode(_ control: XCUIElement, in app: XCUIApplication) {
        // Compact screens can leave the first lazy row below the show controls.
        if !control.waitForExistence(timeout: 2) || !control.isHittable {
            app.swipeUp()
        }
    }

    func waitForMiniPlayer(_ app: XCUIApplication, timeout: TimeInterval = 10) -> XCUIElement {
        let mini = app.buttons["Open player"]
        XCTAssertTrue(mini.waitForExistence(timeout: timeout))
        XCTAssertTrue(mini.wait(for: \.isHittable, toEqual: true, timeout: 5))
        return mini
    }
}

@MainActor
private extension XCTestCase {
    var ferry: String { "episode.7d2bf7242bf99f5ea498d8187b057b914bff7640a8a69dff98811908144eef11" }

    func start(live: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["BP_TEST_LIBRARY"] = UUID().uuidString
        app.launchEnvironment["BP_TEST_MODE"] = live ? "live" : "fixtures"
        app.launch()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 15))
        return app
    }

    // Hold before lifting so screenshots capture a stopped offset, without a fling.
    func dragContent(in app: XCUIApplication, by distance: CGFloat) {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.8))
        let end = start.withOffset(CGVector(dx: 0, dy: -distance))
        start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.4)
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
    private let unavailable = "Saved episodes and playlists are unavailable. Better Podcasts hasn’t reset your library."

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
        let update = app.staticTexts["Update Better Podcasts to open this newer library."]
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
            let support = app.staticTexts["For help, open a Better Podcasts issue on GitHub. Share only the code \(code)."]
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

    func testFirstLaunchAndSettings() {
        let app = start()
        for tab in ["Discover", "Library", "Offline", "Search"] {
            XCTAssertTrue(app.buttons[tab].firstMatch.isHittable)
        }
        XCTAssertFalse(app.buttons["Open player"].exists)
        XCTAssertTrue(app.buttons["See all shows"].isHittable)
        capture("Discover")
        app.buttons["Settings"].tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["2 shows"].exists)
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
        app.buttons["Library"].firstMatch.tap()
        capture("Library")
        app.buttons["Playlists"].tap()
        XCTAssertTrue(app.buttons["New Playlist"].waitForExistence(timeout: 5))
        app.buttons["Offline"].firstMatch.tap()
        capture("Offline")
        app.buttons[ferry].tap()
        XCTAssertTrue(app.navigationBars["Episode"].waitForExistence(timeout: 5))

        app.buttons["Search"].firstMatch.tap()
        let field = app.textFields["Shows, episodes, comments"]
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

@MainActor
private extension XCTestCase {
    func openDiscover(
        largeText: Bool = false, feed: String = "offline", download: String = "normal",
        discussion: String? = nil, model: String? = nil, transcript: String? = nil, speech: String? = nil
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

    func waitForOfflineProgress(_ app: XCUIApplication, ready: Int, total: Int) {
        // Match the value on each redraw. A hosted accessibility snapshot can take seven seconds.
        let expected = "\(ready) of \(total) ready"
        let progress = app.progressIndicators.matching(identifier: "Available offline")
            .matching(NSPredicate(format: "value == %@", expected)).firstMatch
        XCTAssertTrue(progress.waitForExistence(timeout: 30), "Expected Available offline to show \(expected)")
    }

    func checkMixDuration(_ app: XCUIApplication, minutes: Int) {
        let time = app.progressIndicators["Listening time"].firstMatch
        XCTAssertTrue(time.waitForExistence(timeout: 10))
        XCTAssertTrue((time.value as? String)?.hasSuffix("of \(minutes) minutes") == true)
    }

    func createPlaylist(_ app: XCUIApplication, named name: String) {
        app.buttons["Library"].firstMatch.tap()
        tap(app.buttons["Playlists"], in: app)
        app.buttons["New Playlist"].tap()
        let alert = app.alerts.firstMatch
        alert.textFields.firstMatch.typeText(name)
        alert.buttons["Create"].tap()
    }

    func openNewPlaylistPicker(_ app: XCUIApplication, named name: String) {
        createPlaylist(app, named: name)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch.tap()
        app.buttons["Add episodes"].tap()
    }

    func openPreparedPlaylist(_ app: XCUIApplication, named name: String) {
        app.buttons["Offline"].firstMatch.tap()
        tap(app.buttons["Prepare Up Next"], in: app)
        app.buttons[name].firstMatch.tap()
    }

    func openAcquiredEndorsement(_ app: XCUIApplication) {
        app.buttons["Search"].firstMatch.tap()
        let field = app.textFields["Shows, episodes, comments"]
        field.tap()
        field.typeText("Acquired\n")
        let show = app.buttons["show.1050462261"]
        XCTAssertTrue(show.waitForExistence(timeout: 8))
        let snippet = app.buttons["comment.11.1050462261"]
        // A full catalog can put the discussion below several episode rows.
        if !snippet.exists { app.swipeUp() }
        XCTAssertTrue(snippet.waitForExistence(timeout: 5))
        XCTAssertTrue(snippet.label.contains("A listener recommends Acquired."))
        capture("Acquired keyword and source")
        tap(snippet, in: app)
        let post = app.staticTexts["A listener recommends Acquired."]
        XCTAssertTrue(post.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["mention.1050462261"].label.contains("Positive mention"))
        capture("Endorsement and reply")
    }

    func scrub(_ position: XCUIElement, to fraction: CGFloat) {
        let from = position.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5))
        let to = position.coordinate(withNormalizedOffset: CGVector(dx: fraction, dy: 0.5))
        from.press(forDuration: 0.3, thenDragTo: to)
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

@MainActor
final class AnswerSettingsTests: XCTestCase {
    private func toggle(_ app: XCUIApplication, on: Bool) {
        let control = app.switches["On-device answers"].firstMatch
        tapSwitch(control)
        XCTAssertEqual(control.value as? String, on ? "1" : "0")
    }

    private func showQuestion(_ app: XCUIApplication) {
        app.buttons["Search"].firstMatch.tap()
        tap(app.buttons["Why do people like Acquired?"], in: app)
        XCTAssertTrue(app.buttons["Read discussion"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Cancel answer"].exists)
    }

    func testRepeatSummaryAndClearDuringLocalPlayback() {
        let app = openDiscover(model: "extract")
        app.buttons["show.1050462261"].tap()
        tap(app.buttons["Download episode"].firstMatch, in: app)
        XCTAssertTrue(app.buttons["Remove download"].firstMatch.waitForExistence(timeout: 6))
        app.buttons["Offline"].firstMatch.tap()
        toggleOfflineMode(app, on: true)
        tap(app.buttons["Play Morning ferry"], in: app)
        let mini = app.buttons["Open player"]
        XCTAssertTrue(mini.waitForExistence(timeout: 6))
        showQuestion(app)
        toggle(app, on: true)
        let selected = app.buttons["source.post.50877348"]
        for _ in 0..<2 {
            tap(app.buttons["Ask on this device"], in: app)
            XCTAssertTrue(app.staticTexts["Selected one local excerpt. Open it to check the context."].waitForExistence(timeout: 5))
            XCTAssertTrue(selected.label.contains("On-device selection"))
            XCTAssertTrue(app.buttons["Read discussion"].exists)
        }
        capture("Repeated selection and mini player")
        mini.tap()
        XCTAssertTrue(app.navigationBars["Now Playing"].waitForExistence(timeout: 6))
        XCTAssertEqual(app.buttons["Player play or pause"].label, "Pause")
        XCTAssertNotEqual(app.staticTexts["Elapsed time"].label, "0:00")
        capture("Playback after repeat · Reduce Motion \(UIAccessibility.isReduceMotionEnabled)")
        app.buttons["Close player"].tap()
        app.buttons["Discover"].firstMatch.tap()
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["Settings"].tap()
        tap(app.buttons["Clear summaries"], in: app)
        XCTAssertTrue(app.staticTexts["Summaries cleared."].waitForExistence(timeout: 5))
        capture("Cleared discussion summaries")
    }

    func testBothSwitchesCancelLateAnswerAndPersistOptOut() {
        let app = openDiscover(model: "delayed")
        app.buttons["Settings"].tap()
        toggle(app, on: true)
        XCTAssertTrue(app.staticTexts["Model ready. Answers run here only when you ask."].exists)
        capture("Answer preference")
        app.buttons["Done"].tap()
        showQuestion(app)
        XCTAssertEqual(app.switches["On-device answers"].firstMatch.value as? String, "1")
        let ask = app.buttons["Ask on this device"]
        tap(ask, in: app)
        XCTAssertTrue(app.buttons["Read discussion"].isHittable)
        tap(app.buttons["Cancel answer"], in: app)
        tap(ask, in: app)
        XCTAssertTrue(app.buttons["Cancel answer"].waitForExistence(timeout: 5))
        toggle(app, on: false)
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.buttons["Read discussion"].waitForExistence(timeout: 5))
        XCTAssertFalse(ask.exists)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS 'On-device selection'")).firstMatch.exists)
        app.buttons["Discover"].firstMatch.tap()
        app.buttons["Settings"].tap()
        XCTAssertEqual(app.switches["On-device answers"].firstMatch.value as? String, "0")
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["See all shows"].waitForExistence(timeout: 10))
        showQuestion(app)
        XCTAssertEqual(app.switches["On-device answers"].firstMatch.value as? String, "0")
        XCTAssertFalse(ask.exists)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS 'On-device selection'")).firstMatch.exists)
        tap(app.buttons["Read discussion"], in: app)
        XCTAssertTrue(app.buttons["reply.50877348"].waitForExistence(timeout: 5))
    }

    func testRefusalKeepsSearchSourcesAndPlaylistControls() {
        let app = openDiscover(model: "refused")
        showQuestion(app)
        toggle(app, on: true)
        tap(app.buttons["Ask on this device"], in: app)
        XCTAssertTrue(app.staticTexts["The model declined this question. Try another show or read the discussion."]
            .waitForExistence(timeout: 5))
        XCTAssertTrue(app.textFields["Shows, episodes, comments"].exists)
        tap(app.buttons["Read discussion"], in: app)
        XCTAssertTrue(app.buttons["reply.50877348"].waitForExistence(timeout: 5))
        app.buttons["Library"].firstMatch.tap()
        app.buttons["Playlists"].tap()
        XCTAssertTrue(app.buttons["New Playlist"].waitForExistence(timeout: 5))
    }

    func testDisabledIntelligenceAtLargeText() {
        let app = openDiscover(largeText: true, model: "disabled")
        app.buttons["Settings"].tap()
        tap(app.buttons["Clear summaries"], in: app)
        XCTAssertTrue(app.staticTexts["Summaries cleared."].waitForExistence(timeout: 5))
        capture("Clear summaries at accessibility large")
        app.buttons["Done"].tap()
        app.buttons["Search"].firstMatch.tap()
        toggle(app, on: true)
        XCTAssertTrue(app.staticTexts["Turn on Apple Intelligence in Settings, then check again."].exists)
        capture("Search with unavailable model")
        tap(app.buttons["Why do people like Acquired?"], in: app)
        XCTAssertFalse(app.buttons["Ask on this device"].exists)
        tap(app.buttons["Read discussion"], in: app)
        XCTAssertTrue(app.navigationBars["Hacker News"].waitForExistence(timeout: 5))
    }
}

@MainActor
final class SearchNavigationTests: XCTestCase {
    func testCachedKeywordShowsTwoCompleteMatchesAndWrapsAtLargeText() {
        let app = openDiscover(feed: "keyword")
        app.buttons["show.1050462261"].tap()
        let refreshed = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Publisher ·'")).firstMatch
        XCTAssertTrue(refreshed.waitForExistence(timeout: 12))
        let field = app.textFields["Shows, episodes, comments"]
        let matches = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'episode.' AND label CONTAINS 'Nvidia'"))
        func search() {
            app.buttons["Search"].firstMatch.tap()
            tap(field, in: app)
            field.typeText("Nvidia\n")
            XCTAssertTrue(matches.firstMatch.waitForExistence(timeout: 8))
            XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
            XCTAssertFalse(app.buttons["Why do people like Acquired?"].exists)
            XCTAssertFalse(app.staticTexts["Turn on to check this device. You can always search and read sources."].exists)
        }
        search()
        let first = matches.element(boundBy: 0)
        let second = matches.element(boundBy: 1)
        XCTAssertTrue(second.waitForExistence(timeout: 5))
        let filters = app.buttons["Filters"]
        XCTAssertLessThan(field.frame.maxY, filters.frame.minY)
        XCTAssertLessThan(filters.frame.maxY, first.frame.minY)
        XCTAssertLessThan(first.frame.maxY, second.frame.minY)
        let bar = app.tabBars.firstMatch
        let bottom = bar.exists && bar.frame.minY > app.frame.midY ? bar.frame.minY : app.frame.maxY
        XCTAssertLessThanOrEqual(second.frame.maxY, bottom)
        for match in [first, second] {
            XCTAssertTrue(match.isHittable)
            XCTAssertTrue(match.label.contains("How did Nvidia take graphics chips beyond games?"))
            XCTAssertTrue(match.label.contains("data centers, in part"))
            XCTAssertTrue(match.label.hasSuffix("Listing only"))
        }
        let height = first.frame.height
        capture("Nvidia · \(first.frame) · \(second.frame) · bottom \(bottom)")
        filters.tap()
        XCTAssertTrue(app.buttons["seed.show"].exists)
        app.buttons["topic.arts"].tap()
        app.buttons["Done"].tap()
        XCTAssertTrue(app.staticTexts["No matches"].waitForExistence(timeout: 5))
        tap(app.buttons["Clear filters"], in: app)
        XCTAssertEqual(field.value as? String, "Nvidia")
        XCTAssertTrue(second.waitForExistence(timeout: 5))

        app.terminate()
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        app.launch()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 10))
        search()
        XCTAssertGreaterThan(first.frame.height, height)
        XCTAssertTrue(first.label.contains("data centers, in part"))
        app.swipeUp()
        capture("Nvidia at accessibility large · Reduce Motion \(UIAccessibility.isReduceMotionEnabled)")
    }

    func testEligibleAcquiredQuestionNeedsAskAndEditsClearSelection() {
        let app = openDiscover(model: "extract")
        app.buttons["Search"].firstMatch.tap()
        tap(app.buttons["Why do people like Acquired?"], in: app)
        let ask = app.buttons["Ask on this device"]
        XCTAssertTrue(app.buttons["source.post.50877348"].waitForExistence(timeout: 8))
        XCTAssertFalse(ask.exists)
        tapSwitch(app.switches["On-device answers"].firstMatch)
        XCTAssertTrue(ask.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["source.post.50877348"].label.contains("On-device selection"))
        tap(ask, in: app)
        XCTAssertTrue(app.staticTexts["Selected one local excerpt. Open it to check the context."].waitForExistence(timeout: 5))
        tap(app.buttons["Clear search"], in: app)
        let field = app.textFields["Shows, episodes, comments"]
        field.tap()
        field.typeText("Unmatchedquasar?\n")
        XCTAssertTrue(app.staticTexts["No matches"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Try a show name or a shorter phrase."].exists)
        XCTAssertFalse(app.buttons["Read discussion"].exists)
        XCTAssertFalse(ask.exists)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS 'On-device selection'")).firstMatch.exists)
    }

    func testRapidEditsFilterRecoveryAndComment() {
        let app = openDiscover()
        app.buttons["Search"].firstMatch.tap()
        let field = app.textFields["Shows, episodes, comments"]
        field.tap()
        field.typeText("Roman Mars" + String(repeating: XCUIKeyboardKey.delete.rawValue, count: 10) + "ferry\n")

        let comment = app.buttons["comment.50877348.1050462261"]
        XCTAssertTrue(comment.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["show.394775318"].exists)
        XCTAssertTrue(app.buttons[ferry].label.contains("Listing only"))
        XCTAssertTrue(comment.label.contains("A reply mentions the ferry episode."))
        capture("Episode and comment matches")

        app.buttons["Filters"].tap()
        app.buttons["topic.arts"].tap()
        app.buttons["Done"].tap()
        XCTAssertTrue(app.staticTexts["No matches"].waitForExistence(timeout: 5))
        XCTAssertFalse(comment.exists)
        capture("Topic with no matches")
        tap(app.buttons["Clear topic"], in: app)
        tap(comment, in: app)
        XCTAssertTrue(app.staticTexts["A reply mentions the ferry episode."].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["parent.50876509"].exists)
        capture("Matched reply")
        app.navigationBars.buttons.firstMatch.tap()
        tap(app.buttons[ferry], in: app)
        XCTAssertTrue(app.navigationBars["Episode"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Morning ferry"].exists)
    }

    func testExactShowAndSourceAtLargeText() {
        let app = openDiscover(largeText: true)
        app.buttons["Search"].firstMatch.tap()
        let field = app.textFields["Shows, episodes, comments"]
        field.tap()
        field.typeText("Acquired\n")
        XCTAssertTrue(app.buttons["show.1050462261"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Read discussion"].waitForExistence(timeout: 5))
        capture("Show and source with larger text")
        tap(app.buttons["Read discussion"], in: app)
        tap(app.buttons["reply.50877348"], in: app)
        XCTAssertTrue(app.staticTexts["A reply mentions the ferry episode."].waitForExistence(timeout: 5))
        for _ in 0..<2 { app.navigationBars.buttons.firstMatch.tap() }
        tap(app.buttons["show.1050462261"], in: app)
        XCTAssertTrue(app.navigationBars["Show"].waitForExistence(timeout: 5))
    }
}

@MainActor
final class ThreadNavigationTests: XCTestCase {
    func testOfflineNestedRepliesAtLargeText() {
        let app = openDiscover(largeText: true)
        app.buttons["See all shows"].tap()
        tap(app.buttons["show.1050462261"], in: app)
        tap(app.buttons["Read discussion"], in: app)
        XCTAssertTrue(app.navigationBars["Hacker News"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["A listener suggests a pair of shows."].waitForExistence(timeout: 5))
        capture("Thread at accessibility large")
        tap(app.buttons["parent.50876124"], in: app)
        XCTAssertTrue(app.staticTexts["Original post"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Text unavailable offline."].exists)
        app.navigationBars.buttons.firstMatch.tap()
        tap(app.buttons["reply.50877348"], in: app)
        let deleted = app.buttons["reply.13"]
        XCTAssertTrue(deleted.waitForExistence(timeout: 5))
        XCTAssertTrue(deleted.label.contains("Deleted"))
        tap(deleted, in: app)
        XCTAssertTrue(app.staticTexts["Deleted comment"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["This comment was removed."].exists)
        capture("Removed parent with available replies")
        tap(app.buttons["reply.14"], in: app)
        XCTAssertTrue(app.staticTexts["Text unavailable offline."].waitForExistence(timeout: 5))
        for _ in 0..<4 { app.navigationBars.buttons.firstMatch.tap() }
        XCTAssertTrue(app.navigationBars["Show"].waitForExistence(timeout: 5))
    }

    func testVerifiedEpisodeAndShowOnlyContext() {
        let app = openDiscover()
        tap(app.buttons["show.1050462261"], in: app)
        XCTAssertTrue(app.buttons["Read discussion"].waitForExistence(timeout: 5))
        capture("Show source")
        tap(app.buttons["Read discussion"], in: app)
        XCTAssertTrue(app.buttons["reply.50877348"].waitForExistence(timeout: 5))
        capture("Hacker News")
        tap(app.buttons["mention.394775318"], in: app)
        XCTAssertTrue(app.staticTexts["99% Invisible"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        tap(app.buttons["reply.50877348"], in: app)
        tap(app.buttons[ferry], in: app)
        XCTAssertTrue(app.navigationBars["Episode"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Read discussion"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Read discussion"].label.contains("This episode"))
        capture("Verified episode")
        tap(app.buttons["Read discussion"], in: app)
        XCTAssertTrue(app.buttons["reply.13"].waitForExistence(timeout: 5))
        app.terminate()
        let online = openDiscover(feed: "normal")
        tap(online.buttons["show.394775318"], in: online)
        tap(online.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'episode.'")).firstMatch, in: online)
        XCTAssertTrue(online.buttons["Read discussion"].waitForExistence(timeout: 5))
        XCTAssertTrue(online.buttons["Read discussion"].label.contains("Show only"))
    }
}

@MainActor
final class DiscoverJourneyTests: XCTestCase {
    func testOfflineShelfAtLargestText() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = ["BP_TEST_LIBRARY": UUID().uuidString, "BP_TEST_MODE": "fixtures",
                                 "BP_TEST_DISCUSSION": "pair", "BP_TEST_FORBID_REQUESTS": "1"]
        let offline = ["-offlineMode", "YES"]
        app.launchArguments = offline
        app.launch()
        let acquired = app.buttons["show.1050462261"]
        let history = app.buttons["show.173001861"]
        XCTAssertTrue(acquired.waitForExistence(timeout: 10))
        acquired.press(forDuration: 1)
        XCTAssertTrue(app.buttons["Play latest"].waitForExistence(timeout: 5))
        app.buttons["Follow"].tap()
        XCTAssertTrue(acquired.wait(for: \.label, toEqual: "Acquired, Business, Following", timeout: 5))
        capture("Offline shelf with uncached covers")
        let original = acquired.frame.width
        for size in ["UICTContentSizeCategoryAccessibilityL", "UICTContentSizeCategoryAccessibilityXXXL"] {
            app.terminate()
            app.launchArguments = offline + ["-UIPreferredContentSizeCategoryName", size]
            app.launch()
            XCTAssertTrue(acquired.waitForExistence(timeout: 10))
            dragContent(in: app, by: acquired.frame.minY - 100)
            XCTAssertEqual(acquired.label, "Acquired, Business, Following")
            XCTAssertGreaterThan(acquired.frame.width, original)
            XCTAssertEqual(acquired.frame.minY, history.frame.minY, accuracy: 1)
            capture("Following · \(size)")
            if !app.frame.contains(history.frame) { acquired.swipeLeft() }
            XCTAssertEqual(history.label, "Dan Carlin’s Hardcore History, History")
            XCTAssertTrue(history.isHittable)
            capture("Long title · \(size)")
        }
        history.tap()
        XCTAssertTrue(app.buttons["Follow"].waitForExistence(timeout: 5))
    }

    func testFilterAndOpenEveryShowOffline() {
        let app = openDiscover()
        XCTAssertTrue(app.buttons[ferry].waitForExistence(timeout: 5))
        capture("Discover")
        app.buttons["Filter episodes, All topics"].tap()
        app.buttons["Arts"].tap()
        XCTAssertTrue(app.staticTexts["No episodes match"].waitForExistence(timeout: 5))
        tap(app.buttons["Show all episodes"], in: app)
        XCTAssertTrue(app.buttons[ferry].waitForExistence(timeout: 5))
        app.buttons["See all shows"].tap()
        XCTAssertTrue(app.buttons["Sort and layout"].isHittable)
        for show in ["394775318", "1050462261"] {
            tap(app.buttons["show." + show], in: app)
            XCTAssertTrue(app.buttons["Try again"].waitForExistence(timeout: 5))
            if show == "394775318" {
                XCTAssertTrue(app.staticTexts["No cached episodes"].exists)
            } else {
                app.buttons["Try again"].tap()
                XCTAssertTrue(app.buttons["Try again"].waitForExistence(timeout: 5))
                XCTAssertTrue(app.staticTexts["Snapshot · 2026-12-14"].exists)
                revealFirstEpisode(app.buttons[ferry], in: app)
                XCTAssertTrue(app.buttons[ferry].exists)
                XCTAssertFalse(app.buttons["Remove download"].exists)
            }
            app.navigationBars.buttons.firstMatch.tap()
        }
    }

    func testSameEpisodeThroughGridAndDiscoverAfterRelaunch() {
        let app = openDiscover()
        app.buttons["See all shows"].tap()
        tap(app.buttons["show.1050462261"], in: app)
        tap(app.buttons["Follow"], in: app)
        tap(app.buttons[ferry], in: app)
        XCTAssertTrue(app.staticTexts["Not downloaded"].waitForExistence(timeout: 5))
        app.buttons["Save Episode"].tap()
        app.buttons["Episode options"].tap()
        app.buttons["Play Next"].tap()
        capture("Episode detail")
        for _ in 0..<3 { app.navigationBars.buttons.firstMatch.tap() }
        tap(app.buttons["Episode options"], in: app)
        XCTAssertTrue(app.buttons["Remove from Saved"].exists)
        XCTAssertTrue(app.buttons["Remove from Queue"].exists)
        app.buttons["Mark Played"].tap()
        app.buttons["Library"].firstMatch.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Acquired'")).firstMatch.exists)
        for section in ["Up Next", "Saved"] {
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", section)).firstMatch.tap()
            XCTAssertTrue(app.buttons[ferry].waitForExistence(timeout: 5))
            app.navigationBars.buttons.firstMatch.tap()
        }

        app.terminate()
        app.launch()
        tap(app.buttons[ferry], in: app)
        XCTAssertTrue(app.buttons["Remove from Saved"].waitForExistence(timeout: 5))
        app.buttons["Episode options"].tap()
        XCTAssertTrue(app.buttons["Mark Unplayed"].exists)
        app.buttons["Remove from Queue"].tap()
        app.buttons["Remove from Saved"].tap()
        app.navigationBars.buttons.firstMatch.tap()
        tap(app.buttons["Episode options"], in: app)
        XCTAssertTrue(app.buttons["Save Episode"].exists)
        XCTAssertTrue(app.buttons["Play Last"].exists)
        app.buttons["Mark Unplayed"].tap()

        app.terminate()
        app.launch()
        tap(app.buttons["show.1050462261"], in: app)
        XCTAssertTrue(app.buttons["Following"].waitForExistence(timeout: 5))
        tap(app.buttons["Episode options"], in: app)
        XCTAssertTrue(app.buttons["Save Episode"].exists)
        XCTAssertTrue(app.buttons["Mark Played"].exists)
        XCTAssertTrue(app.buttons["Play Next"].exists)
    }

    func testLargeTextDetails() {
        let app = openDiscover(largeText: true)
        capture("Discover at accessibility large")
        app.buttons["See all shows"].tap()
        tap(app.buttons["show.1050462261"], in: app)
        XCTAssertTrue(app.buttons["Follow"].waitForExistence(timeout: 5))
        capture("Show at accessibility large")
        tap(app.buttons[ferry], in: app)
        XCTAssertTrue(app.navigationBars["Episode"].waitForExistence(timeout: 5))
        capture("Episode at accessibility large")
        tap(app.buttons["Download episode"], in: app)
        XCTAssertTrue(app.buttons["Remove download"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Downloaded"].exists)
    }
}

@MainActor
final class LibraryJourneyTests: XCTestCase {
    func testCollectionTargetsAtLargestText() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = ["BP_TEST_LIBRARY": UUID().uuidString, "BP_TEST_MODE": "baseline", "BP_TEST_FEED": "offline"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Episode snapshot · 2026-12-14"].waitForExistence(timeout: 30))
        app.buttons["show.1050462261"].tap()
        app.buttons["Follow"].tap()
        openNewPlaylistPicker(app, named: "Long queue")
        // Play the first selection to leave ten in Up Next and one in History.
        let next = app.buttons.matching(NSPredicate(
            format: "label BEGINSWITH 'Local episode' AND NOT value CONTAINS 'Selected'"
        )).firstMatch
        XCTAssertTrue(next.waitForExistence(timeout: 8))
        for _ in 0..<11 {
            if !next.exists { app.swipeUp() }
            next.tap()
        }
        app.buttons["Add"].tap()
        app.buttons["Play"].firstMatch.tap()
        _ = waitForMiniPlayer(app)
        app.buttons["Mini player play or pause"].tap()
        for _ in 0..<2 { app.navigationBars.buttons.firstMatch.tap() }
        XCTAssertEqual(app.buttons["Up Next"].value as? String, "10")
        capture("Library · multi-digit queue")
        app.terminate()
        app.launchArguments = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        let library = app.buttons["Library"].firstMatch
        XCTAssertTrue(library.waitForExistence(timeout: 10))
        library.tap()
        dragContent(in: app, by: app.buttons["Up Next"].frame.minY - 100)
        capture("Library destinations at maximum size")
        for (title, count) in [("Up Next", "10"), ("Saved episodes", "0"), ("History", "1"), ("Guests", "")] {
            let destination = app.buttons.matching(identifier: title)
            XCTAssertEqual(destination.count, 1)
            let row = destination.firstMatch
            XCTAssertEqual(row.value as? String ?? "", count)
            XCTAssertGreaterThanOrEqual(row.frame.minX, app.frame.minX)
            XCTAssertLessThanOrEqual(row.frame.maxX, app.frame.maxX)
            XCTAssertGreaterThanOrEqual(row.frame.height, 44)
            tap(row, in: app)
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 5))
            app.navigationBars.buttons.firstMatch.tap()
        }
    }

    func testOfflinePlaylistsAndQueueAfterRelaunch() {
        let app = start()
        func button(_ prefix: String) -> XCUIElement {
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
        }
        func create(_ name: String) {
            app.buttons["New Playlist"].tap()
            let alert = app.alerts.firstMatch
            alert.textFields.firstMatch.typeText(name)
            alert.buttons["Create"].tap()
        }
        func back() { app.navigationBars.buttons.firstMatch.tap() }
        func openLibrary() {
            XCTAssertTrue(app.buttons["Library"].firstMatch.waitForExistence(timeout: 10))
            app.buttons["Library"].firstMatch.tap()
        }

        // Add a second local episode from fixture XML before disconnecting.
        app.buttons["show.394775318"].tap()
        app.buttons["Episode options"].firstMatch.tap()
        app.buttons["Play Last"].tap()
        app.terminate()
        app.launchEnvironment["BP_TEST_FEED"] = "offline"
        app.launch()
        app.buttons["show.1050462261"].tap()
        app.buttons["Follow"].tap()
        app.buttons["Download episode"].tap()
        XCTAssertTrue(app.buttons["Remove download"].waitForExistence(timeout: 5))
        let options = app.buttons["Episode options"].firstMatch
        options.tap()
        app.buttons["Save Episode"].tap()
        options.tap()
        app.buttons["Add to Playlist"].tap()
        create("Short trip")

        openLibrary()
        capture("Following and playlists")
        app.buttons["Playlists"].tap()
        create("  Long trip  ")
        button("Long trip").tap()
        XCTAssertTrue(app.staticTexts["No episodes yet"].waitForExistence(timeout: 5))
        capture("Empty playlist")
        app.buttons["Add episodes"].tap()
        app.buttons["Morning ferry"].tap()
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.staticTexts["No episodes yet"].waitForExistence(timeout: 5))

        app.buttons["Add episodes"].tap()
        app.buttons["Morning ferry"].tap()
        app.buttons["Crossing the bay"].tap()
        capture("Add episodes")
        app.buttons["Add"].tap()
        app.buttons["Edit"].tap()
        app.buttons["Move Crossing the bay up"].tap()
        capture("Reordered playlist")
        app.buttons["Done"].tap()
        back()
        button("Short trip").tap()
        for action in ["Cancel", "Delete Playlist"] {
            app.buttons["Playlist options"].tap()
            app.buttons["Delete Playlist"].tap()
            let alert = app.alerts.firstMatch
            XCTAssertTrue(alert.waitForExistence(timeout: 5))
            alert.buttons[action].tap()
            if action == "Cancel" { XCTAssertTrue(app.buttons["Play Morning ferry"].exists) }
        }
        XCTAssertTrue(button("Long trip").waitForExistence(timeout: 5))
        app.terminate()
        app.launch()
        openLibrary()
        XCTAssertTrue(app.buttons["show.1050462261"].exists)
        app.buttons["show.1050462261"].tap()
        XCTAssertTrue(app.buttons["Following"].waitForExistence(timeout: 5))
        back()
        XCTAssertFalse(button("Short trip").exists)
        button("Long trip").tap()
        let first = app.buttons["Play Crossing the bay"]
        let second = app.buttons["Play Morning ferry"]
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertLessThan(first.frame.minY, second.frame.minY)
        XCTAssertTrue(app.buttons["Remove download"].exists)
        capture("Playlist after relaunch")
        back()
        button("Saved episodes").tap()
        XCTAssertTrue(second.waitForExistence(timeout: 5))
        app.buttons[ferry].tap()
        XCTAssertTrue(app.navigationBars["Episode"].waitForExistence(timeout: 5))
        back()
        back()
        button("Up Next").tap()
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertFalse(second.exists)
    }
}

@MainActor
final class TopicFilterTests: XCTestCase {
    func testOverrideAndCorrectionKeepSelectionUntilReset() {
        let app = openDiscover(feed: "topics")
        tap(app.buttons["Filter episodes, All topics"], in: app)
        app.buttons["Business"].tap()
        XCTAssertTrue(app.buttons[ferry].waitForExistence(timeout: 5))
        let acquired = app.buttons["show.1050462261"]
        acquired.tap()
        let publisher = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Publisher ·'")).firstMatch
        XCTAssertTrue(publisher.waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["Filter episodes, Business"].exists)
        XCTAssertTrue(app.staticTexts["No episodes match"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons[ferry].exists)
        tap(app.buttons["Show all episodes"], in: app)
        XCTAssertTrue(app.buttons[ferry].waitForExistence(timeout: 5))

        // Reopen with the ordinary fixture. Pulling removes the sole Science tag.
        app.terminate()
        app.launchEnvironment["BP_TEST_FEED"] = "normal"
        app.launch()
        tap(app.buttons["Filter episodes, All topics"], in: app)
        app.buttons["Science"].tap()
        XCTAssertTrue(app.buttons[ferry].waitForExistence(timeout: 5))
        acquired.tap()
        XCTAssertTrue(publisher.waitForExistence(timeout: 5))
        app.pullToRefreshShow()
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["Filter episodes, Science (unavailable)"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["No episodes match"].exists)
        capture("Retired selection")
        tap(app.buttons["Show all episodes"], in: app)
        XCTAssertTrue(app.buttons[ferry].waitForExistence(timeout: 5))
    }

    func testFilterOfflineWithLargerText() {
        let app = openDiscover(largeText: true)
        tap(app.buttons["Filter episodes, All topics"], in: app)
        app.buttons["Business"].tap()
        XCTAssertTrue(app.buttons["Filter episodes, Business"].waitForExistence(timeout: 5))
        capture("Selected topic at accessibility large")
        tap(app.buttons[ferry], in: app)
        XCTAssertTrue(app.navigationBars["Episode"].waitForExistence(timeout: 5))
    }
}

@MainActor
private extension XCTestCase {
    func openBaselineCatalog(largeText: Bool, download: String = "normal") -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["BP_TEST_LIBRARY"] = UUID().uuidString
        app.launchEnvironment["BP_TEST_MODE"] = "baseline"
        app.launchEnvironment["BP_TEST_DOWNLOAD"] = download
        app.launchEnvironment["BP_TEST_FEED"] = "offline"
        app.launchEnvironment["BP_TEST_FORBID_STREAMING"] = "1"
        if largeText {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        }
        app.launch()
        XCTAssertTrue(app.staticTexts["Episode snapshot · 2026-12-14"].waitForExistence(timeout: 30))
        return app
    }

    func openOfflineCatalog() -> XCUIApplication {
        let app = openBaselineCatalog(largeText: false)
        app.buttons["Offline"].firstMatch.tap()
        toggleOfflineMode(app, on: true)
        app.terminate()
        app.launchEnvironment["BP_TEST_FORBID_REQUESTS"] = "1"
        app.launchEnvironment["BP_TEST_REQUEST_COUNTS"] = "1"
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        app.launch()
        XCTAssertTrue(app.buttons["See all shows"].waitForExistence(timeout: 20))
        return app
    }

    func stageShow(_ title: String, by phrase: String, in app: XCUIApplication) {
        let field = app.textFields["Title or creator"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(phrase + "\n")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        let row = app.buttons[title]
        tap(row, in: app)
        XCTAssertTrue(row.isSelected)
        XCTAssertFalse((row.value as? String ?? "").isEmpty)
        capture("\(title) selected · Reduce Motion \(UIAccessibility.isReduceMotionEnabled)")
    }

    func queueLocalEpisodes(_ count: Int, download: String = "normal") -> XCUIApplication {
        let app = openBaselineCatalog(largeText: UIDevice.current.userInterfaceIdiom == .pad, download: download)
        let show = app.buttons["show.1050462261"]
        show.tap()
        let options = app.buttons.matching(identifier: "Episode options")
        if !app.navigationBars["Show"].waitForExistence(timeout: 3), show.isHittable { show.tap() }
        XCTAssertTrue(app.navigationBars["Show"].waitForExistence(timeout: 8))
        // A lazy show list can expose just one row at a time at larger sizes.
        for index in 0..<count {
            let label = "More actions for Local episode \(index + 1)"
            tap(options.matching(NSPredicate(format: "label == %@", label)).firstMatch, in: app)
            app.buttons["Play Last"].tap()
        }
        return app
    }

    func openListingOptions(_ app: XCUIApplication, query: String, hit: XCUIElement) {
        app.buttons["Search"].firstMatch.tap()
        let field = app.textFields["Shows, episodes, comments"]
        tap(field, in: app)
        field.typeText(query + "\n")
        tap(hit, in: app)
        XCTAssertTrue(app.staticTexts["Offline mode · Audio unavailable"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Download episode"].exists)
        capture("Missing recording · Reduce Motion \(UIAccessibility.isReduceMotionEnabled)")
        tap(app.buttons["Download options"], in: app)
        let alert = app.alerts["Not downloaded"]
        XCTAssertTrue(alert.buttons["Stay offline"].waitForExistence(timeout: 5))
        XCTAssertTrue(alert.buttons["Turn off and download"].isEnabled)
        XCTAssertTrue(alert.staticTexts.matching(NSPredicate(format: "label CONTAINS 'pending downloads'")).firstMatch.exists)
        capture("Download options")
    }

    func localQueue(downloadAll: Bool = false) -> XCUIApplication {
        let app = queueLocalEpisodes(3)
        // Up Next keeps these three download controls together, independent of the lazy show list.
        app.buttons["Library"].firstMatch.tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Up Next'")).firstMatch.tap()
        let download = app.buttons.matching(identifier: "Download episode")
        download.firstMatch.tap()
        let downloaded = app.buttons.matching(identifier: "Remove download")
        XCTAssertTrue(downloaded.firstMatch.waitForExistence(timeout: 5))
        download.element(boundBy: 1).tap()
        XCTAssertTrue(downloaded.element(boundBy: 1).waitForExistence(timeout: 5))
        if downloadAll {
            download.firstMatch.tap()
            XCTAssertTrue(downloaded.element(boundBy: 2).waitForExistence(timeout: 5))
        }
        app.navigationBars.buttons.firstMatch.tap()

        app.buttons["Offline"].firstMatch.tap()
        toggleOfflineMode(app, on: true)
        return app
    }
}

@MainActor
private extension XCTestCase {
    func openSignalEpisode(_ app: XCUIApplication) {
        tap(app.buttons["show.394775318"], in: app)
        let item = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH 'episode.' AND label CONTAINS 'Who Owns the Ocean?'"
        )).firstMatch
        tap(item, in: app)
        XCTAssertTrue(app.navigationBars["Episode"].waitForExistence(timeout: 5))
    }

    func saveSignalAndRelaunchOffline(_ app: XCUIApplication, largeText: Bool) {
        tap(app.buttons["Download episode"], in: app)
        XCTAssertTrue(app.buttons["Remove download"].waitForExistence(timeout: 5))
        tap(app.buttons["Save text for offline reading"], in: app)
        XCTAssertTrue(app.buttons["Read transcript"].waitForExistence(timeout: 5))
        app.buttons["Offline"].firstMatch.tap()
        toggleOfflineMode(app, on: true)
        app.terminate()
        app.launchEnvironment["BP_TEST_FEED"] = "offline"
        app.launchEnvironment["BP_TEST_FORBID_STREAMING"] = "1"
        if largeText {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        }
        app.launch()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 10))
    }
}

@MainActor
final class TranscriptReaderTests: XCTestCase {
    private func assertReader(_ app: XCUIApplication, playable: Bool = false) {
        XCTAssertTrue(app.navigationBars["Transcript"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Publisher transcript · English"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["fixtures.invalid"].exists)
        XCTAssertTrue(app.staticTexts["Text saved on this device"].exists)
        let passage = app.descendants(matching: .any).matching(NSPredicate(
            format: "label CONTAINS '0:04' AND label CONTAINS 'Low harbor tone'"
        )).firstMatch
        if !passage.exists { app.swipeUp() }
        XCTAssertTrue(passage.waitForExistence(timeout: 5))
        if playable { XCTAssertTrue(app.buttons["transcript.play.0"].waitForExistence(timeout: 5)) }
        else { XCTAssertNotEqual(passage.elementType, .button) }
    }

    func testSaveRelaunchReadAndRemoveWithoutAudio() {
        let app = openDiscover(feed: "transcripts")
        openSignalEpisode(app)
        tap(app.buttons["Save text for offline reading"], in: app)
        XCTAssertTrue(app.buttons["Read transcript"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Not downloaded"].exists)
        app.buttons["Offline"].firstMatch.tap()
        toggleOfflineMode(app, on: true)
        app.terminate()
        app.launchEnvironment["BP_TEST_FEED"] = "offline"
        app.launchEnvironment["BP_TEST_FORBID_STREAMING"] = "1"
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        app.launch()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 10))
        openSignalEpisode(app)
        tap(app.buttons["Read transcript"], in: app)
        assertReader(app)
        XCTAssertTrue(app.staticTexts["Reading only. Audio isn’t downloaded."].exists)
        capture("Offline text · Reduce Motion \(UIAccessibility.isReduceMotionEnabled)")
        app.buttons["Remove saved text"].tap()
        app.buttons["Remove text"].tap()
        XCTAssertTrue(app.staticTexts["Episode notes"].waitForExistence(timeout: 5))
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 10))
        openSignalEpisode(app)
        tap(app.buttons["Transcript"], in: app)
        XCTAssertTrue(app.staticTexts["Turn off Offline mode to save text."].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Episode notes"].exists)
        XCTAssertFalse(app.buttons["Remove saved text"].exists)
        capture("Notes after deletion")
    }

    func testPlayerOpensSameReaderAndFailedSaveCanRetry() {
        let app = openDiscover(feed: "transcripts", transcript: "fail-once")
        openSignalEpisode(app)
        tap(app.buttons["Save text for offline reading"], in: app)
        tap(app.buttons["Retry"], in: app)
        XCTAssertTrue(app.buttons["Read transcript"].waitForExistence(timeout: 5))
        app.swipeDown()
        tap(app.buttons["Download episode"], in: app)
        XCTAssertTrue(app.buttons["Remove download"].waitForExistence(timeout: 5))
        tap(app.buttons["Play Who Owns the Ocean?"], in: app)
        tap(app.buttons["Open player"], in: app)
        tap(app.buttons["Transcript"], in: app)
        assertReader(app, playable: true)
        XCTAssertFalse(app.staticTexts["Reading only. Audio isn’t downloaded."].exists)
        capture("Transcript from Now Playing")
    }
}

@MainActor
final class SpeechJourneyTests: XCTestCase {
    func testInstallTranscribeCancelAndResumeOffline() {
        let app = openDiscover(largeText: true, speech: "missing")
        tap(app.buttons["show.1050462261"], in: app)
        tap(app.buttons["Download episode"], in: app)
        XCTAssertTrue(app.buttons["Remove download"].waitForExistence(timeout: 5))
        app.buttons["Offline"].firstMatch.tap()
        tap(app.buttons["Install language"], in: app)
        let ready = app.staticTexts.matching(NSPredicate(format: "label ENDSWITH 'Ready offline'")).firstMatch
        XCTAssertTrue(ready.waitForExistence(timeout: 5))
        capture("Installed language")
        app.swipeDown()
        toggleOfflineMode(app, on: true)
        tap(app.buttons[ferry], in: app)
        tap(app.buttons["Transcript"], in: app)
        let start = app.buttons["Transcribe on this device"]
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        capture("Selected download")
        tap(start, in: app)
        let progress = app.progressIndicators["Transcription progress"]
        XCTAssertTrue(progress.waitForExistence(timeout: 5))
        XCTAssertTrue((progress.value as? String)?.contains("0:06") == true)
        capture("Progress · Reduce Motion \(UIAccessibility.isReduceMotionEnabled)")
        tap(app.buttons["Cancel transcription"], in: app)
        tap(app.buttons["Resume transcription"], in: app)
        let label = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Transcribed on this device'")).firstMatch
        XCTAssertTrue(label.waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["transcript.play.1"].waitForExistence(timeout: 5))
        capture("Local transcript")
        app.buttons["Search"].firstMatch.tap()
        let field = app.textFields["Shows, episodes, comments"]
        tap(field, in: app)
        field.typeText("second beacon\n")
        let hit = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'passage.'")).firstMatch
        XCTAssertTrue(hit.waitForExistence(timeout: 6))
        XCTAssertTrue(hit.label.contains("Transcribed on this device"))
    }
}

@MainActor
final class TranscriptSeekTests: XCTestCase {
    private func search(largeText: Bool = false) -> (XCUIApplication, XCUIElement) {
        let app = openDiscover(feed: "transcripts")
        openSignalEpisode(app)
        tap(app.buttons["Episode options"], in: app)
        tap(app.buttons["Play Last"], in: app)
        saveSignalAndRelaunchOffline(app, largeText: largeText)
        app.buttons["Search"].firstMatch.tap()
        let field = app.textFields["Shows, episodes, comments"]
        tap(field, in: app)
        field.typeText("high harbor tone\n")
        let hit = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'passage.'")).firstMatch
        XCTAssertTrue(hit.waitForExistence(timeout: 6))
        XCTAssertTrue(hit.label.contains("High harbor tone"))
        return (app, hit)
    }

    func testOfflineHighlightAndJumpFromSearchAndPlayer() {
        let (app, hit) = search(largeText: true)
        if !hit.isHittable { app.swipeUp() }
        capture("Search for high harbor tone")
        tap(hit, in: app)
        let high = app.buttons["transcript.play.1"]
        XCTAssertTrue(high.waitForExistence(timeout: 5))
        XCTAssertTrue(high.label.contains("Play from 0:13"))
        XCTAssertTrue(high.label.contains("High harbor tone"))
        capture("Highlighted cue · Reduce Motion \(UIAccessibility.isReduceMotionEnabled)")
        tap(high, in: app)
        tap(app.buttons["Mini player play or pause"], in: app)
        app.navigationBars.buttons.firstMatch.tap()
        tap(app.buttons["Open player"], in: app)
        let elapsed = app.staticTexts["Elapsed time"]
        XCTAssertTrue(elapsed.waitForExistence(timeout: 5))
        XCTAssertTrue(["0:13", "0:14", "0:15", "0:16", "0:17"].contains(elapsed.label), elapsed.label)
        tap(app.buttons["Transcript"], in: app)
        tap(app.buttons["transcript.play.0"], in: app)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(elapsed.waitForExistence(timeout: 5))
        XCTAssertTrue(["0:04", "0:05", "0:06", "0:07", "0:08"].contains(elapsed.label), elapsed.label)
    }

    func testDeleteDownloadBetweenSearchAndTapKeepsQueueAndText() {
        let (app, hit) = search()
        app.buttons["Offline"].firstMatch.tap()
        tap(app.buttons["Remove download"], in: app)
        app.buttons["Remove Download"].tap()
        XCTAssertTrue(app.staticTexts["No downloads"].waitForExistence(timeout: 6))
        app.buttons["Search"].firstMatch.tap()
        tap(hit, in: app)
        XCTAssertTrue(app.staticTexts["Reading only. Audio isn’t downloaded."].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["transcript.play.1"].exists)
        XCTAssertFalse(app.buttons["Open player"].exists)
        capture("Cached search result after audio removal")
        app.buttons["Library"].firstMatch.tap()
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Up Next'")).firstMatch, in: app)
        XCTAssertTrue(app.staticTexts["1 queued"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Play Who Owns the Ocean?"].exists)
    }
}

@MainActor
final class PlayerJourneyTests: XCTestCase {
    func testScrubEditAndRestoreWithLargeText() {
        let app = localQueue()
        app.terminate()
        app.launchArguments = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        app.launch()
        let library = app.buttons["Library"].firstMatch
        let upNext = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Up Next'")).firstMatch
        XCTAssertTrue(library.waitForExistence(timeout: 10))
        library.tap()
        tap(upNext, in: app)
        tap(app.buttons["Play Local episode 1"], in: app)
        let mini = app.buttons["Open player"]
        XCTAssertTrue(mini.waitForExistence(timeout: 8))
        app.buttons["Mini player play or pause"].tap()
        app.buttons["Offline"].firstMatch.tap()
        mini.tap()
        let position = app.descendants(matching: .any)["Playback position"]
        XCTAssertTrue(position.waitForExistence(timeout: 5))
        tap(app.buttons["Save Episode"], in: app)
        XCTAssertTrue(app.buttons["Remove from Saved"].waitForExistence(timeout: 5))
        if !position.isHittable { app.swipeUp() }
        scrub(position, to: 0.68)
        let elapsed = app.staticTexts["Elapsed time"]
        let time = elapsed.label
        XCTAssertTrue(["0:19", "0:20", "0:21"].contains(time), time)
        XCTAssertTrue(app.staticTexts["Remaining time"].label.hasPrefix("−"))
        capture("Scrubbed player · Reduce Motion \(UIAccessibility.isReduceMotionEnabled)")
        let middle = position.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        middle.press(forDuration: 0.1, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: -180)))
        XCTAssertEqual(elapsed.label, time, "A vertical scroll across the waveform must not seek.")
        tap(app.buttons["Playback speed"], in: app)
        app.buttons["1.5×"].tap()
        tap(app.buttons["Sleep timer"], in: app)
        app.buttons["5 minutes"].tap()
        if !app.buttons["Up Next"].isHittable { app.buttons["Player play or pause"].swipeUp() }
        tap(app.buttons["Up Next"], in: app)
        XCTAssertTrue(app.navigationBars["Up Next"].waitForExistence(timeout: 5))
        let current = app.descendants(matching: .any)["Current episode"]
        XCTAssertTrue(current.label.contains("Local episode 1"))
        app.buttons["Edit"].tap()
        tap(app.buttons["Move Local episode 3 up"], in: app)
        capture("Edited Up Next")
        app.buttons["Done"].tap()
        app.buttons["Queue options"].tap()
        app.buttons["Clear Queue"].tap()
        app.alerts.firstMatch.buttons["Cancel"].tap()
        XCTAssertTrue(app.staticTexts["2 queued"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertEqual(elapsed.label, time)
        app.buttons["Close player"].tap()
        app.buttons["Discover"].firstMatch.tap()
        XCTAssertEqual(mini.value as? String, time)
        app.terminate()
        app.launch()
        XCTAssertTrue(mini.waitForExistence(timeout: 10))
        XCTAssertEqual(mini.value as? String, time)
        mini.tap()
        XCTAssertTrue(app.navigationBars["Now Playing"].waitForExistence(timeout: 5))
        XCTAssertEqual(elapsed.label, time)
        XCTAssertFalse(position.exists)
        XCTAssertEqual(app.buttons["Player play or pause"].label, "Play")
        XCTAssertEqual(app.buttons["Playback speed"].value as? String, "1.5 times")
        capture("Restored paused")
        app.buttons["Close player"].tap()
        library.tap()
        tap(upNext, in: app)
        app.buttons["Edit"].tap()
        let moved = app.buttons["Move Local episode 3 up"]
        XCTAssertTrue(moved.waitForExistence(timeout: 5))
        XCTAssertFalse(moved.isEnabled)
        app.buttons["Done"].tap()
        app.buttons["Queue options"].tap()
        app.buttons["Clear Queue"].tap()
        app.alerts.firstMatch.buttons["Clear Queue"].tap()
        XCTAssertTrue(app.staticTexts["Your queue is empty"].waitForExistence(timeout: 5))
        XCTAssertTrue(current.label.contains("Local episode 1"))
    }

    func testLibraryAndPreparedPlaylistAskBeforeReplacing() {
        let app = openDiscover(feed: "normal")
        app.buttons["show.394775318"].tap()
        app.buttons["Episode options"].firstMatch.tap()
        app.buttons["Play Last"].tap()
        openNewPlaylistPicker(app, named: "Ferries")
        app.buttons["Morning ferry"].tap()
        app.buttons["Crossing the bay"].tap()
        app.buttons["Add"].tap()
        let alert = app.alerts.firstMatch
        for action in ["Play", "Shuffle"] {
            app.buttons[action].tap()
            XCTAssertTrue(app.alerts["Replace Up Next?"].waitForExistence(timeout: 5))
            alert.buttons["Cancel"].tap()
            XCTAssertFalse(app.buttons["Open player"].exists)
        }
        openPreparedPlaylist(app, named: "Ferries")
        tap(app.buttons["Make available offline"], in: app)
        app.buttons["Prepare now"].tap()
        XCTAssertTrue(app.staticTexts["2 of 2 ready"].firstMatch.waitForExistence(timeout: 8))
        tap(app.buttons["Play"], in: app)
        XCTAssertTrue(app.alerts["Replace Up Next?"].waitForExistence(timeout: 5))
        capture("Confirm prepared playlist")
        alert.buttons["Play"].tap()
        let mini = app.buttons["Open player"]
        XCTAssertTrue(mini.waitForExistence(timeout: 8))
        XCTAssertTrue(mini.label.contains("Morning ferry"))
        mini.tap()
        XCTAssertTrue(app.navigationBars["Now Playing"].waitForExistence(timeout: 5))
        capture("Prepared playlist playing")
        tap(app.buttons["Up Next"], in: app)
        XCTAssertTrue(app.buttons["Play Crossing the bay"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["1 queued"].exists)
    }
}

@MainActor
final class QueueRecoveryTests: XCTestCase {
    func testQueuedListingRetriesWithoutChangingPlayback() throws {
        let app = queueLocalEpisodes(3, download: "partial")
        app.buttons["Download episode"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Remove download"].waitForExistence(timeout: 8))
        app.buttons["Play Local episode 1"].tap()
        let mini = waitForMiniPlayer(app)
        let tick = expectation(for: NSPredicate(format: "value != '0:00'"), evaluatedWith: mini)
        wait(for: [tick], timeout: 8)
        let toggle = app.buttons["Mini player play or pause"]
        toggle.tap()
        XCTAssertTrue(toggle.wait(for: \.label, toEqual: "Play", timeout: 5))
        let time = try XCTUnwrap(mini.value as? String)
        app.buttons["Offline"].firstMatch.tap()
        toggleOfflineMode(app, on: true)

        let hit = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH 'episode.' AND label CONTAINS 'Local episode 2' AND label CONTAINS 'Acquired'"
        )).firstMatch
        openListingOptions(app, query: "Acquired", hit: hit)
        app.buttons["Turn off and download"].tap()
        XCTAssertTrue(app.alerts["Better Podcasts"].waitForExistence(timeout: 8))
        app.buttons["OK"].tap()
        XCTAssertFalse(app.buttons["Remove download"].exists)
        XCTAssertEqual(mini.value as? String, time)
        tap(app.buttons["Retry download"], in: app)
        XCTAssertTrue(app.buttons["Remove download"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["Play Local episode 2"].exists)
        XCTAssertTrue(mini.label.contains("Local episode 1"))
        XCTAssertEqual(mini.value as? String, time)
        XCTAssertEqual(toggle.label, "Play")
        capture("Verified download awaiting Play")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertEqual(app.textFields["Shows, episodes, comments"].value as? String, "Acquired")
        XCTAssertTrue(hit.label.contains("Audio on this device"))

        app.buttons["Library"].firstMatch.tap()
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Up Next'")).firstMatch, in: app)
        let second = app.buttons["Play Local episode 2"]
        let third = app.buttons["Play Local episode 3"]
        XCTAssertTrue(third.waitForExistence(timeout: 5))
        XCTAssertLessThan(second.frame.minY, third.frame.minY)
        app.navigationBars.buttons.firstMatch.tap()
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'History'")).firstMatch, in: app)
        XCTAssertTrue(app.buttons["Play Local episode 1"].waitForExistence(timeout: 5))
        XCTAssertFalse(second.exists)
        app.buttons["Search"].firstMatch.tap()
        tap(hit, in: app)
        tap(second, in: app)
        XCTAssertTrue(toggle.wait(for: \.label, toEqual: "Pause", timeout: 8))
        XCTAssertTrue(mini.label.contains("Local episode 2"))
        toggle.tap()
    }

    func testLocalQueueWithMissingMiddleItem() {
        let app = localQueue()
        app.buttons["Library"].firstMatch.tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Up Next'")).firstMatch.tap()
        app.buttons["Play Local episode 1"].tap()
        let mini = app.buttons["Open player"]
        XCTAssertTrue(mini.waitForExistence(timeout: 8))
        XCTAssertTrue(mini.label.contains("Local episode 1"))
        app.buttons["Mini player play or pause"].tap()
        capture("Up Next before missing item")
        app.buttons["Play Local episode 2"].tap()
        let alert = app.alerts["Not downloaded"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        capture("Recovery choices")
        alert.buttons["Retry"].tap()
        XCTAssertTrue(alert.buttons["Skip"].waitForExistence(timeout: 5))
        XCTAssertTrue(mini.label.contains("Local episode 1"))
        XCTAssertTrue(app.buttons["Play Local episode 2"].exists)
        alert.buttons["Skip"].tap()
        XCTAssertTrue(app.staticTexts["Your queue is empty"].waitForExistence(timeout: 8))
        XCTAssertTrue(mini.label.contains("Local episode 3"))
        XCTAssertEqual(app.buttons["Mini player play or pause"].label, "Pause")
        capture("After explicit skip")
    }
}

@MainActor
final class OfflineSwitchTests: XCTestCase {
    func testListingOptionsStayOfflineThenCancelTransfer() {
        let app = openDiscover(download: "hanging")
        app.buttons["Offline"].firstMatch.tap()
        toggleOfflineMode(app, on: true)
        app.terminate()
        app.launchEnvironment["BP_TEST_FORBID_REQUESTS"] = "1"
        app.launchEnvironment["BP_TEST_REQUEST_COUNTS"] = "1"
        app.launchEnvironment["BP_TEST_FORBID_STREAMING"] = "1"
        app.launch()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 12))
        let hit = app.buttons[ferry]
        openListingOptions(app, query: "ferry", hit: hit)
        app.buttons["Stay offline"].tap()
        XCTAssertTrue(app.buttons["Download options"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(hit.label.contains("Listing only"))
        XCTAssertEqual(app.textFields["Shows, episodes, comments"].value as? String, "ferry")
        app.swipeDown()
        tap(app.buttons["Filters"], in: app)
        XCTAssertTrue(app.staticTexts["Fixture requests 0, blocked 0"].waitForExistence(timeout: 5))
        app.buttons["Done"].tap()
        app.buttons["Offline"].firstMatch.tap()
        checkOfflineMode(app, on: true)

        app.terminate()
        app.launchEnvironment["BP_TEST_FORBID_REQUESTS"] = nil
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        app.launch()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 12))
        openListingOptions(app, query: "ferry", hit: hit)
        app.buttons["Turn off and download"].tap()
        let cancel = app.buttons["Cancel download"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 5))
        XCTAssertEqual(cancel.value as? String, "0%")
        capture("Transfer on episode details")
        tap(cancel, in: app)
        XCTAssertTrue(app.buttons["Download episode"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Open player"].exists)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(hit.label.contains("Listing only"))
        XCTAssertEqual(app.textFields["Shows, episodes, comments"].value as? String, "ferry")
    }

    func testBothControlsAndRelaunchAtLargeText() {
        let app = openDiscover(largeText: true)
        app.buttons["Settings"].tap()
        toggleOfflineMode(app, on: true)
        capture("Settings offline")
        app.buttons["Done"].tap()
        app.buttons["Offline"].firstMatch.tap()
        checkOfflineMode(app, on: true)
        capture("Offline at larger text")
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 10))
        app.buttons["Offline"].firstMatch.tap()
        checkOfflineMode(app, on: true)
        toggleOfflineMode(app, on: false)
        app.buttons["Discover"].firstMatch.tap()
        app.buttons["Settings"].tap()
        checkOfflineMode(app, on: false)
    }

    func testStreamStopsAndRecoveryDownloadPlaysLocally() {
        let app = openDiscover(feed: "hanging")
        app.buttons["show.1050462261"].tap()
        tap(app.buttons["Play Morning ferry"], in: app)
        let player = app.buttons["Mini player play or pause"]
        XCTAssertTrue(player.waitForExistence(timeout: 5))
        XCTAssertEqual(player.label, "Pause")
        app.buttons["Offline"].firstMatch.tap()
        toggleOfflineMode(app, on: true)
        XCTAssertEqual(player.label, "Play")
        player.tap()
        XCTAssertTrue(app.alerts["Not downloaded"].waitForExistence(timeout: 5))
        capture("Missing audio")
        app.buttons["Stay offline"].tap()
        checkOfflineMode(app, on: true)
        player.tap()
        app.buttons["Turn off and download"].tap()
        XCTAssertTrue(app.buttons["Remove download"].waitForExistence(timeout: 5))
        checkOfflineMode(app, on: false)
        XCTAssertEqual(player.label, "Play")
        player.tap()
        toggleOfflineMode(app, on: true)
        XCTAssertEqual(player.label, "Pause")
        capture("Downloaded playback")
        player.tap()
    }

    func testPauseRefreshAndTransferThenCancelBeforeReconnecting() {
        let app = openDiscover(feed: "hanging", download: "hanging")
        app.buttons["show.1050462261"].tap()
        tap(app.buttons["Download episode"], in: app)
        XCTAssertTrue(app.buttons["Cancel download"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.activityIndicators["Refreshing episodes"].exists)
        // A show view releases its check on disappearance. Play latest on the
        // uncached show keeps a publisher request running across the tab switch.
        let show = app.navigationBars["Show"]
        show.buttons["BackButton"].tap()
        XCTAssertTrue(show.waitForNonExistence(timeout: 10),
                      "Back did not dismiss the Acquired show during refresh")
        let otherShow = app.buttons["show.394775318"]
        XCTAssertTrue(otherShow.wait(for: \.isHittable, toEqual: true, timeout: 10),
                      "99% Invisible did not become tappable on Discover")
        otherShow.press(forDuration: 0.7)
        app.buttons["Play latest"].tap()
        app.buttons["Offline"].firstMatch.tap()
        toggleOfflineMode(app, on: true)
        capture("Paused transfer")
        app.buttons["Discover"].firstMatch.tap()
        app.buttons["See all shows"].tap()
        app.buttons["Sort and layout"].tap()
        app.buttons["View Ask HN discussion"].tap()
        XCTAssertTrue(app.alerts["Better Podcasts"].waitForExistence(timeout: 5))
        app.buttons["OK"].tap()
        app.buttons["Offline"].firstMatch.tap()
        app.buttons["Cancel download"].tap()
        toggleOfflineMode(app, on: false)
        XCTAssertTrue(app.staticTexts["No downloads"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Cancel download"].exists)
    }
}

@MainActor
final class SupporterNavigationTests: XCTestCase {
    func testOfflineEvidenceAndRetractionAfterRelaunch() {
        let app = openDiscover(discussion: "pair")
        let acquired = app.buttons["show.1050462261"]
        let partner = app.buttons["recommended.173001861"]
        let evidence = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'See who recommended both'")).firstMatch
        tap(acquired, in: app)
        XCTAssertTrue(partner.waitForExistence(timeout: 5))
        XCTAssertTrue(partner.label.contains("2 people recommended both"))
        XCTAssertTrue(partner.label.contains("Hardcore History"))
        tap(partner, in: app)
        XCTAssertTrue(app.staticTexts["Dan Carlin’s Hardcore History"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        tap(evidence, in: app)
        let seed = app.buttons["evidence.11"]
        let candidate = app.buttons["evidence.12"]
        let both = app.buttons["evidence.50876509"]
        XCTAssertTrue(candidate.waitForExistence(timeout: 5))
        XCTAssertTrue(seed.label.contains("Acquired"))
        XCTAssertTrue(candidate.label.contains("Hardcore History"))
        XCTAssertTrue(both.label.contains("Both shows"))
        app.swipeUp()
        capture("Sources grouped by contributor")
        for (source, text) in [(seed, "A listener recommends Acquired."),
                               (candidate, "The same listener recommends Hardcore History.")] {
            tap(source, in: app)
            XCTAssertTrue(app.staticTexts[text].waitForExistence(timeout: 5))
            app.navigationBars.buttons.firstMatch.tap()
        }
        app.terminate()
        app.launchEnvironment["BP_TEST_DISCUSSION"] = "retracted"
        app.launch()
        XCTAssertTrue(acquired.waitForExistence(timeout: 10))
        tap(acquired, in: app)
        XCTAssertTrue(partner.waitForExistence(timeout: 5))
        XCTAssertTrue(partner.label.contains("1 person recommended both"))
        tap(evidence, in: app)
        XCTAssertTrue(both.waitForExistence(timeout: 5))
        XCTAssertFalse(seed.exists)
        XCTAssertFalse(candidate.exists)
        tap(both, in: app)
        XCTAssertTrue(app.staticTexts["A listener recommends both shows."].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["mention.1050462261"].label.contains("Positive mention"))
        XCTAssertTrue(app.buttons["mention.173001861"].label.contains("Positive mention"))
        capture("One source for both shows")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(partner.waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(acquired.waitForExistence(timeout: 5))
    }

    func testNeutralMentionIsNotARecommendation() {
        let app = openDiscover()
        tap(app.buttons["show.1050462261"], in: app)
        XCTAssertTrue(app.staticTexts["No shared recommendations in this discussion yet."].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["recommended.394775318"].exists)
    }

    func testSingleContributorAtLargerText() {
        let app = openDiscover(largeText: true, discussion: "retracted")
        tap(app.buttons["show.1050462261"], in: app)
        let partner = app.buttons["recommended.173001861"]
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'See who recommended both'")).firstMatch, in: app)
        XCTAssertTrue(partner.label.contains("1 person recommended both"))
        app.swipeUp()
        capture("Single contributor at accessibility large")
        tap(app.buttons["evidence.50876509"], in: app)
        XCTAssertTrue(app.staticTexts["A listener recommends both shows."].waitForExistence(timeout: 5))
    }
}

@MainActor
final class DiscoveryJourneyTests: XCTestCase {
    func testOfflineEndorsementAndReplyAfterRelaunch() {
        let app = openDiscover(largeText: true, discussion: "pair")
        for firstInstall in [true, false] {
            if !firstInstall {
                app.terminate()
                app.launch()
            }
            tap(app.buttons["Offline"].firstMatch, in: app)
            if firstInstall {
                toggleOfflineMode(app, on: true)
            } else {
                checkOfflineMode(app, on: true)
            }
            openAcquiredEndorsement(app)
            tap(app.buttons["reply.12"], in: app)
            XCTAssertTrue(app.staticTexts["The same listener recommends Hardcore History."].waitForExistence(timeout: 5))
            XCTAssertTrue(app.buttons["parent.11"].exists)
            let history = app.buttons["mention.173001861"]
            XCTAssertTrue(history.label.contains("Positive mention"))
            capture("Reply at accessibility large")
            tap(history, in: app)
            let recommendation = app.buttons["recommended.1050462261"]
            XCTAssertTrue(recommendation.waitForExistence(timeout: 5))
            XCTAssertTrue(recommendation.label.contains("2 people recommended both"))
            tap(recommendation, in: app)
            XCTAssertTrue(app.staticTexts["Acquired"].waitForExistence(timeout: 5))
        }
    }
}

@MainActor
final class ArtworkJourneyTests: XCTestCase {
    func testPreparedCoverAfterOfflineRelaunch() {
        let app = openDiscover(feed: "normal")
        func checkPreparedCover() {
            waitForOfflineProgress(app, ready: 1, total: 1)
            XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '1 of 1 covers cached'"))
                .firstMatch.waitForExistence(timeout: 5))
        }

        app.buttons["show.1050462261"].tap()
        tap(app.buttons["Episode options"].firstMatch, in: app)
        app.buttons["Play Last"].tap()
        app.buttons["Offline"].firstMatch.tap()
        tap(app.buttons["Make available offline"], in: app)
        app.buttons["Prepare now"].tap()
        checkPreparedCover()
        let episode = app.buttons["Play Morning ferry"]
        revealFirstEpisode(episode, in: app)
        XCTAssertTrue(episode.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertFalse(app.buttons["Open player"].exists)
        capture("Prepared cover in On this device")
        app.swipeDown()
        toggleOfflineMode(app, on: true)
        app.terminate()

        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        app.launch()
        let show = app.buttons["show.1050462261"]
        XCTAssertTrue(show.waitForExistence(timeout: 10))
        capture("Offline Discover")
        tap(show, in: app)
        XCTAssertTrue(app.buttons["Follow"].waitForExistence(timeout: 5))
        capture("Offline show")
        app.buttons["Offline"].firstMatch.tap()
        checkOfflineMode(app, on: true)
        checkPreparedCover()
        tap(episode, in: app)
        let mini = waitForMiniPlayer(app)
        XCTAssertTrue(mini.label.contains("Morning ferry"))
        capture("On this device and mini player")
        mini.tap()
        let play = app.buttons["Player play or pause"]
        XCTAssertTrue(play.waitForExistence(timeout: 5))
        XCTAssertTrue(play.wait(for: \.label, toEqual: "Pause", timeout: 5))
        capture("Offline Now Playing")
        tap(play, in: app)
        XCTAssertTrue(play.wait(for: \.label, toEqual: "Play", timeout: 5))
    }
}

@MainActor
final class FlightTests: XCTestCase {
    func testPreparedPlaylistAcrossStrictRelaunches() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = [
            "BP_TEST_LIBRARY": UUID().uuidString, "BP_TEST_MODE": "baseline",
            "BP_TEST_DISCUSSION": "pair", "BP_TEST_MODEL": "disabled",
            "BP_TEST_FEED": "normal", "BP_TEST_DOWNLOAD": "partial"
        ]
        app.launch()
        XCTAssertTrue(app.staticTexts["Episode snapshot · 2026-12-14"].waitForExistence(timeout: 30))
        openNewPlaylistPicker(app, named: "Flight")
        let field = app.textFields["Episode or show"]
        field.tap()
        field.typeText("Acquired\n")
        XCTAssertTrue(app.buttons["Local episode 3"].waitForExistence(timeout: 8))
        for index in 1...3 {
            let button = app.buttons["Local episode \(index)"]
            XCTAssertEqual(button.value as? String, "Acquired")
            button.tap()
        }
        app.buttons["Add"].tap()
        // The first file will have both a manual pin and a playlist pin.
        app.buttons["Download episode"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Remove download"].firstMatch.waitForExistence(timeout: 8))

        func checkFlight(_ count: Int, minutes: Int) {
            waitForOfflineProgress(app, ready: count, total: 3)
            XCTAssertTrue(app.staticTexts["\(minutes) min at 1×"].firstMatch.exists)
        }
        openPreparedPlaylist(app, named: "Flight")
        checkFlight(1, minutes: 1)
        tap(app.buttons["Make available offline"], in: app)
        app.buttons["Prepare now"].tap()
        checkFlight(2, minutes: 1)
        XCTAssertTrue(app.buttons["Local episode 2, Acquired"].exists)
        capture("Flight interrupted")
        app.terminate()
        app.launchEnvironment["BP_TEST_DOWNLOAD"] = "normal"
        app.launch()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 12))
        openPreparedPlaylist(app, named: "Flight")
        checkFlight(2, minutes: 1)
        tap(app.buttons["Retry missing items"], in: app)
        checkFlight(3, minutes: 2)
        app.swipeDown()
        toggleOfflineMode(app, on: true)
        app.terminate()

        // Keep the fixture network available. Even a valid request must fail the test.
        app.launchEnvironment["BP_TEST_FORBID_REQUESTS"] = "1"
        app.launch()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 12))
        app.buttons["Settings"].tap()
        checkOfflineMode(app, on: true)
        app.buttons["Done"].tap()
        openAcquiredEndorsement(app)
        app.buttons["Library"].firstMatch.tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Flight'")).firstMatch.tap()
        app.buttons["Remove download"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Release Flight"].waitForExistence(timeout: 5))
        app.buttons["Release Manual download"].tap()
        app.navigationBars.buttons.firstMatch.tap()
        openPreparedPlaylist(app, named: "Flight")
        checkFlight(3, minutes: 2)
        capture("Cold launch with all three files")
        tap(app.buttons["Play"], in: app)
        let mini = app.buttons["Open player"]
        let toggle = app.buttons["Mini player play or pause"]
        XCTAssertTrue(mini.waitForExistence(timeout: 8))
        XCTAssertTrue(mini.label.contains("Local episode 1"))
        toggle.tap()
        mini.tap()
        let position = app.descendants(matching: .any)["Playback position"]
        XCTAssertTrue(position.waitForExistence(timeout: 8))
        scrub(position, to: 0.68)
        let time = app.staticTexts["Elapsed time"].label
        XCTAssertTrue(["0:19", "0:20", "0:21"].contains(time), time)
        tap(app.buttons["Up Next"], in: app)
        app.buttons["Edit"].tap()
        app.buttons["Move Local episode 3 up"].tap()
        app.buttons["Done"].tap()
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["Close player"].tap()

        let third = app.buttons["Play Local episode 3"]
        let second = app.buttons["Play Local episode 2"]
        func checkQueue() {
            app.buttons["Library"].firstMatch.tap()
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Up Next'")).firstMatch.tap()
            XCTAssertLessThan(third.frame.minY, second.frame.minY)
        }
        checkQueue()
        app.buttons["Remove download"].firstMatch.tap()
        app.buttons["Release Flight"].tap()
        XCTAssertTrue(app.buttons["Download episode"].waitForExistence(timeout: 8))
        third.tap()
        let failure = app.alerts["Not downloaded"]
        XCTAssertTrue(failure.waitForExistence(timeout: 5))
        failure.buttons["Stay offline"].tap()
        XCTAssertLessThan(third.frame.minY, second.frame.minY)
        XCTAssertEqual(mini.value as? String, time)
        capture("Missing first in queue")
        app.terminate()
        app.launchEnvironment["BP_TEST_FEED"] = "offline"
        app.launch()
        XCTAssertTrue(mini.waitForExistence(timeout: 12))
        XCTAssertTrue(mini.label.contains("Local episode 1"))
        XCTAssertEqual(mini.value as? String, time)
        openPreparedPlaylist(app, named: "Flight")
        checkFlight(2, minutes: 1)
        XCTAssertTrue(app.buttons["Local episode 3, Acquired"].exists)
        checkQueue()
        third.tap()
        XCTAssertTrue(failure.waitForExistence(timeout: 5))
        failure.buttons["Skip"].tap()
        XCTAssertTrue(app.staticTexts["Your queue is empty"].waitForExistence(timeout: 8))
        XCTAssertTrue(mini.label.contains("Local episode 2"))
        XCTAssertEqual(toggle.label, "Pause")
        mini.tap()
        XCTAssertTrue(position.waitForExistence(timeout: 8))
        scrub(position, to: 0.85)
        let stopped = expectation(for: NSPredicate(format: "label == 'Play'"),
                                  evaluatedWith: app.buttons["Player play or pause"])
        wait(for: [stopped], timeout: 12)
        app.buttons["Close player"].tap()
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 12))
        XCTAssertFalse(mini.exists)
        openPreparedPlaylist(app, named: "Flight")
        checkFlight(2, minutes: 1)
        checkOfflineMode(app, on: true)
        app.buttons["Library"].firstMatch.tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'History'")).firstMatch.tap()
        let played = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Local episode 2' AND label CONTAINS 'Played'"))
        XCTAssertTrue(played.firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(third.exists)
        capture("History after local completion")
    }
}

@MainActor
final class TripJourneyTests: XCTestCase {
    func testOneMissingAtSmallestTextOffline() { checkMissing(count: 1, largest: false, strict: true) }
    func testOneMissingAtLargestTextOnline() { checkMissing(count: 1, largest: true, strict: false) }
    func testTwentyMissingAtSmallestTextOnline() { checkMissing(count: 20, largest: false, strict: false) }
    func testTwentyMissingAtLargestTextOffline() { checkMissing(count: 20, largest: true, strict: true) }

    private func checkMissing(count: Int, largest: Bool, strict: Bool) {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = [
            "BP_TEST_LIBRARY": UUID().uuidString, "BP_TEST_MODE": "baseline",
            "BP_TEST_TRIP_QUEUE": String(count), "BP_TEST_REQUEST_COUNTS": "1",
            "BP_TEST_FORBID_STREAMING": "1"
        ]
        if strict {
            app.launch()
            XCTAssertTrue(app.staticTexts["Episode snapshot · 2026-12-14"].waitForExistence(timeout: 30))
            app.buttons["Offline"].firstMatch.tap()
            toggleOfflineMode(app, on: true)
            app.terminate()
            app.launchEnvironment["BP_TEST_FORBID_REQUESTS"] = "1"
            app.launchEnvironment["BP_TEST_TRIP_QUEUE"] = nil
        }
        app.launchArguments = ["-UIPreferredContentSizeCategoryName",
                               largest ? "UICTContentSizeCategoryAccessibilityXXXL" : "UICTContentSizeCategoryXS"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Episode snapshot · 2026-12-14"].waitForExistence(timeout: 30))
        func requests() -> String {
            app.buttons["Search"].firstMatch.tap()
            tap(app.buttons["Filters"], in: app)
            let counter = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Fixture requests'")).firstMatch
            for _ in 0..<5 where !counter.exists { app.swipeUp() }
            XCTAssertTrue(counter.waitForExistence(timeout: 5))
            XCTAssertEqual(counter.value as? String, "Transfers 0")
            let reading = counter.label
            XCTAssertTrue(reading.hasSuffix("blocked 0"))
            app.buttons["Done"].tap()
            app.buttons["Offline"].firstMatch.tap()
            return reading
        }
        let before = requests()
        if strict { XCTAssertEqual(before, "Fixture requests 0, blocked 0") }
        checkOfflineMode(app, on: strict)
        waitForOfflineProgress(app, ready: 0, total: count)
        let summary = app.buttons["Missing audio · \(count)"]
        let titles = (1...count).map { "The long way around the Pacific by overnight ferry, part \($0)" }
        let labels = titles.map { $0 + ", Local fixture 6" }
        XCTAssertTrue(summary.waitForExistence(timeout: 5))
        if count > 1 {
            XCTAssertEqual(summary.value as? String, "Collapsed")
            tap(summary, in: app)
        }
        XCTAssertEqual(summary.value as? String, "Expanded")
        let links = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'The long way'"))
        XCTAssertEqual(links.allElementsBoundByIndex.map(\.label), labels)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'saved · ≈'")).firstMatch.exists)
        let ends = count == 1 ? [0] : [0, count - 1]
        for index in ends {
            let row = app.buttons[labels[index]]
            if largest { XCTAssertGreaterThan(row.frame.height, 150) }
            if index == 0 {
                for _ in 0..<4 where !row.isHittable { app.swipeUp() }
                capture("Missing audio · \(count) · Reduce Motion \(UIAccessibility.isReduceMotionEnabled)")
                // At maximum text the first line can be tappable while the part number is below the screen.
                if row.frame.maxY > app.frame.maxY {
                    app.swipeUp()
                    XCTAssertTrue(row.isHittable)
                    capture("Complete missing title · \(count)")
                }
            }
            row.tap()
            XCTAssertTrue(app.navigationBars["Episode"].waitForExistence(timeout: 6))
            XCTAssertTrue(app.staticTexts[titles[index]].exists)
            XCTAssertTrue(app.staticTexts[strict ? "Offline mode · Audio unavailable" : "Not downloaded"].exists)
            capture("Missing episode details · \(index + 1)")
            if strict && index == 0 {
                tap(app.buttons["Download options"], in: app)
                let alert = app.alerts["Not downloaded"]
                XCTAssertTrue(alert.waitForExistence(timeout: 5))
                alert.buttons["Stay offline"].tap()
                XCTAssertTrue(alert.waitForNonExistence(timeout: 5))
                XCTAssertTrue(app.staticTexts[titles[index]].exists)
            }
            app.navigationBars.buttons.firstMatch.tap()
            XCTAssertTrue(app.buttons["Prepare Up Next"].waitForExistence(timeout: 5))
            XCTAssertEqual(summary.value as? String, "Expanded")
            checkOfflineMode(app, on: strict)
        }
        XCTAssertEqual(requests(), before)
        XCTAssertFalse(app.buttons["Open player"].exists)
        if !strict {
            // Finish just the selected items and check the list while the preview remains mounted.
            for (offset, index) in ends.reversed().enumerated() {
                app.buttons[labels[index]].tap()
                tap(app.buttons["Download episode"], in: app)
                if app.navigationBars["Episode"].exists {
                    app.navigationBars.buttons.firstMatch.tap()
                }
                let ready = offset + 1
                waitForOfflineProgress(app, ready: ready, total: count)
                XCTAssertFalse(app.buttons[labels[index]].exists)
                if ready == count {
                    XCTAssertFalse(summary.exists)
                } else {
                    XCTAssertTrue(app.buttons["Missing audio · \(count - ready)"].exists)
                    XCTAssertEqual(links.count, count - ready)
                }
            }
        }
    }

    func testAudioCardAndQueueShortcutAcrossStrictRelaunch() {
        let app = openDiscover(feed: "normal")
        tap(app.buttons["show.1050462261"], in: app)
        tap(app.buttons["Episode options"].firstMatch, in: app)
        app.buttons["Play Last"].tap()
        app.buttons["Offline"].firstMatch.tap()
        let audio = app.descendants(matching: .any)["Offline audio"].firstMatch
        func checkEmpty() {
            XCTAssertTrue(audio.waitForExistence(timeout: 8))
            XCTAssertTrue(audio.label.contains("No audio downloaded"))
            XCTAssertTrue(audio.label.contains("internet connection"))
            XCTAssertFalse(audio.label.contains("Ready to play"))
            XCTAssertFalse(app.buttons["Open player"].exists)
        }
        checkEmpty()
        capture("No audio downloaded")
        toggleOfflineMode(app, on: true)
        app.buttons["View Up Next"].tap()
        XCTAssertTrue(app.staticTexts["1 queued"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        checkOfflineMode(app, on: true)
        checkEmpty()
        waitForOfflineProgress(app, ready: 0, total: 1)
        toggleOfflineMode(app, on: false)
        tap(app.buttons["Make available offline"], in: app)
        app.buttons["Prepare now"].tap()
        waitForOfflineProgress(app, ready: 1, total: 1)
        XCTAssertTrue(audio.label.contains("Ready to play"))
        XCTAssertTrue(audio.label.contains("1 downloaded"))
        app.swipeDown()
        capture("One verified download")
        tap(app.buttons["Episode options"].firstMatch, in: app)
        app.buttons["Mark Played"].tap()
        XCTAssertTrue(audio.label.contains("All downloads played"))
        XCTAssertFalse(audio.label.contains("0 min"))
        app.swipeDown()
        toggleOfflineMode(app, on: true)
        capture("All downloads played")
        app.terminate()
        app.launchEnvironment["BP_TEST_DOWNLOAD"] = "vanished"
        app.launchEnvironment["BP_TEST_FORBID_REQUESTS"] = "1"
        app.launch()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 15))
        app.buttons["Offline"].firstMatch.tap()
        checkOfflineMode(app, on: true)
        checkEmpty()
        waitForOfflineProgress(app, ready: 0, total: 1)
        XCTAssertTrue(app.buttons["Missing audio · 1"].exists)
        capture("Missing file after relaunch")
    }

    func testFindTripShowByPartialTitleOffline() {
        let app = openOfflineCatalog()
        createPlaylist(app, named: "Trip")
        openPreparedPlaylist(app, named: "Trip")
        let playlist = app.buttons["Prepare Trip"]
        tap(playlist, in: app)
        app.buttons["Shows"].tap()
        stageShow("The Rest Is History", by: "rest is hist", in: app)
        app.navigationBars["Shows"].buttons["Cancel"].tap()
        tap(playlist, in: app)
        app.buttons["Shows"].tap()
        stageShow("The Rest Is History", by: "rest is hist", in: app)
        app.navigationBars["Shows"].buttons["Done"].tap()
        XCTAssertTrue(app.buttons["Prepare The Rest Is History"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.steppers.firstMatch.exists)
        waitForOfflineProgress(app, ready: 0, total: 3)
        if !app.steppers.firstMatch.isHittable { app.swipeUp() }
        capture("Trip show preview")
        XCTAssertTrue(app.staticTexts["No downloads"].exists)
        checkOfflineMode(app, on: true)
    }

    func testPreparedQueueKeepsPausedDownloadAcrossStrictRelaunch() throws {
        let app = queueLocalEpisodes(2)
        let prepare = app.buttons["Make available offline"]
        let total = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier == 'Offline audio' AND label CONTAINS '2 downloaded ·'")).firstMatch
        let toggle = app.buttons["Mini player play or pause"]
        let mini = app.buttons["Open player"]

        func prepareQueue() {
            tap(prepare, in: app)
            app.buttons["Prepare now"].tap()
            XCTAssertTrue(prepare.waitForNonExistence(timeout: 8))
            XCTAssertTrue(total.waitForExistence(timeout: 8))
        }

        func playPast(_ time: String) throws {
            XCTAssertTrue(toggle.wait(for: \.label, toEqual: "Pause", timeout: 8))
            let tick = NSPredicate(format: "value MATCHES '0:[0-9]{2}' AND value != %@", time)
            let advanced = expectation(for: tick, evaluatedWith: mini)
            wait(for: [advanced], timeout: 8)
            toggle.tap()
            XCTAssertTrue(toggle.wait(for: \.label, toEqual: "Play", timeout: 5))
            XCTAssertGreaterThan(try XCTUnwrap(mini.value as? String), time)
        }

        app.buttons["Offline"].firstMatch.tap()
        waitForOfflineProgress(app, ready: 0, total: 2)
        prepareQueue()
        waitForOfflineProgress(app, ready: 2, total: 2)
        app.swipeDown()
        toggleOfflineMode(app, on: true)
        tap(app.buttons["Play"], in: app)
        XCTAssertTrue(mini.waitForExistence(timeout: 8))
        XCTAssertTrue(mini.label.contains("Local episode 1"))
        try playPast("0:00")
        let bookmark = try XCTUnwrap(mini.value as? String)
        waitForOfflineProgress(app, ready: 1, total: 1)
        prepareQueue()
        waitForOfflineProgress(app, ready: 1, total: 1)
        capture("Prepared remaining queue · Reduce Motion \(UIAccessibility.isReduceMotionEnabled)")

        app.terminate()
        app.launchEnvironment["BP_TEST_FORBID_REQUESTS"] = "1"
        app.launch()
        XCTAssertTrue(mini.waitForExistence(timeout: 15))
        XCTAssertTrue(mini.label.contains("Local episode 1"))
        XCTAssertEqual(mini.value as? String, bookmark)
        XCTAssertEqual(toggle.label, "Play")
        app.buttons["Offline"].firstMatch.tap()
        checkOfflineMode(app, on: true)
        XCTAssertTrue(total.waitForExistence(timeout: 8))
        waitForOfflineProgress(app, ready: 1, total: 1)
        XCTAssertFalse(prepare.exists)
        capture("Restored queue and current download")
        toggle.tap()
        try playPast(bookmark)
        app.buttons["Library"].firstMatch.tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Up Next'")).firstMatch.tap()
        XCTAssertTrue(app.staticTexts["1 queued"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["Play Local episode 2"].exists)
        capture("Only episode 2 pending")
    }

    func testCancelPendingQueueAtLargeText() {
        let app = openDiscover(largeText: true, feed: "normal", download: "hanging")
        tap(app.buttons["show.1050462261"], in: app)
        tap(app.buttons["Episode options"].firstMatch, in: app)
        app.buttons["Play Last"].tap()
        app.buttons["Offline"].firstMatch.tap()
        tap(app.buttons["Make available offline"], in: app)
        app.buttons["Prepare now"].tap()
        let cancel = app.buttons["Cancel preparation"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 5))
        capture("Large text pending queue")
        app.swipeDown()
        toggleOfflineMode(app, on: true)
        let audio = app.descendants(matching: .any)["Offline audio"].firstMatch
        XCTAssertTrue(audio.label.contains("No audio downloaded"))
        XCTAssertFalse(audio.label.contains("Ready to play"))
        capture("Paused with no verified audio")
        toggleOfflineMode(app, on: false)
        tap(cancel, in: app)
        XCTAssertTrue(app.staticTexts["Canceled · 1 skipped"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.progressIndicators["Available offline"].firstMatch.value as? String, "0 of 1 ready")
        XCTAssertTrue(app.buttons["Retry missing items"].waitForExistence(timeout: 5))
        capture("Large text canceled queue")
    }

    func testPartialPlaylistRelaunchRetryAndPlayOffline() {
        let app = openDiscover(feed: "normal", download: "partial")

        app.buttons["show.394775318"].tap()
        XCTAssertTrue(app.buttons["Play Crossing the bay"].waitForExistence(timeout: 8))
        tap(app.buttons["Make available offline"], in: app)
        XCTAssertTrue(app.steppers.firstMatch.waitForExistence(timeout: 5))
        capture("Show window")
        tap(app.buttons["Crossing the bay, 99% Invisible"], in: app)
        let detail = app.navigationBars["Episode"]
        XCTAssertTrue(detail.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Crossing the bay"].exists)
        detail.buttons.firstMatch.tap()
        XCTAssertTrue(app.steppers.firstMatch.waitForExistence(timeout: 5))
        app.buttons["Done"].tap()
        openNewPlaylistPicker(app, named: "Island hopping")
        app.buttons["Morning ferry"].tap()
        app.buttons["Crossing the bay"].tap()
        app.buttons["Add"].tap()
        XCTAssertTrue(app.buttons["Make available offline"].waitForExistence(timeout: 5))
        openPreparedPlaylist(app, named: "Island hopping")
        waitForOfflineProgress(app, ready: 0, total: 2)
        capture("Trip preview")
        tap(app.buttons["Make available offline"], in: app)
        app.buttons["Prepare now"].tap()
        waitForOfflineProgress(app, ready: 1, total: 2)
        capture("Partial playlist")
        app.terminate()
        app.launchEnvironment["BP_TEST_DOWNLOAD"] = "normal"
        app.launchEnvironment["BP_TEST_FEED"] = "offline"
        app.launch()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 10))
        openPreparedPlaylist(app, named: "Island hopping")
        waitForOfflineProgress(app, ready: 1, total: 2)
        tap(app.buttons["Retry missing items"], in: app)
        waitForOfflineProgress(app, ready: 2, total: 2)
        capture("Trip ready")
        app.swipeDown()
        toggleOfflineMode(app, on: true)
        tap(app.buttons["Play Crossing the bay"], in: app)
        XCTAssertTrue(app.buttons["Pause Crossing the bay"].waitForExistence(timeout: 5))
        capture("Verified playback offline")
    }
}

@MainActor
final class ManualFilterTests: XCTestCase {
    func testFindSeedByCreatorAndClearSharedRequirementOffline() {
        let app = openOfflineCatalog()
        tap(app.buttons["show.1050462261"], in: app)
        tap(app.buttons["Follow"], in: app)
        app.buttons["Search"].firstMatch.tap()
        tap(app.buttons["Filters"], in: app)
        let seed = app.buttons["seed.show"]
        tap(seed, in: app)
        XCTAssertTrue(app.buttons["None"].isSelected)
        XCTAssertLessThan(app.buttons["Acquired"].frame.minY, app.buttons["5-4"].frame.minY)
        stageShow("Acquired", by: "gilbert", in: app)
        app.navigationBars["Seed show"].buttons["Done"].tap()
        XCTAssertTrue(seed.waitForExistence(timeout: 5))
        XCTAssertEqual(seed.value as? String, "Acquired")
        let shared = app.switches["Require shared recommendation"].firstMatch
        tapSwitch(shared)
        XCTAssertEqual(shared.value as? String, "1")
        tap(seed, in: app)
        XCTAssertTrue(app.buttons["Acquired"].isSelected)
        stageShow("The Rest Is History", by: "rest is", in: app)
        let picker = app.navigationBars["Seed show"]
        if UIDevice.current.userInterfaceIdiom == .pad {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5)).tap()
        } else {
            // The title itself can start a text drag. Pull the top edge
            // of the sheet well past the interactive dismissal threshold.
            let edge = picker.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0))
            let bottom = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9))
            edge.press(forDuration: 0, thenDragTo: bottom, withVelocity: .fast, thenHoldForDuration: 0)
        }
        XCTAssertTrue(picker.waitForNonExistence(timeout: 5), "Seed show stayed open after dismissal")
        XCTAssertEqual(seed.value as? String, "Acquired")
        XCTAssertEqual(shared.value as? String, "1")
        tap(seed, in: app)
        app.buttons["None"].tap()
        app.navigationBars["Seed show"].buttons["Done"].tap()
        XCTAssertTrue(seed.waitForExistence(timeout: 5))
        XCTAssertEqual(seed.value as? String, "None")
        XCTAssertFalse(shared.isEnabled)
        XCTAssertEqual(shared.value as? String, "0")
        capture("Cleared seed")
        let counts = app.staticTexts["Fixture requests 0, blocked 0"]
        if !counts.exists { app.swipeUp() }
        XCTAssertTrue(counts.waitForExistence(timeout: 5))
    }

    func testFilterAndRemoveWhileDisconnected() { exercise(strict: false) }
    func testFilterAndRemoveWhileConnectedWithOfflineMode() { exercise(strict: true) }

    private func exercise(strict: Bool) {
        let app = openDiscover(feed: "normal", discussion: "pair")
        let history = app.buttons["show.173001861"]
        let hit = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'episode.' AND label CONTAINS 'Crossing the bay'")).firstMatch
        let local = app.buttons["On this device"].firstMatch
        func enable(_ label: String) {
            let control = app.switches[label].firstMatch
            tapSwitch(control)
            XCTAssertEqual(control.value as? String, "1")
        }

        tap(history, in: app)
        tap(app.buttons["Download episode"], in: app)
        XCTAssertTrue(app.buttons["Remove download"].waitForExistence(timeout: 5))
        if strict {
            app.buttons["Offline"].firstMatch.tap()
            toggleOfflineMode(app, on: true)
        }
        app.terminate()
        app.launchEnvironment["BP_TEST_FEED"] = strict ? "normal" : "offline"
        app.launchEnvironment["BP_TEST_REQUEST_COUNTS"] = "1"
        app.launch()

        tap(local, in: app)
        XCTAssertTrue(hit.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons[ferry].exists)
        capture("Local Discover")
        tap(history, in: app)
        tap(local, in: app)
        XCTAssertTrue(hit.waitForExistence(timeout: 5))
        capture("Local show")
        app.buttons["Search"].firstMatch.tap()
        let field = app.textFields["Shows, episodes, comments"]
        field.tap()
        field.typeText("crossing\n")
        tap(local, in: app)
        app.buttons["Filters"].tap()
        app.buttons["topic.history"].tap()
        tap(app.buttons["seed.show"], in: app)
        tap(app.buttons["Acquired"], in: app)
        app.navigationBars["Seed show"].buttons["Done"].tap()
        enable("Require shared recommendation")
        enable("Unfinished only")
        enable("Limit time per episode")
        capture("Manual constraints")
        app.buttons["Done"].tap()
        XCTAssertTrue(hit.waitForExistence(timeout: 6))
        XCTAssertTrue(hit.label.contains("Audio on this device"))
        XCTAssertTrue(hit.label.contains("1×"))
        capture("Filtered match")
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'See who recommended both'")).firstMatch, in: app)
        tap(app.buttons["evidence.50876509"], in: app)
        XCTAssertTrue(app.staticTexts["A listener recommends both shows."].waitForExistence(timeout: 5))
        app.buttons["Offline"].firstMatch.tap()
        tap(app.buttons["Remove download"], in: app)
        app.buttons["Remove Download"].tap()
        XCTAssertTrue(app.staticTexts["No downloads"].waitForExistence(timeout: 6))
        app.buttons["Search"].firstMatch.tap()
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["No matches"].waitForExistence(timeout: 6))
        XCTAssertFalse(hit.exists)
        XCTAssertEqual(field.value as? String, "crossing")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Also recommended with Acquired' AND label CONTAINS 'Unfinished only'")).firstMatch.exists)
        capture("No local matches with constraints retained")
        tap(app.buttons["Search all results"], in: app)
        XCTAssertTrue(hit.waitForExistence(timeout: 6))
        XCTAssertTrue(hit.label.contains("Listing only"))
        tap(hit, in: app)
        XCTAssertTrue(app.staticTexts["Not downloaded"].waitForExistence(timeout: 5))
        if strict {
            XCTAssertFalse(app.buttons["Play Crossing the bay"].exists)
            XCTAssertFalse(app.buttons["Download episode"].exists)
        }
        tap(app.buttons["Read discussion"], in: app)
        XCTAssertTrue(app.staticTexts["A listener recommends both shows."].waitForExistence(timeout: 5))
        for _ in 0..<2 { app.navigationBars.buttons.firstMatch.tap() }
        if strict {
            app.swipeDown()
            tap(app.buttons["Filters"], in: app)
            XCTAssertTrue(app.staticTexts["Fixture requests 0, blocked 0"].waitForExistence(timeout: 5))
            app.buttons["Done"].tap()
            app.buttons["Offline"].firstMatch.tap()
            checkOfflineMode(app, on: true)
        }
        app.buttons["Discover"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["No matching downloads"].waitForExistence(timeout: 8))
        XCTAssertFalse(hit.exists)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["No matching downloads"].waitForExistence(timeout: 8))
        XCTAssertFalse(hit.exists)
    }

    func testLargerTextScopeAndClear() {
        let app = openDiscover(largeText: true)
        app.buttons["Search"].firstMatch.tap()
        let local = app.switches["On this device"].firstMatch
        local.tap()
        tap(app.buttons["Clear filters"], in: app)
        XCTAssertEqual(local.value as? String, "0")
        capture("Accessible availability")
    }
}

@MainActor
final class GuestJourneyTests: XCTestCase {
    func testOfflineEvidenceInLibraryAndSearchThenUnfollow() {
        let app = openDiscover(feed: "guests")
        for (id, title) in [("1050462261", "Morning ferry"), ("394775318", "Crossing the bay")] {
            app.buttons["show." + id].tap()
            app.buttons["Follow"].tap()
            XCTAssertTrue(app.buttons["Play " + title].waitForExistence(timeout: 5))
            app.navigationBars.buttons.firstMatch.tap()
        }
        app.buttons["Offline"].firstMatch.tap()
        toggleOfflineMode(app, on: true)
        app.terminate()
        app.launchEnvironment["BP_TEST_FEED"] = "offline"
        app.launch()
        app.buttons["Library"].firstMatch.tap()
        capture("Library with Guests")
        tap(app.buttons["Guests"], in: app)
        XCTAssertTrue(app.staticTexts["Verified guest credits in 2 of 2 cached episodes."].waitForExistence(timeout: 5))
        let guest = app.buttons["guest.Ari West"]
        XCTAssertTrue(guest.label.contains("2 followed shows"))
        guest.tap()
        let crossing = "episode.84756046875613499f36ddb24cbf69c011ce5fa632408f57a9271367922179ba"
        for (index, title) in ["Morning ferry", "Crossing the bay"].enumerated() {
            XCTAssertTrue(app.buttons["credit.1050462261"].waitForExistence(timeout: 5))
            XCTAssertTrue(app.buttons["credit.394775318"].exists)
            XCTAssertEqual(app.staticTexts.matching(identifier: "Guest · Ari West").count, 2)
            capture(index == 0 ? "Library evidence" : "Search evidence")
            tap(app.buttons[index == 0 ? ferry : crossing], in: app)
            XCTAssertTrue(app.navigationBars["Episode"].waitForExistence(timeout: 5))
            XCTAssertTrue(app.staticTexts[title].exists)
            app.navigationBars.buttons.firstMatch.tap()
            if index == 0 {
                app.navigationBars.buttons.firstMatch.tap()
                app.buttons["Search"].firstMatch.tap()
                XCTAssertTrue(guest.waitForExistence(timeout: 5))
                XCTAssertTrue(guest.label.contains("Guest spotlight"))
                capture("Guest spotlight")
                app.buttons["On this device"].firstMatch.tap()
                XCTAssertTrue(app.staticTexts["No matches"].waitForExistence(timeout: 5))
                XCTAssertFalse(guest.exists)
                app.buttons["All results"].firstMatch.tap()
                XCTAssertTrue(guest.waitForExistence(timeout: 5))
                let field = app.textFields["Shows, episodes, comments"]
                field.tap()
                field.typeText("Ari West\n")
                tap(guest, in: app)
            }
        }
        app.buttons["credit.394775318"].tap()
        app.buttons["Following"].tap()
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["No shared guests"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertFalse(guest.exists)
        app.buttons["Library"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Verified guest credits in 1 of 1 cached episode."].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["No shared guests"].exists)
        XCTAssertFalse(guest.exists)
        capture("Coverage after unfollow")
    }

    func testNoCreditsAtLargeText() {
        let app = openDiscover(largeText: true)
        app.buttons["show.1050462261"].tap()
        app.buttons["Follow"].tap()
        app.buttons["Library"].firstMatch.tap()
        tap(app.buttons["Guests"], in: app)
        XCTAssertTrue(app.staticTexts["No shared guests"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Verified guest credits in 0 of 1 cached episode."].exists)
        capture("Missing credits at larger text")
        app.buttons["Search"].firstMatch.tap()
        let field = app.textFields["Shows, episodes, comments"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["guest.Roman Mars"].exists)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Guest spotlight'")).firstMatch.exists)
        field.tap()
        field.typeText("Roman Mars\n")
        XCTAssertTrue(app.buttons["show.394775318"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["guest.Roman Mars"].exists)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Guest spotlight'")).firstMatch.exists)
    }
}

@MainActor
final class IndexPreparationTests: XCTestCase {
    func testStopDuringLocalPlaybackResumeAndFindSavedNotesOffline() {
        let app = openDiscover(largeText: true, feed: "normal")
        tap(app.buttons["show.1050462261"], in: app)
        tap(app.buttons["Episode options"].firstMatch, in: app)
        app.buttons["Save Episode"].tap()
        app.buttons["Episode options"].firstMatch.tap()
        app.buttons["Play Last"].tap()
        tap(app.buttons["Download episode"], in: app)
        XCTAssertTrue(app.buttons["Remove download"].waitForExistence(timeout: 8))
        app.buttons["Offline"].firstMatch.tap()
        toggleOfflineMode(app, on: true)
        tap(app.buttons["Play Morning ferry"], in: app)
        let toggle = app.buttons["Mini player play or pause"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 6))
        XCTAssertEqual(toggle.label, "Pause")
        tap(app.buttons["Prepare notes now"], in: app)
        XCTAssertTrue(app.staticTexts["Paused during playback."].waitForExistence(timeout: 5))
        let progress = app.progressIndicators["Preparing notes"]
        XCTAssertEqual(progress.firstMatch.value as? String, "0 of 1 notes")
        capture("Notes paused for local audio")
        tap(app.buttons["Stop preparing notes"], in: app)
        XCTAssertTrue(app.staticTexts["Stopped. Resume when you’re ready."].waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.label, "Pause")
        toggle.tap()
        tap(app.buttons["Resume preparing notes"], in: app)
        XCTAssertTrue(app.staticTexts["Prepared notes · 1"].waitForExistence(timeout: 6))
        capture("Notes prepared separately from audio")
        app.terminate()
        app.launchEnvironment["BP_TEST_FEED"] = "offline"
        app.launchEnvironment["BP_TEST_FORBID_STREAMING"] = "1"
        app.launch()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 10))
        app.buttons["Offline"].firstMatch.tap()
        checkOfflineMode(app, on: true)
        XCTAssertTrue(app.staticTexts["Prepared notes · 1"].waitForExistence(timeout: 6))
        app.buttons["Search"].firstMatch.tap()
        let field = app.textFields["Shows, episodes, comments"]
        tapSwitch(app.switches["On this device"].firstMatch)
        field.tap()
        field.typeText("lighthouse\n")
        let hit = app.buttons[ferry].firstMatch
        XCTAssertTrue(hit.waitForExistence(timeout: 6))
        XCTAssertTrue(hit.label.contains("lighthouse"))
        XCTAssertTrue(hit.label.contains("Audio on this device"))
        if hit.frame.maxY > app.frame.height - 150 { app.swipeUp() }
        capture("Saved notes after offline launch")
    }
}

@MainActor
final class MixJourneyTests: XCTestCase {
    func testMixSeedByCreatorOffline() {
        let app = openOfflineCatalog()
        app.buttons["Library"].firstMatch.tap()
        tap(app.buttons["Build a mix"], in: app)
        tap(app.buttons["Keyword and recommendations"], in: app)
        let seed = app.buttons["seed.show"]
        tap(seed, in: app)
        stageShow("99% Invisible", by: "roman mars", in: app)
        app.navigationBars["Seed show"].buttons["Done"].tap()
        XCTAssertTrue(seed.waitForExistence(timeout: 5))
        XCTAssertEqual(seed.value as? String, "99% Invisible")
        capture("Mix seed")
        tap(seed, in: app)
        app.buttons["None"].tap()
        app.navigationBars["Seed show"].buttons["Cancel"].tap()
        XCTAssertTrue(seed.waitForExistence(timeout: 5))
        XCTAssertEqual(seed.value as? String, "99% Invisible")
        tap(seed, in: app)
        app.buttons["None"].tap()
        app.navigationBars["Seed show"].buttons["Done"].tap()
        XCTAssertTrue(seed.waitForExistence(timeout: 5))
        XCTAssertEqual(seed.value as? String, "None")
        app.navigationBars.buttons["Cancel"].tap()
        app.buttons["Offline"].firstMatch.tap()
        checkOfflineMode(app, on: true)
        XCTAssertTrue(app.staticTexts["No downloads"].exists)
    }

    func testNoDownloadsOffersOfflineAndKeepsPreferencesOnReturn() {
        let app = openDiscover(largeText: UIDevice.current.userInterfaceIdiom == .phone)
        tap(app.buttons["show.1050462261"], in: app)
        tap(app.buttons["Episode options"].firstMatch, in: app)
        app.buttons["Play Last"].tap()
        app.buttons["Offline"].firstMatch.tap()
        toggleOfflineMode(app, on: true)
        app.buttons["Library"].firstMatch.tap()
        tap(app.buttons["Build a mix"], in: app)
        tap(app.buttons.matching(NSPredicate(format: "label CONTAINS '90 minutes'")).firstMatch, in: app)
        app.buttons["45 minutes"].tap()
        let unfinished = app.switches["Unfinished only"].firstMatch
        tapSwitch(unfinished)
        XCTAssertTrue(app.staticTexts["No playable downloads"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["Save as playlist"].exists)
        XCTAssertFalse(app.buttons["Replace Up Next"].exists)
        let offline = app.buttons["Open Offline"]
        if !offline.isHittable { app.staticTexts["Your mix"].swipeUp() }
        capture("No playable downloads")
        tap(offline, in: app)
        checkOfflineMode(app, on: true)
        waitForOfflineProgress(app, ready: 0, total: 1)
        capture("Prepare for a trip from the preview")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(offline.waitForExistence(timeout: 8))
        XCTAssertEqual(unfinished.value as? String, "0")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS '45 minutes'")).firstMatch.exists)
        app.navigationBars.buttons["Cancel"].tap()
        XCTAssertFalse(app.buttons["Open player"].exists)
        app.buttons["Offline"].firstMatch.tap()
        checkOfflineMode(app, on: true)
        waitForOfflineProgress(app, ready: 0, total: 1)
    }

    func testFinishedReplayExcludeLastAndUndo() {
        let app = openDiscover()
        tap(app.buttons["show.1050462261"], in: app)
        tap(app.buttons["Download episode"].firstMatch, in: app)
        XCTAssertTrue(app.buttons["Remove download"].firstMatch.waitForExistence(timeout: 6))
        tap(app.buttons["Episode options"].firstMatch, in: app)
        app.buttons["Mark Played"].tap()
        XCTAssertTrue(app.buttons["Mark Played"].waitForNonExistence(timeout: 5))
        app.buttons["Library"].firstMatch.tap()
        tap(app.buttons["Build a mix"], in: app)
        XCTAssertTrue(app.staticTexts["You’ve finished every download. Turn off Unfinished only to include replays."]
            .waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["Open Offline"].exists)
        tapSwitch(app.switches["Unfinished only"].firstMatch)
        checkMixDuration(app, minutes: 90)
        app.swipeUp()
        let exclude = app.buttons["Exclude Morning ferry from this mix"]
        tap(exclude, in: app)
        let undo = app.buttons["Undo exclusion of Morning ferry"]
        XCTAssertTrue(undo.waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["You’ve excluded every episode that fits. Undo an exclusion to add one back."]
            .waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["Save as playlist"].exists)
        XCTAssertFalse(app.buttons["Replace Up Next"].exists)
        tap(undo, in: app)
        XCTAssertTrue(exclude.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["Save as playlist"].exists)
        XCTAssertTrue(app.buttons["Replace Up Next"].exists)
    }

    func testExcludeSaveCancelAndReplaceAfterReopeningOffline() {
        let app = localQueue(downloadAll: true)
        func button(_ prefix: String) -> XCUIElement {
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
        }
        func build() {
            tap(app.buttons["Build a mix"], in: app)
            XCTAssertTrue(app.navigationBars["Build a mix"].waitForExistence(timeout: 5))
            checkMixDuration(app, minutes: 90)
            if UIDevice.current.userInterfaceIdiom == .pad {
                app.staticTexts["Your mix"].swipeUp()
            } else {
                // A partly visible row behind the pinned footer can still report hittable.
                app.swipeUp()
            }
            XCTAssertTrue(app.buttons["Exclude Local episode 1 from this mix"].waitForExistence(timeout: 8))
            XCTAssertFalse(app.buttons["Remove download"].exists)
        }
        func checkOrder() {
            let first = app.buttons["Play Local episode 3"]
            let second = app.buttons["Play Local episode 2"]
            XCTAssertTrue(first.waitForExistence(timeout: 6))
            XCTAssertTrue(second.waitForExistence(timeout: 6))
            XCTAssertFalse(app.buttons["Play Local episode 1"].exists)
            XCTAssertLessThan(first.frame.minY, second.frame.minY)
        }

        app.buttons["Library"].firstMatch.tap()
        build()
        capture("90 minute preview · Reduce Motion \(UIAccessibility.isReduceMotionEnabled)")
        let exclude = app.buttons["Exclude Local episode 1 from this mix"]
        tap(exclude, in: app)
        let undo = app.buttons["Undo exclusion of Local episode 1"]
        XCTAssertTrue(undo.waitForExistence(timeout: 8))
        XCTAssertFalse(exclude.exists)
        XCTAssertEqual(app.progressIndicators["Listening time"].firstMatch.value as? String, "1:00 of 90 minutes")
        // The refreshed rows can be below the sheet at accessibility sizes.
        let next = app.buttons["Exclude Local episode 3 from this mix"]
        if UIDevice.current.userInterfaceIdiom == .pad {
            undo.swipeUp()
        } else {
            app.swipeUp()
        }
        XCTAssertTrue(next.waitForExistence(timeout: 8))
        capture("Two episodes after excluding Local episode 1")
        tap(app.buttons["Save as playlist"], in: app)
        let alert = app.alerts.firstMatch
        alert.textFields.firstMatch.typeText("Commute")
        alert.buttons["Create"].tap()
        XCTAssertTrue(button("Commute").waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["Open player"].exists)
        build()
        XCTAssertLessThan(next.frame.maxY, app.buttons["Save as playlist"].frame.minY)
        tap(next, in: app)
        XCTAssertTrue(app.buttons["Undo exclusion of Local episode 3"].waitForExistence(timeout: 8))
        app.navigationBars.buttons["Cancel"].tap()
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["Library"].firstMatch.waitForExistence(timeout: 20))
        app.buttons["Library"].firstMatch.tap()
        tap(button("Commute"), in: app)
        checkOrder()
        capture("Saved mix after relaunch")
        app.navigationBars.buttons.firstMatch.tap()
        button("Up Next").tap()
        let rows = (1...3).map { app.buttons["Play Local episode \($0)"] }
        for row in rows { XCTAssertTrue(row.waitForExistence(timeout: 8)) }
        XCTAssertLessThan(rows[0].frame.minY, rows[1].frame.minY)
        XCTAssertLessThan(rows[1].frame.minY, rows[2].frame.minY)
        XCTAssertEqual(app.buttons.matching(identifier: "Remove download").count, 3)
        app.navigationBars.buttons.firstMatch.tap()

        build()
        tap(exclude, in: app)
        XCTAssertTrue(app.buttons["Undo exclusion of Local episode 1"].waitForExistence(timeout: 8))
        tap(app.buttons["Replace Up Next"], in: app)
        alert.buttons["Cancel"].tap()
        tap(app.buttons["Replace Up Next"], in: app)
        capture("Confirm Up Next")
        alert.buttons["Replace Up Next"].tap()
        XCTAssertTrue(app.buttons["Build a mix"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["Open player"].exists)
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["Library"].firstMatch.waitForExistence(timeout: 15))
        app.buttons["Library"].firstMatch.tap()
        button("Up Next").tap()
        checkOrder()
        capture("Up Next after relaunch")
    }
}

@MainActor
final class IntentPreviewTests: XCTestCase {
    func testEditCancelAndExplicitSaveThenReopenOffline() {
        let app = localQueue(downloadAll: true)
        app.buttons["Search"].firstMatch.tap()
        let suggestion = app.buttons["Build a 90-minute mix"]
        XCTAssertTrue(suggestion.waitForExistence(timeout: 8))
        capture("Search mix suggestion")
        tap(suggestion, in: app)
        let preview = app.buttons["Preview mix"]
        XCTAssertTrue(preview.waitForExistence(timeout: 8))
        capture("Review listening filters")
        tap(preview, in: app)
        checkMixDuration(app, minutes: 90)
        app.navigationBars.buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars["Build a mix"].waitForNonExistence(timeout: 5))
        app.swipeDown()
        tap(app.buttons["intent.total"], in: app)
        app.buttons["45 minutes total"].tap()
        tap(app.buttons["intent.topics"], in: app)
        app.buttons["Business"].tap()
        capture("Edited duration and topic")
        tap(preview, in: app)
        checkMixDuration(app, minutes: 45)
        capture("Reviewed search mix")
        tap(app.buttons["Save as playlist"], in: app)
        let alert = app.alerts.firstMatch
        alert.textFields.firstMatch.typeText("Flight")
        alert.buttons["Create"].tap()
        XCTAssertTrue(preview.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["Open player"].exists)
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["Library"].firstMatch.waitForExistence(timeout: 20))
        app.buttons["Library"].firstMatch.tap()
        func check(_ title: String, order: [Int]) {
            tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch, in: app)
            let rows = order.map { app.buttons["Play Local episode \($0)"] }
            for row in rows { XCTAssertTrue(row.waitForExistence(timeout: 8)) }
            XCTAssertLessThan(rows[0].frame.minY, rows[1].frame.minY)
            XCTAssertLessThan(rows[1].frame.minY, rows[2].frame.minY)
            app.navigationBars.buttons.firstMatch.tap()
        }
        check("Flight", order: [1, 3, 2])
        check("Up Next", order: [1, 2, 3])
    }

    func testRefusalAndAmbiguityKeepTheManualRoute() {
        let app = openDiscover(model: "refused")
        app.buttons["Search"].firstMatch.tap()
        tapSwitch(app.switches["On-device answers"].firstMatch)
        let field = app.textFields["Shows, episodes, comments"]
        field.tap()
        field.typeText("45 minutes on payment networks, downloaded only, excluding finished episodes\n")
        tap(app.buttons["Suggest filters on this device"], in: app)
        XCTAssertTrue(app.staticTexts["The model declined. Edit the filters manually."].waitForExistence(timeout: 5))
        XCTAssertEqual(app.textFields["Episode keyword or phrase"].value as? String, "payment networks")
        let preview = app.buttons["Preview mix"]
        tap(preview, in: app)
        XCTAssertTrue(app.staticTexts["No playable downloads"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["Open Offline"].exists)
        XCTAssertFalse(app.buttons["Save as playlist"].exists)
        XCTAssertFalse(app.buttons["Replace Up Next"].exists)
        app.navigationBars.buttons["Cancel"].tap()
        app.swipeDown()
        app.buttons["Clear search"].tap()
        field.tap()
        field.typeText("Build a mix, 45 minutes, 90 minutes\n")
        XCTAssertTrue(app.buttons["Use only the filters shown"].waitForExistence(timeout: 5))
        XCTAssertFalse(preview.isEnabled)
        capture("Review conflicting times")
        tap(app.buttons["Use only the filters shown"], in: app)
        XCTAssertTrue(preview.isEnabled)
    }
}

@MainActor
final class SimilarityJourneyTests: XCTestCase {
    func testUnrelatedTranscriptRequiresExplicitWholeLibrarySearch() {
        let app = openDiscover(feed: "transcripts")
        openSignalEpisode(app)
        saveSignalAndRelaunchOffline(app, largeText: UIDevice.current.userInterfaceIdiom == .pad)
        tap(app.buttons[ferry], in: app)
        tap(app.buttons["More like this"], in: app)
        let field = app.textFields["Filter similar episodes"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        if app.switches["On this device"].firstMatch.exists {
            tapSwitch(app.switches["On this device"].firstMatch)
        } else {
            tap(app.buttons["On this device"].firstMatch, in: app)
        }
        let phrase = "high harbor tone"
        field.tap()
        field.typeText(phrase + "\n")
        let global = app.buttons["Search whole library"]
        let widen = app.buttons["Search all results"]
        let hit = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'passage.'")).firstMatch
        XCTAssertTrue(global.waitForExistence(timeout: 6))
        XCTAssertFalse(hit.exists)
        capture("No related downloaded transcript")
        tap(widen, in: app)
        XCTAssertTrue(global.waitForExistence(timeout: 6))
        XCTAssertFalse(widen.exists)
        XCTAssertFalse(hit.exists)
        XCTAssertEqual(field.value as? String, phrase)
        tap(global, in: app)
        XCTAssertTrue(hit.waitForExistence(timeout: 6))
        XCTAssertEqual(app.textFields["Shows, episodes, comments"].value as? String, phrase)
        XCTAssertTrue(hit.label.contains("Who Owns the Ocean?"))
        XCTAssertTrue(hit.label.contains("High harbor tone"))
        XCTAssertTrue(hit.label.contains("Audio on this device"))
        capture("Whole-library transcript match")
        tap(hit, in: app)
        let high = app.buttons["transcript.play.1"]
        XCTAssertTrue(high.waitForExistence(timeout: 6))
        XCTAssertTrue(high.label.contains("Play from 0:13"))
        XCTAssertTrue(high.label.contains("High harbor tone"))
        XCTAssertTrue(high.isSelected)
        XCTAssertFalse(app.buttons["Open player"].exists)
        capture("Highlighted cue · Reduce Motion \(UIAccessibility.isReduceMotionEnabled)")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(hit.waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(global.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, phrase)
        XCTAssertFalse(hit.exists)
    }

    private func disconnectedLibrary(largeText: Bool = false) -> XCUIApplication {
        let app = openDiscover(largeText: largeText, feed: "normal", discussion: "pair", model: "disabled")
        tap(app.buttons["show.173001861"], in: app)
        tap(app.buttons["Download episode"], in: app)
        XCTAssertTrue(app.buttons["Remove download"].waitForExistence(timeout: 5))
        app.buttons["Offline"].firstMatch.tap()
        toggleOfflineMode(app, on: true)
        app.terminate()
        app.launchEnvironment["BP_TEST_FEED"] = "offline"
        app.launchEnvironment["BP_TEST_FORBID_STREAMING"] = "1"
        app.launchEnvironment["BP_TEST_REQUEST_COUNTS"] = "1"
        app.launch()
        tap(app.buttons[ferry], in: app)
        XCTAssertTrue(app.navigationBars["Episode"].waitForExistence(timeout: 5))
        return app
    }

    private func verifiedHit(_ app: XCUIApplication) -> XCUIElement {
        let hit = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'episode.' AND label CONTAINS 'Crossing the bay'")).firstMatch
        XCTAssertTrue(hit.waitForExistence(timeout: 6))
        XCTAssertTrue(hit.label.contains("Audio on this device"))
        XCTAssertTrue(hit.label.contains("2 people recommended both shows"))
        XCTAssertFalse(app.buttons[ferry].exists)
        return hit
    }

    func testEvidencePlaybackRemovalAndExplicitWidening() {
        let app = disconnectedLibrary()
        capture("Episode with More like this")
        tap(app.buttons["More like this"], in: app)
        let field = app.textFields["Filter similar episodes"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("crossing\n")
        app.buttons["On this device"].firstMatch.tap()
        app.buttons["Filters"].tap()
        app.buttons["topic.history"].tap()
        XCTAssertTrue(app.buttons["seed.show"].exists)
        tapSwitch(app.switches["Require shared recommendation"].firstMatch)
        tapSwitch(app.switches["Unfinished only"].firstMatch)
        XCTAssertTrue(app.staticTexts["Fixture requests 0, blocked 0"].exists)
        app.buttons["Done"].tap()
        let hit = verifiedHit(app)
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'See who recommended both'")).firstMatch, in: app)
        tap(app.buttons["evidence.50876509"], in: app)
        XCTAssertTrue(app.staticTexts["A listener recommends both shows."].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(hit.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "crossing")
        let filters = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'History' AND label CONTAINS 'Also recommended with Acquired' AND label CONTAINS 'Unfinished only' AND label CONTAINS 'On this device'")).firstMatch
        XCTAssertTrue(filters.exists)
        capture("Returned to filtered suggestions")
        tap(app.buttons["Play Crossing the bay"], in: app)
        let pause = app.buttons["Pause Crossing the bay"].firstMatch
        XCTAssertTrue(pause.waitForExistence(timeout: 8))
        pause.tap()
        app.buttons["Offline"].firstMatch.tap()
        checkOfflineMode(app, on: true)
        tap(app.buttons["Remove download"], in: app)
        app.buttons["Remove Download"].tap()
        XCTAssertTrue(app.staticTexts["No downloads"].waitForExistence(timeout: 6))
        app.buttons["Discover"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["No matches"].waitForExistence(timeout: 6))
        XCTAssertTrue(filters.exists)
        XCTAssertFalse(hit.exists)
        capture("Empty suggestions with restrictions intact")
        tap(app.buttons["Search all results"], in: app)
        XCTAssertTrue(hit.waitForExistence(timeout: 6))
        XCTAssertTrue(hit.label.contains("Listing only"))
        XCTAssertFalse(app.buttons["Play Crossing the bay"].exists)
        tap(app.buttons["Filters"], in: app)
        XCTAssertTrue(app.staticTexts["Fixture requests 0, blocked 0"].exists)
    }

    func testSeedActionWithUnavailableModelAtLargeText() {
        let app = disconnectedLibrary(largeText: true)
        app.navigationBars.buttons["Episode options"].tap()
        app.buttons["More like this"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["More like this"].waitForExistence(timeout: 5))
        tapSwitch(app.switches["On this device"].firstMatch)
        app.swipeUp()
        let hit = verifiedHit(app)
        XCTAssertFalse(hit.label.contains("semantic"))
        XCTAssertFalse(app.buttons["Ask on this device"].exists)
        XCTAssertTrue(app.buttons["Play Crossing the bay"].exists)
        capture("Offline evidence at accessibility large")
    }
}

@MainActor
final class CitationJourneyTests: XCTestCase {
    func testReviewedReplyAndParentOffline() {
        let app = openDiscover(model: "extract")
        app.buttons["Offline"].firstMatch.tap()
        toggleOfflineMode(app, on: true)
        app.buttons["Search"].firstMatch.tap()
        tap(app.buttons["Why do people like Acquired?"], in: app)
        let reply = app.buttons["source.post.50877348"]
        XCTAssertTrue(reply.waitForExistence(timeout: 6))
        XCTAssertTrue(reply.label.contains("A reply mentions the ferry episode."))
        XCTAssertFalse(app.buttons["Ask on this device"].exists)
        tapSwitch(app.switches["On-device answers"].firstMatch)
        tap(app.buttons["Ask on this device"], in: app)
        XCTAssertTrue(reply.label.contains("On-device selection"))
        XCTAssertTrue(app.buttons["Read discussion"].exists)
        if !reply.isHittable { app.swipeUp() }
        capture("Question and reviewed sources")
        tap(reply, in: app)
        XCTAssertTrue(app.navigationBars["Hacker News"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["A reply mentions the ferry episode."].waitForExistence(timeout: 5))
        tap(app.buttons["parent.50876509"], in: app)
        XCTAssertTrue(app.staticTexts["A listener suggests a pair of shows."].waitForExistence(timeout: 5))
    }

    private func search(_ phrase: String, download: Bool) -> XCUIApplication {
        let app = openDiscover(feed: "transcripts", model: "extract")
        openSignalEpisode(app)
        if download {
            tap(app.buttons["Download episode"], in: app)
            XCTAssertTrue(app.buttons["Remove download"].waitForExistence(timeout: 5))
        }
        tap(app.buttons["Save text for offline reading"], in: app)
        XCTAssertTrue(app.buttons["Read transcript"].waitForExistence(timeout: 5))
        app.buttons["Offline"].firstMatch.tap()
        toggleOfflineMode(app, on: true)
        app.terminate()
        app.launchEnvironment["BP_TEST_FORBID_REQUESTS"] = "1"
        app.launchEnvironment["BP_TEST_FORBID_STREAMING"] = "1"
        if !download {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        }
        app.launch()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 10))
        app.buttons["Search"].firstMatch.tap()
        tapSwitch(app.switches["On-device answers"].firstMatch)
        let field = app.textFields["Shows, episodes, comments"]
        tap(field, in: app)
        field.typeText("Where do they discuss \(phrase)?\n")
        tap(app.buttons["Ask on this device"], in: app)
        return app
    }

    func testTranscriptWithVerifiedAudioThenTextOnly() {
        let app = search("high harbor tone", download: true)
        let hit = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'source.transcript.'")).firstMatch
        XCTAssertTrue(hit.waitForExistence(timeout: 6))
        XCTAssertTrue(hit.label.contains("On-device selection"))
        XCTAssertTrue(hit.label.contains("0:13"))
        XCTAssertTrue(hit.label.contains("High harbor tone"))
        capture("Timed source")
        tap(hit, in: app)
        let play = app.buttons["transcript.play.1"]
        XCTAssertTrue(play.waitForExistence(timeout: 5))
        XCTAssertTrue(play.label.contains("Play from 0:13"))
        XCTAssertFalse(app.buttons["Open player"].exists)
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["Offline"].firstMatch.tap()
        tap(app.buttons["Remove download"], in: app)
        app.buttons["Remove Download"].tap()
        XCTAssertTrue(app.staticTexts["No downloads"].waitForExistence(timeout: 6))
        app.buttons["Search"].firstMatch.tap()
        tap(hit, in: app)
        XCTAssertTrue(app.staticTexts["Reading only. Audio isn’t downloaded."].waitForExistence(timeout: 5))
        XCTAssertFalse(play.exists)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'High harbor tone'")).firstMatch.exists)
        capture("Text without audio")
        tap(app.buttons["Remove saved text"].firstMatch, in: app)
        tap(app.buttons["Remove text"], in: app)
        XCTAssertTrue(app.staticTexts["Source changed"].waitForExistence(timeout: 6))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.textFields["Shows, episodes, comments"].waitForExistence(timeout: 6))
        XCTAssertFalse(hit.exists)
        XCTAssertFalse(app.buttons["Ask on this device"].exists)
    }

    func testNotesWithoutAudioAtLargeText() {
        let app = search("navigation tones", download: false)
        let notes = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'source.notes.'")).firstMatch
        tap(notes, in: app)
        XCTAssertTrue(app.navigationBars["Episode notes"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["Two navigation tones mark the harbor entrance."].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Open player"].exists)
        capture("Episode notes · Reduce Motion \(UIAccessibility.isReduceMotionEnabled)")
    }
}

@MainActor
final class AnswerFallbackTests: XCTestCase {
    func testReviewedAcquiredQuestionOnline() { checkAcquiredQuestion(offline: false) }

    func testReviewedAcquiredQuestionStrictOffline() { checkAcquiredQuestion(offline: true) }

    private func checkAcquiredQuestion(offline: Bool) {
        let app = openDiscover(discussion: "reviewed", model: "missing")
        if offline {
            app.buttons["Offline"].firstMatch.tap()
            toggleOfflineMode(app, on: true)
            app.terminate()
            app.launchEnvironment["BP_TEST_FORBID_REQUESTS"] = "1"
            app.launch()
            XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 10))
        }
        let question = "Why do people like Acquired?"
        let evidence = app.buttons.matching(NSPredicate(format: "identifier == 'Read discussion' AND label CONTAINS 'no comment text to quote'")).firstMatch
        func inspectThread(_ status: String) {
            XCTAssertTrue(evidence.waitForExistence(timeout: 10))
            XCTAssertTrue(evidence.label.contains("recommendation links and contributor counts"))
            XCTAssertTrue(app.staticTexts[status].exists)
            XCTAssertFalse(app.buttons["Ask on this device"].exists)
            XCTAssertFalse(app.buttons["Cancel answer"].exists)
            XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'shorter phrase'")).firstMatch.exists)
            capture("Question · \(status) · offline \(offline)")
            tap(evidence, in: app)
            XCTAssertTrue(app.buttons["reply.50877348"].waitForExistence(timeout: 5))
            XCTAssertTrue(app.buttons["mention.1050462261"].label.contains("Positive mention"))
            let link = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Open item on Hacker News'")).firstMatch
            XCTAssertEqual(link.exists, !offline)
            capture("Local discussion · offline \(offline) · Reduce Motion \(UIAccessibility.isReduceMotionEnabled)")
            app.navigationBars.buttons.firstMatch.tap()
        }
        app.buttons["Search"].firstMatch.tap()
        tap(app.buttons[question], in: app)
        inspectThread("Turn on to check this device. You can always search and read sources.")
        tapSwitch(app.switches["On-device answers"].firstMatch)
        inspectThread("The local model isn’t ready. Check Apple Intelligence in Settings and try again later.")
        app.terminate()
        app.launchEnvironment["BP_TEST_MODEL"] = "extract"
        app.launch()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 10))
        app.buttons["Search"].firstMatch.tap()
        tap(app.buttons[question], in: app)
        inspectThread("Model ready. Answers run here only when you ask.")
        app.buttons["On this device"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["No matches"].waitForExistence(timeout: 5))
        XCTAssertFalse(evidence.exists)
        XCTAssertFalse(app.buttons["Ask on this device"].exists)
        tap(app.buttons["Clear filters"], in: app)
        XCTAssertEqual(app.textFields["Shows, episodes, comments"].value as? String, question)
        XCTAssertTrue(evidence.waitForExistence(timeout: 8))
    }

    func testStrictFlightWithAnswersOffAndMissingAssets() {
        let app = localQueue(downloadAll: true)
        app.terminate()
        app.launchEnvironment["BP_TEST_FEED"] = "normal"
        app.launchEnvironment["BP_TEST_FORBID_REQUESTS"] = "1"
        app.launchEnvironment["BP_TEST_MODEL"] = "missing"
        app.launch()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 15))
        app.buttons["Settings"].tap()
        checkOfflineMode(app, on: true)
        let preference = app.switches["On-device answers"].firstMatch
        XCTAssertEqual(preference.value as? String, "0")
        app.buttons["Done"].tap()

        app.buttons["Search"].firstMatch.tap()
        tap(app.buttons["Why do people like Acquired?"], in: app)
        let source = app.buttons["Read discussion"]
        XCTAssertTrue(source.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["Ask on this device"].exists)
        tapSwitch(preference)
        XCTAssertTrue(app.staticTexts["The local model isn’t ready. Check Apple Intelligence in Settings and try again later."]
            .waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Ask on this device"].exists)
        tap(source, in: app)
        XCTAssertTrue(app.buttons["reply.50877348"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        app.swipeDown()
        tap(app.buttons["Clear search"], in: app)
        tap(app.buttons["Build a 90-minute mix"], in: app)
        tap(app.buttons["Preview mix"], in: app)
        checkMixDuration(app, minutes: 90)
        app.navigationBars.buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars["Build a mix"].waitForNonExistence(timeout: 5))

        app.buttons["Offline"].firstMatch.tap()
        checkOfflineMode(app, on: true)
        app.buttons["Library"].firstMatch.tap()
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Up Next'")).firstMatch, in: app)
        let rows = (1...3).map { app.buttons["Play Local episode \($0)"] }
        for row in rows { XCTAssertTrue(row.waitForExistence(timeout: 8)) }
        XCTAssertLessThan(rows[0].frame.minY, rows[1].frame.minY)
        XCTAssertLessThan(rows[1].frame.minY, rows[2].frame.minY)
        XCTAssertFalse(app.buttons["Open player"].exists)
        rows[0].tap()
        XCTAssertTrue(app.buttons["Open player"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.buttons["Mini player play or pause"].label, "Pause")
    }
}

@MainActor
final class LibraryReopenTests: XCTestCase {
    func testColdAndWarmOfflineLaunches() {
        exerciseLaunches(start: "current")
    }

    func testColdAndWarmOfflineUpgrade() {
        exerciseLaunches(start: "legacy")
    }

    private func exerciseLaunches(start: String) {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = [
            "BP_TEST_LIBRARY": UUID().uuidString, "BP_TEST_MODE": "baseline",
            "BP_TEST_FEED": "offline", "BP_TEST_FORBID_REQUESTS": "1",
            "BP_TEST_RETURNING_LISTENER": start, "BP_TEST_HOLD_UNTIL_FOLLOW": "1"
        ]
        let show = app.buttons["show.1050462261"]
        let published = app.staticTexts["Episode snapshot · 2026-12-14"]

        func checkPlayer() {
            let mini = waitForMiniPlayer(app)
            XCTAssertTrue(mini.label.contains("First, Legacy"))
            XCTAssertEqual(mini.value as? String, "0:23")
            XCTAssertEqual(app.buttons["Mini player play or pause"].label, "Play")
        }

        func checkList(_ title: String, _ names: [String]) {
            tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch, in: app)
            let rows = names.map { app.buttons["Play " + $0] }
            for row in rows { XCTAssertTrue(row.waitForExistence(timeout: 5)) }
            for (first, second) in zip(rows, rows.dropFirst()) {
                XCTAssertLessThan(first.frame.minY, second.frame.minY)
            }
            if names.contains("First") { XCTAssertTrue(app.buttons["Remove download"].exists) }
            app.navigationBars.buttons.firstMatch.tap()
        }

        // Stop after launch and migration but before any listings are imported.
        app.launch()
        XCTAssertTrue(show.waitForExistence(timeout: 15))
        checkPlayer()
        XCTAssertFalse(published.exists)
        app.launchEnvironment["BP_TEST_RETURNING_LISTENER"] = nil
        app.launchEnvironment["BP_TEST_HOLD_UNTIL_FOLLOW"] = nil

        for _ in 0..<3 {
            app.terminate()
            app.launch()
            XCTAssertTrue(show.waitForExistence(timeout: 15))
            XCTAssertTrue(show.isHittable)
            XCTAssertTrue(published.waitForExistence(timeout: 30))
            checkPlayer()
            XCUIDevice.shared.press(.home)
            XCTAssertTrue(app.wait(for: .runningBackground, timeout: 5))
            app.activate()
            XCTAssertTrue(show.waitForExistence(timeout: 10))
            XCTAssertTrue(published.exists)
            checkPlayer()
            app.buttons["Library"].firstMatch.tap()
            XCTAssertTrue(app.buttons["show.legacy"].waitForExistence(timeout: 5))
            checkList("Saved episodes", ["Second"])
            checkList("Up Next", ["Third", "Second"])
            checkList("Road", ["Second", "First", "Third"])
            app.buttons["Offline"].firstMatch.tap()
            checkOfflineMode(app, on: true)
            let audio = app.descendants(matching: .any)["Offline audio"]
            XCTAssertTrue(audio.label.contains("1 downloaded ·"))
            XCTAssertTrue(audio.label.contains("1.25×"))
        }
    }
}
