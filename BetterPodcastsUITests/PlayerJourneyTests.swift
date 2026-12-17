import XCTest

@MainActor
final class PlayerJourneyTests: XCTestCase {
    func testScrubEditAndRestoreWithLargeText() {
        let app = localQueue()
        app.terminate()
        app.launchArguments = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL",
                               "-appearance", "dark"]
        app.launch()
        let upNext = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Up Next'")).firstMatch
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 10))
        selectTab("Library", in: app)
        tap(upNext, in: app)
        tap(app.buttons["Play Local episode 1"], in: app)
        let mini = app.buttons["Open player"]
        XCTAssertTrue(mini.waitForExistence(timeout: 8))
        app.buttons["Mini player play or pause"].tap()
        openOffline(app)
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
        // The final AAC frame can fall just short of 30 seconds.
        let spoken = position.value as? String
        XCTAssertTrue([29, 30].contains { spoken == "\(time.suffix(2)) seconds of \($0) seconds" })
        capture("Scrubbed player · Reduce Motion \(UIAccessibility.isReduceMotionEnabled)")
        let middle = position.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        middle.press(forDuration: 0.1, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: -180)))
        XCTAssertEqual(elapsed.label, time, "A vertical scroll across the waveform must not seek.")
        tap(app.buttons["Playback speed"], in: app)
        app.buttons["1.5×"].tap()
        tap(app.buttons["Sleep timer"], in: app)
        app.buttons["5 minutes"].tap()
        let queue = app.buttons["player.queue"]
        if !queue.isHittable { app.buttons["Player play or pause"].swipeUp() }
        tap(queue, in: app)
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
        app.navigationBars["Up Next"].buttons["BackButton"].tap()
        XCTAssertTrue(app.navigationBars["Now Playing"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["Player play or pause"].label, "Play")
        XCTAssertEqual(elapsed.label, time)
        app.buttons["Close player"].tap()
        selectTab("Discover", in: app)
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
        XCTAssertEqual(app.buttons["Sleep timer"].value as? String, "Off")
        capture("Restored paused")
        let toggle = app.buttons["Player play or pause"]
        tap(toggle, in: app)
        XCTAssertTrue(toggle.wait(for: \.label, toEqual: "Pause", timeout: 5))
        toggle.tap()
        XCTAssertTrue(toggle.wait(for: \.label, toEqual: "Play", timeout: 5))
        XCTAssertTrue(position.waitForExistence(timeout: 5))
        app.buttons["Close player"].tap()
        selectTab("Library", in: app)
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
        waitForOfflineProgress(app, ready: 2, total: 2)
        tap(app.buttons["Play"], in: app)
        XCTAssertTrue(app.alerts["Replace Up Next?"].waitForExistence(timeout: 5))
        capture("Confirm prepared playlist")
        alert.buttons["Play"].tap()
        let mini = app.buttons["Open player"]
        XCTAssertTrue(mini.waitForExistence(timeout: 8))
        XCTAssertTrue(mini.label.contains("Morning ferry"))
        // Keep the short fixture from advancing while a hosted runner opens Up Next.
        let toggle = app.buttons["Mini player play or pause"]
        XCTAssertTrue(toggle.wait(for: \.label, toEqual: "Pause", timeout: 8))
        toggle.tap()
        XCTAssertTrue(toggle.wait(for: \.label, toEqual: "Play", timeout: 5))
        XCTAssertTrue(mini.label.contains("Morning ferry"))
        mini.tap()
        XCTAssertTrue(app.navigationBars["Now Playing"].waitForExistence(timeout: 5))
        capture("Prepared playlist paused after playback started")
        tap(app.buttons["player.queue"], in: app)
        XCTAssertTrue(app.buttons["Play Crossing the bay"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["1 queued"].exists)
    }
}

@MainActor
final class QueueRecoveryTests: XCTestCase {
    func testQueuedListingRetriesWithoutChangingPlayback() throws {
        let app = queueLocalEpisodes(3, download: "partial")
        let show = app.scrollViews["show.scroll"]
        let play = show.buttons["Play Local episode 1"]
        if !play.isHittable { show.swipeDown() }
        show.buttons["Download episode"].firstMatch.tap()
        XCTAssertTrue(show.buttons["Remove download"].waitForExistence(timeout: 8))
        play.tap()
        let mini = waitForMiniPlayer(app)
        let tick = expectation(for: NSPredicate(format: "value != '0:00'"), evaluatedWith: mini)
        wait(for: [tick], timeout: 8)
        let toggle = app.buttons["Mini player play or pause"]
        toggle.tap()
        XCTAssertTrue(toggle.wait(for: \.label, toEqual: "Play", timeout: 5))
        let time = try XCTUnwrap(mini.value as? String)
        openOffline(app)
        toggleOfflineMode(app, on: true)

        let hit = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH 'episode.' AND label CONTAINS 'Local episode 2' AND label CONTAINS 'Acquired'"
        )).firstMatch
        openListingOptions(app, query: "Acquired", hit: hit)
        app.buttons["Turn off and download"].tap()
        XCTAssertTrue(app.alerts["Related Podcasts"].waitForExistence(timeout: 8))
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
        app.navigationBars["Episode"].buttons["BackButton"].tap()
        XCTAssertEqual(app.textFields["Shows, episodes, comments"].value as? String, "Acquired")
        XCTAssertTrue(hit.label.contains("Audio on this device"))

        selectTab("Library", in: app)
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Up Next'")).firstMatch, in: app)
        let second = app.buttons["Play Local episode 2"]
        let third = app.buttons["Play Local episode 3"]
        XCTAssertTrue(third.waitForExistence(timeout: 5))
        XCTAssertLessThan(second.frame.minY, third.frame.minY)
        app.navigationBars["Up Next"].buttons["BackButton"].tap()
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'History'")).firstMatch, in: app)
        XCTAssertTrue(app.buttons["Play Local episode 1"].waitForExistence(timeout: 5))
        XCTAssertFalse(second.exists)
        selectTab("Search", in: app)
        tap(hit, in: app.scrollViews["search.scroll"])
        tap(app.scrollViews["episode.scroll"].buttons["Play Local episode 2"], in: app)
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
