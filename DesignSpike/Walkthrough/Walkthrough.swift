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

    func testAppearance() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["BP_TEST_LIBRARY"] = UUID().uuidString
        app.launchArguments = ["-preview", "settings"]
        let picker = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'appearance.'")).firstMatch

        func launch(_ value: String) {
            app.launch()
            XCTAssertTrue(picker.waitForExistence(timeout: 8))
            XCTAssertTrue(picker.label.contains(value) || picker.value as? String == value, picker.debugDescription)
        }

        func choose(_ value: String, rendered: String) {
            picker.tap()
            app.buttons[value].tap()
            XCTAssertTrue(app.buttons[rendered].waitForExistence(timeout: 5))
            XCTAssertTrue(picker.label.contains(value) || picker.value as? String == value, picker.debugDescription)
        }

        launch("System")
        let system = picker.identifier
        app.terminate()
        app.launchArguments += ["-appearance", "unknown"]
        launch("System")
        XCTAssertEqual(picker.identifier, system)
        app.terminate()
        app.launchArguments = ["-preview", "settings"]
        launch("System")
        let offline = app.switches["Offline mode"].firstMatch
        offline.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertEqual(offline.value as? String, "1")
        choose("Light", rendered: "appearance.light")
        XCTAssertEqual(offline.value as? String, "1")
        app.terminate()
        launch("Light")
        XCTAssertEqual(picker.identifier, "appearance.light")
        XCTAssertEqual(offline.value as? String, "0")
        choose("Dark", rendered: "appearance.dark")
        app.terminate()
        launch("Dark")
        XCTAssertEqual(picker.identifier, "appearance.dark")
        choose("System", rendered: system)
        app.terminate()
        launch("System")
        XCTAssertEqual(picker.identifier, system)
        app.buttons["Colors and typography"].tap()
        XCTAssertTrue(app.staticTexts["Fira Code Regular"].waitForExistence(timeout: 4))
        XCTAssertEqual(app.staticTexts.matching(identifier: "HN 50877348").count, 2)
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
