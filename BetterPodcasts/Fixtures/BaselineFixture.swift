#if DEBUG
import CryptoKit
import Foundation
import Relate

extension AppServices {
    @concurrent
    func prepareTestLibrary() async throws {
        guard let url = databaseURL else { return }
        if let returningListener, !FileManager.default.fileExists(atPath: url.path) {
            _ = try await LegacyLibraryFixture.returningListener(in: self, legacy: returningListener == .legacy)
            await policy.setOffline(true)
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fixtures?.variant.downloadedPages == true, !FileManager.default.fileExists(atPath: url.path) {
            // Restore a real file per record through the normal download reconciliation.
            guard let clip = Bundle.main.url(forResource: "FixtureClip", withExtension: "m4a")
            else { throw CocoaError(.fileNoSuchFile) }
            let store = try await LibraryStore.open(at: url)
            let (_, empty) = try await store.load(catalog: catalogData())
            try Self.prepareBackupExcludedDirectory(downloadsDirectory)
            var library = empty
            for index in 1...65 {
                let item = Episode(id: "ferry-\(index)", showID: "1050462261", title: "Ferry \(index)", summary: "",
                                   audioURL: URL(string: "https://fixtures.invalid/clip.m4a")!,
                                   published: Date(timeIntervalSince1970: Double(index) * 86_400), duration: 30)
                library.records[item.id] = ListeningRecord(episode: item, downloaded: true)
                try FileManager.default.copyItem(at: clip, to: downloadsDirectory.appending(component: item.id + ".m4a"))
            }
            try await store.save(library, replacing: empty)
            try await store.checkpoint()
        }
        try await fixtures?.checkLibraryOpen()
    }
}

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

/// Writes the revision-zero graph directly so later store changes cannot upgrade the fixture.
struct LegacyLibraryFixture {
    let catalog: Data
    let show: Podcast
    let library: Library

    private static func sample() throws -> Self {
        let show = Podcast(id: "legacy", title: "Legacy", author: "Fixture",
                           artwork: URL(string: "https://example.org/art.jpg")!,
                           feed: URL(string: "https://example.org/feed.xml")!, category: "Science",
                           commentID: 50876124)
        let catalog = try JSONEncoder().encode([show])
        let xml = """
            <rss><channel>
              <item><title>First</title><guid>1</guid><enclosure url="https://example.org/a.mp3"/></item>
              <item><title>Second</title><enclosure url="https://example.org/b.mp3"/></item>
              <item><title>Third</title><guid>3</guid><enclosure url="https://example.org/c.mp3"/></item>
            </channel></rss>
            """
        let episodes = try FeedClient.parse(XMLParser(data: Data(xml.utf8)), for: show)
        guard episodes.count == 3 else { throw CocoaError(.fileReadCorruptFile) }
        let (first, second, third) = (episodes[0], episodes[1], episodes[2])
        var state = Library()
        state.following = [show.id]
        state.records[first.id] = ListeningRecord(episode: first, position: 23.125, duration: 42.5,
                                                 lastPlayed: 200, downloaded: true)
        state.records[second.id] = ListeningRecord(episode: second, lastPlayed: 100, finished: true, saved: true)
        state.records[third.id] = ListeningRecord(episode: third)
        state.currentID = first.id
        state.rate = 1.25
        state.queue.episodeIDs = [third.id, second.id]
        state.playlists = [Playlist(id: "list", name: "Road", episodeIDs: [second.id, first.id, third.id])]

        return Self(catalog: catalog, show: show, library: state)
    }

    // Used only with an isolated, empty test directory. Keep the same listener
    // edits and verified clip on both sides of the schema upgrade.
    static func returningListener(in services: AppServices, legacy: Bool) async throws -> Self {
        guard let url = services.databaseURL, services.fixtures?.variant.isBaseline == true,
              let clip = Bundle.main.url(forResource: "FixtureClip", withExtension: "m4a")
        else { throw CocoaError(.fileNoSuchFile) }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: false)
        let fixture: Self
        if legacy {
            fixture = try await write(to: url)
        } else {
            fixture = try sample()
            let store = try await LibraryStore.open(at: url)
            let (_, empty) = try await store.load(catalog: fixture.catalog)
            try await store.save(fixture.library, replacing: empty)
            try await store.checkpoint()
        }
        guard let id = fixture.library.currentID else { throw CocoaError(.fileReadCorruptFile) }
        try AppServices.prepareBackupExcludedDirectory(services.downloadsDirectory)
        try FileManager.default.copyItem(at: clip, to: services.downloadsDirectory.appending(component: id + ".m4a"))
        return fixture
    }

    static func write(to url: URL) async throws -> Self {
        let fixture = try sample()
        let revision = Data(SHA256.hash(data: fixture.catalog)).base64EncodedString()
        let state = fixture.library
        let show = fixture.show
        let db = try Database(url: url)
        var migrator = Migrator()
        migrator.schema = [
            "CREATE CONSTRAINT show_id IF NOT EXISTS FOR (p:Podcast) REQUIRE p.id IS UNIQUE",
            "CREATE CONSTRAINT episode_id IF NOT EXISTS FOR (e:Episode) REQUIRE e.id IS UNIQUE",
            "CREATE CONSTRAINT playlist_id IF NOT EXISTS FOR (l:Playlist) REQUIRE l.id IS UNIQUE"
        ]
        try await migrator.migrate(db)
        try await db.write { [state] tx in
            try tx.run("""
                CREATE (p:Podcast) SET p += \(try CypherValue(encoding: show)), p.followed = true, p.catalog = \(revision)
                CREATE (:Player {currentID: \(state.currentID), speed: \(state.rate), catalog: \(revision)})
                """)
            for record in state.records.values {
                try tx.run("""
                    MATCH (p:Podcast) CREATE (p)-[:PUBLISHED]->(e:Episode)
                    SET e += \(try CypherValue(encoding: record.episode)), e.elapsed = \(record.position),
                        e.length = \(record.duration), e.playedAt = \(record.lastPlayed),
                        e.finished = \(record.finished), e.saved = \(record.saved), e.downloaded = \(record.downloaded)
                    """)
            }
            for list in state.playlists + [state.queue] {
                try tx.run("CREATE (:Playlist {id: \(list.id), name: \(list.name), created: 10.0})")
                for (ordinal, id) in list.episodeIDs.enumerated() {
                    try tx.run("""
                        MATCH (l:Playlist {id: \(list.id)}), (e:Episode {id: \(id)})
                        CREATE (l)-[:CONTAINS {ordinal: \(ordinal)}]->(e)
                        """)
                }
            }
        }
        try await db.checkpointInBackground()
        return fixture
    }
}
#endif
