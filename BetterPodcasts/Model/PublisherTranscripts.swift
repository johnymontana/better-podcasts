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
        let live = try Set(rows.map { try decode($0.get("source")).revision.uuidString })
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
              bytes.count <= Transcript.byteLimit, bytes.sha256Hex == source.hash,
              let format = source.publisher.format else { throw CocoaError(.fileReadCorruptFile) }
        return Transcript(source: source, cues: try Transcript.parse(bytes, format: format))
    }

    func save(_ episode: Episode, language: String) async throws {
        guard let file = Self.choices(for: episode).first(where: { $0.language == language }),
              let format = file.format else { throw URLError(.unsupportedURL) }
        guard writing.insert(episode.id).inserted else { throw CocoaError(.fileWriteFileExists) }
        defer { writing.remove(episode.id) }
        let bytes = try await client.fetch(file)
        _ = try Transcript.parse(bytes, format: format)
        let prior = try await source(for: episode.id)
        var source = Transcript.Source(revision: UUID(), publisher: file, hash: bytes.sha256Hex)
        #if DEBUG
        source.alignedAudio = client.services.fixtures?.alignedAudio(for: source.hash)
        #endif
        let json = String(decoding: try JSONEncoder().encode(source), as: UTF8.self)
        try AppServices.prepareBackupExcludedDirectory(directory)
        try Task.checkCancellation()
        let target = path(source)
        try bytes.write(to: target, options: .atomic)
        do {
            try Task.checkCancellation()
            try await store.db.write { tx in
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
        if let prior { try? FileManager.default.removeItem(at: path(prior)) }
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
