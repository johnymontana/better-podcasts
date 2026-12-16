import XCTest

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
