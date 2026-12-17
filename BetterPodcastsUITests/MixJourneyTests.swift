import XCTest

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
        openOffline(app)
        checkOfflineMode(app, on: true)
        XCTAssertTrue(app.staticTexts["No downloads"].exists)
    }

    func testNoDownloadsOffersOfflineAndKeepsPreferencesOnReturn() {
        let app = openDiscover(largeText: UIDevice.current.userInterfaceIdiom == .phone)
        tap(app.buttons["show.1050462261"], in: app)
        tap(app.buttons["Episode options"].firstMatch, in: app)
        app.buttons["Play Last"].tap()
        openOffline(app)
        toggleOfflineMode(app, on: true)
        app.buttons["Library"].firstMatch.tap()
        tap(app.buttons["Build a mix"], in: app)
        tap(app.buttons.matching(NSPredicate(format: "label CONTAINS '90 minutes'")).firstMatch, in: app)
        app.buttons["45 minutes"].tap()
        changeSwitch("Unfinished only", in: app, on: false)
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
        XCTAssertEqual(app.switches["Unfinished only"].firstMatch.value as? String, "0")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS '45 minutes'")).firstMatch.exists)
        app.navigationBars.buttons["Cancel"].tap()
        XCTAssertFalse(app.buttons["Open player"].exists)
        openOffline(app)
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
        changeSwitch("Unfinished only", in: app, on: false)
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

    private func checkOriginalQueue(in app: XCUIApplication) -> [XCUIElement] {
        let rows = (1...3).map { app.buttons["Play Local episode \($0)"] }
        for row in rows { XCTAssertTrue(row.waitForExistence(timeout: 8)) }
        XCTAssertLessThan(rows[0].frame.minY, rows[1].frame.minY)
        XCTAssertLessThan(rows[1].frame.minY, rows[2].frame.minY)
        return rows
    }

    func testEditedMixKeepsQueueOnlyDownloadsOffline() {
        let app = queueLocalEpisodes(3)
        openOffline(app)
        tap(app.buttons["Make available offline"], in: app)
        app.buttons["Prepare now"].tap()
        waitForOfflineProgress(app, ready: 3, total: 3)
        toggleOfflineMode(app, on: true)
        app.buttons["Library"].firstMatch.tap()
        tap(app.buttons["Build a mix"], in: app)
        checkMixDuration(app, minutes: 90)
        app.staticTexts["Your mix"].swipeUp()
        let exclude = app.buttons["Exclude Local episode 1 from this mix"]
        tap(exclude, in: app)
        let undo = app.buttons["Undo exclusion of Local episode 1"]
        XCTAssertTrue(undo.waitForExistence(timeout: 8))
        tap(app.buttons["Replace Up Next"], in: app)
        app.alerts["Replace Up Next?"].buttons["Replace Up Next"].tap()
        let blocked = app.alerts["Up Next unchanged"]
        XCTAssertTrue(blocked.waitForExistence(timeout: 6))
        XCTAssertTrue(blocked.staticTexts.matching(NSPredicate(
            format: "label CONTAINS 'Local episode 1' AND label CONTAINS 'playlist' AND label CONTAINS 'Offline'"
        )).firstMatch.exists)
        capture("Queue-only download protected")
        blocked.buttons["OK"].tap()
        // At accessibility sizes the inline actions are below the preview.
        if !undo.isHittable { app.buttons["Replace Up Next"].swipeDown() }
        tap(undo, in: app)
        // The restored row can be offscreen in the lazy list. Check all three clips by duration.
        checkMixDuration(app, minutes: 90)
        XCTAssertEqual(app.progressIndicators["Listening time"].firstMatch.value as? String, "1 minute, 30 seconds of 90 minutes")
        XCTAssertFalse(undo.exists)
        app.navigationBars.buttons["Cancel"].tap()
        app.terminate()
        app.launchEnvironment["BP_TEST_FORBID_REQUESTS"] = "1"
        app.launch()
        XCTAssertTrue(app.buttons["Library"].firstMatch.waitForExistence(timeout: 10))
        app.buttons["Library"].firstMatch.tap()
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Up Next'")).firstMatch, in: app)
        let rows = checkOriginalQueue(in: app)
        tap(rows[0], in: app)
        XCTAssertTrue(app.buttons["Mini player play or pause"].wait(for: \.label, toEqual: "Pause", timeout: 8))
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
        XCTAssertEqual(app.progressIndicators["Listening time"].firstMatch.value as? String, "1 minute of 90 minutes")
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
        _ = checkOriginalQueue(in: app)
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
    func testNestedPreviewKeepsOriginalMixAfterOfflineRecovery() {
        let app = start()
        app.buttons["show.1050462261"].tap()
        tapShowControl(app.scrollViews["show.scroll"].buttons["Episode options"].firstMatch, in: app)
        app.buttons["Play Last"].tap()
        let build = app.buttons["Build a mix"]
        selectTab("Library", in: app, expecting: build)
        build.tap()
        let mix = app.navigationBars["Build a mix"]
        XCTAssertTrue(mix.waitForExistence(timeout: 5))
        app.buttons.matching(NSPredicate(format: "label CONTAINS '90 minutes'")).firstMatch.tap()
        app.buttons["60 minutes"].tap()
        changeSwitch("Unfinished only", in: app, on: false)
        tap(app.buttons["Open Offline"], in: app)
        let offline = app.scrollViews["offline.scroll"]
        tap(offline.buttons["Morning ferry, Acquired"], in: offline)
        tap(app.buttons["More like this"], in: app)
        let related = app.textFields["Filter similar episodes"]
        XCTAssertTrue(related.waitForExistence(timeout: 5))
        related.tap()
        related.typeText("45 minutes\n")
        tap(app.buttons["Search whole library"], in: app)
        let field = app.textFields["Shows, episodes, comments"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(" on ferry\n")
        let preview = app.buttons["Preview mix"]
        tap(preview, in: app)
        XCTAssertTrue(mix.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["ferry"].exists)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS '45 minutes'")).firstMatch.exists)
        capture("Search from Offline · second mix")
        mix.buttons["Cancel"].tap()
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "45 minutes on ferry")
        app.navigationBars.buttons["BackButton"].tap()
        app.navigationBars["More like this"].buttons["BackButton"].tap()
        app.navigationBars["Episode"].buttons["BackButton"].tap()
        XCTAssertTrue(offline.waitForExistence(timeout: 5))
        app.navigationBars.buttons["BackButton"].tap()
        XCTAssertTrue(mix.waitForExistence(timeout: 5))
        XCTAssertEqual(app.switches["Unfinished only"].firstMatch.value as? String, "0")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS '60 minutes'")).firstMatch.exists)
        capture("Back from Offline · original mix")
        mix.buttons["Cancel"].tap()
        XCTAssertTrue(build.wait(for: \.isHittable, toEqual: true, timeout: 5))
    }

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
