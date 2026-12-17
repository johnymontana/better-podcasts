import XCTest
import UIKit

@MainActor
final class Walkthrough: XCTestCase {
    private var pad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private func open(_ preview: String? = nil, dark: Bool = false, largeText: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["BP_TEST_LIBRARY"] = UUID().uuidString
        if let preview { app.launchArguments = ["-preview", preview] }
        if dark { app.launchArguments += ["-appearance", "dark"] }
        if largeText {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        }
        app.launch()
        XCUIDevice.shared.orientation = pad ? .landscapeLeft : .portrait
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

    private func capture(_ name: String) {
        let item = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        item.name = name
        item.lifetime = .keepAlways
        add(item)
    }

    private func target(_ node: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(node.waitForExistence(timeout: 5), file: file, line: line)
        XCTAssertGreaterThanOrEqual(node.frame.width, 44, file: file, line: line)
        XCTAssertGreaterThanOrEqual(node.frame.height, 44, file: file, line: line)
    }

    private func rotate(_ app: XCUIApplication, checking node: XCUIElement) {
        if pad {
            XCUIDevice.shared.orientation = .portrait
            XCTAssertTrue(node.waitForExistence(timeout: 5))
            XCTAssertGreaterThan(app.frame.height, app.frame.width)
            XCUIDevice.shared.orientation = .landscapeLeft
            XCTAssertTrue(node.waitForExistence(timeout: 5))
            XCTAssertGreaterThan(app.frame.width, app.frame.height)
        }
    }

    // D1 and L3. No artwork, player or saved history on a first run.
    func testFirstRunAndMixRecovery() {
        let app = open("first-run")
        target(app.buttons["show.visa"])
        XCTAssertEqual(app.staticTexts.matching(identifier: "Related Podcasts").count, 1)
        XCTAssertFalse(app.buttons["mini.open"].exists)
        XCTAssertEqual(app.buttons["offline.open"].value as? String, "No audio downloaded")
        app.buttons["show.visa"].tap()
        app.buttons["Follow show"].tap()
        XCTAssertTrue(app.buttons["Following"].exists)
        app.buttons["Library"].tap()
        XCTAssertTrue(app.buttons["Acquired"].exists)
        app.buttons["Build a mix"].tap()
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Time limit'")).firstMatch.tap()
        app.buttons["45 minutes"].tap()
        app.buttons["Open Offline"].tap()
        XCTAssertTrue(app.staticTexts["No audio downloaded"].exists)
        app.navigationBars["Offline"].buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS '45 minutes'")).firstMatch.exists)
        app.buttons["Cancel"].tap()
        app.buttons["Home"].tap()
        XCTAssertTrue(app.buttons["Following"].exists)
        XCTAssertFalse(app.buttons["mini.open"].exists)
    }

    // D2. The covers and the evidence are three separate actions.
    func testDiscoverEvidence() {
        let app = open("discover", dark: true)
        for cover in ["pair.visa", "pair.silk"] {
            target(app.buttons[cover])
            app.buttons[cover].tap()
            XCTAssertTrue(app.navigationBars["Show"].exists)
            app.navigationBars["Show"].buttons.firstMatch.tap()
        }
        let evidence = app.buttons["See who recommended both"]
        target(evidence)
        evidence.tap()
        app.buttons["post.50877348"].tap()
        XCTAssertTrue(app.staticTexts["Contributor 7 recommended"].exists)
        capture("support")
        app.buttons["post.50880627"].tap()
        XCTAssertTrue(app.staticTexts["Reply by contributor 8"].exists)
        app.navigationBars["Hacker News"].buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["post.50880627"].exists)
    }

    // L1 and R1. There is a single mini, a shared queue and a one-tap reader.
    func testReturningPlayer() {
        let app = open()
        XCTAssertTrue(app.staticTexts["Continue listening"].waitForExistence(timeout: 6))
        target(app.buttons["Resume Visa"])
        let mini = app.buttons["mini.open"]
        target(mini)
        XCTAssertTrue(mini.label.contains("Visa"))
        mini.tap()
        let player = app.navigationBars["Now Playing"]
        XCTAssertTrue(player.exists)
        let transport = app.buttons["player.toggle"]
        XCTAssertEqual(transport.label, "Play")
        transport.tap()
        rotate(app, checking: transport)
        XCTAssertEqual(transport.label, "Pause")
        XCTAssertEqual(app.navigationBars.matching(identifier: "Now Playing").count, 1)
        transport.tap()
        target(app.buttons["Transcript"])
        app.buttons["Transcript"].tap()
        XCTAssertTrue(app.navigationBars["Transcript"].exists)
        app.navigationBars["Transcript"].buttons.firstMatch.tap()
        app.buttons["player.queue"].tap()
        XCTAssertTrue(app.navigationBars["Up Next"].exists)
        app.navigationBars["Up Next"].buttons.firstMatch.tap()
        app.buttons["Close player"].tap()
        XCTAssertEqual(app.buttons.matching(identifier: "mini.open").count, 1)
    }

    // L2. The library-wide count and selected readiness differ.
    func testTrip() {
        let app = open("offline")
        XCTAssertTrue(app.staticTexts["2 of 3 ready"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Missing audio"].exists)
        let prepare = app.buttons["Make available offline"]
        target(prepare)
        prepare.tap()
        XCTAssertTrue(app.staticTexts["3 of 3 ready"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["Available offline"].exists)
        capture("ready · Reduce Motion \(UIAccessibility.isReduceMotionEnabled)")
        let offline = app.scrollViews.containing(.staticText, identifier: "Prepare for a trip").firstMatch
        let menu = offline.buttons["More actions for The Secret Lives of Beaches"]
        if menu.frame.maxY > app.buttons["mini.open"].frame.minY { offline.swipeUp(velocity: .slow) }
        menu.tap()
        app.buttons["Remove download"].tap()
        XCTAssertTrue(app.staticTexts["Missing audio"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Available offline"].exists)
    }

    // L2. The same selection and policy are visible from both roots.
    func testOfflineShortcuts() {
        let app = open("home")
        target(app.buttons["offline.open"])
        app.buttons["offline.open"].tap()
        app.buttons["Prepare Up Next"].tap()
        app.buttons["Money moves"].tap()
        let toggle = app.switches["Offline mode"].firstMatch
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
        XCTAssertTrue(app.staticTexts["Only downloads can play. All network activity is paused."].exists)
        app.navigationBars["Offline"].buttons.firstMatch.tap()
        app.buttons["Library"].tap()
        app.buttons["offline.open"].tap()
        XCTAssertTrue(app.buttons["Prepare Money moves"].exists)
        XCTAssertEqual(toggle.value as? String, "1")
    }

    // L3. A change of width must never accept, dismiss or replay a pending replacement.
    func testMixReview() {
        let app = open("mix")
        let total = app.staticTexts["83 of 90 min"]
        XCTAssertTrue(total.waitForExistence(timeout: 6))
        app.buttons["Exclude The Secret Lives of Beaches from this mix"].tap()
        XCTAssertFalse(total.exists)
        app.buttons["Undo exclusion"].tap()
        XCTAssertTrue(total.exists)
        app.buttons["Replace Up Next"].tap()
        let alert = app.alerts["Replace your current queue?"]
        rotate(app, checking: alert)
        alert.buttons["Cancel"].tap()
        XCTAssertTrue(total.exists)
        app.buttons["Replace Up Next"].tap()
        alert.buttons["Replace Up Next"].tap()
        XCTAssertTrue(app.buttons["Build a mix"].waitForExistence(timeout: 5))
        app.buttons["mini.open"].tap()
        app.buttons["player.queue"].tap()
        XCTAssertEqual(app.staticTexts.matching(identifier: "The Other Side of the Tide").count, 1)
        XCTAssertFalse(app.staticTexts["Who Owns the Ocean?"].exists)
    }

    // R2. Check both example credits and navigate to the linked episode.
    func testGuestsAndPlaylists() {
        let app = open("library", dark: true)
        app.buttons["Guests"].tap()
        XCTAssertEqual(app.staticTexts.matching(identifier: "Guest · Example episode credit").count, 2)
        capture("guests")
        app.buttons["episode.roman-radio"].tap()
        XCTAssertTrue(app.navigationBars["Episode"].exists)
        app.navigationBars["Episode"].buttons.firstMatch.tap()
        app.navigationBars["Guest appearances"].buttons.firstMatch.tap()
        let playlist = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Island hopping'")).firstMatch
        if playlist.frame.maxY > app.buttons["mini.open"].frame.minY {
            app.scrollViews.containing(.button, identifier: "offline.open").firstMatch.swipeUp(velocity: .slow)
        }
        playlist.tap()
        XCTAssertTrue(app.navigationBars["Island hopping"].waitForExistence(timeout: 5))
    }

    func testLargeTextNavigation() {
        let app = open("home", dark: true, largeText: true)
        XCTAssertTrue(app.buttons["mini.open"].waitForExistence(timeout: 5))
        capture("Home at maximum size · Reduce Motion \(UIAccessibility.isReduceMotionEnabled)")
        if pad {
            let showSidebar = app.buttons["Show Sidebar"]
            XCTAssertTrue(showSidebar.waitForExistence(timeout: 5))
            showSidebar.tap()
        }
        XCTAssertTrue(app.buttons["Home"].isSelected)
    }

    // D3. The second keyword hit must end above the mini in standard portrait.
    func testSearchContinuity() {
        let app = open("search")
        let field = app.textFields["Shows, episodes, guests"]
        field.tap()
        field.typeText("payment\n")
        app.buttons["On this device"].tap()
        let second = app.buttons["episode.cards"]
        target(second)
        XCTAssertLessThan(second.frame.maxY, app.buttons["mini.open"].frame.minY)
        XCTAssertTrue(app.buttons["episode.visa"].isHittable && second.isHittable)
        capture("hits")
        second.tap()
        rotate(app, checking: app.navigationBars["Episode"])
        app.buttons["Home"].tap()
        app.buttons["Search"].tap()
        XCTAssertTrue(app.navigationBars["Episode"].exists)
        app.navigationBars["Episode"].buttons.firstMatch.tap()
        XCTAssertEqual(field.value as? String, "payment")
        XCTAssertTrue(app.buttons["On this device"].isSelected)
        XCTAssertEqual(app.buttons.matching(identifier: "mini.open").count, 1)
        app.buttons["Clear search"].tap()
        app.buttons["All results"].tap()
        field.tap()
        field.typeText("xyzxyz\n")
        XCTAssertTrue(app.staticTexts["No matches"].exists)
        capture("miss")
    }

    // D3. Keep a reading anchor as well as the selected episode and query.
    func testScrolledSearch() {
        let app = open("search", dark: true)
        let field = app.textFields["Shows, episodes, guests"]
        field.tap()
        field.typeText("a\n")
        app.buttons["On this device"].tap()
        let row = app.buttons["episode.coins"]
        let list = app.scrollViews.containing(.textField, identifier: "Shows, episodes, guests").firstMatch
        if !row.isHittable { list.swipeUp(velocity: .slow) }
        XCTAssertTrue(row.isHittable)
        XCTAssertFalse(field.isHittable)
        capture("before resize")
        row.tap()
        rotate(app, checking: app.navigationBars["Episode"])
        app.navigationBars["Episode"].buttons.firstMatch.tap()
        capture("after resize")
        XCTAssertTrue(row.isHittable)
        XCTAssertFalse(field.isHittable)
        XCTAssertEqual(field.value as? String, "a")
        if pad {
            let offline = app.buttons["sidebar.offline"]
            let queue = app.buttons["sidebar.queue"]
            target(offline)
            target(queue)
            offline.tap()
            XCTAssertTrue(app.navigationBars["Offline"].exists)
            queue.tap()
            XCTAssertTrue(app.navigationBars["Up Next"].exists)
            app.navigationBars["Up Next"].buttons.firstMatch.tap()
            XCTAssertTrue(app.navigationBars["Offline"].exists)
        }
    }

    // R3 and R1. Keyword matches, linked posts and reading work without answers.
    func testSearchToTranscript() {
        let app = open("search")
        XCTAssertTrue(app.staticTexts["On-device answers are off. You can still search and build a mix."].exists)
        app.buttons["Why do people like Acquired?"].tap()
        app.buttons["Read the post and reply"].tap()
        XCTAssertTrue(app.buttons["post.50880627"].exists)
        app.navigationBars["Hacker News"].buttons.firstMatch.tap()
        app.buttons["Clear search"].tap()
        app.buttons["Visa’s network effects"].tap()
        app.buttons["transcript.match"].tap()
        XCTAssertTrue(app.navigationBars["Transcript"].exists)
        app.buttons["cue.760"].tap()
        XCTAssertTrue(app.buttons["cue.760"].isSelected)
    }
}
