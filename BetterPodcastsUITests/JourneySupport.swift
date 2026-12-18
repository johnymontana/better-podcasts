import XCTest

@MainActor
extension XCTestCase {
    func destination(_ title: String, in app: XCUIApplication) -> XCUIElement {
        let tab = app.buttons[title].firstMatch
        if UIDevice.current.userInterfaceIdiom == .pad && !tab.isHittable {
            let sidebar = app.buttons["Show Sidebar"].firstMatch
            if sidebar.isHittable { sidebar.tap() }
        }
        return tab
    }

    func showDiscover(_ app: XCUIApplication) {
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 15))
        selectTab("Discover", in: app, expecting: app.buttons["See all shows"])
    }

    func waitForSnapshot(_ app: XCUIApplication) {
        showDiscover(app)
        XCTAssertTrue(app.staticTexts["Episode snapshot · 2026-12-14"].waitForExistence(timeout: 30))
    }

    // Keep Discover, Library and Search histories available while checking a trip.
    func openOffline(_ app: XCUIApplication) {
        selectTab("Home", in: app)
        let status = app.descendants(matching: .any)["Offline audio"].firstMatch
        if !status.exists {
            let link = app.buttons["offline.open"]
            if !link.exists, app.navigationBars.buttons["BackButton"].exists {
                app.navigationBars.buttons["BackButton"].tap()
            }
            tap(link, in: app)
        }
        XCTAssertTrue(status.waitForExistence(timeout: 10))
    }

    func tapShowControl(_ control: XCUIElement, in app: XCUIApplication) {
        let show = app.scrollViews["show.scroll"]
        XCTAssertTrue(show.waitForExistence(timeout: 10))
        if !control.waitForExistence(timeout: 3) || !control.isHittable || control.frame.midY > show.frame.maxY {
            show.swipeUp()
        }
        XCTAssertTrue(control.wait(for: \.isHittable, toEqual: true, timeout: 5))
        control.tap()
    }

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
extension XCTestCase {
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
    func dragContent(in app: XCUIElement, by distance: CGFloat) {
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
extension XCTestCase {
    var atlasLights: String { "episode.65fb261ceebec19907ed14c272ed23d4bd3ffc202a2544cafffb96affbf48c1b" }
    var atlasNight: String { "episode.ee104b5016f1a3d16fa864152cb363d30780404b7f1e87a75c2dbe60461c5db9" }
    var portLights: String { "episode.5dee078a0e964e41e72bf9ba186ed3e0ddce7dceca9a99166763959b1d8118ac" }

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
        showDiscover(app)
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
        selectTab("Library", in: app)
        tap(app.buttons["Playlists"], in: app)
        let playlists = app.scrollViews["playlists.scroll"]
        tap(playlists.buttons["New Playlist"], in: playlists)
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
        openOffline(app)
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

    func changeSwitch(_ label: String, in app: XCUIApplication, on: Bool) {
        let control = app.switches[label].firstMatch
        XCTAssertTrue(control.wait(for: \.isHittable, toEqual: true, timeout: 10))
        let original = on ? "0" : "1"
        XCTAssertEqual(control.value as? String, original)
        let changed = app.switches.matching(NSPredicate(
            format: "label == %@ AND value == %@", label, on ? "1" : "0"
        )).firstMatch
        tapSwitch(control)
        // A tap during layout or menu dismissal can miss. Never undo a
        // switch that already changed while the screen was updating.
        if !changed.waitForExistence(timeout: 4), control.isHittable, control.isEnabled,
           control.value as? String == original {
            tapSwitch(control)
        }
        XCTAssertTrue(changed.waitForExistence(timeout: 8), "Expected \(label) to turn \(on ? "on" : "off")")
    }

    func toggleOfflineMode(_ app: XCUIApplication, on: Bool) {
        changeSwitch("Offline mode", in: app, on: on)
        checkOfflineMode(app, on: on)
    }

    func tap(_ element: XCUIElement, in container: XCUIElement) {
        // At accessibility sizes a lazy row may not exist until its page scrolls.
        for _ in 0..<3 {
            if element.waitForExistence(timeout: 2), element.isHittable {
                element.tap()
                return
            }
            container.swipeUp()
        }
        XCTFail("Could not reach \(element)")
    }
}

@MainActor
extension XCTestCase {
    func openBaselineCatalog(largeText: Bool, download: String = "normal",
                             discussion: String? = nil, model: String? = nil) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["BP_TEST_LIBRARY"] = UUID().uuidString
        app.launchEnvironment["BP_TEST_MODE"] = "baseline"
        app.launchEnvironment["BP_TEST_DISCUSSION"] = discussion
        app.launchEnvironment["BP_TEST_MODEL"] = model
        app.launchEnvironment["BP_TEST_DOWNLOAD"] = download
        app.launchEnvironment["BP_TEST_FEED"] = "offline"
        app.launchEnvironment["BP_TEST_FORBID_STREAMING"] = "1"
        if largeText {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        }
        app.launch()
        waitForSnapshot(app)
        return app
    }

    func openOfflineCatalog() -> XCUIApplication {
        let app = openBaselineCatalog(largeText: false)
        openOffline(app)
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

    private func navigate(_ control: XCUIElement, in app: XCUIApplication,
                          confirmedBy reached: (TimeInterval) -> Bool) {
        tap(control, in: app)
        guard !reached(3) else { return }
        if control.isHittable { control.tap() }
        XCTAssertTrue(reached(10), "Navigation did not complete")
    }

    func selectEpisodeTopic(_ name: String, in app: XCUIApplication) {
        tap(app.buttons["Filter episodes, All topics"], in: app)
        // After scrolling at larger text sizes, the picker can appear before it accepts taps.
        let option = app.buttons[name]
        XCTAssertTrue(option.wait(for: \.isHittable, toEqual: true, timeout: 10))
        navigate(option, in: app) { timeout in
            app.buttons["Filter episodes, \(name)"].waitForExistence(timeout: timeout)
        }
    }

    func openAcquiredFromDiscover(_ app: XCUIApplication) {
        navigate(app.buttons["show.1050462261"], in: app) { timeout in
            app.navigationBars["Show"].waitForExistence(timeout: timeout)
        }
    }

    func selectTab(_ title: String, in app: XCUIApplication, expecting destination: XCUIElement? = nil) {
        let wasHidden = UIDevice.current.userInterfaceIdiom == .pad && app.buttons["Show Sidebar"].exists
        let tab = self.destination(title, in: app)
        XCTAssertTrue(tab.waitForExistence(timeout: 15))
        if !tab.isSelected {
            navigate(tab, in: app) { timeout in
                tab.wait(for: \.isSelected, toEqual: true, timeout: timeout)
            }
        }
        // Restore the original layout. A balanced split can keep the sidebar
        // beside the content even in portrait, so tapping the detail is unsafe.
        if wasHidden, tab.isHittable {
            app.buttons["Hide Sidebar"].firstMatch.tap()
            XCTAssertTrue(app.buttons["Show Sidebar"].waitForExistence(timeout: 5))
        }
        if let destination { XCTAssertTrue(destination.waitForExistence(timeout: 10)) }
    }

    func queueLocalEpisodes(_ count: Int, download: String = "normal") -> XCUIApplication {
        let app = openBaselineCatalog(largeText: UIDevice.current.userInterfaceIdiom == .pad, download: download)
        openAcquiredFromDiscover(app)
        let show = app.scrollViews["show.scroll"]
        let options = show.buttons.matching(identifier: "Episode options")
        // A lazy show list can expose just one row at a time at larger sizes.
        for index in 0..<count {
            let label = "More actions for Local episode \(index + 1)"
            tap(options.matching(NSPredicate(format: "label == %@", label)).firstMatch, in: show)
            app.buttons["Play Last"].tap()
        }
        return app
    }

    func openListingOptions(_ app: XCUIApplication, query: String, hit: XCUIElement) {
        selectTab("Search", in: app)
        let field = app.textFields["Shows, episodes, comments"]
        tap(field, in: app)
        field.typeText(query + "\n")
        tap(hit, in: app.scrollViews["search.scroll"])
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
        selectTab("Library", in: app)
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
        app.navigationBars["Up Next"].buttons["BackButton"].tap()

        openOffline(app)
        toggleOfflineMode(app, on: true)
        return app
    }
}

@MainActor
extension XCTestCase {
    func openSignalEpisode(_ app: XCUIApplication) {
        tap(app.buttons["show.394775318"], in: app)
        let item = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH 'episode.' AND label CONTAINS 'Who Owns the Ocean?'"
        )).firstMatch
        tap(item, in: app.scrollViews["show.scroll"])
        XCTAssertTrue(app.navigationBars["Episode"].waitForExistence(timeout: 5))
    }

    func saveSignalAndRelaunchOffline(_ app: XCUIApplication, download: Bool = true, largeText: Bool) {
        if download {
            let detail = app.scrollViews["episode.scroll"]
            tap(detail.buttons["Download episode"], in: app)
            XCTAssertTrue(detail.buttons["Remove download"].waitForExistence(timeout: 5))
        }
        tap(app.buttons["Save text for offline reading"], in: app)
        XCTAssertTrue(app.buttons["Read transcript"].waitForExistence(timeout: 5))
        openOffline(app)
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
