import XCTest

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
        XCTAssertTrue(app.alerts["Related Podcasts"].waitForExistence(timeout: 5))
        app.buttons["OK"].tap()
        app.buttons["Offline"].firstMatch.tap()
        app.buttons["Cancel download"].tap()
        toggleOfflineMode(app, on: false)
        XCTAssertTrue(app.staticTexts["No downloads"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Cancel download"].exists)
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
