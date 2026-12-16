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
    let catalogName: String
    private let artworkSession: URLSession

    #if DEBUG
    var fixtures: FixtureServices?
    enum ReturningListener: String { case current, legacy }
    private(set) var returningListener: ReturningListener?
    private(set) var tripQueue: [Episode] = []
    var artworkResponse: (@Sendable () async throws -> Data)?
    var retractPair = false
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
            policy = NetworkPolicy(suite: sessionID)
            let live = environment["BP_TEST_MODE"] == "live"
            localModel = FixtureModel(behavior: environment["BP_TEST_MODEL"])
            if !live, environment["BP_TEST_SPEECH"] == "missing" { speech = FixtureSpeech(missing: true) }
            fixtures = live ? nil : FixtureServices(
                isBaseline: environment["BP_TEST_MODE"] == "baseline",
                openFailures: environment["BP_TEST_OPEN"],
                transcript: environment["BP_TEST_TRANSCRIPT"].flatMap(FixtureServices.TranscriptFixture.init(rawValue:)),
                holdTransfers: environment["BP_TEST_DOWNLOAD"] == "hanging",
                failSecondTransfer: environment["BP_TEST_DOWNLOAD"] == "partial",
                forbidRequests: environment["BP_TEST_FORBID_REQUESTS"] == "1"
            )
            if fixtures?.isBaseline == true {
                returningListener = environment["BP_TEST_RETURNING_LISTENER"].flatMap(ReturningListener.init)
                if let count = environment["BP_TEST_TRIP_QUEUE"].flatMap(Int.init), Trip.windows.contains(count) {
                    // Use a show outside Discover’s featured shelf for a cold artwork cache.
                    tripQueue = FixtureServices.tripEpisodes(count: count, showID: "baseline-only-6")
                }
            }
            let discussion = environment["BP_TEST_DISCUSSION"]
            reviewedDiscussion = !live && discussion == "reviewed"
            if !live, discussion == "pair" || discussion == "retracted" {
                catalogName = "FixturePairCatalog"
                retractPair = discussion == "retracted"
            } else {
                catalogName = live ? "Catalog" : "FixtureCatalog"
            }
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
        catalogName = "Catalog"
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
