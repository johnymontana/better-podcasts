import XCTest

@MainActor
final class FlightTests: XCTestCase {
    func testPreparedPlaylistAcrossStrictRelaunches() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = [
            "BP_TEST_LIBRARY": UUID().uuidString, "BP_TEST_MODE": "baseline",
            "BP_TEST_DISCUSSION": "pair", "BP_TEST_MODEL": "disabled",
            "BP_TEST_FEED": "normal", "BP_TEST_DOWNLOAD": "partial"
        ]
        app.launch()
        waitForSnapshot(app)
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

        func checkFlight(_ count: Int, remaining: String) {
            waitForOfflineProgress(app, ready: count, total: 3)
            XCTAssertTrue(app.staticTexts["\(remaining) remaining at 1 times speed"].exists)
            XCTAssertEqual(app.staticTexts["trip.ready"].exists, count == 3)
        }
        openPreparedPlaylist(app, named: "Flight")
        checkFlight(1, remaining: "30 seconds")
        tap(app.buttons["Make available offline"], in: app)
        app.buttons["Prepare now"].tap()
        checkFlight(2, remaining: "1 minute")
        XCTAssertTrue(app.buttons["Local episode 2, Acquired"].exists)
        capture("Flight interrupted")
        app.terminate()
        app.launchEnvironment["BP_TEST_DOWNLOAD"] = "normal"
        app.launch()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 12))
        openPreparedPlaylist(app, named: "Flight")
        checkFlight(2, remaining: "1 minute")
        tap(app.buttons["Retry missing items"], in: app)
        checkFlight(3, remaining: "1 minute, 30 seconds")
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
        checkFlight(3, remaining: "1 minute, 30 seconds")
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
        let remaining = 30 - (try XCTUnwrap(Int(time.suffix(2))))
        tap(app.buttons["player.queue"], in: app)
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
        checkFlight(2, remaining: "\(remaining + 30) seconds")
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
        // The elapsed label rounds before AVPlayer reports the end of the
        // item. Allow up to one fixture duration for actual completion.
        let playback = app.buttons["Player play or pause"]
        XCTAssertTrue(playback.wait(for: \.label, toEqual: "Play", timeout: 30))
        app.buttons["Close player"].tap()
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 12))
        XCTAssertFalse(mini.exists)
        openPreparedPlaylist(app, named: "Flight")
        checkFlight(2, remaining: "\(remaining) seconds")
        checkOfflineMode(app, on: true)
        app.buttons["Library"].firstMatch.tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'History'")).firstMatch.tap()
        let played = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Local episode 2' AND label CONTAINS 'Played'"))
        XCTAssertTrue(played.firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(third.exists)
        capture("History after local completion")
    }
}
