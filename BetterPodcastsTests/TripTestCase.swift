#if DEBUG
import XCTest
@testable import RelatedPodcasts

@MainActor
class TripTestCase: XCTestCase {
    let first = Episode(id: "first", showID: "1050462261", title: "First", summary: "",
                        audioURL: URL(string: "https://fixtures.invalid/clip.m4a")!,
                        published: Date(timeIntervalSince1970: 100), duration: 6_000)
    let second = Episode(id: "second", showID: "1050462261", title: "Second", summary: "",
                         audioURL: URL(string: "https://fixtures.invalid/clip.m4a")!,
                         published: nil, duration: 0)
    let queue = DownloadManifest.Pin.playlist("queue")

    func open(_ services: AppServices, free: Int64 = 500_000_000,
              playback: Playback? = nil) async -> AppModel {
        let model = AppModel(services: services, playback: playback,
                             now: { Date(timeIntervalSince1970: 123) }, capacity: { free })
        await model.load()
        XCTAssertNil(model.startupError)
        return model
    }

    @MainActor final class HeldCapacity {
        // Opening the summary cache also checks capacity. Only pause after launch.
        var armed = false
        private(set) var calls = 0
        private var waiter: CheckedContinuation<Void, Never>?
        func check() async -> Int64? {
            if armed {
                calls += 1
                if calls == 1 { await withCheckedContinuation { waiter = $0 } }
            }
            return 500_000_000
        }
        func release() {
            waiter?.resume()
            waiter = nil
        }
    }
}
#endif
