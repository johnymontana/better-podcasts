import Foundation
import Relate

extension IndexJob {
    // The saved revision is a job of its own. One checked batch and its cursor
    // become searchable together, without rebuilding notes after every save.
    func indexTranscripts(_ repository: TranscriptRepository, selected: [String],
                          paused: @Sendable () async -> Bool = { false }) async throws {
        let rows = try await store.db.read("""
            MATCH (s:Player), (p:Podcast)-[:PUBLISHED]->(e:Episode {interacted:true})
            WHERE p.catalog = s.catalog AND e.transcript IS NOT NULL AND coalesce(e.passagesDone,false) = false
            RETURN e.id AS id, e.transcript AS source, coalesce(e.passageCursor,0) AS cursor,
                CASE WHEN e.id IN \(selected) AND e.downloaded = true THEN 0
                     WHEN e.downloaded = true THEN 1 WHEN e.id IN \(selected) THEN 2 ELSE 3 END AS priority
            ORDER BY priority, id LIMIT \(cap)
            """)
        var unreadable = false
        for row in rows {
            try Task.checkCancellation()
            if await paused() { return }
            let id: String = try row.get("id")
            let source: String = try row.get("source")
            let cursor: Int = try row.get("cursor")
            let document: Transcript
            do {
                guard let saved = try await repository.read(id) else { continue }
                document = saved
            } catch is CocoaError {
                // A missing saved file must not starve other documents.
                unreadable = true
                continue
            }
            let revision = document.source.revision.uuidString
            let windows = try document.windows()
            var progress = IndexProgress(revision: revision, stage: .transcripts, attempts: 1, cursor: cursor,
                                         total: windows.count, stopped: false, vectorTotal: nil)
            let stage = TranscriptStage(job: self, id: id, source: source, windows: windows)
            while !progress.complete {
                try Task.checkCancellation()
                if await paused() { return }
                progress = try await stage.advance(progress)
                if progress.stopped { return }
            }
        }
        if unreadable { throw CocoaError(.fileReadCorruptFile) }
    }

    private struct TranscriptStage: IndexStage {
        let job: IndexJob
        let id: String
        let source: String
        let windows: [Transcript.Window]

        func advance(_ progress: IndexProgress) async throws -> IndexProgress {
            try await job.store.db.write { tx in
                var next = progress
                guard let current = try tx.run("""
                    MATCH (e:Episode {id:\(id), transcript:\(source)})
                    RETURN coalesce(e.passageCursor,0) AS cursor
                    """).first?.get("cursor", as: Int.self) else { throw ChangedSource() }
                // Another delivery may have finished the same range.
                if current >= windows.count {
                    next.stage = .ready
                    return next
                }
                var room = job.cap - (try IndexJob.usage(in: tx)).passages
                // Notes have a searchable publisher fallback. Restore the
                // least-prioritized ones before a full index can exclude a
                // listener's explicitly saved transcript. Leave staged jobs alone.
                if room == 0 {
                    let reclaimed = try tx.run("""
                        MATCH (owner:Player), (j:IndexJob {kind:'notes', stage:'ready'}),
                            (e:Episode)-[:HAS_PASSAGE]->(d:Passage {kind:'notes'})
                        WHERE d.revision = owner.notesRevision
                        WITH owner,e,d ORDER BY coalesce(e.downloaded,false), coalesce(e.saved,false),
                            e.published, e.id LIMIT \(min(job.batchSize, windows.count - current))
                        SET e.searchNotesV1 = substring(coalesce(e.summary,''),0,4096),
                            owner.noteIndex = \(UUID().uuidString)
                        DETACH DELETE d RETURN 1 AS deleted
                        """)
                    room = reclaimed.count
                }
                guard room > 0 else {
                    next.stopped = true
                    return next
                }
                let end = min(current + min(room, job.batchSize), windows.count)
                let batch = try CypherValue(encoding: Array(windows[current..<end]))
                try Task.checkCancellation()
                try tx.run("""
                    MATCH (e:Episode {id:\(id)})
                    SET e.passageCursor = \(end), e.passagesDone = \(end == windows.count),
                        e.passageRevision = \(progress.revision)
                    WITH e UNWIND \(batch) AS item
                    CREATE (e)-[:HAS_PASSAGE]->(d:Passage)
                    SET d += item, d.kind = 'transcript', d.sourceID = e.id, d.revision = e.passageRevision,
                        d.id = 'transcript:' + e.passageRevision + ':' + toString(item.ordinal)
                    """)
                next.cursor = end
                if end == windows.count { next.stage = .ready }
                return next
            }
        }
    }

    static func discardTranscript(_ id: String, in tx: Transaction) throws {
        try tx.run("MATCH (v:EnglishVector {kind:'transcript', sourceID:\(id)}) DELETE v")
        try tx.run("MATCH (e:Episode {id:\(id)})-[:HAS_PASSAGE]->(d:Passage {kind:'transcript'}) DETACH DELETE d")
        try tx.run("MATCH (e:Episode {id:\(id)}) REMOVE e.passageCursor, e.passageRevision, e.passagesDone")
    }
}
