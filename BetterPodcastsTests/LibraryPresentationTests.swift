import XCTest
@testable import RelatedPodcasts

@MainActor
final class LibraryPresentationTests: XCTestCase {
    func testPresenterRejectsCompetingRoutesAndIgnoresOldDismissal() {
        let presenter = LibraryPresentation()
        XCTAssertFalse(presenter.active)
        presenter.present(.name(.create(nil)))
        let old = presenter.naming
        presenter.present(.sheet(.choosingShow))
        XCTAssertTrue(presenter.active)
        XCTAssertTrue(old.wrappedValue)
        XCTAssertNil(presenter.sheet.wrappedValue)
        presenter.sheet.wrappedValue = nil
        XCTAssertTrue(presenter.naming.wrappedValue)
        old.wrappedValue = false
        XCTAssertFalse(presenter.active)
        presenter.present(.name(.rename(Playlist(id: "new", name: "Revised", episodeIDs: []))))
        old.wrappedValue = false
        guard case .rename(let playlist) = presenter.name else { return XCTFail("Lost newer request") }
        XCTAssertEqual(playlist.name, "Revised")
        presenter.naming.wrappedValue = false
        XCTAssertFalse(presenter.active)
    }

    func testChildDismissalRetainsParentTripAndEdits() {
        let parent = LibraryPresentation()
        let child = LibraryPresentation()
        let draft = TripDraft(choice: .show("show"))
        parent.present(.sheet(.trip(draft)))
        draft.window = 7
        child.present(.review(.init(title: "Review", message: "", action: "Prepare", confirm: {})))
        XCTAssertNotNil(parent.sheet.wrappedValue)
        XCTAssertTrue(child.reviewing.wrappedValue)
        child.reviewing.wrappedValue = false
        XCTAssertFalse(child.active)
        XCTAssertTrue(parent.active)
        guard case .trip(let current) = parent.sheet.wrappedValue?.destination else { return XCTFail("Lost parent sheet") }
        XCTAssertTrue(current === draft)
        XCTAssertEqual(current.window, 7)
        parent.sheet.wrappedValue = nil
        XCTAssertFalse(parent.active)
    }

    func testSheetDismissalOnlyClearsTheRequestThatPresentedIt() throws {
        let host = LibraryPresentation()
        host.present(.sheet(.choosingShow))
        let old = host.sheet
        let first = try XCTUnwrap(old.wrappedValue)
        old.wrappedValue = nil
        host.present(.sheet(.choosingShow))
        old.wrappedValue = nil
        XCTAssertNil(old.wrappedValue)
        XCTAssertNotEqual(try XCTUnwrap(host.sheet.wrappedValue).id, first.id)
    }
}
