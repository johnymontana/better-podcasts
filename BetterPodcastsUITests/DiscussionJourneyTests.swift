import XCTest

@MainActor
final class ThreadNavigationTests: XCTestCase {
    func testReviewedEpisodeLinksAndUnavailableListing() {
        let app = openDiscover(discussion: "episodes", forbidRequests: true)
        tap(app.buttons["Episodes mentioned on HN"], in: app)
        XCTAssertTrue(app.staticTexts["Confirmed mentions"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Possible episodes"].exists)
        let collection = app.scrollViews.containing(.staticText, identifier: "Confirmed mentions").firstMatch
        let lights = collection.buttons[atlasLights]
        XCTAssertTrue(lights.label.contains("Atlas"))
        XCTAssertTrue(lights.label.contains("This episode"))
        XCTAssertTrue(lights.label.contains("Listing only"))
        capture("Reviewed episode mentions")
        tap(lights, in: app)
        let possible = app.buttons["discussion.source.3"]
        XCTAssertTrue(possible.waitForExistence(timeout: 5))
        let confirmed = app.buttons["discussion.source.2"]
        XCTAssertTrue(confirmed.label.contains("This episode"))
        XCTAssertTrue(confirmed.label.contains("Item 2"))
        XCTAssertTrue(possible.label.contains("Item 3"))
        XCTAssertTrue(possible.label.contains("Possible match"))
        XCTAssertTrue(possible.label.contains("The guest appeared twice."))
        capture("Two sources with different certainty")
        tap(possible, in: app)
        XCTAssertTrue(app.buttons["parent.2"].waitForExistence(timeout: 5))
        let reply = app.scrollViews.containing(.button, identifier: "parent.2").firstMatch
        XCTAssertTrue(reply.buttons[atlasLights].label.contains("Possible match"))
        XCTAssertFalse(reply.buttons["Play First trip of the day"].exists)
        let night = reply.buttons[atlasNight]
        capture("Nested reply and its possible matches")
        tap(night, in: reply)
        XCTAssertTrue(app.staticTexts["Night crossing"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Read discussion"].waitForExistence(timeout: 5))
        let single = app.buttons["Read discussion"]
        XCTAssertTrue(single.label.contains("From Hacker News"))
        XCTAssertTrue(single.label.contains("Read discussion"))
        XCTAssertTrue(single.label.contains("The guest appeared twice."))
        capture("Single source · Reduce Motion \(UIAccessibility.isReduceMotionEnabled)")
        for _ in 0..<3 { app.navigationBars.buttons.firstMatch.tap() }
        let unavailable = app.buttons["unavailable.port.4"]
        XCTAssertTrue(unavailable.waitForExistence(timeout: 5))
        XCTAssertTrue(unavailable.label.contains("A vanished film"))
        XCTAssertTrue(unavailable.label.contains("Listing unavailable"))
        tap(unavailable, in: app)
        XCTAssertTrue(app.staticTexts["Item 4"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Play A vanished film"].exists)
        // Item 4 also names one eligible Port episode. Only that episode has controls.
        let thread = app.scrollViews.containing(.staticText, identifier: "Item 4").firstMatch
        XCTAssertEqual(thread.buttons.matching(identifier: "Episode options").count, 1)
        XCTAssertEqual(thread.buttons.matching(identifier: "Download episode").count, 1)
        XCTAssertTrue(thread.buttons["Play Lights at the harbor"].exists)
        XCTAssertFalse(app.buttons["Save Episode"].exists)
        XCTAssertFalse(app.buttons["Play Next"].exists)
        XCTAssertFalse(app.buttons["Play Last"].exists)
        capture("Source-only reference beside an eligible listing")
        let website = app.descendants(matching: .any).matching(
            NSPredicate(format: "label == 'Open item on Hacker News'")
        ).firstMatch
        XCTAssertFalse(website.exists)
        XCTAssertTrue(app.staticTexts["Item 4"].exists)
    }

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
    private func discoverPair(_ discussion: String, largest: Bool = false, failOnce: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = [
            "BP_TEST_LIBRARY": UUID().uuidString, "BP_TEST_MODE": discussion == "reviewed" ? "baseline" : "fixtures",
            "BP_TEST_DISCUSSION": discussion, "BP_TEST_FEED": "offline", "BP_TEST_FORBID_REQUESTS": "1"
        ]
        if failOnce { app.launchEnvironment["BP_TEST_DISCUSSION_READ"] = "fail-once" }
        app.launchArguments = ["-offlineMode", "YES", "-appearance", largest ? "light" : "dark"]
        if largest {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        }
        app.launch()
        showDiscover(app)
        return app
    }

    func testReviewedDiscoverPairOpensBothShowsAndOfflineReply() {
        let app = discoverPair("reviewed")
        XCTAssertTrue(app.staticTexts["2 people recommended both shows"].waitForExistence(timeout: 30))
        capture("D2 · Discover · Reduce Motion \(UIAccessibility.isReduceMotionEnabled)")
        for (id, title) in [("1050462261", "Acquired"), ("173001861", "Dan Carlin’s Hardcore History")] {
            let cover = app.buttons["pair." + id]
            XCTAssertEqual(cover.label, title)
            XCTAssertGreaterThanOrEqual(cover.frame.height, 44)
            tap(cover, in: app)
            XCTAssertTrue(app.scrollViews["show.scroll"].staticTexts[title].waitForExistence(timeout: 8))
            app.navigationBars["Show"].buttons["BackButton"].tap()
        }
        tap(app.buttons["See who recommended both"], in: app)
        let post = app.buttons["evidence.50877348"]
        XCTAssertTrue(post.waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Contributor 7"].exists)
        XCTAssertTrue(app.staticTexts["Contributor 2"].exists)
        XCTAssertTrue(app.buttons["evidence.50876509"].label.contains("Both shows"))
        capture("D2 · Reviewed contributors")
        tap(post, in: app)
        XCTAssertTrue(app.buttons["parent.50876509"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.links["Open item on Hacker News"].exists)
        capture("D2 · Reviewed post and reply")
        tap(app.buttons["reply.50880627"], in: app)
        XCTAssertTrue(app.buttons["parent.50877348"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Contributor 8"].exists)
    }

    func testDiscoverWithdrawalWhileDisplayingPosts() {
        let app = discoverPair("pair")
        XCTAssertTrue(app.staticTexts["2 people recommended both shows"].waitForExistence(timeout: 10))
        app.terminate()
        app.launchEnvironment["BP_TEST_DISCUSSION"] = "retracted"
        app.launchEnvironment["BP_TEST_DISCUSSION_READ"] = "fail-once"
        app.launch()
        showDiscover(app)
        tap(app.buttons["See who recommended both"], in: app)
        XCTAssertTrue(app.staticTexts["Showing the last reviewed results."].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["evidence.11"].exists)
        XCTAssertTrue(app.buttons["evidence.12"].exists)
        tap(app.buttons["Try again"], in: app)
        XCTAssertTrue(app.staticTexts["1 person recommended both shows"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["evidence.50876509"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["evidence.11"].exists)
        XCTAssertFalse(app.buttons["evidence.12"].exists)
        XCTAssertFalse(app.staticTexts["Contributor 3"].exists)
        app.navigationBars["Recommended together"].buttons["BackButton"].tap()
        XCTAssertTrue(app.staticTexts["1 person recommended both shows"].waitForExistence(timeout: 5))
    }

    func testDiscoverSingleContributorAtLargestText() {
        let app = discoverPair("retracted", largest: true)
        XCTAssertTrue(app.staticTexts["1 person recommended both shows"].waitForExistence(timeout: 8))
        let seed = app.buttons["pair.1050462261"]
        let partner = app.buttons["pair.173001861"]
        XCTAssertGreaterThan(partner.frame.minY, seed.frame.maxY)
        XCTAssertEqual(partner.label, "Dan Carlin’s Hardcore History")
        capture("D2 · Stacked covers at maximum type")
        let action = app.buttons["See who recommended both"]
        if !action.isHittable {
            dragContent(in: app.scrollViews["discover.scroll"], by: partner.frame.minY - 100)
            capture("D2 · Show title and evidence action at maximum type")
        }
        tap(action, in: app)
        let post = app.buttons["evidence.50876509"]
        XCTAssertTrue(post.waitForExistence(timeout: 8))
        XCTAssertTrue(post.label.contains("50876509"))
        capture("D2 · Supporting post at maximum type")
        tap(post, in: app)
        XCTAssertTrue(app.staticTexts["A listener recommends both shows."].waitForExistence(timeout: 5))
    }

    func testUnavailableDiscussionKeepsDiscoverShelf() {
        let app = discoverPair("retracted", failOnce: true)
        XCTAssertTrue(app.staticTexts["Episode snapshot · 2026-12-14"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["See who recommended both"].exists)
        tap(app.buttons["show.1050462261"], in: app)
        XCTAssertTrue(app.staticTexts["Couldn’t prepare the local discussion."].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Follow"].isEnabled)
    }

    func testRetryRetractionWithOpenEvidence() {
        let app = openDiscover(discussion: "pair")
        let acquired = app.buttons["show.1050462261"]
        let partner = app.buttons["recommended.173001861"]
        let evidence = app.scrollViews["show.scroll"].buttons.matching(NSPredicate(format: "label BEGINSWITH 'See who recommended both'")).firstMatch
        tap(acquired, in: app)
        XCTAssertTrue(partner.waitForExistence(timeout: 5))
        app.terminate()
        app.launchEnvironment["BP_TEST_DISCUSSION"] = "retracted"
        app.launchEnvironment["BP_TEST_DISCUSSION_READ"] = "fail-once"
        app.launch()
        XCTAssertTrue(acquired.waitForExistence(timeout: 10))
        tap(acquired, in: app)
        XCTAssertTrue(app.staticTexts["Showing the last reviewed results."].waitForExistence(timeout: 5))
        tap(evidence, in: app)
        XCTAssertTrue(partner.label.contains("2 people recommended both"))
        let seed = app.buttons["evidence.11"]
        let candidate = app.buttons["evidence.12"]
        XCTAssertTrue(candidate.waitForExistence(timeout: 5))
        XCTAssertTrue(seed.exists)
        app.buttons["Try again"].firstMatch.tap()

        let updated = app.buttons.matching(NSPredicate(format: "label CONTAINS '1 person recommended both'")).firstMatch
        XCTAssertTrue(updated.waitForExistence(timeout: 8))
        XCTAssertTrue(partner.label.contains("1 person recommended both"))
        tap(evidence, in: app)
        let both = app.buttons["evidence.50876509"]
        XCTAssertTrue(both.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Contributor 2"].exists)
        XCTAssertFalse(app.staticTexts["Contributor 3"].exists)
        XCTAssertFalse(seed.exists)
        XCTAssertFalse(candidate.exists)
        tap(both, in: app)
        XCTAssertTrue(app.staticTexts["A listener recommends both shows."].waitForExistence(timeout: 5))
    }

    func testOfflineEvidenceAndRetractionAfterRelaunch() {
        let app = openDiscover(discussion: "pair")
        let acquired = app.buttons["show.1050462261"]
        let partner = app.buttons["recommended.173001861"]
        let evidence = app.scrollViews["show.scroll"].buttons.matching(NSPredicate(format: "label BEGINSWITH 'See who recommended both'")).firstMatch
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
        XCTAssertTrue(app.buttons[ferry].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["See who recommended both"].exists)
        tap(app.buttons["show.1050462261"], in: app)
        XCTAssertTrue(app.staticTexts["No shared recommendations in this discussion yet."].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["recommended.394775318"].exists)
    }

    func testSingleContributorAtLargerText() {
        let app = openDiscover(largeText: true, discussion: "retracted")
        tap(app.buttons["show.1050462261"], in: app)
        let partner = app.buttons["recommended.173001861"]
        let show = app.scrollViews["show.scroll"]
        let evidence = show.buttons.matching(NSPredicate(format: "label BEGINSWITH 'See who recommended both'")).firstMatch
        tap(evidence, in: show)
        XCTAssertTrue(partner.label.contains("1 person recommended both"))
        show.swipeUp()
        capture("Single contributor at accessibility large")
        tap(show.buttons["evidence.50876509"], in: show)
        XCTAssertTrue(app.staticTexts["A listener recommends both shows."].waitForExistence(timeout: 5))
    }
}

@MainActor
final class GuestJourneyTests: XCTestCase {
    func testDiscussionOnlyWithdrawalUpdatesOpenGuestAppearances() {
        let app = openDiscover(largeText: true, feed: "guests", discussion: "episodes", forbidRequests: true)
        app.buttons["Search"].firstMatch.tap()
        let guest = app.buttons["guest.Ari West"]
        XCTAssertTrue(guest.waitForExistence(timeout: 8))
        XCTAssertTrue(guest.label.contains("Guest spotlight"))
        XCTAssertTrue(guest.label.contains("2 followed shows"))
        tap(guest, in: app)
        XCTAssertTrue(app.staticTexts["Verified guest credits in 2 of 9 cached episodes."].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons[atlasNight].label.contains("Night crossing"))
        XCTAssertTrue(app.buttons[portLights].exists)
        XCTAssertTrue(app.buttons["Play Night crossing"].exists)
        XCTAssertEqual(app.buttons.matching(identifier: "Episode options").count, 2)
        XCTAssertEqual(app.buttons.matching(identifier: "Download episode").count, 2)
        capture("Guest appearances before review withdrawal")
        tap(app.buttons["Withdraw review"], in: app)
        XCTAssertTrue(app.staticTexts["No shared guests"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.navigationBars["Guest appearances"].exists)
        let coverage = app.staticTexts["Verified guest credits in 1 of 8 cached episodes."]
        XCTAssertTrue(coverage.exists)
        for id in [atlasNight, "Play Night crossing", "Episode options", "Download episode"] {
            XCTAssertFalse(app.buttons[id].exists, id)
        }
        capture("Guest appearances after review withdrawal")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.textFields["Shows, episodes, comments"].waitForExistence(timeout: 5))
        XCTAssertFalse(guest.exists)
        app.buttons["Library"].firstMatch.tap()
        tap(app.buttons["Guests"], in: app)
        XCTAssertTrue(coverage.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["No shared guests"].exists)
        XCTAssertFalse(guest.exists)
    }

    func testOfflineEvidenceInLibraryAndSearchThenUnfollow() {
        let app = openDiscover(feed: "guests")
        for (id, title) in [("1050462261", "Morning ferry"), ("394775318", "Crossing the bay")] {
            app.buttons["show." + id].tap()
            app.buttons["Follow"].tap()
            XCTAssertTrue(app.buttons["Play " + title].waitForExistence(timeout: 5))
            app.navigationBars.buttons.firstMatch.tap()
        }
        openOffline(app)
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
