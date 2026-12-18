import XCTest

@MainActor
final class LibraryJourneyTests: XCTestCase {
    func testCollectionTargetsAtLargestText() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = ["BP_TEST_LIBRARY": UUID().uuidString, "BP_TEST_MODE": "baseline", "BP_TEST_FEED": "offline"]
        app.launch()
        waitForSnapshot(app)
        openAcquiredFromDiscover(app)
        tap(app.buttons["Follow"], in: app)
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
        tapShowControl(app.scrollViews["show.scroll"].buttons["Download episode"], in: app)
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
        XCTAssertTrue(app.staticTexts["Continue listening"].waitForExistence(timeout: 15))
        showDiscover(app)
        XCTAssertTrue(show.waitForExistence(timeout: 15))
        checkPlayer()
        XCTAssertFalse(published.exists)
        app.launchEnvironment["BP_TEST_RETURNING_LISTENER"] = nil
        app.launchEnvironment["BP_TEST_HOLD_UNTIL_FOLLOW"] = nil

        for _ in 0..<3 {
            app.terminate()
            app.launch()
            XCTAssertTrue(app.staticTexts["Continue listening"].waitForExistence(timeout: 15))
            showDiscover(app)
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
            openOffline(app)
            checkOfflineMode(app, on: true)
            let audio = app.descendants(matching: .any)["Offline audio"]
            XCTAssertTrue(audio.label.contains("1 downloaded ·"))
            XCTAssertTrue(audio.label.contains("1.25 times speed"))
        }
    }
}
