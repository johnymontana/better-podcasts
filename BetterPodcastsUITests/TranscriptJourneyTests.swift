import XCTest

@MainActor
final class TranscriptReaderTests: XCTestCase {
    private func assertReader(_ app: XCUIApplication, playable: Bool = false) {
        XCTAssertTrue(app.navigationBars["Transcript"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Publisher transcript · English"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["fixtures.invalid"].exists)
        XCTAssertTrue(app.staticTexts["Text saved on this device"].exists)
        let passage = app.descendants(matching: .any).matching(NSPredicate(
            format: "label CONTAINS '0:04' AND label CONTAINS 'Low harbor tone'"
        )).firstMatch
        if !passage.exists { app.swipeUp() }
        XCTAssertTrue(passage.waitForExistence(timeout: 5))
        if playable { XCTAssertTrue(app.buttons["transcript.play.0"].waitForExistence(timeout: 5)) }
        else { XCTAssertNotEqual(passage.elementType, .button) }
    }

    func testSaveRelaunchReadAndRemoveWithoutAudio() {
        let app = openDiscover(feed: "transcripts")
        openSignalEpisode(app)
        tap(app.buttons["Save text for offline reading"], in: app)
        XCTAssertTrue(app.buttons["Read transcript"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Not downloaded"].exists)
        app.buttons["Offline"].firstMatch.tap()
        toggleOfflineMode(app, on: true)
        app.terminate()
        app.launchEnvironment["BP_TEST_FEED"] = "offline"
        app.launchEnvironment["BP_TEST_FORBID_STREAMING"] = "1"
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        app.launch()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 10))
        openSignalEpisode(app)
        tap(app.buttons["Read transcript"], in: app)
        assertReader(app)
        XCTAssertTrue(app.staticTexts["Reading only. Audio isn’t downloaded."].exists)
        capture("Offline text · Reduce Motion \(UIAccessibility.isReduceMotionEnabled)")
        app.buttons["Remove saved text"].tap()
        app.buttons["Remove text"].tap()
        XCTAssertTrue(app.staticTexts["Episode notes"].waitForExistence(timeout: 5))
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 10))
        openSignalEpisode(app)
        tap(app.buttons["Transcript"], in: app)
        XCTAssertTrue(app.staticTexts["Turn off Offline mode to save text."].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Episode notes"].exists)
        XCTAssertFalse(app.buttons["Remove saved text"].exists)
        capture("Notes after deletion")
    }

    func testPlayerOpensSameReaderAndFailedSaveCanRetry() {
        let app = openDiscover(feed: "transcripts", transcript: "fail-once")
        openSignalEpisode(app)
        tap(app.buttons["Save text for offline reading"], in: app)
        tap(app.buttons["Retry"], in: app)
        XCTAssertTrue(app.buttons["Read transcript"].waitForExistence(timeout: 5))
        app.swipeDown()
        tap(app.buttons["Download episode"], in: app)
        XCTAssertTrue(app.buttons["Remove download"].waitForExistence(timeout: 5))
        tap(app.buttons["Play Who Owns the Ocean?"], in: app)
        tap(app.buttons["Open player"], in: app)
        tap(app.buttons["Transcript"], in: app)
        assertReader(app, playable: true)
        XCTAssertFalse(app.staticTexts["Reading only. Audio isn’t downloaded."].exists)
        capture("Transcript from Now Playing")
    }
}

@MainActor
final class SpeechJourneyTests: XCTestCase {
    func testInstallTranscribeCancelAndResumeOffline() {
        let app = openDiscover(largeText: true, speech: "missing")
        tap(app.buttons["show.1050462261"], in: app)
        tap(app.buttons["Download episode"], in: app)
        XCTAssertTrue(app.buttons["Remove download"].waitForExistence(timeout: 5))
        app.buttons["Offline"].firstMatch.tap()
        tap(app.buttons["Install language"], in: app)
        let ready = app.staticTexts.matching(NSPredicate(format: "label ENDSWITH 'Ready offline'")).firstMatch
        XCTAssertTrue(ready.waitForExistence(timeout: 5))
        capture("Installed language")
        app.swipeDown()
        toggleOfflineMode(app, on: true)
        tap(app.buttons[ferry], in: app)
        tap(app.buttons["Transcript"], in: app)
        let start = app.buttons["Transcribe on this device"]
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        capture("Selected download")
        tap(start, in: app)
        let progress = app.progressIndicators["Transcription progress"]
        XCTAssertTrue(progress.waitForExistence(timeout: 5))
        XCTAssertTrue((progress.value as? String)?.contains("0:06") == true)
        capture("Progress · Reduce Motion \(UIAccessibility.isReduceMotionEnabled)")
        tap(app.buttons["Cancel transcription"], in: app)
        tap(app.buttons["Resume transcription"], in: app)
        let label = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Transcribed on this device'")).firstMatch
        XCTAssertTrue(label.waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["transcript.play.1"].waitForExistence(timeout: 5))
        capture("Local transcript")
        app.buttons["Search"].firstMatch.tap()
        let field = app.textFields["Shows, episodes, comments"]
        tap(field, in: app)
        field.typeText("second beacon\n")
        let hit = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'passage.'")).firstMatch
        XCTAssertTrue(hit.waitForExistence(timeout: 6))
        XCTAssertTrue(hit.label.contains("Transcribed on this device"))
    }
}

@MainActor
final class TranscriptSeekTests: XCTestCase {
    private func search(largeText: Bool = false) -> (XCUIApplication, XCUIElement) {
        let app = openDiscover(feed: "transcripts")
        openSignalEpisode(app)
        tap(app.buttons["Episode options"], in: app)
        tap(app.buttons["Play Last"], in: app)
        saveSignalAndRelaunchOffline(app, largeText: largeText)
        app.buttons["Search"].firstMatch.tap()
        let field = app.textFields["Shows, episodes, comments"]
        tap(field, in: app)
        field.typeText("high harbor tone\n")
        let hit = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'passage.'")).firstMatch
        XCTAssertTrue(hit.waitForExistence(timeout: 6))
        XCTAssertTrue(hit.label.contains("High harbor tone"))
        return (app, hit)
    }

    func testOfflineHighlightAndJumpFromSearchAndPlayer() {
        let (app, hit) = search(largeText: true)
        if !hit.isHittable { app.swipeUp() }
        capture("Search for high harbor tone")
        tap(hit, in: app)
        let high = app.buttons["transcript.play.1"]
        XCTAssertTrue(high.waitForExistence(timeout: 5))
        XCTAssertTrue(high.label.contains("Play from 0:13"))
        XCTAssertTrue(high.label.contains("High harbor tone"))
        capture("Highlighted cue · Reduce Motion \(UIAccessibility.isReduceMotionEnabled)")
        tap(high, in: app)
        tap(app.buttons["Mini player play or pause"], in: app)
        app.navigationBars.buttons.firstMatch.tap()
        tap(app.buttons["Open player"], in: app)
        let elapsed = app.staticTexts["Elapsed time"]
        XCTAssertTrue(elapsed.waitForExistence(timeout: 5))
        XCTAssertTrue(["0:13", "0:14", "0:15", "0:16", "0:17"].contains(elapsed.label), elapsed.label)
        tap(app.buttons["Transcript"], in: app)
        tap(app.buttons["transcript.play.0"], in: app)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(elapsed.waitForExistence(timeout: 5))
        XCTAssertTrue(["0:04", "0:05", "0:06", "0:07", "0:08"].contains(elapsed.label), elapsed.label)
    }

    func testDeleteDownloadBetweenSearchAndTapKeepsQueueAndText() {
        let (app, hit) = search()
        app.buttons["Offline"].firstMatch.tap()
        tap(app.buttons["Remove download"], in: app)
        app.buttons["Remove Download"].tap()
        XCTAssertTrue(app.staticTexts["No downloads"].waitForExistence(timeout: 6))
        app.buttons["Search"].firstMatch.tap()
        tap(hit, in: app)
        XCTAssertTrue(app.staticTexts["Reading only. Audio isn’t downloaded."].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["transcript.play.1"].exists)
        XCTAssertFalse(app.buttons["Open player"].exists)
        capture("Cached search result after audio removal")
        app.buttons["Library"].firstMatch.tap()
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Up Next'")).firstMatch, in: app)
        XCTAssertTrue(app.staticTexts["1 queued"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Play Who Owns the Ocean?"].exists)
    }
}

@MainActor
final class IndexPreparationTests: XCTestCase {
    func testStopDuringLocalPlaybackResumeAndFindSavedNotesOffline() {
        let app = openDiscover(largeText: true, feed: "normal")
        tap(app.buttons["show.1050462261"], in: app)
        tap(app.buttons["Episode options"].firstMatch, in: app)
        app.buttons["Save Episode"].tap()
        app.buttons["Episode options"].firstMatch.tap()
        app.buttons["Play Last"].tap()
        tap(app.buttons["Download episode"], in: app)
        XCTAssertTrue(app.buttons["Remove download"].waitForExistence(timeout: 8))
        app.buttons["Offline"].firstMatch.tap()
        toggleOfflineMode(app, on: true)
        tap(app.buttons["Play Morning ferry"], in: app)
        let toggle = app.buttons["Mini player play or pause"]
        // The episode row shows Cancel until the first local frame is confirmed.
        XCTAssertTrue(toggle.wait(for: \.label, toEqual: "Pause", timeout: 20))
        tap(app.buttons["Prepare notes now"], in: app)
        XCTAssertTrue(app.staticTexts["Paused during playback."].waitForExistence(timeout: 5))
        let progress = app.progressIndicators["Preparing notes"]
        XCTAssertEqual(progress.firstMatch.value as? String, "0 of 1 notes")
        capture("Notes paused for local audio")
        tap(app.buttons["Stop preparing notes"], in: app)
        XCTAssertTrue(app.staticTexts["Stopped. Resume when you’re ready."].waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.label, "Pause")
        toggle.tap()
        tap(app.buttons["Resume preparing notes"], in: app)
        XCTAssertTrue(app.staticTexts["Prepared notes · 1"].waitForExistence(timeout: 6))
        capture("Notes prepared separately from audio")
        app.terminate()
        app.launchEnvironment["BP_TEST_FEED"] = "offline"
        app.launchEnvironment["BP_TEST_FORBID_STREAMING"] = "1"
        app.launch()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 10))
        app.buttons["Offline"].firstMatch.tap()
        checkOfflineMode(app, on: true)
        XCTAssertTrue(app.staticTexts["Prepared notes · 1"].waitForExistence(timeout: 6))
        app.buttons["Search"].firstMatch.tap()
        let field = app.textFields["Shows, episodes, comments"]
        tapSwitch(app.switches["On this device"].firstMatch)
        field.tap()
        field.typeText("lighthouse\n")
        let hit = app.buttons[ferry].firstMatch
        XCTAssertTrue(hit.waitForExistence(timeout: 6))
        XCTAssertTrue(hit.label.contains("lighthouse"))
        XCTAssertTrue(hit.label.contains("Audio on this device"))
        if hit.frame.maxY > app.frame.height - 150 { app.swipeUp() }
        capture("Saved notes after offline launch")
    }
}
