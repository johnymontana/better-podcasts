import Foundation
import Observation

struct AnswerSource: Identifiable, Hashable, Sendable {
    struct Post: Hashable, Sendable {
        let id: Int
        let show: String
        let revision: String
        let author: Int?
        let parent: Int?
        let stance: String
        let contextHash: String
    }

    enum Origin: Hashable, Sendable {
        case post(Post)
        case notes(Episode)
        case passage(Episode, Transcript.Match, Range<Int>?)
    }

    let origin: Origin
    let text: String

    var post: Post? {
        if case .post(let post) = origin { return post }
        return nil
    }

    var id: String {
        switch origin {
        case .post(let post): "post.\(post.id)"
        case .notes(let episode): "notes.\(episode.id)"
        case .passage(let episode, let match, _): "transcript.\(episode.id).\(match.cue)"
        }
    }

    // Keep an exact span, without synthetic ellipses. Do not isolate part of
    // a sentence that might omit a negation. Longer sources remain in Search.
    static func extract(_ text: String, matching term: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if text.utf8.count <= 256 { return text }
        let match = SearchRepository.match(in: text, term: term)?.lowerBound ?? text.startIndex
        var result: String?
        text.enumerateSubstrings(in: text.startIndex..., options: .bySentences) { sentence, range, _, stop in
            guard range.contains(match), let sentence, sentence.utf8.count <= 256 else { return }
            result = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
            stop = true
        }
        return result
    }
}

extension DiscussionRepository {
    // Scope the extra context to a show already matched by visible search.
    // A keyword hit can be a reply, so reserve space for both directions.
    func answerSources(show: String, post: Int, term: String) async throws -> [AnswerSource] {
        let rows = try await store.db.read("""
            MATCH (s:Player), (n:Post)-[m:MENTIONS]->(p:Podcast {id: \(show)})
            WHERE p.catalog = s.catalog AND n.revision = s.discussion AND n.state = 'present'
              AND m.context IS NOT NULL
            RETURN n.id AS id, n.parent AS parent, n.author AS author, m.context AS text,
                   m.stance AS stance, n.revision AS revision
            ORDER BY id
            """)
        let items = try rows.compactMap { row -> AnswerSource? in
            let context = try row.get("text", as: String.self)
            guard let text = AnswerSource.extract(context, matching: term) else { return nil }
            let metadata = try AnswerSource.Post(id: row.get("id"), show: show, revision: row.get("revision"),
                                                 author: row.get("author"), parent: row.get("parent"),
                                                 stance: row.get("stance"), contextHash: Data(context.utf8).sha256Hex)
            return AnswerSource(origin: .post(metadata), text: text)
        }
        guard let first = items.first(where: { $0.post?.id == post }) ?? items.first else { return [] }
        var result = [first]
        func include(_ item: AnswerSource?) {
            if let item, !result.contains(item), result.count < 4 { result.append(item) }
        }
        if let parent = first.post?.parent { include(items.first { $0.post?.id == parent }) }
        include(items.first { $0.post?.stance == "critical" })
        include(items.first { $0.post?.parent == first.post?.id })
        include(items.first { $0.post?.stance == "positive" })
        for item in items.prefix(4) { include(item) }
        return result
    }
}

extension AnswerSource {
    // Reuse the actual filtered hits. In particular, episode-only searches
    // cannot acquire unrelated discussion through the answer path.
    @concurrent
    static func retrieve(page: SearchRepository.Page, passages: [SearchRepository.PassageHit], term: String,
                         discussion: DiscussionRepository?, transcripts: TranscriptRepository?) async -> [AnswerSource] {
        var sources: [AnswerSource] = []
        if let show = page.shows.first(where: { $0.title.localizedStandardCompare(term) == .orderedSame }) {
            sources = (try? await discussion?.answerSources(show: show.id, post: show.commentID, term: term)) ?? []
        } else if let comment = page.comments.first {
            sources = (try? await discussion?.answerSources(show: comment.showID, post: comment.post, term: term)) ?? []
        }
        for hit in page.episodes.lazy.filter({ $0.snippet != nil }).prefix(2) {
            if let text = AnswerSource.extract(hit.episode.summary, matching: term) {
                sources.append(.init(origin: .notes(hit.episode), text: text))
            }
        }
        var seen = Set<String>()
        for hit in passages where seen.insert(hit.episode.id).inserted {
            if Task.isCancelled || seen.count > 2 { break }
            guard let file = try? await transcripts?.read(hit.episode.id),
                  file.source.revision == hit.match.revision, file.cues.indices.contains(hit.match.cue) else { continue }
            let cue = file.cues[hit.match.cue]
            if let text = AnswerSource.extract(cue.text, matching: term) {
                sources.append(.init(origin: .passage(hit.episode, hit.match, cue.range), text: text))
            }
        }
        return sources
    }
}

extension AppModel {
    /// One per presented search. Retry reads the same result snapshot without
    /// reaching back into the live search or its pagination cursor.
    @MainActor @Observable final class AnswerEvidence {
        typealias Read = @MainActor () async throws -> [AnswerSource]

        struct Snapshot {
            let id: UUID
            let sources: [AnswerSource]
        }

        private enum State {
            case idle, loading(UUID, Read), failed(Read), ready(Snapshot)
        }

        private var state = State.idle

        var requestID: UUID? {
            if case .loading(let id, _) = state { return id }
            return nil
        }

        var snapshot: Snapshot? {
            if case .ready(let snapshot) = state { return snapshot }
            return nil
        }

        var failed: Bool {
            if case .failed = state { return true }
            return false
        }

        func reset() { state = .idle }

        func prepare(_ question: AnswerQuestion?, page: SearchRepository.Page,
                     passages: [SearchRepository.PassageHit], term: String, using app: AppModel) {
            guard let question, question.allowsEvidence else { reset(); return }
            begin { try await app.answerSources(page: page, passages: passages, term: term, question: question) }
        }

        func begin(_ read: @escaping Read) {
            state = .loading(UUID(), read)
        }

        func retry() {
            guard case .failed(let read) = state else { return }
            begin(read)
        }

        func load() async {
            guard case .loading(let id, let read) = state else { return }
            let result: State
            do {
                result = .ready(Snapshot(id: id, sources: try await read()))
            } catch {
                result = .failed(read)
            }
            guard !Task.isCancelled, requestID == id else { return }
            state = result
        }

        func invalidate(_ source: AnswerSource, from id: UUID) {
            guard let snapshot, snapshot.id == id else { return }
            state = .ready(Snapshot(id: id, sources: snapshot.sources.filter { $0 != source }))
        }
    }

    func answerSources(page: SearchRepository.Page, passages: [SearchRepository.PassageHit],
                       term: String, question: AnswerQuestion? = nil) async throws -> [AnswerSource] {
        // A recommendation question is about the matched show's discussion.
        // Episode and transcript hits stay in Search, outside its evidence set.
        if let question, let show = question.show {
            guard question.allowsEvidence, page.shows.contains(where: { $0.id == show.id }),
                  let discussion else { return [] }
            // A read error should offer an excerpt retry without paging Search.
            let posts = try await discussion.answerSources(show: show.id, post: show.commentID, term: term)
            return posts.filter { $0.post?.revision == discussionRevision }
        }
        return await AnswerSource.retrieve(page: page, passages: passages, term: term,
                                           discussion: discussion, transcripts: transcripts)
    }

    func isCurrent(_ source: AnswerSource, query: SearchRepository.Query) async -> Bool {
        switch source.origin {
        case .post(let post):
            guard let thread = try? await discussion?.thread(id: post.id),
                  discussionRevision == post.revision, thread.post.state == .present,
                  thread.post.author == post.author, thread.post.parent == post.parent else { return false }
            return thread.mentions.contains { mention in
                guard mention.show == post.show, mention.stance == post.stance,
                      let context = mention.context, context.contains(source.text) else { return false }
                return Data(context.utf8).sha256Hex == post.contextHash
            }
        case .notes(let episode), .passage(let episode, _, _):
            if case .passage(_, let match, _) = source.origin {
                guard let file = try? await transcripts?.read(episode.id),
                      file.source.revision == match.revision, file.cues.indices.contains(match.cue),
                      file.cues[match.cue].text.contains(source.text) else { return false }
            }
            guard let current = try? await episodes?.episode(id: episode.id), current == episode,
                  query.accepts(current, in: library) else { return false }
            return !query.localOnly || downloads.verifiedMedia(for: current) != nil
        }
    }
}
