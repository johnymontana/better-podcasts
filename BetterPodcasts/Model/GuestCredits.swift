import Foundation
import Relate

extension FeedCredits.Credit {
    // Only publisher-supplied person URLs can cross show boundaries automatically.
    var profile: String? {
        let profiles = Set(["id", "href"].compactMap { key -> String? in
            guard let value = attributes[key], let parts = URLComponents(string: value),
                  parts.scheme == "https", parts.host?.isEmpty == false,
                  parts.path.contains(where: { $0 != "/" }), parts.user == nil, parts.password == nil,
                  parts.fragment == nil, parts.query == nil, parts.string == value else { return nil }
            return value
        })
        return profiles.count == 1 ? profiles.first : nil
    }
}

struct GuestDirectory: Sendable {
    struct Appearance: Identifiable, Sendable {
        let episode: Episode
        let credit: FeedCredits.Credit
        var id: String { episode.id }
    }

    struct Guest: Identifiable, Sendable {
        let id: String
        let name: String
        let appearances: [Appearance]
        let shows: [String]

        func matches(_ term: String) -> Bool {
            term.isEmpty || appearances.contains { $0.credit.name.localizedStandardContains(term) }
        }
    }

    var total = 0
    var credited = 0
    var guests: [Guest] = []

    // Source profile URL → canonical profile URL. Add a mapping only after human review.
    static let reviewedAliases: [String: String] = [:]
}

extension EpisodeRepository {
    // Compare the complete publisher evidence, including the removal of just one role.
    // A truncated feed leaves omitted episodes alone unless the retention limit evicts them.
    static func updateCredits(_ credits: FeedCredits, for show: Podcast, items: [Episode],
                              update: inout FeedUpdate, tx: Transaction) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let channel = try credits.channel.isEmpty ? nil : String(decoding: encoder.encode(credits.channel), as: UTF8.self)
        try tx.run("MATCH (p:Podcast {id: \(show.id)}) SET p.channelCredits = \(channel)")

        var previous: [String: Set<FeedCredits.Credit>] = [:]
        for row in try tx.run("""
            MATCH (:Podcast {id: \(show.id)})-[:PUBLISHED]->(e:Episode)-[r:FEATURES]->(:Person)
            RETURN e.id AS id, r.evidence AS evidence
            """) {
            let json: String = try row.get("evidence")
            let credit = try JSONDecoder().decode(FeedCredits.Credit.self, from: Data(json.utf8))
            previous[try row.get("id"), default: []].insert(credit)
        }
        var changed = Set(update.changed.map(\.id))
        let removed = Set(update.removed)
        var replace = update.removed
        for item in items where previous[item.id] != nil || credits.episodes[item.id] != nil {
            let people = credits.episodes[item.id] ?? []
            guard previous[item.id, default: []] != Set(people) else { continue }
            replace.append(item.id)
            if changed.insert(item.id).inserted { update.changed.append(item) }
        }
        guard !replace.isEmpty else { return }
        try tx.run("""
            UNWIND \(replace) AS id MATCH (:Episode {id: id})-[r:FEATURES]->(:Person) DELETE r
            """)
        for id in replace where !removed.contains(id) {
            for person in credits.episodes[id] ?? [] {
                let json = try encoder.encode(person)
                let key = person.profile ?? "\(show.id)/\(person.attributes["id"] ?? json.sha256Hex)"
                try tx.run("""
                    MATCH (e:Episode {id: \(id)})
                    MERGE (n:Person {id: \(key)})
                    CREATE (e)-[:FEATURES {role: \(person.role), verified: \(person.profile != nil),
                        evidence: \(String(decoding: json, as: UTF8.self))}]->(n)
                    """)
            }
        }
        try tx.run("MATCH (n:Person) WHERE NOT EXISTS { MATCH ()-[:FEATURES]->(n) } DELETE n")
    }

    func guestDirectory(topicID: String? = nil,
                        aliases: [String: String] = GuestDirectory.reviewedAliases) async throws -> GuestDirectory {
        try await store.db.read { tx in
            var topic: Statement = ""
            if let topicID { topic = try "\(Self.effectiveTopics) WHERE topic.id = \(topicID)" }
            let listings: Statement = try """
                MATCH (s:Player), (p:Podcast {followed: true})-[:PUBLISHED]->(e:Episode)
                WHERE \(Self.isListed)
                \(topic)
                """
            let count = try tx.run("\(listings) RETURN count(DISTINCT e.id) AS total")
            var directory = try GuestDirectory(total: count.single().get("total"))
            var credited = Set<String>()
            var groups: [String: [String: GuestDirectory.Appearance]] = [:]
            for row in try tx.run("""
                \(listings)
                MATCH (e)-[r:FEATURES {role: 'guest', verified: true}]->(n:Person)
                RETURN n.id AS profile, r.evidence AS evidence, \(Self.metadata) AS entry
                ORDER BY profile, evidence
                """) {
                try Task.checkCancellation()
                let profile: String = try row.get("profile")
                let json: String = try row.get("evidence")
                let credit = try JSONDecoder().decode(FeedCredits.Credit.self, from: Data(json.utf8))
                let episode = try row.decode(Episode.self, column: "entry")
                credited.insert(episode.id)
                groups[aliases[profile] ?? profile, default: [:]][episode.id] = .init(episode: episode, credit: credit)
            }
            directory.credited = credited.count
            for (id, entries) in groups {
                let shows = Set(entries.values.map(\.episode.showID))
                guard shows.count > 1 else { continue }
                let appearances = entries.values.sorted { $0.id < $1.id }
                let name = appearances.first { $0.credit.profile == id } ?? appearances[0]
                directory.guests.append(.init(id: id, name: name.credit.name.trimmingCharacters(in: .whitespacesAndNewlines),
                                              appearances: appearances, shows: shows.sorted()))
            }
            directory.guests.sort { ($0.name, $0.id) < ($1.name, $1.id) }
            return directory
        }
    }
}

#if DEBUG
extension EpisodeRepository {
    func installGuestCredits(_ credit: FeedCredits.Credit, for listings: [(show: Podcast, episode: Episode)]) async throws {
        try await store.db.write { tx in
            // A bundled listing can be absent from the published review after a failed import.
            for (show, item) in listings {
                guard try !tx.run("""
                    MATCH (s:Player), (p:Podcast {id: \(show.id)})-[:PUBLISHED]->(e:Episode {id: \(item.id)})
                    WHERE \(Self.reviewed) RETURN e.id
                    """).isEmpty else { throw CocoaError(.fileReadCorruptFile) }
            }
            for (show, item) in listings {
                var update = FeedUpdate(status: .init())
                try Self.updateCredits(.init(episodes: [item.id: [credit]]), for: show,
                                       items: [item], update: &update, tx: tx)
            }
        }
    }
}
#endif
