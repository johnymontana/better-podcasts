import XCTest

@MainActor
final class CachedBrowseTests: XCTestCase {
    private func application(feed: String) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = [
            "BP_TEST_LIBRARY": UUID().uuidString,
            "BP_TEST_MODE": "fixtures",
            "BP_TEST_FEED": feed
        ]
        return app
    }

    private func open(_ id: String, in app: XCUIApplication) {
        app.launch()
        showDiscover(app)
        let link = app.buttons["show." + id]
        XCTAssertTrue(link.waitForExistence(timeout: 10))
        link.tap()
    }

    private func tapAcquiredWhilePreparationWaits(in app: XCUIApplication) {
        app.launchEnvironment["BP_TEST_HOLD_UNTIL_FOLLOW"] = "1"
        app.launch()
        let show = app.buttons["show.1050462261"]
        XCTAssertTrue(show.isHittable || show.wait(for: \.isHittable, toEqual: true, timeout: 10))
        show.tap()
        XCTAssertTrue(app.staticTexts["Acquired"].waitForExistence(timeout: 5))
    }

    func testEarlyTapKeepsAcquiredOpenThroughPreparation() {
        let app = application(feed: "offline")
        tapAcquiredWhilePreparationWaits(in: app)
        XCTAssertTrue(app.descendants(matching: .any)["Preparing episode listings…"].firstMatch.exists)
        app.buttons["Follow"].tap()

        XCTAssertTrue(app.staticTexts["Snapshot · 2026-12-14"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Try again"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Following"].exists)
        let play = app.buttons["Play Morning ferry"]
        revealFirstEpisode(play, in: app)
        XCTAssertTrue(play.isHittable)
        XCTAssertEqual(app.buttons.matching(identifier: "Play Morning ferry").count, 1)

        // Episode matches require the local index. Returning must restore the same show.
        app.buttons["Search"].firstMatch.tap()
        let field = app.textFields["Shows, episodes, comments"]
        field.tap()
        field.typeText("ferry\n")
        let hit = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH 'episode.' AND label CONTAINS 'Morning ferry'"
        )).firstMatch
        XCTAssertTrue(hit.waitForExistence(timeout: 10))
        app.buttons["Home"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Show"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Acquired"].exists)
        XCTAssertTrue(app.buttons["Following"].exists)
    }

    func testColdTapOpensAcquiredFromTheLastSnapshotWhilePreparationWaits() {
        let app = openBaselineCatalog(largeText: false)
        app.terminate()

        // Only Follow releases the new preparation. The previous publication must already work.
        tapAcquiredWhilePreparationWaits(in: app)
        let preparing = app.descendants(matching: .any)["Preparing discussion…"].firstMatch
        XCTAssertTrue(preparing.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Snapshot · 2026-12-14"].waitForExistence(timeout: 5))
        app.buttons["Follow"].tap()
        XCTAssertTrue(preparing.waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Following"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Acquired"].exists)
        let play = app.buttons["Play Local episode 1"]
        revealFirstEpisode(play, in: app)
        XCTAssertTrue(play.wait(for: \.isHittable, toEqual: true, timeout: 5))
    }

    private func captureShow(_ title: String) {
        let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        image.name = "\(title) · Reduce Motion \(UIAccessibility.isReduceMotionEnabled)"
        image.lifetime = .keepAlways
        add(image)
    }

    func testSearchFindsOlderTitleAndResetsAfterConfirmedMiss() {
        let app = application(feed: "pages")
        open("1050462261", in: app)
        let field = app.textFields["Search episodes"]
        let beacon = app.buttons["Play Voyage 1 Beacon"]
        let reset = app.buttons["Show all episodes"]
        XCTAssertTrue(app.buttons["More episodes"].waitForExistence(timeout: 10))
        field.tap()
        field.typeText("bex" + XCUIKeyboardKey.delete.rawValue + "acon\n")
        XCTAssertTrue(beacon.waitForExistence(timeout: 6))
        XCTAssertFalse(reset.exists)
        XCTAssertFalse(app.buttons["More episodes"].exists)
        app.buttons["Download episode"].tap()
        XCTAssertTrue(app.buttons["Remove download"].waitForExistence(timeout: 6))
        app.buttons["On this device"].tap()
        XCTAssertTrue(beacon.waitForExistence(timeout: 6))
        app.buttons["Episode options"].tap()
        app.buttons["Mark Played"].tap()
        app.buttons["Newest first"].tap()
        app.buttons["Unplayed only"].tap()
        XCTAssertTrue(app.staticTexts["No matching downloads"].waitForExistence(timeout: 6))
        reset.tap()
        XCTAssertTrue(app.buttons["Play Morning ferry"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["Clear search"].exists)
        field.tap()
        field.typeText("absent\n")
        XCTAssertTrue(app.staticTexts["No matching episodes"].waitForExistence(timeout: 6))
        XCTAssertEqual(app.buttons.matching(identifier: "Show all episodes").count, 1)
        XCTAssertFalse(app.buttons["More episodes"].exists)
        reset.tap()
        XCTAssertTrue(app.buttons["More episodes"].waitForExistence(timeout: 6))
        openOffline(app)
        app.switches["Offline mode"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        XCTAssertTrue(app.staticTexts["Only downloads can play. Network activity is paused."].waitForExistence(timeout: 8))
        app.terminate()
        app.launchEnvironment["BP_TEST_FORBID_REQUESTS"] = "1"
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        open("1050462261", in: app)
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        field.tap()
        field.typeText("beacon\n")
        revealFirstEpisode(beacon, in: app)
        XCTAssertTrue(beacon.waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["Remove download"].exists)
        captureShow("Offline match · larger text")
    }

    func testSortPaginatesFilteredShowAndRestartsOnPublisherChange() {
        let app = application(feed: "pages")
        open("1050462261", in: app)
        let field = app.textFields["Search episodes"]
        let more = app.buttons["More episodes"]
        XCTAssertTrue(more.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("voyage\n")
        let newest = app.buttons["Play Voyage 61"]
        let oldest = app.buttons["Play Voyage 1 Beacon"]
        XCTAssertTrue(newest.waitForExistence(timeout: 6))
        for direction in ["Oldest first", "Newest first"] {
            let ascending = direction == "Oldest first"
            app.buttons[ascending ? "Newest first" : "Oldest first"].tap()
            app.buttons[direction].tap()
            let first = ascending ? oldest : newest
            XCTAssertTrue(first.waitForExistence(timeout: 6))
            XCTAssertEqual(field.value as? String, "voyage")
            captureShow(direction)
            for _ in 0..<2 {
                XCTAssertTrue(more.waitForExistence(timeout: 6))
                more.tap()
            }
            XCTAssertTrue(more.waitForNonExistence(timeout: 6))
            app.swipeUp()
            let lastPage = app.buttons["Play Voyage 62"]
            XCTAssertTrue(lastPage.waitForExistence(timeout: 6))
            let title = ascending ? "Voyage 62" : "Voyage 63"
            let menu = app.buttons.matching(NSPredicate(format: "label == %@", "More actions for " + title)).firstMatch
            menu.tap()
            app.buttons[ascending ? "Save Episode" : "Play Last"].tap()
            XCTAssertTrue(lastPage.isHittable)
            XCTAssertFalse(more.exists)
            XCTAssertEqual(field.value as? String, "voyage")
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.16, dy: 0.01)).tap()
            XCTAssertTrue(first.waitForExistence(timeout: 6))
        }
        app.buttons["Newest first"].tap()
        app.buttons["Oldest first"].tap()
        XCTAssertTrue(oldest.waitForExistence(timeout: 6))
        app.pullToRefreshShow()
        XCTAssertTrue(app.buttons["Play Voyage 1 Beacon revised"].waitForExistence(timeout: 10))
        XCTAssertEqual(field.value as? String, "voyage")
        XCTAssertTrue(more.exists)
    }

    func testDownloadedShowKeepsLaterPageAcrossWidth() {
        let app = application(feed: "offline")
        app.launchEnvironment["BP_TEST_DOWNLOAD"] = "pages"
        app.launchEnvironment["BP_TEST_FORBID_REQUESTS"] = "1"
        app.launchArguments = ["-offlineMode", "YES", "-appearance", "dark"]
        app.launch()
        let pad = UIDevice.current.userInterfaceIdiom == .pad
        if pad { XCUIDevice.shared.orientation = .landscapeLeft }
        defer { XCUIDevice.shared.orientation = .portrait }
        waitForSnapshot(app)
        openAcquiredFromDiscover(app)
        let show = app.scrollViews["show.scroll"]
        let local = show.buttons["On this device"]
        tapShowControl(local, in: app)
        let field = show.textFields["Search episodes"]
        tapShowControl(field, in: app)
        field.typeText("ferry\n")
        show.buttons["Newest first"].tap()
        app.buttons["Oldest first"].tap()
        XCTAssertTrue(show.buttons["episode.ferry-1"].waitForExistence(timeout: 6))
        let more = show.buttons["More episodes"]
        XCTAssertTrue(more.waitForExistence(timeout: 6))
        more.tap()
        for _ in 0..<10 where !more.isHittable { show.swipeUp(velocity: .fast) }
        let row = show.buttons["episode.ferry-58"]
        XCTAssertTrue(row.wait(for: \.isHittable, toEqual: true, timeout: 6))
        XCTAssertTrue(row.label.contains("Downloaded"))
        captureShow("Downloaded row 58 at \(app.frame.width) pt")
        row.tap()
        let detail = app.navigationBars["Episode"]
        XCTAssertTrue(detail.waitForExistence(timeout: 6))
        if pad {
            XCTAssertTrue(app.buttons["sidebar.queue"].exists)
            XCUIDevice.shared.orientation = .portrait
            XCTAssertLessThan(app.frame.width, app.frame.height)
            if app.frame.width < 760 {
                XCTAssertFalse(app.buttons["sidebar.queue"].exists)
                XCTAssertFalse(app.scrollViews["discover.scroll"].exists)
                captureShow("Episode in tabs at \(app.frame.width) pt")
            }
            XCTAssertTrue(detail.waitForExistence(timeout: 6))
        }
        detail.buttons["BackButton"].tap()
        XCTAssertTrue(row.wait(for: \.isHittable, toEqual: true, timeout: 8))
        XCTAssertTrue(local.isSelected)
        XCTAssertEqual(field.value as? String, "ferry")
        XCTAssertTrue(show.buttons["Oldest first"].exists)
        XCTAssertTrue(more.exists)
        captureShow("Returned to row 58 at \(app.frame.width) pt")
    }

    func testFreshAndReusedLibraryAreUsableWhileRefreshHangs() {
        let app = application(feed: "hanging")
        for fresh in [true, false] {
            open("1050462261", in: app)
            let play = app.buttons["Play Morning ferry"]
            XCTAssertTrue(play.waitForExistence(timeout: 5))
            XCTAssertTrue(app.staticTexts["Snapshot · 2026-12-14"].exists)
            XCTAssertTrue(app.activityIndicators["Refreshing episodes"].exists)
            if !play.isHittable { app.swipeUp() }
            XCTAssertTrue(play.isHittable)
            captureShow(fresh ? "Fresh cached listing" : "Cached listing after relaunch")
            if fresh {
                XCTAssertFalse(app.buttons["Remove download"].exists)
                app.buttons["Download episode"].tap()
            }
            XCTAssertTrue(app.buttons["Remove download"].waitForExistence(timeout: 5))
            XCTAssertTrue(app.activityIndicators["Refreshing episodes"].exists)
            app.terminate()
        }
    }

    func testOfflineRetryPreservesDatedListing() {
        let app = application(feed: "offline")
        open("1050462261", in: app)
        let retry = app.buttons["Try again"]
        let play = app.buttons["Play Morning ferry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 5))
        revealFirstEpisode(play, in: app)
        XCTAssertTrue(play.exists)
        XCTAssertTrue(app.staticTexts["Episodes may be out of date."].exists)
        captureShow("Stale listing and retry")
        retry.tap()
        XCTAssertTrue(retry.waitForExistence(timeout: 5))
        revealFirstEpisode(play, in: app)
        XCTAssertTrue(play.exists)
        XCTAssertTrue(app.staticTexts["Snapshot · 2026-12-14"].exists)
        XCTAssertFalse(app.buttons["Remove download"].exists)
    }

    func testOfflineEmptyShowExplainsHowToRetry() {
        let app = application(feed: "offline")
        open("394775318", in: app)
        XCTAssertTrue(app.staticTexts["No cached episodes"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Download episode"].exists)
        app.buttons["Try again"].tap()
        XCTAssertTrue(app.buttons["Try again"].waitForExistence(timeout: 5))
    }

    func testPublishedListingSurvivesOfflinePullAndRetryAcrossRelaunch() {
        let app = application(feed: "normal")
        let play = app.buttons["Play Crossing the bay"]
        let retry = app.buttons["Try again"]
        let stale = app.staticTexts["Episodes may be out of date."]
        open("394775318", in: app)
        XCTAssertTrue(play.waitForExistence(timeout: 5))
        app.terminate()
        app.launchEnvironment["BP_TEST_FEED"] = "offline"
        open("394775318", in: app)
        XCTAssertTrue(play.waitForExistence(timeout: 5))
        XCTAssertFalse(stale.exists)
        app.pullToRefreshShow()
        XCTAssertTrue(stale.waitForExistence(timeout: 5))
        XCTAssertTrue(play.exists)
        app.terminate()
        app.launchEnvironment["BP_TEST_FEED"] = "normal"
        open("394775318", in: app)
        XCTAssertTrue(retry.waitForExistence(timeout: 5))
        retry.tap()
        XCTAssertTrue(stale.waitForNonExistence(timeout: 5))
        XCTAssertTrue(play.waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        let episode = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH 'episode.' AND label CONTAINS 'Crossing the bay'"
        )).firstMatch
        if !episode.isHittable { app.swipeUp() }
        XCTAssertTrue(episode.waitForExistence(timeout: 5))
        episode.tap()
        XCTAssertTrue(app.navigationBars["Episode"].waitForExistence(timeout: 5))
        play.tap()
        XCTAssertTrue(app.buttons["Open player"].waitForExistence(timeout: 5))
        app.buttons["Library"].firstMatch.tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'History'")).firstMatch.tap()
        XCTAssertTrue(app.navigationBars["History"].waitForExistence(timeout: 5))
        XCTAssertTrue(episode.waitForExistence(timeout: 5))
    }
}

@MainActor
extension XCUIApplication {
    func pullToRefreshShow() {
        let start = coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25))
        let end = coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85))
        start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.4)
    }
}
