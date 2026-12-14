import XCTest

@MainActor
final class Walkthrough: XCTestCase {
    private func open(_ preview: String? = nil) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        if let preview { app.launchArguments = ["-preview", preview] }
        app.launch()
        return app
    }

    func testDiscoverAndPlayer() {
        let app = open()
        let show = app.buttons["show.visa"]
        XCTAssertTrue(show.waitForExistence(timeout: 6))
        show.tap()
        XCTAssertTrue(app.staticTexts["Acquired"].waitForExistence(timeout: 5))
        let mini = app.buttons["mini.open"]
        XCTAssertTrue(mini.waitForExistence(timeout: 5))
        mini.tap()
        XCTAssertTrue(app.navigationBars["Now Playing"].waitForExistence(timeout: 5))
    }

    func testLibraryAndOffline() {
        let app = open("library")
        let mix = app.buttons["Build a mix"]
        XCTAssertTrue(mix.waitForExistence(timeout: 6))
        mix.tap()
        XCTAssertTrue(app.staticTexts["How long have you got?"].waitForExistence(timeout: 5))
        app.terminate()
        let offline = open("offline")
        XCTAssertTrue(offline.staticTexts["Prepare for a trip"].waitForExistence(timeout: 6))
        let toggle = offline.switches["Offline mode"].firstMatch
        XCTAssertTrue(toggle.exists)
        toggle.tap()
        XCTAssertTrue(offline.staticTexts["Only downloads can play. All network activity is paused."].waitForExistence(timeout: 4))
    }

    func testSearchToTranscript() {
        let app = open("search")
        let example = app.buttons["Visa’s network effects"]
        XCTAssertTrue(example.waitForExistence(timeout: 5))
        example.tap()
        let match = app.buttons["transcript.match"]
        XCTAssertTrue(match.waitForExistence(timeout: 5))
        match.tap()
        XCTAssertTrue(app.navigationBars["Transcript"].waitForExistence(timeout: 5))
    }
}
