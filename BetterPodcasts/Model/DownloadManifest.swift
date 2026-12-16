import Foundation
import Relate

struct DownloadManifest: Codable, Equatable, Sendable {
    enum State: String, Codable { case pending, ready, failed, missing }
    enum Pin: Hashable, Codable { case manual, playlist(String), show(String) }

    var state: State
    var pins: Set<Pin> = [.manual]
    var taskID: Int?
    var receivedBytes: Int64 = 0
    var expectedBytes: Int64?
    var audio: VerifiedAudio?
    var retry: String?
}

extension LibraryStore {
    func downloadManifest() async throws -> [String: DownloadManifest] {
        let rows = try await db.read("""
            MATCH (e:Episode {interacted: true}) WHERE e.media IS NOT NULL
            RETURN e.id AS id, e.media AS media
            """)
        var result: [String: DownloadManifest] = [:]
        for row in rows {
            let json: String = try row.get("media")
            result[try row.get("id")] = try JSONDecoder().decode(DownloadManifest.self, from: Data(json.utf8))
        }
        return result
    }

    // The transfer may be the first interaction, or a late callback for a revised listing.
    @discardableResult
    func saveDownload(_ item: DownloadManifest, for episode: Episode) async throws
        -> (episode: Episode, retiredShow: Podcast?) {
        let json = String(decoding: try JSONEncoder().encode(item), as: UTF8.self)
        return try await db.write { tx in
            let rows = try tx.run("""
                MATCH (p:Podcast {id: \(episode.showID)})
                OPTIONAL MATCH (s:Player)
                MERGE (e:Episode {id: \(episode.id)}) ON CREATE SET e += \(try CypherValue(encoding: episode))
                MERGE (p)-[:PUBLISHED]->(e)
                SET e.interacted = true, e.media = \(json), e.downloaded = \(item.state == .ready)
                RETURN \(EpisodeRepository.metadata) AS entry, p, p.catalog <> s.catalog AS retired
                """)
            guard let row = rows.first else { throw CocoaError(.fileWriteUnknown) }
            let retired = try row.get("retired", as: Bool?.self) == true
            return try (row.decode(Episode.self, column: "entry"), retired ? row.decode(Podcast.self, column: "p") : nil)
        }
    }
}
