import XCTest
@testable import RelatedPodcasts

final class LibraryHistoryTests: XCTestCase {
    func testHomeKeepsCurrentFirstAndOnlyRecentUnfinishedHistory() {
        var library = Library()
        XCTAssertTrue(library.continueListening.isEmpty)
        for index in 1...6 {
            let id = String(index)
            let episode = Episode(id: id, showID: "show", title: id, summary: "",
                                  audioURL: URL(string: "https://fixtures.invalid/clip.m4a")!, published: nil, duration: 120)
            library.records[id] = ListeningRecord(episode: episode, position: index == 5 ? 0 : 30,
                                                  lastPlayed: Double(index), finished: index == 6)
        }
        library.currentID = "1"
        library.queue.episodeIDs = ["2", "5"]
        let original = library
        XCTAssertEqual(library.continueListening.map(\.id), ["1", "4", "3"])
        XCTAssertEqual(library, original)
        library.currentID = "4"
        XCTAssertEqual(library.continueListening.map(\.id), ["4", "3", "2"])
        library.currentID = nil
        XCTAssertEqual(library.continueListening.map(\.id), ["4", "3", "2"])
    }
}
