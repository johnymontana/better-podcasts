import Foundation
import Relate

actor TranscriptRepository {
    private let store: LibraryStore
    private let client: TranscriptClient
    let directory: URL
    private var writing = Set<String>()

    init(store: LibraryStore, services: AppServices) {
        self.store = store
        client = TranscriptClient(services: services)
        directory = services.downloadsDirectory.deletingLastPathComponent()
            .appending(component: "Transcripts", directoryHint: .isDirectory)
    }

    // One choice per language. Keep publisher order between timed alternatives.
    static func choices(for episode: Episode) -> [PublisherFile] {
        let files = (episode.transcripts ?? []).filter { $0.format != nil }
        var languages = Set<String>()
        return files.sorted { $0.format != .plain && $1.format == .plain }
            .filter { languages.insert($0.language).inserted }
    }

    private func path(_ source: Transcript.Source) -> URL {
        directory.appending(component: source.revision.uuidString)
    }

    private func decode(_ json: String) throws -> Transcript.Source {
        try JSONDecoder().decode(Transcript.Source.self, from: Data(json.utf8))
    }

    // Called once, before exposing the repository. An interrupted move or
    // cleanup leaves an unreferenced file, never a partially visible revision.
    func reconcile() async throws {
        guard FileManager.default.fileExists(atPath: directory.path) else { return }
        let rows = try await store.db.read("""
            MATCH (e:Episode {interacted: true}) WHERE e.transcript IS NOT NULL
            RETURN e.transcript AS source
            """)
        var live = try Set(rows.map { try decode($0.get("source")).revision.uuidString })
        let resumable = try await store.db.read("""
            MATCH (e:Episode {downloaded:true}) WHERE e.transcript IS NULL RETURN e.id AS id
            """)
        for row in resumable { live.insert(draftPath(try row.get("id")).lastPathComponent) }
        for file in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            where !live.contains(file.lastPathComponent) {
            try FileManager.default.removeItem(at: file)
        }
    }

    func source(for id: String) async throws -> Transcript.Source? {
        let row = try await store.db.read("""
            MATCH (e:Episode {id: \(id)}) RETURN e.transcript AS source
            """).first
        return try row?.get("source", as: String?.self).map(decode)
    }

    func read(_ id: String) async throws -> Transcript? {
        guard let source = try await source(for: id) else { return nil }
        let file = try FileHandle(forReadingFrom: path(source))
        defer { try? file.close() }
        guard let bytes = try file.read(upToCount: Transcript.byteLimit + 1),
              bytes.count <= Transcript.byteLimit, bytes.sha256Hex == source.hash else {
            throw CocoaError(.fileReadCorruptFile)
        }
        if let format = source.publisher?.format {
            return Transcript(source: source, cues: try Transcript.parse(bytes, format: format))
        }
        guard source.speechLocale != nil, source.alignedAudio != nil else { throw CocoaError(.fileReadCorruptFile) }
        return Transcript(source: source, cues: try JSONDecoder().decode([Transcript.Cue].self, from: bytes))
    }

    func save(_ episode: Episode, language: String) async throws {
        guard let file = Self.choices(for: episode).first(where: { $0.language == language }),
              let format = file.format else { throw URLError(.unsupportedURL) }
        guard writing.insert(episode.id).inserted else { throw CocoaError(.fileWriteFileExists) }
        defer { writing.remove(episode.id) }
        let bytes = try await client.fetch(file)
        _ = try Transcript.parse(bytes, format: format)
        var source = Transcript.Source(revision: UUID(), publisher: file, hash: bytes.sha256Hex)
        #if DEBUG
        source.alignedAudio = client.services.fixtures?.alignedAudio(for: source.hash)
        #endif
        let prior = try await self.source(for: episode.id)
        try await publish(bytes, source: source, episode: episode)
        if let prior { try? FileManager.default.removeItem(at: path(prior)) }
    }

    func publishSpeech(_ draft: SpeechDraft, episode: Episode) async throws {
        guard !draft.cues.isEmpty, writing.insert(episode.id).inserted else { throw CocoaError(.fileWriteUnknown) }
        defer { writing.remove(episode.id) }
        let bytes = try JSONEncoder().encode(draft.cues)
        let source = Transcript.Source(revision: UUID(), publisher: nil, hash: bytes.sha256Hex,
                                       alignedAudio: draft.audio, speechLocale: draft.locale)
        try await publish(bytes, source: source, episode: episode)
    }

    private func publish(_ bytes: Data, source: Transcript.Source, episode: Episode) async throws {
        guard bytes.count <= Transcript.byteLimit else { throw URLError(.dataLengthExceedsMaximum) }
        let json = String(decoding: try JSONEncoder().encode(source), as: UTF8.self)
        try AppServices.prepareBackupExcludedDirectory(directory)
        try Task.checkCancellation()
        let target = path(source)
        try bytes.write(to: target, options: .atomic)
        do {
            try Task.checkCancellation()
            try await store.db.write { tx in
                try Task.checkCancellation()
                if source.speechLocale != nil {
                    // A concurrent publisher save wins. Check the durable audio
                    // revision too, in the same transaction as publication.
                    guard let media = try tx.run("""
                        MATCH (e:Episode {id: \(episode.id), downloaded:true}) WHERE e.transcript IS NULL
                        RETURN e.media AS media
                        """).first?.get("media", as: String.self),
                          try JSONDecoder().decode(DownloadManifest.self, from: Data(media.utf8)).audio?.revision
                            == source.alignedAudio else { throw IndexJob.ChangedSource() }
                }
                try IndexJob.discardTranscript(episode.id, in: tx)
                let rows = try tx.run("""
                    MATCH (:Podcast {id: \(episode.showID)})-[:PUBLISHED]->(e:Episode {id: \(episode.id)})
                    SET e.transcript = \(json), e.interacted = true
                    RETURN e.id
                    """)
                guard !rows.isEmpty else { throw CocoaError(.fileWriteUnknown) }
            }
        } catch {
            try? FileManager.default.removeItem(at: target)
            throw error
        }
        try? FileManager.default.removeItem(at: draftPath(episode.id))
    }

    func remove(_ id: String) async throws {
        guard writing.insert(id).inserted else { throw CocoaError(.fileWriteFileExists) }
        defer { writing.remove(id) }
        guard let prior = try await source(for: id) else { return }
        try await store.db.write { tx in
            try IndexJob.discardTranscript(id, in: tx)
            try tx.run("MATCH (e:Episode {id: \(id)}) REMOVE e.transcript")
        }
        do { try FileManager.default.removeItem(at: path(prior)) }
        catch CocoaError.fileNoSuchFile { }
    }
}
