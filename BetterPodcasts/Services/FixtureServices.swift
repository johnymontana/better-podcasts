#if DEBUG
import Foundation
import os
import SwiftUI

/// Only the exact, synthetic resource URLs in the seed have a local response.
final class FixtureServices: Sendable {
    enum Service: String, CaseIterable, LocalizedError {
        case feed, artwork, backgroundTransfer, playerItem, externalLink, transcript
        var errorDescription: String? { "Unexpected outbound request from \(rawValue)" }
    }

    enum Response: Sendable {
        case normal, topics, guests, transcripts, malformed, slow(Duration), offline
    }

    struct Variant: Sendable {
        enum Review: String, Sendable { case pair, retracted, episodes, withdrawal }

        let review: Review?
        let isBaseline: Bool
        let feed: Response
        let failFirstTranscript: Bool
        let forbidStreaming: Bool
        let adAudio: Bool

        init(environment: [String: String]) {
            isBaseline = environment["BP_TEST_MODE"] == "baseline"
            failFirstTranscript = environment["BP_TEST_TRANSCRIPT"] == "fail-once"
            forbidStreaming = environment["BP_TEST_FORBID_STREAMING"] == "1"
            adAudio = environment["BP_TEST_AUDIO"] == "ad"
            let requested = environment["BP_TEST_DISCUSSION"].flatMap(Review.init(rawValue:))
            // Baseline uses its own generated listings but also exercises the pair discussion.
            review = isBaseline && (requested == .episodes || requested == .withdrawal) ? nil : requested
            feed = switch environment["BP_TEST_FEED"] {
            case "topics": .topics
            case "guests": .guests
            case "transcripts": .transcripts
            case "hanging": .slow(.seconds(120))
            case "offline": .offline
            default: .normal
            }
        }

        var isEpisodeReview: Bool { review == .episodes || review == .withdrawal }

        var isGuestReview: Bool {
            guard case .guests = feed else { return false }
            return review == .episodes
        }

        var resources: AppServices.Resources {
            switch review {
            case .episodes:
                .init(catalog: "FixtureEpisodeCatalog", discussion: "FixtureEpisodeDiscussion",
                      starterCatalog: "FixtureEpisodeStarterCatalog", starterManifest: "FixtureEpisodeStarterManifest")
            case .withdrawal:
                .init(catalog: "FixtureEpisodeCatalog", discussion: "FixtureWithdrawalDiscussion",
                      starterCatalog: "FixtureWithdrawalStarterCatalog", starterManifest: "FixtureWithdrawalStarterManifest")
            case .pair, .retracted:
                .init(catalog: "FixturePairCatalog", discussion: "FixturePairDiscussion",
                      starterCatalog: "FixtureStarterCatalog", starterManifest: "FixtureStarterManifest")
            case nil:
                .init(catalog: "FixtureCatalog", discussion: "FixtureDiscussion",
                      starterCatalog: "FixtureStarterCatalog", starterManifest: "FixtureStarterManifest")
            }
        }
    }

    let variant: Variant
    private let failDiscussionRead: OSAllocatedUnfairLock<Bool>
    let holdTransfers: Bool
    private let failSecondTransfer: Bool
    private let forbidRequests: Bool
    @MainActor var transfers: [FixtureTransfer] = []
    private let starts = OSAllocatedUnfairLock(initialState: [Service: Int]())
    var dispatched: [Service: Int] { starts.withLock { $0 } }
    private let attempts = OSAllocatedUnfairLock(initialState: [Service: Int]())
    private let onBlocked: @Sendable (Service) -> Void
    var blocked: [Service: Int] { attempts.withLock { $0 } }

    init(variant: Variant = .init(environment: [:]), failDiscussionRead: Bool = false,
         holdTransfers: Bool = false,
         failSecondTransfer: Bool = false,
         forbidRequests: Bool = false,
         onBlocked: @escaping @Sendable (Service) -> Void = { fatalError($0.localizedDescription) }) {
        self.variant = variant
        let eligible = variant.isEpisodeReview || variant.review == .retracted
        self.failDiscussionRead = .init(initialState: eligible && failDiscussionRead)
        self.holdTransfers = holdTransfers
        self.failSecondTransfer = failSecondTransfer
        self.forbidRequests = forbidRequests
        self.onBlocked = onBlocked
    }

    func prepareDiscussion(_ seed: inout DiscussionRepository.Seed) throws {
        try failDiscussionRead.withLock { pending in
            guard pending else { return }
            pending = false
            throw CocoaError(.fileReadCorruptFile)
        }
        if variant.review == .retracted {
            seed.revision += "-retracted"
            seed.mentions.removeAll { $0.post == 12 }
        }
    }

    private func record(_ service: Service) throws {
        starts.withLock { $0[service, default: 0] += 1 }
        if forbidRequests { throw deny(service) }
    }

    private func deny(_ service: Service) -> Service {
        attempts.withLock { $0[service, default: 0] += 1 }
        onBlocked(service)
        return service
    }

    private func file(_ name: String, _ ext: String) throws -> URL {
        guard let file = Bundle.main.url(forResource: name, withExtension: ext)
        else { throw CocoaError(.fileNoSuchFile) }
        return file
    }

    func feed(from url: URL, response: Response? = nil) async throws -> Data {
        try record(.feed)
        let name: String
        switch url.absoluteString {
        case "https://example.org/atlas.rss" where variant.isEpisodeReview: name = "FixtureAtlas"
        case "https://example.org/port.rss" where variant.isEpisodeReview: name = "FixturePort"
        case "https://fixtures.invalid/rss.xml": name = "FixtureRSS"
        case "https://fixtures.invalid/atom.xml": name = "FixtureAtom"
        default:
            guard variant.isBaseline, try BaselineFixture.shows().contains(where: { $0.feed == url })
            else { throw deny(.feed) }
            name = "FixtureRSS"
        }
        try Task.checkCancellation()
        switch response ?? variant.feed {
        case .malformed: return Data("<rss><item></bad>".utf8)
        case .offline: throw URLError(.notConnectedToInternet)
        case .slow(let delay): try await Task.sleep(for: delay)
        case .transcripts: return try Data(contentsOf: file("FixtureTranscripts", "xml"))
        case .guests: return try Data(contentsOf: file(name + "Guests", "xml"))
        case .topics where name == "FixtureRSS": return try Data(contentsOf: file("FixtureTopics", "xml"))
        case .normal, .topics: break
        }
        return try Data(contentsOf: file(name, "xml"))
    }

    func transcript(from url: URL) throws -> Data {
        try record(.transcript)
        if variant.failFirstTranscript, dispatched[.transcript] == 1 {
            throw URLError(.networkConnectionLost)
        }
        switch url.absoluteString {
        case "https://fixtures.invalid/malformed": return Data("WEBVTT".utf8)
        case "https://fixtures.invalid/oversize": return Data(repeating: 65, count: Transcript.byteLimit + 1)
        case "https://fixtures.invalid/interrupted": throw URLError(.networkConnectionLost)
        case "https://fixtures.invalid/signals.vtt":
            return Data("""
                WEBVTT

                00:04.000 --> 00:06.000
                [Low harbor tone]

                00:13.000 --> 00:15.000
                [High harbor tone]
                """.utf8)
        case "https://fixtures.invalid/signals.fr.srt":
            return Data("1\n00:00:04,000 --> 00:00:06,000\n[Son grave]".utf8)
        case "https://fixtures.invalid/signals.txt": return Data("Low and high harbor tones.".utf8)
        default: throw deny(.transcript)
        }
    }

    // Independent review of the two timed tones in FixtureSignals.m4a. The
    // equal-length FixtureAd.m4a inserts a third tone and shifts both by 3 s.
    func alignedAudio(for hash: String) -> String? {
        hash == "034405615e29866745d131fefd5532f0e270bba12d994cbba69576d29c1b5452"
            ? "RH02mw4QszcaVbs6/FZyV6i53059x+eZrRSbtm08dPQ=" : nil
    }

    func artwork(from url: URL, response: (@Sendable () async throws -> Data)?) async throws -> Data {
        try record(.artwork)
        guard url.absoluteString == "https://fixtures.invalid/cover.png"
            || (variant.isEpisodeReview && url.absoluteString == "https://example.org/art.jpg")
        else { throw deny(.artwork) }
        if let response { return try await response() }
        return try Data(contentsOf: file("FixtureCover", "png"))
    }

    func audio(from url: URL, for service: Service) throws -> URL {
        try record(service)
        if service == .playerItem, variant.forbidStreaming {
            throw deny(service)
        }
        if url.absoluteString == "https://fixtures.invalid/signals.m4a" {
            return try file(variant.adAudio ? "FixtureAd" : "FixtureSignals", "m4a")
        }
        if variant.isEpisodeReview {
            let routes = ["atlas/one", "atlas/two", "atlas/three", "atlas/old", "atlas/older",
                          "port/one", "port/two", "port/three", "port/old"]
            guard routes.contains(where: { url.absoluteString == "https://example.org/\($0).mp3" })
            else { throw deny(service) }
        } else if url.absoluteString != "https://fixtures.invalid/clip.m4a" {
            throw deny(service)
        }
        if failSecondTransfer, service == .backgroundTransfer, dispatched[service] == 2 {
            throw URLError(.notConnectedToInternet)
        }
        return try file("FixtureClip", "m4a")
    }

    @MainActor var openURL: OpenURLAction {
        OpenURLAction { _ in
            self.starts.withLock { $0[.externalLink, default: 0] += 1 }
            _ = self.deny(.externalLink)
            return .discarded
        }
    }
}

// Attach explicit credits to review-only listings without making them feed listings.
extension AppModel {
    var canWithdrawGuestFixture: Bool { services.fixtures?.variant.isGuestReview == true }

    func installGuestFixtureIfNeeded() async throws {
        guard canWithdrawGuestFixture else { return }
        guard let episodes,
              let starter = try await EpisodeRepository.Seed.bundled(services: services)
        else { throw CocoaError(.fileReadCorruptFile) }
        let credit = FeedCredits.Credit(name: "Ari West", attributes: [
            "role": "guest", "href": "https://fixtures.invalid/people/ari"
        ])
        for show in catalog {
            let title = show.id == "atlas" ? "Night crossing" : "Lights at the harbor"
            guard let item = starter.episodes.first(where: { $0.showID == show.id && $0.title == title })
            else { throw CocoaError(.fileReadCorruptFile) }
            try await episodes.store.db.write { tx in
                var update = FeedUpdate(status: .init())
                try EpisodeRepository.updateCredits(.init(episodes: [item.id: [credit]]), for: show,
                                                    items: [item], update: &update, tx: tx)
            }
        }
        library.following = Set(catalog.map(\.id))
    }

    func withdrawGuestFixture() async throws {
        guard canWithdrawGuestFixture, let discussion else { return }
        let starter = try await EpisodeRepository.Seed.bundled(services: services)
        var replacement = try await DiscussionRepository.Seed.bundled(services: services)
        replacement.revision += "-deleted"
        // Only the reply supplies Night crossing. Its parent and the Port credit survive.
        guard let reply = replacement.posts.firstIndex(where: { $0.id == 3 })
        else { throw CocoaError(.fileReadCorruptFile) }
        replacement.posts[reply].state = .deleted
        try await discussion.importSeed(replacement, starter: starter)
    }
}

actor FixtureSpeech: SpeechProvider {
    enum Mode { case complete, expire, hold, oversized }
    private(set) var status: SpeechAssets = .installed("en_US")
    private(set) var installations = 0
    private(set) var starts: [Int] = []
    private(set) var checks = 0
    private var mode: Mode = .complete

    init(missing: Bool = false) {
        if missing {
            status = .missing("en_US")
            mode = .hold
        }
    }

    func configure(_ mode: Mode, status: SpeechAssets = .installed("en_US")) {
        self.mode = mode
        self.status = status
    }

    func assets(for locale: Locale) async -> SpeechAssets {
        checks += 1
        return status
    }

    func install(locale: Locale) async throws {
        installations += 1
        status = .installed(locale.identifier)
    }

    func transcribe(_ url: URL, locale: Locale, fromMS: Int,
                    receive: @Sendable (SpeechSpan) async throws -> Void) async throws {
        guard url.isFileURL, FileManager.default.fileExists(atPath: url.path),
              status == .installed(locale.identifier) else { throw URLError(.badURL) }
        starts.append(fromMS)
        try await receive(SpeechSpan(text: "unfinished", range: 0..<14000, isFinal: false))
        try await receive(SpeechSpan(text: "First beacon", range: 4000..<6000, isFinal: true))
        switch mode {
        case .expire:
            withUnsafeCurrentTask { $0?.cancel() }
        case .hold:
            mode = .complete
            try await Task.sleep(for: .seconds(60))
        case .oversized:
            try await receive(SpeechSpan(text: String(repeating: "x", count: Transcript.byteLimit),
                                         range: 6000..<7000, isFinal: true))
        case .complete:
            break
        }
        try await receive(SpeechSpan(text: "First beacon", range: 5900..<6100, isFinal: true))
        try await receive(SpeechSpan(text: "Second beacon", range: 13000..<15000, isFinal: true))
    }
}

/// A held task follows the same manifest path as a system transfer without opening a socket.
@MainActor
final class FixtureTransfer: DownloadTask {
    let taskIdentifier: Int
    var taskDescription: String?
    var state = URLSessionTask.State.suspended
    var countOfBytesReceived: Int64 = 0
    var countOfBytesExpectedToReceive: Int64 = 100
    private(set) var resumes = 0

    init(id: Int) { taskIdentifier = id }
    func resume() { resumes += 1; state = .running }
    func suspend() { state = .suspended }
    func cancel() { state = .completed }
}
#endif
