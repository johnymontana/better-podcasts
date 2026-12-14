import Foundation

/// Only the fixed show prompt and reviewed discussion may use this index.
/// Resolve the selection against today's local cards. No generated or quoted text is stored.
actor SummaryCache {
    struct Version: Equatable, Sendable {
        var variant: String
        var os = ProcessInfo.processInfo.operatingSystemVersionString
        var prompt = "discussion-v1"
        var locale = Locale.current.identifier
    }

    struct Key: Codable, Equatable, Sendable {
        let show: String
        let revision: String
        let digest: String

        init(show: Podcast, sources: [AnswerSource], version: Version) throws {
            self.show = show.id
            guard let revision = sources.first?.post?.revision else { throw CocoaError(.fileReadCorruptFile) }
            self.revision = revision
            // Encode ordered fields, including reply links and exact UTF-8 spans.
            var fields = [show.id, show.title, revision, version.variant, version.os, version.prompt, version.locale]
            for source in sources {
                guard let post = source.post, post.show == show.id, post.revision == revision else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                fields += [source.id, post.stance, post.author.map(String.init) ?? "", post.parent.map(String.init) ?? "",
                           post.contextHash, source.text]
            }
            digest = try JSONEncoder().encode(fields).sha256Hex
        }
    }

    private struct Entry: Codable {
        let key: Key
        let selection: Int
    }

    nonisolated let file: URL
    private let limit: Int
    private let capacity: @Sendable () async -> Int64?

    init(services: AppServices, limit: Int = 64 * 1024,
         capacity: @escaping @Sendable () async -> Int64? = AppServices.freeSpace) {
        file = services.artworkDirectory.deletingLastPathComponent()
            .appending(path: "Summaries", directoryHint: .isDirectory).appending(component: "index.json")
        self.limit = limit
        self.capacity = capacity
    }

    func reconcile(revision: String?, shows: Set<String>) async {
        guard await hasSpace() else { return }
        let entries = read()
        let current = entries.filter { $0.key.revision == revision && shows.contains($0.key.show) }
        if entries.count != current.count { write(current) }
    }

    func selection(for key: Key, count: Int) async -> Int? {
        guard await hasSpace(), !Task.isCancelled else { return nil }
        let entries = read()
        guard let match = entries.first(where: { $0.key.show == key.show }) else { return nil }
        guard match.key == key, (0..<count).contains(match.selection) else {
            write(entries.filter { $0.key.show != key.show })
            return nil
        }
        return match.selection
    }

    func store(_ selection: Int?, for key: Key) async {
        guard await hasSpace(), !Task.isCancelled else { return }
        var entries = read().filter { $0.key.show != key.show }
        if let selection { entries.append(Entry(key: key, selection: selection)) }
        write(entries)
    }

    @discardableResult
    func clear() -> Bool {
        do { try FileManager.default.removeItem(at: file) }
        catch CocoaError.fileNoSuchFile { return true }
        catch { return false }
        return true
    }

    private func hasSpace() async -> Bool {
        guard let free = await capacity(), free < 64 * 1024 * 1024 else { return true }
        clear()
        return false
    }

    private func read() -> [Entry] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        guard let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= limit,
              let data = try? Data(contentsOf: file),
              let entries = try? JSONDecoder().decode([Entry].self, from: data) else {
            clear()
            return []
        }
        return entries
    }

    private func write(_ entries: [Entry]) {
        do {
            var remaining = entries
            while !remaining.isEmpty {
                let data = try JSONEncoder().encode(remaining)
                if data.count <= limit {
                    try AppServices.prepareBackupExcludedDirectory(file.deletingLastPathComponent())
                    try data.write(to: file, options: .atomic)
                    return
                }
                remaining.removeFirst()
            }
        } catch {
            // A missing index is safe. Never leave an older selection on a failed replacement.
        }
        clear()
    }
}
