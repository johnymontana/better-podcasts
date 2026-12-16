import Foundation
import Observation

extension SearchRepository.Query {
    var answerScope: AnswerQuestion.Scope {
        if seedEpisodeID != nil || seedShowID != nil || showID != nil || localOnly || unfinished
            || maxMinutes != nil || topicIDs.count > 1 || (searchTerm.isEmpty && !topicIDs.isEmpty) {
            return .episodesOnly
        }
        return self == .init(term: term) ? .unfiltered : .filtered
    }
}

/// Resolve a show once, before collecting evidence or deciding whether to cache an answer.
enum AnswerQuestion {
    enum Scope { case unfiltered, filtered, episodesOnly }

    case search(String)
    case recommendation(Podcast, scope: Scope = .unfiltered)

    init(_ text: String, catalog: [Podcast], query: SearchRepository.Query = .init()) {
        if text.hasSuffix("?"), let match = catalog.first(where: {
            Self.recommendation($0).text.localizedCaseInsensitiveCompare(text) == .orderedSame
        }) {
            self = .recommendation(match, scope: query.answerScope)
        } else {
            self = .search(text)
        }
    }

    var text: String {
        switch self {
        case .search(let text): text
        case .recommendation(let show, _): "Why do people like \(show.title)?"
        }
    }

    var show: Podcast? {
        if case .recommendation(let show, _) = self { return show }
        return nil
    }

    // Episode-only filters hide shows and their discussions. They still allow
    // ordinary location questions about matching notes and transcripts.
    var allowsEvidence: Bool {
        if case .recommendation(_, .episodesOnly) = self { return false }
        return true
    }
}

@MainActor @Observable
final class LocalAnswers {
    enum State: Equatable {
        case idle, working, excerpt(AnswerSource), filters(SearchIntent), noMatch, refused, interrupted
    }

    private let preferences: UserDefaults
    private let model: any LocalModel
    private let summaries: SummaryCache?
    private let sleep: @MainActor (Duration) async throws -> Void
    private static let key = "onDeviceAnswers"
    private(set) var enabled: Bool
    private(set) var readiness: ModelReadiness?
    private(set) var state = State.idle
    @ObservationIgnored private var request: Task<Void, Never>?
    @ObservationIgnored private var deadline: Task<Void, Never>?

    init(preferences: UserDefaults, model: any LocalModel, summaries: SummaryCache? = nil,
         sleep: @escaping @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) {
        self.summaries = summaries
        self.sleep = sleep
        self.preferences = preferences
        self.model = model
        enabled = preferences.bool(forKey: Self.key)
        refresh()
    }

    func setEnabled(_ enabled: Bool) {
        self.enabled = enabled
        preferences.set(enabled, forKey: Self.key)
        refresh()
    }

    func refresh() {
        readiness = enabled ? model.readiness : nil
        if readiness != .ready { cancel() }
    }

    func cancel() {
        deadline?.cancel()
        deadline = nil
        request?.cancel()
        request = nil
        state = .idle
    }

    func interrupt() {
        guard state == .working else { return }
        cancel()
        state = .interrupted
    }

    @discardableResult
    func clearSummaries() async -> Bool {
        cancel()
        return await summaries?.clear() ?? true
    }

    func ask(_ question: AnswerQuestion, sources: [AnswerSource],
             current: @escaping @MainActor (AnswerSource) async -> Bool) {
        guard question.allowsEvidence else { cancel(); return }
        let eligible = question.show.map { target in sources.filter { $0.post?.show == target.id } } ?? sources
        guard SearchIntent.fits(question.text), !question.text.isEmpty, !eligible.isEmpty else { cancel(); return }
        perform { [summaries] model in
            let snapshot = eligible.prefix(8).filter { !$0.text.isEmpty && $0.text.utf8.count <= 256 }
            guard !snapshot.isEmpty else { return .noMatch }
            if case .recommendation(let recommendation, .unfiltered) = question, let summaries {
                return try await Self.selectPost(for: recommendation, from: snapshot, using: model,
                                                 summaries: summaries, current: current)
            }
            guard let index = try await Self.select(question.text, from: snapshot, using: model),
                  await current(snapshot[index]) else { return .noMatch }
            return .excerpt(snapshot[index])
        }
    }

    private static func selectPost(for show: Podcast, from posts: [AnswerSource], using model: any LocalModel,
                                   summaries: SummaryCache, current: @MainActor (AnswerSource) async -> Bool) async throws -> State {
        let version = model.summaryVersion
        let key = try SummaryCache.Key(show: show, sources: posts, version: version)
        let cached = await summaries.selection(for: key, count: posts.count)
        try Task.checkCancellation()
        let index: Int?
        if let cached { index = cached }
        else { index = try await Self.select(AnswerQuestion.recommendation(show).text, from: posts, using: model) }
        guard let index else { return .noMatch }
        for source in posts {
            try Task.checkCancellation()
            guard await current(source) else {
                await summaries.store(nil, for: key)
                return .noMatch
            }
        }
        try Task.checkCancellation()
        guard model.summaryVersion == version, model.readiness == .ready else { return .interrupted }
        if cached == nil { await summaries.store(index, for: key) }
        return .excerpt(posts[index])
    }

    private static func select(_ question: String, from sources: [AnswerSource],
                               using model: any LocalModel) async throws -> Int? {
        var snapshot = sources[...]
        for attempt in 0...1 {
            try Task.checkCancellation()
            var excerpts = snapshot.map { AnswerExcerpt(text: $0.text) }
            for (index, source) in snapshot.enumerated() {
                if let parent = source.post?.parent,
                   let other = snapshot.firstIndex(where: { $0.post?.id == parent }) {
                    excerpts[index].replyTo = excerpts[other].key
                }
            }
            do {
                let response = try await model.respond(to: question, context: excerpts)
                try Task.checkCancellation()
                // Require the original span, including negations. Never display model prose.
                guard let index = excerpts.firstIndex(where: { $0.key == response.key }),
                      response.quote.utf8.elementsEqual(snapshot[index].text.utf8),
                      response.claim.utf8.elementsEqual(response.quote.utf8) else { return nil }
                return index
            } catch ModelFailure.contextOverflow where attempt == 0 && snapshot.count > 1 {
                snapshot = snapshot.prefix(snapshot.count / 2)
            }
        }
        return nil
    }

    func suggestFilters(for draft: SearchIntent, topics: [Topic], catalog: [Podcast]) {
        guard draft.canApply, !draft.query.term.isEmpty else { cancel(); return }
        perform { model in
            let suggestion = try await model.suggestFilters(for: draft.query.term)
            guard let result = draft.applying(suggestion, topics: topics, catalog: catalog) else { return .noMatch }
            return .filters(result)
        }
    }

    private func perform(_ operation: @escaping @MainActor (any LocalModel) async throws -> State) {
        cancel()
        refresh()
        guard readiness == .ready else { return }
        state = .working
        deadline = Task { [weak self, sleep] in
            do { try await sleep(GenerationBudget.deadline) } catch { return }
            if !Task.isCancelled { self?.interrupt() }
        }
        request = Task { [weak self, model] in
            guard !Task.isCancelled else { return }
            let result: State
            do {
                result = try await operation(model)
            } catch ModelFailure.unavailable(let status) {
                guard !Task.isCancelled, let self, self.enabled else { return }
                self.readiness = status
                self.cancel()
                return
            } catch ModelFailure.refused {
                result = .refused
            } catch {
                result = .interrupted
            }
            guard !Task.isCancelled, let self, self.enabled else { return }
            self.refresh()
            guard self.readiness == .ready else { return }
            self.deadline?.cancel()
            self.deadline = nil
            self.state = result
            self.request = nil
        }
    }
}
