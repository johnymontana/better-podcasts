import Foundation

struct SpeechDraft: Codable, Sendable {
    let audio: String
    let locale: String
    var cues: [Transcript.Cue] = []
    var boundary: Int { cues.last?.range?.upperBound ?? 0 }

    mutating func append(_ span: SpeechSpan) throws -> Bool {
        guard span.isFinal, !span.range.isEmpty, span.range.lowerBound >= 0, span.range.upperBound > boundary else { return false }
        var text = span.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if span.range.lowerBound <= boundary, let previous = cues.last?.text {
            if text == previous { return false }
            if text.hasPrefix(previous + " ") {
                text = String(text.dropFirst(previous.count + 1))
            }
        }
        guard !text.isEmpty else { return false }
        guard cues.count < 20_000, text.utf8.count <= Transcript.byteLimit else {
            throw URLError(.dataLengthExceedsMaximum)
        }
        cues.append(Transcript.Cue(text: text, range: max(boundary, span.range.lowerBound)..<span.range.upperBound))
        return true
    }
}

extension TranscriptRepository {
    func draftPath(_ id: String) -> URL {
        directory.appending(component: "speech-" + Data(id.utf8).sha256Hex)
    }

    func speechDraft(_ id: String, audio: String, locale: String) throws -> SpeechDraft {
        let file = draftPath(id)
        if FileManager.default.fileExists(atPath: file.path) {
            let handle = try FileHandle(forReadingFrom: file)
            defer { try? handle.close() }
            if let data = try handle.read(upToCount: Transcript.byteLimit + 1), data.count <= Transcript.byteLimit,
               let draft = try? JSONDecoder().decode(SpeechDraft.self, from: data),
               draft.audio == audio, draft.locale == locale {
                return draft
            }
            try FileManager.default.removeItem(at: file)
        }
        return SpeechDraft(audio: audio, locale: locale)
    }

    func checkpoint(_ draft: SpeechDraft, for id: String) throws {
        let data = try JSONEncoder().encode(draft)
        guard data.count <= Transcript.byteLimit else { throw URLError(.dataLengthExceedsMaximum) }
        try AppServices.prepareBackupExcludedDirectory(directory)
        try Task.checkCancellation()
        try data.write(to: draftPath(id), options: .atomic)
    }
}

// A single analyzer session streams one file. Keep the draft off the main
// actor and yield to the shared job runner's pressure checks on each result.
actor SpeechJob: IndexStage {
    private let episode: Episode
    private let url: URL
    private let speech: any SpeechProvider
    private let repository: TranscriptRepository
    private var draft: SpeechDraft
    private let report: @MainActor @Sendable (Int) throws -> Void

    init(episode: Episode, url: URL, speech: any SpeechProvider, repository: TranscriptRepository,
         draft: SpeechDraft, report: @escaping @MainActor @Sendable (Int) throws -> Void) {
        self.episode = episode
        self.url = url
        self.speech = speech
        self.repository = repository
        self.draft = draft
        self.report = report
    }

    func advance(_ progress: IndexProgress) async throws -> IndexProgress {
        try Task.checkCancellation()
        try await report(draft.boundary)
        try await speech.transcribe(url, locale: Locale(identifier: draft.locale), fromMS: draft.boundary) { span in
            try await self.accept(span)
        }
        try Task.checkCancellation()
        try await report(draft.boundary)
        try await repository.publishSpeech(draft, episode: episode)
        var next = progress
        next.cursor = draft.boundary
        next.stage = .ready
        return next
    }

    private func accept(_ span: SpeechSpan) async throws {
        try Task.checkCancellation()
        try await report(draft.boundary)
        guard try draft.append(span) else { return }
        try await repository.checkpoint(draft, for: episode.id)
        try await report(draft.boundary)
    }
}
