import XCTest

@MainActor
final class ThreadNavigationTests: XCTestCase {
    func testOfflineNestedRepliesAtLargeText() {
        let app = openDiscover(largeText: true)
        app.buttons["See all shows"].tap()
        tap(app.buttons["show.1050462261"], in: app)
        tap(app.buttons["Read discussion"], in: app)
        XCTAssertTrue(app.navigationBars["Hacker News"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["A listener suggests a pair of shows."].waitForExistence(timeout: 5))
        capture("Thread at accessibility large")
        tap(app.buttons["parent.50876124"], in: app)
        XCTAssertTrue(app.staticTexts["Original post"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Text unavailable offline."].exists)
        app.navigationBars.buttons.firstMatch.tap()
        tap(app.buttons["reply.50877348"], in: app)
        let deleted = app.buttons["reply.13"]
        XCTAssertTrue(deleted.waitForExistence(timeout: 5))
        XCTAssertTrue(deleted.label.contains("Deleted"))
        tap(deleted, in: app)
        XCTAssertTrue(app.staticTexts["Deleted comment"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["This comment was removed."].exists)
        capture("Removed parent with available replies")
        tap(app.buttons["reply.14"], in: app)
        XCTAssertTrue(app.staticTexts["Text unavailable offline."].waitForExistence(timeout: 5))
        for _ in 0..<4 { app.navigationBars.buttons.firstMatch.tap() }
        XCTAssertTrue(app.navigationBars["Show"].waitForExistence(timeout: 5))
    }

    func testVerifiedEpisodeAndShowOnlyContext() {
        let app = openDiscover()
        tap(app.buttons["show.1050462261"], in: app)
        XCTAssertTrue(app.buttons["Read discussion"].waitForExistence(timeout: 5))
        capture("Show source")
        tap(app.buttons["Read discussion"], in: app)
        XCTAssertTrue(app.buttons["reply.50877348"].waitForExistence(timeout: 5))
        capture("Hacker News")
        tap(app.buttons["mention.394775318"], in: app)
        XCTAssertTrue(app.staticTexts["99% Invisible"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        tap(app.buttons["reply.50877348"], in: app)
        tap(app.buttons[ferry], in: app)
        XCTAssertTrue(app.navigationBars["Episode"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Read discussion"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Read discussion"].label.contains("This episode"))
        capture("Verified episode")
        tap(app.buttons["Read discussion"], in: app)
        XCTAssertTrue(app.buttons["reply.13"].waitForExistence(timeout: 5))
        app.terminate()
        let online = openDiscover(feed: "normal")
        tap(online.buttons["show.394775318"], in: online)
        tap(online.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'episode.'")).firstMatch, in: online)
        XCTAssertTrue(online.buttons["Read discussion"].waitForExistence(timeout: 5))
        XCTAssertTrue(online.buttons["Read discussion"].label.contains("Show only"))
    }
}

@MainActor
final class SupporterNavigationTests: XCTestCase {
    func testOfflineEvidenceAndRetractionAfterRelaunch() {
        let app = openDiscover(discussion: "pair")
        let acquired = app.buttons["show.1050462261"]
        let partner = app.buttons["recommended.173001861"]
        let evidence = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'See who recommended both'")).firstMatch
        tap(acquired, in: app)
        XCTAssertTrue(partner.waitForExistence(timeout: 5))
        XCTAssertTrue(partner.label.contains("2 people recommended both"))
        XCTAssertTrue(partner.label.contains("Hardcore History"))
        tap(partner, in: app)
        XCTAssertTrue(app.staticTexts["Dan Carlin’s Hardcore History"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        tap(evidence, in: app)
        let seed = app.buttons["evidence.11"]
        let candidate = app.buttons["evidence.12"]
        let both = app.buttons["evidence.50876509"]
        XCTAssertTrue(candidate.waitForExistence(timeout: 5))
        XCTAssertTrue(seed.label.contains("Acquired"))
        XCTAssertTrue(candidate.label.contains("Hardcore History"))
        XCTAssertTrue(both.label.contains("Both shows"))
        app.swipeUp()
        capture("Sources grouped by contributor")
        for (source, text) in [(seed, "A listener recommends Acquired."),
                               (candidate, "The same listener recommends Hardcore History.")] {
            tap(source, in: app)
            XCTAssertTrue(app.staticTexts[text].waitForExistence(timeout: 5))
            app.navigationBars.buttons.firstMatch.tap()
        }
        app.terminate()
        app.launchEnvironment["BP_TEST_DISCUSSION"] = "retracted"
        app.launch()
        XCTAssertTrue(acquired.waitForExistence(timeout: 10))
        tap(acquired, in: app)
        XCTAssertTrue(partner.waitForExistence(timeout: 5))
        XCTAssertTrue(partner.label.contains("1 person recommended both"))
        tap(evidence, in: app)
        XCTAssertTrue(both.waitForExistence(timeout: 5))
        XCTAssertFalse(seed.exists)
        XCTAssertFalse(candidate.exists)
        tap(both, in: app)
        XCTAssertTrue(app.staticTexts["A listener recommends both shows."].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["mention.1050462261"].label.contains("Positive mention"))
        XCTAssertTrue(app.buttons["mention.173001861"].label.contains("Positive mention"))
        capture("One source for both shows")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(partner.waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(acquired.waitForExistence(timeout: 5))
    }

    func testNeutralMentionIsNotARecommendation() {
        let app = openDiscover()
        tap(app.buttons["show.1050462261"], in: app)
        XCTAssertTrue(app.staticTexts["No shared recommendations in this discussion yet."].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["recommended.394775318"].exists)
    }

    func testSingleContributorAtLargerText() {
        let app = openDiscover(largeText: true, discussion: "retracted")
        tap(app.buttons["show.1050462261"], in: app)
        let partner = app.buttons["recommended.173001861"]
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'See who recommended both'")).firstMatch, in: app)
        XCTAssertTrue(partner.label.contains("1 person recommended both"))
        app.swipeUp()
        capture("Single contributor at accessibility large")
        tap(app.buttons["evidence.50876509"], in: app)
        XCTAssertTrue(app.staticTexts["A listener recommends both shows."].waitForExistence(timeout: 5))
    }
}

@MainActor
final class GuestJourneyTests: XCTestCase {
    func testOfflineEvidenceInLibraryAndSearchThenUnfollow() {
        let app = openDiscover(feed: "guests")
        for (id, title) in [("1050462261", "Morning ferry"), ("394775318", "Crossing the bay")] {
            app.buttons["show." + id].tap()
            app.buttons["Follow"].tap()
            XCTAssertTrue(app.buttons["Play " + title].waitForExistence(timeout: 5))
            app.navigationBars.buttons.firstMatch.tap()
        }
        app.buttons["Offline"].firstMatch.tap()
        toggleOfflineMode(app, on: true)
        app.terminate()
        app.launchEnvironment["BP_TEST_FEED"] = "offline"
        app.launch()
        app.buttons["Library"].firstMatch.tap()
        capture("Library with Guests")
        tap(app.buttons["Guests"], in: app)
        XCTAssertTrue(app.staticTexts["Verified guest credits in 2 of 2 cached episodes."].waitForExistence(timeout: 5))
        let guest = app.buttons["guest.Ari West"]
        XCTAssertTrue(guest.label.contains("2 followed shows"))
        guest.tap()
        let crossing = "episode.84756046875613499f36ddb24cbf69c011ce5fa632408f57a9271367922179ba"
        for (index, title) in ["Morning ferry", "Crossing the bay"].enumerated() {
            XCTAssertTrue(app.buttons["credit.1050462261"].waitForExistence(timeout: 5))
            XCTAssertTrue(app.buttons["credit.394775318"].exists)
            XCTAssertEqual(app.staticTexts.matching(identifier: "Guest · Ari West").count, 2)
            capture(index == 0 ? "Library evidence" : "Search evidence")
            tap(app.buttons[index == 0 ? ferry : crossing], in: app)
            XCTAssertTrue(app.navigationBars["Episode"].waitForExistence(timeout: 5))
            XCTAssertTrue(app.staticTexts[title].exists)
            app.navigationBars.buttons.firstMatch.tap()
            if index == 0 {
                app.navigationBars.buttons.firstMatch.tap()
                app.buttons["Search"].firstMatch.tap()
                XCTAssertTrue(guest.waitForExistence(timeout: 5))
                XCTAssertTrue(guest.label.contains("Guest spotlight"))
                capture("Guest spotlight")
                app.buttons["On this device"].firstMatch.tap()
                XCTAssertTrue(app.staticTexts["No matches"].waitForExistence(timeout: 5))
                XCTAssertFalse(guest.exists)
                app.buttons["All results"].firstMatch.tap()
                XCTAssertTrue(guest.waitForExistence(timeout: 5))
                let field = app.textFields["Shows, episodes, comments"]
                field.tap()
                field.typeText("Ari West\n")
                tap(guest, in: app)
            }
        }
        app.buttons["credit.394775318"].tap()
        app.buttons["Following"].tap()
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["No shared guests"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertFalse(guest.exists)
        app.buttons["Library"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Verified guest credits in 1 of 1 cached episode."].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["No shared guests"].exists)
        XCTAssertFalse(guest.exists)
        capture("Coverage after unfollow")
    }

    func testNoCreditsAtLargeText() {
        let app = openDiscover(largeText: true)
        app.buttons["show.1050462261"].tap()
        app.buttons["Follow"].tap()
        app.buttons["Library"].firstMatch.tap()
        tap(app.buttons["Guests"], in: app)
        XCTAssertTrue(app.staticTexts["No shared guests"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Verified guest credits in 0 of 1 cached episode."].exists)
        capture("Missing credits at larger text")
        app.buttons["Search"].firstMatch.tap()
        let field = app.textFields["Shows, episodes, comments"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["guest.Roman Mars"].exists)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Guest spotlight'")).firstMatch.exists)
        field.tap()
        field.typeText("Roman Mars\n")
        XCTAssertTrue(app.buttons["show.394775318"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["guest.Roman Mars"].exists)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Guest spotlight'")).firstMatch.exists)
    }
}
