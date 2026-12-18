import XCTest

@MainActor
final class TripJourneyTests: XCTestCase {
    func testCancelFromOfflineAfterDismissingTripSheetBeforeTransfer() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = [
            "BP_TEST_LIBRARY": UUID().uuidString, "BP_TEST_MODE": "baseline",
            "BP_TEST_TRIP_QUEUE": "1", "BP_TEST_REQUEST_COUNTS": "1", "BP_TEST_DOWNLOAD": "before-transfer"
        ]
        app.launch()
        waitForSnapshot(app)
        openOffline(app)
        app.buttons["View Up Next"].tap()
        tap(app.buttons["Make available offline"], in: app)
        let sheet = app.navigationBars["Prepare for a trip"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        // The underlying queue button has the same label as the sheet action.
        let panel = app.scrollViews.containing(.progressIndicator, identifier: "Available offline").firstMatch
        tap(panel.buttons["Make available offline"], in: panel)
        app.buttons["Prepare now"].tap()
        let cancel = app.buttons["Cancel preparation"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 5))
        sheet.buttons["Done"].tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        app.navigationBars["Up Next"].buttons["BackButton"].tap()
        XCTAssertTrue(app.buttons["Prepare Up Next"].waitForExistence(timeout: 5))
        XCTAssertTrue(cancel.waitForExistence(timeout: 5))
        let retry = app.buttons["Retry missing items"]
        XCTAssertFalse(app.scrollViews["offline.scroll"].buttons["Make available offline"].exists)
        XCTAssertFalse(retry.exists)
        tap(cancel, in: app)
        XCTAssertTrue(app.staticTexts["Canceled · 1 skipped"].waitForExistence(timeout: 5))
        XCTAssertTrue(retry.waitForExistence(timeout: 5))
        waitForOfflineProgress(app, ready: 0, total: 1)
        _ = requestsWithoutTransfers(app)
        tap(retry, in: app)
        waitForOfflineProgress(app, ready: 1, total: 1)
    }

    func testOneMissingAtSmallestTextOffline() { checkMissing(count: 1, largest: false, strict: true) }
    func testOneMissingAtLargestTextOnline() { checkMissing(count: 1, largest: true, strict: false) }
    func testTwentyMissingAtSmallestTextOnline() { checkMissing(count: 20, largest: false, strict: false) }
    func testTwentyMissingAtLargestTextOffline() { checkMissing(count: 20, largest: true, strict: true) }

    private func requestsWithoutTransfers(_ app: XCUIApplication) -> String {
        selectTab("Search", in: app)
        tap(app.buttons["Filters"], in: app)
        let counter = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Fixture requests'")).firstMatch
        for _ in 0..<5 where !counter.exists { app.swipeUp() }
        XCTAssertTrue(counter.waitForExistence(timeout: 5))
        XCTAssertEqual(counter.value as? String, "Transfers 0")
        let reading = counter.label
        XCTAssertTrue(reading.hasSuffix("blocked 0"))
        app.buttons["Done"].tap()
        openOffline(app)
        return reading
    }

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
            waitForSnapshot(app)
            openOffline(app)
            toggleOfflineMode(app, on: true)
            app.terminate()
            app.launchEnvironment["BP_TEST_FORBID_REQUESTS"] = "1"
            app.launchEnvironment["BP_TEST_TRIP_QUEUE"] = nil
        }
        app.launchArguments = ["-UIPreferredContentSizeCategoryName",
                               largest ? "UICTContentSizeCategoryAccessibilityXXXL" : "UICTContentSizeCategoryXS"]
        app.launch()
        waitForSnapshot(app)
        let before = requestsWithoutTransfers(app)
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
        XCTAssertEqual(requestsWithoutTransfers(app), before)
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
        openOffline(app)
        let audio = app.descendants(matching: .any)["Offline audio"].firstMatch
        let prepared = app.staticTexts["trip.ready"]
        func checkEmpty() {
            XCTAssertTrue(audio.waitForExistence(timeout: 8))
            XCTAssertTrue(audio.label.contains("No audio downloaded"))
            XCTAssertTrue(audio.label.contains("internet connection"))
            XCTAssertFalse(audio.label.contains("Ready to play"))
            XCTAssertFalse(prepared.exists)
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
        XCTAssertTrue(prepared.waitForExistence(timeout: 5))
        XCTAssertEqual(prepared.label, "Available offline")
        XCTAssertTrue(audio.label.contains("Ready to play"))
        XCTAssertTrue(audio.label.contains("1 downloaded"))
        app.swipeDown()
        capture("One verified download")
        tap(app.buttons["Episode options"].firstMatch, in: app)
        app.buttons["Mark Played"].tap()
        XCTAssertTrue(audio.label.contains("All downloads played"))
        XCTAssertTrue(prepared.exists)
        XCTAssertFalse(audio.label.contains("0 min"))
        app.swipeDown()
        toggleOfflineMode(app, on: true)
        XCTAssertTrue(prepared.exists)
        capture("All downloads played")
        app.terminate()
        app.launchEnvironment["BP_TEST_DOWNLOAD"] = "vanished"
        app.launchEnvironment["BP_TEST_FORBID_REQUESTS"] = "1"
        app.launch()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 15))
        openOffline(app)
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

        openOffline(app)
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
        openOffline(app)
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
        openOffline(app)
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
        app.launchArguments += ["-appearance", "dark"]
        app.launch()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 10))
        openPreparedPlaylist(app, named: "Island hopping")
        waitForOfflineProgress(app, ready: 1, total: 2)
        let prepared = app.staticTexts["trip.ready"]
        XCTAssertFalse(prepared.exists)
        tap(app.buttons["Retry missing items"], in: app)
        waitForOfflineProgress(app, ready: 2, total: 2)
        XCTAssertTrue(prepared.waitForExistence(timeout: 5))
        capture("Trip ready · Reduce Motion \(UIAccessibility.isReduceMotionEnabled)")
        app.swipeDown()
        toggleOfflineMode(app, on: true)
        let shortcut = app.buttons["offline.open"]
        selectTab("Library", in: app, expecting: shortcut)
        XCTAssertEqual(shortcut.value as? String, "2 downloaded")
        capture("Library with two downloads")
        tap(shortcut, in: app)
        XCTAssertTrue(app.buttons["Prepare Island hopping"].waitForExistence(timeout: 5))
        XCTAssertTrue(prepared.exists)
        checkOfflineMode(app, on: true)
        capture("Ready playlist from Library")
        tap(app.buttons["Play Crossing the bay"], in: app)
        XCTAssertTrue(app.buttons["Pause Crossing the bay"].waitForExistence(timeout: 5))
        capture("Verified playback offline")
    }
}
