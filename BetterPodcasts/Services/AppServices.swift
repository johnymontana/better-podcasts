import Foundation

/// Selected once, before the app model, caches or download session are constructed.
struct AppServices: Sendable {
    static let current = AppServices()

    let policy: NetworkPolicy
    var localModel: any LocalModel
    var speech: (any SpeechProvider)?
    var embeddings: (any EmbeddingProvider)?
    let databaseURL: URL?
    let downloadsDirectory: URL
    let artworkDirectory: URL
    var pinnedArtworkDirectory: URL {
        downloadsDirectory.deletingLastPathComponent().appending(component: "PinnedArtwork", directoryHint: .isDirectory)
    }
    let sessionID: String

    struct Resources: Sendable, Equatable {
        let catalog, discussion, starterCatalog, starterManifest: String

        static let production = Resources(catalog: "Catalog", discussion: "seed",
                                          starterCatalog: "StarterCatalog", starterManifest: "StarterManifest")
    }

    let resources: Resources
    private let artworkSession: URLSession

    #if DEBUG
    var fixtures: FixtureServices?
    enum ReturningListener: String { case current, legacy }
    private(set) var returningListener: ReturningListener?
    private(set) var tripQueue: [Episode] = []
    var artworkResponse: (@Sendable () async throws -> Data)?
    var reviewedDiscussion = false
    #endif

    init(environment: [String: String] = ProcessInfo.processInfo.environment) {
        let base = (Bundle.main.bundleIdentifier ?? "BetterPodcasts") + ".downloads"
        #if DEBUG
        if environment["BP_EVALUATE_EMBEDDINGS"] == "1" { embeddings = SentenceEmbeddings() }
        let host = environment["XCTestConfigurationFilePath"] != nil || environment["XCTestBundlePath"] != nil
        if host || environment["BP_TEST_LIBRARY"] != nil || environment["BP_TEST_MODE"] != nil {
            let id = environment["BP_TEST_LIBRARY"].flatMap(UUID.init(uuidString:)) ?? UUID()
            let root = URL.temporaryDirectory.appending(component: id.uuidString, directoryHint: .isDirectory)
            databaseURL = root.appending(component: "BetterPodcasts.rl")
            let downloads = environment["BP_TEST_DOWNLOAD"] == "vanished" ? "EmptyDownloads" : "Downloads"
            downloadsDirectory = root.appending(component: downloads, directoryHint: .isDirectory)
            artworkDirectory = root.appending(component: "Artwork", directoryHint: .isDirectory)
            sessionID = base + "." + id.uuidString
            let live = environment["BP_TEST_MODE"] == "live"
            let fixtures = live ? nil : FixtureServices(
                variant: .init(environment: environment),
                failDiscussionRead: environment["BP_TEST_DISCUSSION_READ"] == "fail-once",
                openFailures: environment["BP_TEST_OPEN"],
                holdTransfers: environment["BP_TEST_DOWNLOAD"] == "hanging",
                failSecondTransfer: environment["BP_TEST_DOWNLOAD"] == "partial",
                forbidRequests: environment["BP_TEST_FORBID_REQUESTS"] == "1"
            )
            self.fixtures = fixtures
            resources = fixtures?.variant.resources ?? .production
            reviewedDiscussion = !live && environment["BP_TEST_DISCUSSION"] == "reviewed"
            if fixtures?.variant.isEpisodeReview == true {
                // Exercise a fresh offline launch and remember later changes across relaunches.
                let defaults = UserDefaults(suiteName: sessionID)
                if defaults?.object(forKey: "offlineMode") == nil { defaults?.set(true, forKey: "offlineMode") }
            }
            if fixtures?.variant.isBaseline == true {
                returningListener = environment["BP_TEST_RETURNING_LISTENER"].flatMap(ReturningListener.init)
                if let count = environment["BP_TEST_TRIP_QUEUE"].flatMap(Int.init), Trip.windows.contains(count) {
                    // Use a show outside Discover’s featured shelf for a cold artwork cache.
                    tripQueue = FixtureServices.tripEpisodes(count: count, showID: "baseline-only-6")
                }
            }
            policy = NetworkPolicy(suite: sessionID)
            localModel = FixtureModel(behavior: environment["BP_TEST_MODEL"])
            if !live, environment["BP_TEST_SPEECH"] == "missing" { speech = FixtureSpeech(missing: true) }
            artworkSession = URLSession(configuration: .ephemeral)
            return
        }
        fixtures = nil
        // Both individual and bulk release decisions await hardware review.
        if #available(iOS 26, *), environment["BP_EVALUATE_SPEECH"] == "1" { speech = DeviceSpeech() }
        #endif
        localModel = FoundationModel()
        databaseURL = nil
        downloadsDirectory = URL.applicationSupportDirectory.appending(path: "Downloads", directoryHint: .isDirectory)
        artworkDirectory = URL.cachesDirectory.appending(path: "Artwork", directoryHint: .isDirectory)
        sessionID = base
        policy = NetworkPolicy(suite: nil)
        resources = .production
        artworkSession = .shared
    }

    static func prepareBackupExcludedDirectory(_ directory: URL) throws {
        var folder = directory
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
    }

    @concurrent
    static func freeSpace() async -> Int64? {
        let values = try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(
            forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        return values?.volumeAvailableCapacityForImportantUsage ?? values?.volumeAvailableCapacity.map(Int64.init)
    }

    var preferences: UserDefaults {
        databaseURL == nil ? .standard : UserDefaults(suiteName: sessionID)!
    }

    @concurrent
    func catalogData() async throws -> Data {
        #if DEBUG
        if fixtures?.variant.isBaseline == true { return try BaselineFixture.catalog() }
        #endif
        guard let url = Bundle.main.url(forResource: resources.catalog, withExtension: "json")
        else { throw CocoaError(.fileNoSuchFile) }
        return try Data(contentsOf: url)
    }

    @concurrent
    func artworkData(from url: URL) async throws -> Data {
        try await policy.request {
            #if DEBUG
            if let fixtures { return try await fixtures.artwork(from: url, response: artworkResponse) }
            #endif
            let (data, response) = try await artworkSession.data(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            return data
        }
    }
}
