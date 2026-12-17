import XCTest

@MainActor
final class EpisodeMentionJourneyTests: XCTestCase {
    private let firstTrip = "episode.81ce1c18b264a619b1ae098f859b12808799b250fabdc3759af3554907493fcc"

    func testOfflineSaveQueueAndRestore() {
        let app = openDiscover(discussion: "episodes", forbidRequests: true)
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'episode.'"))
        func queue(_ action: String) {
            tap(app.buttons["Episode options"], in: app)
            app.buttons[action].tap()
            app.navigationBars.buttons.firstMatch.tap()
        }
        func library(_ title: String) {
            tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch, in: app)
        }

        capture("Discover with episode mentions")
        tap(app.buttons["Episodes mentioned on HN"], in: app)
        XCTAssertTrue(app.staticTexts["Confirmed mentions"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.buttons.matching(identifier: atlasLights).count, 1)
        XCTAssertEqual(app.buttons.matching(identifier: portLights).count, 1)
        tap(app.buttons[atlasLights], in: app)
        XCTAssertTrue(app.staticTexts["Offline mode · Audio unavailable"].waitForExistence(timeout: 5))
        tap(app.buttons["Save Episode"], in: app)
        XCTAssertTrue(app.buttons["Remove from Saved"].waitForExistence(timeout: 5))
        tap(app.buttons["discussion.source.2"], in: app)
        XCTAssertTrue(app.staticTexts["Item 2"].waitForExistence(timeout: 5))
        XCTAssertEqual(rows.allElementsBoundByIndex.map(\.identifier), [atlasLights, firstTrip])
        tap(app.buttons["reply.3"], in: app)
        XCTAssertTrue(app.staticTexts["Item 3"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["parent.2"].exists)
        for _ in 0..<2 { app.navigationBars.buttons.firstMatch.tap() }
        queue("Play Last")

        XCTAssertTrue(app.staticTexts["Possible episodes"].waitForExistence(timeout: 5))
        let night = app.buttons[atlasNight]
        XCTAssertTrue(night.label.contains("The guest appeared twice."))
        XCTAssertTrue(night.label.contains("Listing only"))
        tap(night, in: app)
        let single = app.buttons["Read discussion"]
        XCTAssertTrue(single.waitForExistence(timeout: 5))
        XCTAssertTrue(single.label.contains("Possible match"))
        tap(single, in: app)
        XCTAssertTrue(app.staticTexts["Item 3"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        queue("Play Next")
        tap(app.buttons[firstTrip], in: app)
        queue("Play Last")
        XCTAssertFalse(app.buttons["Open player"].exists)

        app.terminate()
        app.launch()
        openOffline(app)
        checkOfflineMode(app, on: true)
        app.buttons["Library"].firstMatch.tap()
        library("Up Next")
        XCTAssertTrue(app.staticTexts["3 queued"].waitForExistence(timeout: 5))
        XCTAssertEqual(rows.allElementsBoundByIndex.map(\.identifier), [atlasNight, atlasLights, firstTrip])
        XCTAssertEqual(app.buttons.matching(identifier: "Download episode").count, 3)
        XCTAssertFalse(app.buttons["Remove download"].exists)
        capture("Up Next after offline relaunch")
        app.buttons["Play Night crossing"].tap()
        let alert = app.alerts["Not downloaded"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.buttons["Stay offline"].tap()
        XCTAssertEqual(rows.allElementsBoundByIndex.map(\.identifier), [atlasNight, atlasLights, firstTrip])
        app.navigationBars.buttons.firstMatch.tap()
        library("Saved episodes")
        XCTAssertTrue(app.buttons[atlasLights].waitForExistence(timeout: 5))
        XCTAssertEqual(rows.allElementsBoundByIndex.map(\.identifier), [atlasLights])
        app.navigationBars.buttons.firstMatch.tap()
        library("History")
        XCTAssertTrue(app.staticTexts["No listening history"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Open player"].exists)
    }

    private func retryNightCrossing(queued: Bool) -> XCUIApplication {
        let app = openDiscover(largeText: true, discussion: "episodes", forbidRequests: true)
        tap(app.buttons["Episodes mentioned on HN"], in: app)
        let night = app.buttons[atlasNight]
        XCTAssertTrue(app.staticTexts["Confirmed mentions"].waitForExistence(timeout: 8))
        if queued {
            tap(night, in: app)
            tap(app.buttons["Episode options"], in: app)
            app.buttons["Play Last"].tap()
        }
        app.terminate()
        app.launchEnvironment["BP_TEST_DISCUSSION"] = "withdrawal"
        app.launchEnvironment["BP_TEST_DISCUSSION_READ"] = "fail-once"
        app.launch()
        showDiscover(app)
        tap(app.buttons["Episodes mentioned on HN"], in: app)
        XCTAssertTrue(app.staticTexts["Showing the last reviewed results."].waitForExistence(timeout: 8))
        tap(night, in: app)
        XCTAssertTrue(app.staticTexts["Night crossing"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["Episode options"].label, "More actions for Night crossing")
        XCTAssertTrue(app.buttons["Save Episode"].exists)
        XCTAssertTrue(app.buttons["Read discussion"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Read discussion"].label.contains("Possible match"))
        capture("Night crossing before local retry")
        tap(app.buttons["Try again"], in: app)
        return app
    }

    func testOfflineRetryWithdrawsOpenEpisodeAndActions() {
        let app = retryNightCrossing(queued: false)
        XCTAssertTrue(app.staticTexts["Episode unavailable"].waitForExistence(timeout: 8))
        capture("Withdrawn listing at Accessibility Large")
        XCTAssertFalse(app.staticTexts["Night crossing"].exists)
        for action in ["Episode options", "Save Episode", "Play Night crossing", "Download episode",
                       "More like this", "Read discussion"] {
            XCTAssertFalse(app.buttons[action].exists, action)
        }
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons[portLights].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons[atlasNight].exists)
    }

    func testOfflineRetryKeepsQueuedEpisodeWithoutWithdrawnSource() {
        let app = retryNightCrossing(queued: true)
        let fallback = app.buttons["Read discussion"]
        let showOnly = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Show only'")).firstMatch
        XCTAssertTrue(showOnly.waitForExistence(timeout: 8))
        XCTAssertFalse(fallback.label.contains("Possible match"))
        XCTAssertTrue(app.staticTexts["Night crossing"].exists)
        XCTAssertTrue(app.buttons["Save Episode"].exists)
        capture("Queued listing after withdrawal")
        tap(app.buttons["Episode options"], in: app)
        XCTAssertTrue(app.buttons["Remove from Queue"].waitForExistence(timeout: 5))
    }

    func testOfflineRetryUpdatesFilteredShowDiscoverAndPicker() {
        let app = openDiscover(discussion: "episodes", forbidRequests: true)
        let trip = app.buttons[firstTrip]
        XCTAssertTrue(trip.waitForExistence(timeout: 8))
        app.terminate()
        app.launchEnvironment["BP_TEST_DISCUSSION"] = "withdrawal"
        app.launchEnvironment["BP_TEST_DISCUSSION_READ"] = "fail-once"
        app.launch()
        showDiscover(app)
        XCTAssertTrue(trip.waitForExistence(timeout: 8))
        XCTAssertTrue(trip.label.contains("First trip of the day"))
        tap(app.buttons["show.atlas"], in: app)
        let show = app.scrollViews["show.scroll"]
        func tapInShow(_ control: XCUIElement) {
            XCTAssertTrue(control.waitForExistence(timeout: 2))
            for _ in 0..<3 where !control.isHittable {
                let viewport = show.frame
                let distance = control.frame.midY - viewport.midY
                // Keep the short drag inside the show from dragContent's 80% starting point.
                let limit = viewport.height * 0.15
                dragContent(in: show, by: max(-limit, min(distance, limit)))
            }
            XCTAssertTrue(control.wait(for: \.isHittable, toEqual: true, timeout: 2))
            control.tap()
        }
        let field = show.textFields["Search episodes"]
        tapInShow(field)
        field.typeText("Night\n")
        XCTAssertTrue(show.buttons[atlasNight].waitForExistence(timeout: 5))
        tapInShow(show.buttons["Try again"])
        XCTAssertTrue(show.staticTexts["No matching episodes"].waitForExistence(timeout: 8))
        XCTAssertEqual(field.value as? String, "Night")
        XCTAssertFalse(show.buttons[atlasNight].exists)
        XCTAssertFalse(show.buttons["Play Night crossing"].exists)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(trip.waitForExistence(timeout: 5))
        XCTAssertTrue(trip.label.contains("Episode from 2025-01-02"))
        openNewPlaylistPicker(app, named: "Crossings")
        let search = app.textFields["Episode or show"]
        tap(search, in: app)
        search.typeText("Night\n")
        XCTAssertTrue(app.staticTexts["No matching episodes"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Night crossing"].exists)
        XCTAssertFalse(app.buttons["Add"].isEnabled)
    }

    func testOfflineRetryWithdrawalUpdatesSavedQueueAndOpenDetails() {
        let app = openDiscover(discussion: "episodes", forbidRequests: true)
        let trip = app.buttons[firstTrip]
        let updated = "Episode from 2025-01-02 at 13:00 UTC"
        let options = app.buttons["Episode options"]
        tap(app.buttons["Episodes mentioned on HN"], in: app)
        tap(trip, in: app)
        tap(app.buttons["Save Episode"], in: app)
        tap(options, in: app)
        app.buttons["Play Last"].tap()
        app.navigationBars.buttons.firstMatch.tap()

        app.terminate()
        app.launchEnvironment["BP_TEST_DISCUSSION"] = "withdrawal"
        app.launchEnvironment["BP_TEST_DISCUSSION_READ"] = "fail-once"
        app.launch()
        tap(app.buttons["Library"].firstMatch, in: app)
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Saved episodes'")).firstMatch, in: app)
        tap(trip, in: app)
        XCTAssertTrue(app.staticTexts["First trip of the day"].waitForExistence(timeout: 5))
        tap(app.buttons["Try again"], in: app)
        XCTAssertTrue(app.staticTexts[updated].waitForExistence(timeout: 8))
        XCTAssertEqual(options.label, "More actions for " + updated)
        XCTAssertTrue(app.buttons["Remove from Saved"].exists)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(trip.waitForExistence(timeout: 5))
        XCTAssertTrue(trip.label.contains(updated))
        app.navigationBars.buttons.firstMatch.tap()
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Up Next'")).firstMatch, in: app)
        XCTAssertTrue(trip.waitForExistence(timeout: 5))
        XCTAssertTrue(trip.label.contains(updated))
        XCTAssertTrue(app.buttons["Play " + updated].exists)
    }

    func testEmptyCollectionPreservesDiscoverFilters() {
        let app = openDiscover(discussion: "pair")
        selectEpisodeTopic("Business", in: app)
        tap(app.buttons["On this device"], in: app)
        tap(app.buttons["Episodes mentioned on HN"], in: app)
        XCTAssertTrue(app.staticTexts["No reviewed episode mentions yet"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Confirmed mentions"].exists)
        XCTAssertFalse(app.staticTexts["Possible episodes"].exists)
        tap(app.buttons["Back to shows"], in: app)
        XCTAssertTrue(app.buttons["Filter episodes, Business"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["On this device"].isSelected)
        XCTAssertTrue(app.staticTexts["No matching downloads"].exists)
    }

    func testRefreshThenRetryWithdrawalWithOpenSource() {
        let app = openDiscover(feed: "normal", discussion: "episodes")
        let lights = app.buttons[atlasLights]
        let collection = app.buttons["Episodes mentioned on HN"]
        let show = app.scrollViews["show.scroll"]
        let publishers = show.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Publisher ·'"))
        let publisher = publishers.firstMatch
        tap(collection, in: app)
        tap(lights, in: app)
        XCTAssertTrue(app.staticTexts["Lights at the harbor"].waitForExistence(timeout: 5))
        openOffline(app)
        toggleOfflineMode(app, on: false)
        app.buttons["Discover"].firstMatch.tap()
        tap(app.buttons["Atlas"], in: app)
        XCTAssertTrue(publisher.waitForExistence(timeout: 8))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Same publisher title"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(lights.waitForExistence(timeout: 5))
        XCTAssertTrue(lights.label.contains("Same publisher title"))
        XCTAssertTrue(app.buttons[atlasNight].label.contains("Evening ferry"))
        XCTAssertTrue(app.buttons[atlasNight].label.contains("Possible match"))

        // Keep the previous review visible until the listener retries inside item 2.
        app.terminate()
        app.launchEnvironment["BP_TEST_DISCUSSION"] = "withdrawal"
        app.launchEnvironment["BP_TEST_DISCUSSION_READ"] = "fail-once"
        app.launch()
        showDiscover(app)
        tap(collection, in: app)
        XCTAssertTrue(app.staticTexts["Couldn’t prepare the local discussion."].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Showing the last reviewed results."].exists)
        tap(lights, in: app)
        tap(app.buttons["discussion.source.2"], in: app)
        XCTAssertTrue(app.buttons["reply.3"].waitForExistence(timeout: 5))
        XCTAssertTrue(lights.exists)
        tap(app.buttons["Try again"], in: app)
        XCTAssertTrue(app.staticTexts["Deleted comment"].waitForExistence(timeout: 8))
        XCTAssertFalse(lights.exists)
        tap(app.buttons["reply.3"], in: app)
        XCTAssertTrue(app.staticTexts["Item 3"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons[atlasNight].exists)
        XCTAssertFalse(lights.exists)
        for _ in 0..<2 { app.navigationBars.buttons.firstMatch.tap() }
        let fallback = app.buttons["Read discussion"]
        XCTAssertTrue(fallback.waitForExistence(timeout: 5))
        XCTAssertTrue(fallback.label.contains("Show only"))
        XCTAssertFalse(app.buttons["discussion.source.3"].exists)
        tap(app.buttons["Atlas"], in: app)
        XCTAssertTrue(show.staticTexts["Atlas"].waitForExistence(timeout: 5))
        XCTAssertTrue(publisher.waitForExistence(timeout: 5))
        // The cached label can show the same minute as the new check.
        let previous = publisher.identifier
        app.pullToRefreshShow()
        let updated = publishers.matching(NSPredicate(format: "identifier != %@", previous)).firstMatch
        XCTAssertTrue(updated.waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(fallback.waitForExistence(timeout: 5))
        XCTAssertTrue(fallback.label.contains("Show only"))
        tap(fallback, in: app)
        XCTAssertTrue(app.staticTexts["Deleted comment"].waitForExistence(timeout: 5))
        XCTAssertFalse(lights.exists)
        for _ in 0..<2 { app.navigationBars.buttons.firstMatch.tap() }
        XCTAssertTrue(app.buttons[portLights].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Possible episodes"].exists)
        XCTAssertFalse(lights.exists)
    }

    func testLabelsAtAccessibilityLarge() {
        let app = openDiscover(largeText: true, discussion: "episodes", forbidRequests: true)
        tap(app.buttons["Episodes mentioned on HN"], in: app)
        // On wide iPad the same listings also appear in Discover beside this collection.
        let collection = app.scrollViews.containing(.staticText, identifier: "Confirmed mentions").firstMatch
        let lights = collection.buttons[atlasLights]
        XCTAssertTrue(lights.waitForExistence(timeout: 8))
        XCTAssertTrue(lights.label.contains("Listing only"))
        capture("Stacked episode actions")
        let possible = collection.buttons[atlasNight]
        for _ in 0..<8 where !possible.isHittable { collection.swipeUp() }
        XCTAssertTrue(possible.isHittable)
        XCTAssertTrue(possible.label.contains("Possible match"))
        XCTAssertFalse(app.buttons["More episodes"].exists)
        for _ in 0..<8 where !lights.isHittable { collection.swipeDown() }
        tap(lights, in: collection)
        let source = app.buttons["discussion.source.3"]
        XCTAssertTrue(source.waitForExistence(timeout: 5))
        XCTAssertTrue(source.label.contains("Possible match"))
        XCTAssertTrue(source.label.contains("Item 3"))
        XCTAssertTrue(source.label.contains("The guest appeared twice."))
        app.scrollViews["episode.scroll"].swipeUp()
        capture("Sources at Accessibility Large · Reduce Motion \(UIAccessibility.isReduceMotionEnabled)")
        tap(source, in: app.scrollViews["episode.scroll"])
        let reply = app.scrollViews.containing(.button, identifier: "parent.2").firstMatch
        XCTAssertTrue(reply.waitForExistence(timeout: 5))
        XCTAssertTrue(reply.buttons[atlasLights].label.contains("Possible match"))
        XCTAssertFalse(reply.buttons[atlasLights].label.contains("This episode"))
        capture("Reply at Accessibility Large")
    }
}
