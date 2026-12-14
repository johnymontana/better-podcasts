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
        let link = app.buttons["show." + id]
        XCTAssertTrue(link.waitForExistence(timeout: 10))
        link.tap()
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
            let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            image.name = fresh ? "Fresh cached listing" : "Cached listing after relaunch"
            image.lifetime = .keepAlways
            add(image)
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
        XCTAssertTrue(retry.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Play Morning ferry"].exists)
        retry.tap()
        XCTAssertTrue(retry.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Play Morning ferry"].exists)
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
}
