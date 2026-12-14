#if DEBUG
import Foundation
import os
import SwiftUI

/// Only the exact, synthetic resource URLs in the seed have a local response.
final class FixtureServices: Sendable {
    enum Service: String, CaseIterable, LocalizedError {
        case feed, artwork, backgroundTransfer, playerItem, externalLink
        var errorDescription: String? { "Unexpected outbound request from \(rawValue)" }
    }

    enum Response: Sendable {
        case normal, topics, malformed, slow(Duration), offline
    }

    let isBaseline: Bool
    private let attempts = OSAllocatedUnfairLock(initialState: [Service: Int]())
    private let onBlocked: @Sendable (Service) -> Void
    var blocked: [Service: Int] { attempts.withLock { $0 } }

    init(isBaseline: Bool = false, onBlocked: @escaping @Sendable (Service) -> Void = { fatalError($0.localizedDescription) }) {
        self.isBaseline = isBaseline
        self.onBlocked = onBlocked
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

    func feed(from url: URL, response: Response) async throws -> Data {
        let name: String
        switch url.absoluteString {
        case "https://fixtures.invalid/rss.xml": name = "FixtureRSS"
        case "https://fixtures.invalid/atom.xml": name = "FixtureAtom"
        default:
            guard isBaseline, try BaselineFixture.shows().contains(where: { $0.feed == url })
            else { throw deny(.feed) }
            name = "FixtureRSS"
        }
        try Task.checkCancellation()
        switch response {
        case .malformed: return Data("<rss><item></bad>".utf8)
        case .offline: throw URLError(.notConnectedToInternet)
        case .slow(let delay): try await Task.sleep(for: delay)
        case .topics where name == "FixtureRSS": return try Data(contentsOf: file("FixtureTopics", "xml"))
        case .normal, .topics: break
        }
        return try Data(contentsOf: file(name, "xml"))
    }

    func artwork(from url: URL) throws -> Data {
        guard url.absoluteString == "https://fixtures.invalid/cover.png" else { throw deny(.artwork) }
        return try Data(contentsOf: file("FixtureCover", "png"))
    }

    func audio(from url: URL, for service: Service) throws -> URL {
        guard url.absoluteString == "https://fixtures.invalid/clip.m4a" else { throw deny(service) }
        return try file("FixtureClip", "m4a")
    }

    var openURL: OpenURLAction {
        OpenURLAction { _ in
            _ = self.deny(.externalLink)
            return .discarded
        }
    }
}
#endif
