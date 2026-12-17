import XCTest

@MainActor
final class AnswerSettingsTests: XCTestCase {
    private func toggle(_ app: XCUIApplication, on: Bool) {
        let control = app.switches["On-device answers"].firstMatch
        tapSwitch(control)
        XCTAssertEqual(control.value as? String, on ? "1" : "0")
    }

    private func showQuestion(_ app: XCUIApplication) {
        app.buttons["Search"].firstMatch.tap()
        tap(app.buttons["Why do people like Acquired?"], in: app)
        XCTAssertTrue(app.buttons["Read discussion"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Cancel answer"].exists)
    }

    func testRepeatSummaryAndClearDuringLocalPlayback() {
        let app = openDiscover(model: "extract")
        app.buttons["show.1050462261"].tap()
        tap(app.buttons["Download episode"].firstMatch, in: app)
        XCTAssertTrue(app.buttons["Remove download"].firstMatch.waitForExistence(timeout: 6))
        openOffline(app)
        toggleOfflineMode(app, on: true)
        tap(app.buttons["Play Morning ferry"], in: app)
        let mini = app.buttons["Open player"]
        XCTAssertTrue(mini.waitForExistence(timeout: 6))
        showQuestion(app)
        toggle(app, on: true)
        let selected = app.buttons["source.post.50877348"]
        for _ in 0..<2 {
            tap(app.buttons["Ask on this device"], in: app)
            XCTAssertTrue(app.staticTexts["Selected one local excerpt. Open it to check the context."].waitForExistence(timeout: 5))
            XCTAssertTrue(selected.label.contains("On-device selection"))
            XCTAssertTrue(app.buttons["Read discussion"].exists)
        }
        capture("Repeated selection and mini player")
        mini.tap()
        XCTAssertTrue(app.navigationBars["Now Playing"].waitForExistence(timeout: 6))
        XCTAssertEqual(app.buttons["Player play or pause"].label, "Pause")
        XCTAssertNotEqual(app.staticTexts["Elapsed time"].label, "0:00")
        capture("Playback after repeat · Reduce Motion \(UIAccessibility.isReduceMotionEnabled)")
        app.buttons["Close player"].tap()
        app.buttons["Discover"].firstMatch.tap()
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["Settings"].tap()
        tap(app.buttons["Clear summaries"], in: app)
        XCTAssertTrue(app.staticTexts["Summaries cleared."].waitForExistence(timeout: 5))
        capture("Cleared discussion summaries")
    }

    func testBothSwitchesCancelLateAnswerAndPersistOptOut() {
        let app = openDiscover(model: "delayed")
        app.buttons["Settings"].tap()
        toggle(app, on: true)
        XCTAssertTrue(app.staticTexts["Model ready. Answers run here only when you ask."].exists)
        capture("Answer preference")
        app.buttons["Done"].tap()
        showQuestion(app)
        XCTAssertEqual(app.switches["On-device answers"].firstMatch.value as? String, "1")
        let ask = app.buttons["Ask on this device"]
        tap(ask, in: app)
        XCTAssertTrue(app.buttons["Read discussion"].isHittable)
        tap(app.buttons["Cancel answer"], in: app)
        tap(ask, in: app)
        XCTAssertTrue(app.buttons["Cancel answer"].waitForExistence(timeout: 5))
        toggle(app, on: false)
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.buttons["Read discussion"].waitForExistence(timeout: 5))
        XCTAssertFalse(ask.exists)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS 'On-device selection'")).firstMatch.exists)
        app.buttons["Discover"].firstMatch.tap()
        app.buttons["Settings"].tap()
        XCTAssertEqual(app.switches["On-device answers"].firstMatch.value as? String, "0")
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["See all shows"].waitForExistence(timeout: 10))
        showQuestion(app)
        XCTAssertEqual(app.switches["On-device answers"].firstMatch.value as? String, "0")
        XCTAssertFalse(ask.exists)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS 'On-device selection'")).firstMatch.exists)
        tap(app.buttons["Read discussion"], in: app)
        XCTAssertTrue(app.buttons["reply.50877348"].waitForExistence(timeout: 5))
    }

    func testRefusalKeepsSearchSourcesAndPlaylistControls() {
        let app = openDiscover(model: "refused")
        showQuestion(app)
        toggle(app, on: true)
        tap(app.buttons["Ask on this device"], in: app)
        XCTAssertTrue(app.staticTexts["The model declined this question. Try another show or read the discussion."]
            .waitForExistence(timeout: 5))
        XCTAssertTrue(app.textFields["Shows, episodes, comments"].exists)
        tap(app.buttons["Read discussion"], in: app)
        XCTAssertTrue(app.buttons["reply.50877348"].waitForExistence(timeout: 5))
        app.buttons["Library"].firstMatch.tap()
        app.buttons["Playlists"].tap()
        XCTAssertTrue(app.buttons["New Playlist"].waitForExistence(timeout: 5))
    }

    func testDisabledIntelligenceAtLargeText() {
        let app = openDiscover(largeText: true, model: "disabled")
        app.buttons["Settings"].tap()
        tap(app.buttons["Clear summaries"], in: app)
        let cleared = app.staticTexts["Summaries cleared."]
        if !cleared.exists { app.swipeUp() }
        XCTAssertTrue(cleared.waitForExistence(timeout: 5))
        capture("Clear summaries at accessibility large")
        app.buttons["Done"].tap()
        app.buttons["Search"].firstMatch.tap()
        toggle(app, on: true)
        XCTAssertTrue(app.staticTexts["Turn on Apple Intelligence in Settings, then check again."].exists)
        capture("Search with unavailable model")
        tap(app.buttons["Why do people like Acquired?"], in: app)
        // The show’s initial link also says “Read discussion”. Wait for the local reply.
        XCTAssertTrue(app.buttons["source.post.50877348"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Ask on this device"].exists)
        capture("Discussion sources at accessibility large · Reduce Motion \(UIAccessibility.isReduceMotionEnabled)")
        tap(app.buttons["Read discussion"], in: app)
        XCTAssertTrue(app.navigationBars["Hacker News"].waitForExistence(timeout: 5))
    }
}

@MainActor
final class CitationJourneyTests: XCTestCase {
    func testReviewedReplyAndParentOffline() {
        let app = openDiscover(model: "extract")
        openOffline(app)
        toggleOfflineMode(app, on: true)
        app.buttons["Search"].firstMatch.tap()
        tap(app.buttons["Why do people like Acquired?"], in: app)
        let reply = app.buttons["source.post.50877348"]
        XCTAssertTrue(reply.waitForExistence(timeout: 6))
        XCTAssertTrue(reply.label.contains("A reply mentions the ferry episode."))
        XCTAssertFalse(app.buttons["Ask on this device"].exists)
        tapSwitch(app.switches["On-device answers"].firstMatch)
        tap(app.buttons["Ask on this device"], in: app)
        XCTAssertTrue(reply.label.contains("On-device selection"))
        XCTAssertTrue(app.buttons["Read discussion"].exists)
        if !reply.isHittable { app.swipeUp() }
        capture("Question and reviewed sources")
        tap(reply, in: app)
        XCTAssertTrue(app.navigationBars["Hacker News"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["A reply mentions the ferry episode."].waitForExistence(timeout: 5))
        tap(app.buttons["parent.50876509"], in: app)
        XCTAssertTrue(app.staticTexts["A listener suggests a pair of shows."].waitForExistence(timeout: 5))
    }

    private func search(_ phrase: String, download: Bool) -> XCUIApplication {
        let app = openDiscover(feed: "transcripts", model: "extract")
        openSignalEpisode(app)
        app.launchEnvironment["BP_TEST_FORBID_REQUESTS"] = "1"
        saveSignalAndRelaunchOffline(app, download: download, largeText: !download)
        app.buttons["Search"].firstMatch.tap()
        tapSwitch(app.switches["On-device answers"].firstMatch)
        let field = app.textFields["Shows, episodes, comments"]
        tap(field, in: app)
        field.typeText("Where do they discuss \(phrase)?\n")
        tap(app.buttons["Ask on this device"], in: app)
        return app
    }

    func testTranscriptWithVerifiedAudioThenTextOnly() {
        let app = search("high harbor tone", download: true)
        let hit = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'source.transcript.'")).firstMatch
        XCTAssertTrue(hit.waitForExistence(timeout: 6))
        XCTAssertTrue(hit.label.contains("On-device selection"))
        XCTAssertTrue(hit.label.contains("0:13"))
        XCTAssertTrue(hit.label.contains("High harbor tone"))
        capture("Timed source")
        tap(hit, in: app)
        let play = app.buttons["transcript.play.1"]
        XCTAssertTrue(play.waitForExistence(timeout: 5))
        XCTAssertTrue(play.label.contains("Play from 13 seconds"))
        XCTAssertFalse(app.buttons["Open player"].exists)
        app.navigationBars.buttons.firstMatch.tap()
        openOffline(app)
        tap(app.buttons["Remove download"], in: app)
        app.buttons["Remove Download"].tap()
        XCTAssertTrue(app.staticTexts["No downloads"].waitForExistence(timeout: 6))
        app.buttons["Search"].firstMatch.tap()
        tap(hit, in: app)
        XCTAssertTrue(app.staticTexts["Reading only. Audio isn’t downloaded."].waitForExistence(timeout: 5))
        XCTAssertFalse(play.exists)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'High harbor tone'")).firstMatch.exists)
        capture("Text without audio")
        tap(app.buttons["Remove saved text"].firstMatch, in: app)
        tap(app.buttons["Remove text"], in: app)
        XCTAssertTrue(app.staticTexts["Source changed"].waitForExistence(timeout: 6))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.textFields["Shows, episodes, comments"].waitForExistence(timeout: 6))
        XCTAssertFalse(hit.exists)
        XCTAssertFalse(app.buttons["Ask on this device"].exists)
    }

    func testNotesWithoutAudioAtLargeText() {
        let app = search("navigation tones", download: false)
        let notes = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'source.notes.'")).firstMatch
        tap(notes, in: app)
        XCTAssertTrue(app.navigationBars["Episode notes"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["Two navigation tones mark the harbor entrance."].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Open player"].exists)
        capture("Episode notes · Reduce Motion \(UIAccessibility.isReduceMotionEnabled)")
    }
}

@MainActor
final class AnswerFallbackTests: XCTestCase {
    func testReviewedAcquiredQuestionOnline() { checkAcquiredQuestion(offline: false) }

    func testReviewedAcquiredQuestionStrictOffline() { checkAcquiredQuestion(offline: true) }

    private func checkAcquiredQuestion(offline: Bool) {
        let app = openBaselineCatalog(largeText: false, discussion: "reviewed", model: "missing")
        if offline {
            openOffline(app)
            toggleOfflineMode(app, on: true)
            app.terminate()
            app.launchEnvironment["BP_TEST_FORBID_REQUESTS"] = "1"
            app.launch()
            XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 10))
        }
        let question = "Why do people like Acquired?"
        let evidence = app.buttons.matching(NSPredicate(format: "identifier == 'Read discussion' AND label CONTAINS 'no comment text to quote'")).firstMatch
        func inspectThread(_ status: String) {
            XCTAssertTrue(evidence.waitForExistence(timeout: 10))
            XCTAssertTrue(evidence.label.contains("recommendation links and contributor counts"))
            XCTAssertTrue(app.staticTexts[status].exists)
            XCTAssertFalse(app.buttons["Ask on this device"].exists)
            XCTAssertFalse(app.buttons["Cancel answer"].exists)
            XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'shorter phrase'")).firstMatch.exists)
            capture("Question · \(status) · offline \(offline)")
            tap(evidence, in: app)
            XCTAssertTrue(app.buttons["reply.50877348"].waitForExistence(timeout: 5))
            XCTAssertTrue(app.buttons["mention.1050462261"].label.contains("Positive mention"))
            let link = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Open item on Hacker News'")).firstMatch
            XCTAssertEqual(link.exists, !offline)
            capture("Local discussion · offline \(offline) · Reduce Motion \(UIAccessibility.isReduceMotionEnabled)")
            app.navigationBars.buttons.firstMatch.tap()
        }
        app.buttons["Search"].firstMatch.tap()
        tap(app.buttons[question], in: app)
        inspectThread("Turn on to check this device. You can always search and read sources.")
        tapSwitch(app.switches["On-device answers"].firstMatch)
        inspectThread("The local model isn’t ready. Check Apple Intelligence in Settings and try again later.")
        app.terminate()
        app.launchEnvironment["BP_TEST_MODEL"] = "extract"
        app.launch()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 10))
        app.buttons["Search"].firstMatch.tap()
        tap(app.buttons[question], in: app)
        inspectThread("Model ready. Answers run here only when you ask.")
        let notes = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH 'episode.' AND label CONTAINS 'Local listing for Acquired'"
        )).firstMatch
        for _ in 0..<3 where !notes.exists { app.swipeUp() }
        XCTAssertTrue(notes.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'source.notes.'")).firstMatch.exists)
        app.buttons["On this device"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["No matches"].waitForExistence(timeout: 5))
        XCTAssertFalse(evidence.exists)
        XCTAssertFalse(app.buttons["Ask on this device"].exists)
        tap(app.buttons["Clear filters"], in: app)
        XCTAssertEqual(app.textFields["Shows, episodes, comments"].value as? String, question)
        XCTAssertTrue(evidence.waitForExistence(timeout: 8))
    }

    func testMatchingSavedTranscriptIsSearchableButCannotAnswerWhyPeopleLikeAcquired() {
        let app = openDiscover(feed: "transcripts", discussion: "reviewed", model: "extract", transcript: "acquired")
        openSignalEpisode(app)
        app.launchEnvironment["BP_TEST_FORBID_REQUESTS"] = "1"
        saveSignalAndRelaunchOffline(app, download: false, largeText: false)
        app.buttons["Search"].firstMatch.tap()
        tapSwitch(app.switches["On-device answers"].firstMatch)
        tap(app.buttons["Why do people like Acquired?"], in: app)
        let thread = app.buttons.matching(NSPredicate(format: "label CONTAINS 'no comment text to quote'")).firstMatch
        XCTAssertTrue(thread.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Ask on this device"].exists)
        let passage = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH 'passage.' AND label CONTAINS 'Acquired is on the ferry playlist'"
        )).firstMatch
        for _ in 0..<3 where !passage.exists { app.swipeUp() }
        XCTAssertTrue(passage.waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'source.transcript.'")).firstMatch.exists)
        capture("Discussion fallback with matching transcript")
    }

    func testStrictFlightWithAnswersOffAndMissingAssets() {
        let app = localQueue(downloadAll: true)
        app.terminate()
        app.launchEnvironment["BP_TEST_FEED"] = "normal"
        app.launchEnvironment["BP_TEST_FORBID_REQUESTS"] = "1"
        app.launchEnvironment["BP_TEST_MODEL"] = "missing"
        app.launch()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 15))
        app.buttons["Settings"].tap()
        checkOfflineMode(app, on: true)
        let preference = app.switches["On-device answers"].firstMatch
        XCTAssertEqual(preference.value as? String, "0")
        app.buttons["Done"].tap()

        app.buttons["Search"].firstMatch.tap()
        tap(app.buttons["Why do people like Acquired?"], in: app)
        let source = app.buttons["Read discussion"]
        XCTAssertTrue(source.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["Ask on this device"].exists)
        tapSwitch(preference)
        XCTAssertTrue(app.staticTexts["The local model isn’t ready. Check Apple Intelligence in Settings and try again later."]
            .waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Ask on this device"].exists)
        tap(source, in: app)
        XCTAssertTrue(app.buttons["reply.50877348"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        app.swipeDown()
        tap(app.buttons["Clear search"], in: app)
        tap(app.buttons["Build a 90-minute mix"], in: app)
        tap(app.buttons["Preview mix"], in: app)
        checkMixDuration(app, minutes: 90)
        app.navigationBars.buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars["Build a mix"].waitForNonExistence(timeout: 5))

        openOffline(app)
        checkOfflineMode(app, on: true)
        app.buttons["Library"].firstMatch.tap()
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Up Next'")).firstMatch, in: app)
        let rows = (1...3).map { app.buttons["Play Local episode \($0)"] }
        for row in rows { XCTAssertTrue(row.waitForExistence(timeout: 8)) }
        XCTAssertLessThan(rows[0].frame.minY, rows[1].frame.minY)
        XCTAssertLessThan(rows[1].frame.minY, rows[2].frame.minY)
        XCTAssertFalse(app.buttons["Open player"].exists)
        rows[0].tap()
        XCTAssertTrue(app.buttons["Open player"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.buttons["Mini player play or pause"].label, "Pause")
    }
}
