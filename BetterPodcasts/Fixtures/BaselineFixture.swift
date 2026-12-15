#if DEBUG
import Foundation

/// The same local workload for hosted tests and measured launches. No publisher URLs.
enum BaselineFixture {
    static func shows() throws -> [Podcast] {
        guard let url = Bundle.main.url(forResource: "Catalog", withExtension: "json")
        else { throw CocoaError(.fileNoSuchFile) }
        let catalog = try JSONDecoder().decode([Podcast].self, from: Data(contentsOf: url))
        var shows = catalog.map { show in
            let feed = show.id == "1050462261" ? "rss.xml" : "\(show.id).xml"
            return Podcast(id: show.id, title: show.title, author: show.author,
                           artwork: URL(string: "https://fixtures.invalid/cover.png")!,
                           feed: URL(string: "https://fixtures.invalid/\(feed)")!,
                           category: show.category, commentID: show.commentID)
        }
        // Keep the 324-show benchmark fixed without restoring withdrawn catalog entries.
        for index in 1...6 {
            let id = "baseline-only-\(index)"
            shows.append(Podcast(id: id, title: "Local fixture \(index)", author: "Test",
                                 artwork: URL(string: "https://fixtures.invalid/cover.png")!,
                                 feed: URL(string: "https://fixtures.invalid/\(id).xml")!,
                                 category: "Technology", commentID: 0))
        }
        return shows
    }

    static func catalog() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try encoder.encode(shows())
    }

    static func seed() throws -> EpisodeRepository.Seed {
        struct Document: Encodable {
            let format = 1
            let captured = "2026-12-14"
            let episodes: [Episode]
        }
        let episodes = try shows().flatMap { show in
            (1...3).map { ordinal in
                Episode(id: Data("\(show.id)-\(ordinal)".utf8).sha256Hex, showID: show.id,
                        title: "Local episode \(ordinal)", summary: "Local listing for \(show.title)",
                        audioURL: URL(string: "https://fixtures.invalid/clip.m4a")!,
                        published: Date(timeIntervalSince1970: 1_797_163_200 - Double(ordinal) * 86_400),
                        duration: 30)
            }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        encoder.dateEncodingStrategy = .secondsSince1970
        let data = try encoder.encode(Document(episodes: episodes))
        return try EpisodeRepository.Seed(data: data, expectedHash: data.sha256Hex)
    }
}
#endif
