import XCTest

@MainActor
final class LaunchBaselineUITests: XCTestCase {
    func testOfflineDiscoverAndPlayer() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["BP_TEST_LIBRARY"] = UUID().uuidString
        app.launchEnvironment["BP_TEST_MODE"] = "baseline"
        app.launchEnvironment["BP_TEST_FEED"] = "offline"
        let show = app.buttons["show.1050462261"]

        func discover(_ metric: String, launch: () -> Void) {
            let start = DispatchTime.now()
            launch()
            XCTAssertTrue(show.exists || show.waitForExistence(timeout: 10))
            XCTAssertTrue(show.isHittable)
            recordBaseline(metric, since: start)
        }

        discover("fresh_discover", launch: app.launch)
        XCTAssertTrue(app.staticTexts["Episode snapshot · 2026-12-14"].waitForExistence(timeout: 30))
        for _ in 0..<3 {
            app.terminate()
            discover("cold_discover", launch: app.launch)
            XCUIDevice.shared.press(.home)
            XCTAssertTrue(app.wait(for: .runningBackground, timeout: 5))
            discover("warm_discover", launch: app.activate)
        }
        show.tap()
        let play = app.buttons["Play Local episode 1"]
        revealFirstEpisode(play, in: app)
        XCTAssertTrue(play.wait(for: \.isHittable, toEqual: true, timeout: 10))
        play.tap()
        waitForMiniPlayer(app).tap()
        XCTAssertTrue(app.navigationBars["Now Playing"].waitForExistence(timeout: 10))
        let toggle = app.buttons["Player play or pause"]
        XCTAssertTrue(toggle.wait(for: \.label, toEqual: "Pause", timeout: 5))
        toggle.tap()
        XCTAssertTrue(toggle.wait(for: \.label, toEqual: "Play", timeout: 5))
    }
}
