import XCTest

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
            XCTAssertTrue(match.label.contains("Episode from Acquired"))
            XCTAssertTrue(match.label.contains("Nvidia and the rise of parallel computing, part"))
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

        for size in ["L", "XXXL"] {
            app.terminate()
            app.launchArguments = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibility" + size]
            app.launch()
            XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 10))
            search()
            XCTAssertGreaterThan(first.frame.height, height)
            XCTAssertTrue(first.label.contains("data centers, in part"))
            capture("Nvidia field at accessibility " + size)
            app.swipeUp()
            capture("Nvidia at accessibility \(size) · Reduce Motion \(UIAccessibility.isReduceMotionEnabled)")
        }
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
        let clear = app.buttons["search.miss.clear"]
        XCTAssertTrue(clear.waitForExistence(timeout: 5))
        capture("Completed keyword miss")
        tap(clear, in: app)
        XCTAssertTrue(app.staticTexts["Try a search"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["No matches"].exists)
    }

    func testEditingListeningRequestReplacesVisibleDraft() {
        let app = openDiscover()
        let field = app.textFields["Shows, episodes, comments"]
        selectTab("Search", in: app, expecting: field)
        field.tap()
        field.typeText("45 minutes")
        let phrase = app.textFields["Episode keyword or phrase"]
        XCTAssertTrue(phrase.waitForExistence(timeout: 5))
        field.typeText(" on ferry\n")
        XCTAssertTrue(phrase.waitForExistence(timeout: 5))
        XCTAssertEqual(phrase.value as? String, "ferry")
        XCTAssertTrue(app.buttons["Preview mix"].exists)
        XCTAssertFalse(app.buttons["Replace Up Next"].exists)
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

    func testDiscoverRemovesLastDownloadWithLocalFilterActive() {
        let app = openDiscover()
        let discover = app.scrollViews["discover.scroll"]
        tap(discover.buttons["Download episode"], in: discover)
        XCTAssertTrue(discover.buttons["Remove download"].waitForExistence(timeout: 6))
        openOffline(app)
        toggleOfflineMode(app, on: true)

        app.terminate()
        app.launchEnvironment["BP_TEST_FORBID_REQUESTS"] = "1"
        app.launchEnvironment["BP_TEST_REQUEST_COUNTS"] = "1"
        app.launch()
        showDiscover(app)
        selectEpisodeTopic("Business", in: app)
        let local = discover.buttons["On this device"]
        let episode = discover.buttons[ferry]
        tap(local, in: discover)
        XCTAssertTrue(local.isSelected)
        XCTAssertTrue(episode.wait(for: \.isHittable, toEqual: true, timeout: 8))
        XCTAssertTrue(episode.label.contains("Downloaded"))
        capture("Verified download in Discover")

        tap(discover.buttons["Remove download"], in: discover)
        app.buttons["Remove Download"].tap()
        XCTAssertTrue(discover.staticTexts["No matching downloads"].waitForExistence(timeout: 8))
        XCTAssertFalse(episode.exists)
        XCTAssertTrue(local.isSelected)
        XCTAssertTrue(discover.buttons["Filter episodes, Business"].exists)
        capture("Last download removed in Discover")

        tap(discover.buttons["All results"], in: discover)
        XCTAssertTrue(episode.waitForExistence(timeout: 8))
        XCTAssertFalse(episode.label.contains("Downloaded"))
        XCTAssertTrue(discover.buttons["Download episode"].exists)
        capture("Cached listing in Discover")
        openOffline(app)
        checkOfflineMode(app, on: true)
        selectTab("Search", in: app)
        tap(app.buttons["Filters"], in: app)
        XCTAssertTrue(app.staticTexts["Fixture requests 0, blocked 0"].waitForExistence(timeout: 5))
    }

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
            openOffline(app)
            toggleOfflineMode(app, on: true)
        }
        app.terminate()
        app.launchEnvironment["BP_TEST_FEED"] = strict ? "normal" : "offline"
        app.launchEnvironment["BP_TEST_REQUEST_COUNTS"] = "1"
        app.launch()
        showDiscover(app)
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
        openOffline(app)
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
            openOffline(app)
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
final class SimilarityJourneyTests: XCTestCase {
    func testUnrelatedTranscriptRequiresExplicitWholeLibrarySearch() {
        let app = openDiscover(feed: "transcripts")
        openSignalEpisode(app)
        saveSignalAndRelaunchOffline(app, largeText: UIDevice.current.userInterfaceIdiom == .pad)
        showDiscover(app)
        tap(app.buttons[ferry], in: app.scrollViews["discover.scroll"])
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
        XCTAssertTrue(high.label.contains("Play from 13 seconds"))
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
        openOffline(app)
        toggleOfflineMode(app, on: true)
        app.terminate()
        app.launchEnvironment["BP_TEST_FEED"] = "offline"
        app.launchEnvironment["BP_TEST_FORBID_STREAMING"] = "1"
        app.launchEnvironment["BP_TEST_REQUEST_COUNTS"] = "1"
        app.launch()
        showDiscover(app)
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
        openOffline(app)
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
