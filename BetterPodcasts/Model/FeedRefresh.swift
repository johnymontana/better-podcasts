import Foundation
import Relate

struct FeedStatus: Sendable {
    var generation: String?
    var validators = FeedClient.Validators()
    var checked: Date?
    var retry: Date?
    var serverDeadline = false
    var lastError: String?

    func shouldFetch(at now: Date, manual: Bool) -> Bool {
        if let retry { return now >= retry || (manual && !serverDeadline) }
        return manual || checked.map { now.timeIntervalSince($0) >= 3600 } ?? true
    }
}

struct FeedUpdate: Sendable {
    var status: FeedStatus
    var changed: [Episode] = []
    var removed: [String] = []
    var revision: String?
}

actor FeedRefresh {
    private let client: FeedClient
    private let now: @Sendable () -> Date
    private struct Request {
        let task: Task<FeedUpdate, Error>
        var listeners: Set<UUID>
    }
    private var requests: [URL: Request] = [:]

    init(client: FeedClient = FeedClient(), now: @escaping @Sendable () -> Date = { .now }) {
        self.client = client
        self.now = now
    }

    func refresh(_ show: Podcast, in repository: EpisodeRepository, manual: Bool = false) async throws -> FeedUpdate {
        try Task.checkCancellation()
        let prior = try await repository.feedStatus(show)
        try Task.checkCancellation()
        guard prior.shouldFetch(at: now(), manual: manual) else { return FeedUpdate(status: prior) }
        let id = UUID()
        let task: Task<FeedUpdate, Error>
        if let running = requests[show.feed] {
            task = running.task
            requests[show.feed]?.listeners.insert(id)
        } else {
            task = Task { [client, now] in
                var status = prior
                let items: [Episode]?
                var credits = FeedCredits()
                do {
                    let result = try await client.fetch(show, validators: prior.validators)
                    status = FeedStatus(generation: prior.generation, validators: result.validators, checked: now())
                    items = result.episodes
                    credits = result.credits
                } catch is CancellationError {
                    // Going offline must leave publisher retry deadlines and validators intact.
                    throw CancellationError()
                } catch {
                    try Task.checkCancellation()
                    let date = now()
                    let deadline = (error as? FeedError)?.retryDate(from: date)
                    status.lastError = (error as? URLError)?.code == .notConnectedToInternet
                        ? "You’re offline. Reconnect to check for new episodes."
                        : (error as? FeedError)?.errorDescription ?? "Couldn’t reach the publisher."
                    status.retry = deadline ?? date.addingTimeInterval(300)
                    status.serverDeadline = deadline != nil
                    items = nil
                }
                try Task.checkCancellation()
                return try await repository.publish(items, for: show, status: status, credits: credits)
            }
            requests[show.feed] = Request(task: task, listeners: [id])
        }
        defer { release(id, for: show.feed) }
        return try await withTaskCancellationHandler {
            let update = try await task.value
            try Task.checkCancellation()
            return update
        } onCancel: {
            Task { await self.release(id, for: show.feed) }
        }
    }

    private func release(_ id: UUID, for url: URL) {
        guard requests[url]?.listeners.remove(id) != nil, requests[url]?.listeners.isEmpty == true else { return }
        requests.removeValue(forKey: url)?.task.cancel()
    }
}

extension EpisodeRepository {
    func feedStatus(_ show: Podcast) async throws -> FeedStatus {
        try await store.db.read { try Self.status($0, show: show) }
    }

    private static func status(_ tx: Transaction, show: Podcast) throws -> FeedStatus {
        guard let row = try tx.run("""
            MATCH (p:Podcast {id: \(show.id)}) WHERE p.feed = \(show.feed.absoluteString)
            RETURN p.feedGeneration AS generation, p.feedURL AS url, p.etag AS etag, p.modified AS modified,
                p.checked AS checked, p.retry AS retry, p.serverDeadline AS deadline, p.feedError AS failure
            """).first else { throw CancellationError() }
        var status = FeedStatus(generation: try row.get("generation"))
        guard try row.get("url", as: String?.self) == show.feed.absoluteString else { return status }
        status.validators = try FeedClient.Validators(etag: row.get("etag"), modified: row.get("modified"))
        status.checked = try row.get("checked", as: Double?.self).map(Date.init(timeIntervalSince1970:))
        status.retry = try row.get("retry", as: Double?.self).map(Date.init(timeIntervalSince1970:))
        status.serverDeadline = try row.get("deadline") ?? false
        status.lastError = try row.get("failure")
        return status
    }

    // Compare and commit on the same writer. An older result cannot advance validators
    // or replace a newer listing, even if the transport ignored cancellation.
    func publish(_ items: [Episode]?, for show: Podcast, status: FeedStatus,
                 credits: FeedCredits = FeedCredits()) async throws -> FeedUpdate {
        let update = try await store.db.write { tx in
            guard try Self.status(tx, show: show).generation == status.generation else { throw CancellationError() }
            var update = FeedUpdate(status: status)
            let generation = UUID().uuidString
            update.status.generation = generation
            if let items {
                let kept = try Self.merge(items, into: show.id, tx: tx, update: &update)
                try Self.updateCredits(credits, for: show, items: items.filter { kept.contains($0.id) },
                                       update: &update, tx: tx)
                if !update.changed.isEmpty {
                    try DiscussionRepository.resolve(update.changed.map(\.id), in: tx)
                }
                if !update.changed.isEmpty || !update.removed.isEmpty {
                    try store.updateTopics(update, tx: tx)
                    update.revision = generation
                    let checked = status.checked?.timeIntervalSince1970
                    try tx.run("""
                        MATCH (p:Podcast {id: \(show.id)}), (s:Player)
                        SET p.feedRevision = \(generation), s.feedRevision = \(generation),
                            p.listingDate = \(checked), s.listingDate = \(checked)
                        """)
                }
            }
            try tx.run("""
                MATCH (p:Podcast {id: \(show.id)})
                SET p.feedGeneration = \(generation), p.feedURL = \(show.feed.absoluteString),
                    p.etag = \(status.validators.etag), p.modified = \(status.validators.modified),
                    p.checked = \(status.checked?.timeIntervalSince1970), p.retry = \(status.retry?.timeIntervalSince1970),
                    p.serverDeadline = \(status.serverDeadline), p.feedError = \(status.lastError)
                """)
            return update
        }
        if update.revision != nil { try await store.discussionPublication.reload(from: store.db) }
        return update
    }

    private static func merge(_ items: [Episode], into show: String, tx: Transaction, update: inout FeedUpdate) throws -> Set<String> {
        var keep = Set<String>()
        for row in try tx.run("""
            MATCH (:Playlist)-[:CONTAINS]->(e:Episode {showID: \(show)}) RETURN e.id AS id
            """) {
            keep.insert(try row.get("id"))
        }
        var existing: [String: Episode] = [:]
        var listed = Set<String>()
        var ordinary = Set<String>()
        var reviewed = Set<String>()
        var generated = Set<String>()
        for row in try tx.run("""
            MATCH (s:Player), (p:Podcast {id: \(show)})-[:PUBLISHED]->(e:Episode)
            WITH s, p, e, e.interacted = true OR e.saved = true OR e.downloaded = true
                OR e.pinned = true OR s.currentID = e.id OR e.id IN \(Array(keep)) AS protected
            WHERE protected OR \(Self.isListed)
            RETURN \(Self.metadata) AS entry, e.inFeed AS listed, protected,
                \(Self.ordinary) AS ordinary, \(Self.reviewed) AS reviewed, e.seedOwned AS generated
            """) {
            let episode = try row.decode(Episode.self, column: "entry")
            existing[episode.id] = episode
            if try row.get("listed", as: Bool?.self) == true { listed.insert(episode.id) }
            if try row.get("protected", as: Bool?.self) == true { keep.insert(episode.id) }
            if try row.get("ordinary", as: Bool?.self) == true { ordinary.insert(episode.id) }
            if try row.get("reviewed", as: Bool?.self) == true { reviewed.insert(episode.id) }
            if try row.get("generated", as: Bool?.self) == true { generated.insert(episode.id) }
        }

        // A short feed may omit last week's episodes. Trim by date across both
        // sources and still accept corrections to older, protected episodes.
        var merged = existing
        for episode in items { merged[episode.id] = episode }
        let incoming = Set(items.map(\.id))
        // A review-only listing never becomes an ordinary feed entry merely
        // because an unrelated (possibly very short) feed arrived.
        let candidates = ordinary.union(incoming).union(keep)
        keep.formUnion(merged.values.filter { candidates.contains($0.id) }.sorted {
            let lhs = $0.published ?? .distantPast, rhs = $1.published ?? .distantPast
            return lhs == rhs ? $0.id < $1.id : lhs > rhs
        }.prefix(100).map(\.id))
        let feed = keep
        keep.formUnion(reviewed)
        update.removed = existing.keys.filter { !keep.contains($0) }
        update.changed = keep.compactMap { id in
            guard let item = merged[id], listed.contains(id) != feed.contains(id)
                    || existing[id] != item || (generated.contains(id) && incoming.contains(id))
            else { return nil }
            return item
        }
        if !update.changed.isEmpty {
            let result = try tx.run("""
                UNWIND \(try CypherValue(encoding: update.changed)) AS item
                MATCH (p:Podcast {id: \(show)}) WHERE item.showID = p.id
                MERGE (e:Episode {id: item.id})
                WITH e, item, p WHERE e.showID IS NULL OR e.showID = p.id
                SET e += item, e.published = item.published, e.publisherTags = item.publisherTags,
                    e.publisherFiles = item.publisherFiles,
                    e.seedOwned = CASE WHEN item.id IN \(Array(incoming)) THEN false ELSE e.seedOwned END,
                    e.inFeed = item.id IN \(Array(feed))
                \(SearchRepository.indexEpisode)
                MERGE (p)-[:PUBLISHED]->(e)
                RETURN e.id
                """)
            guard result.count == update.changed.count else { throw CocoaError(.fileReadCorruptFile) }
        }
        if !update.removed.isEmpty {
            // A starter may still own the dormant node after a feed eviction.
            // Keep the publisher evidence and drop only its active resolution.
            try tx.run("""
                MATCH (s:Player), (n:Post)-[r:REFERS_TO]->(e:Episode)
                WHERE n.revision = s.discussion AND e.id IN \(update.removed)
                DELETE r
                """)
            try tx.run("""
                MATCH (s:Player) UNWIND \(update.removed) AS id MATCH (e:Episode {id:id})
                REMOVE e.inFeed WITH e, s WHERE e.pendingSeed IS NULL AND (e.seed IS NULL OR e.seed <> s.seed)
                DETACH DELETE e
                """)
        }
        return keep
    }
}
