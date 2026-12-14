import Foundation
import Observation

@MainActor @Observable
final class LocalAnswers {
    enum State: Equatable {
        case idle, working, excerpt(AnswerSource), filters(SearchIntent), noMatch, refused, interrupted
    }

    private let preferences: UserDefaults
    private let model: any LocalModel
    private static let key = "onDeviceAnswers"
    private(set) var enabled: Bool
    private(set) var readiness: ModelReadiness?
    private(set) var state = State.idle
    @ObservationIgnored private var request: Task<Void, Never>?

    init(preferences: UserDefaults, model: any LocalModel) {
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
        request?.cancel()
        request = nil
        state = .idle
    }

    func ask(_ question: String, sources: [AnswerSource],
             current: @escaping @MainActor (AnswerSource) async -> Bool) {
        guard SearchIntent.fits(question), !question.isEmpty, !sources.isEmpty else { cancel(); return }
        perform { model in
            let snapshot = sources.prefix(8).filter { !$0.text.isEmpty && $0.text.utf8.count <= 256 }
            guard !snapshot.isEmpty else { return .noMatch }
            var excerpts = snapshot.map { AnswerExcerpt(text: $0.text) }
            for (index, source) in snapshot.enumerated() {
                if let parent = source.post?.parent,
                   let other = snapshot.firstIndex(where: { $0.post?.id == parent }) {
                    excerpts[index].replyTo = excerpts[other].key
                }
            }
            let response = try await model.respond(to: question, context: excerpts)
            try Task.checkCancellation()
            // A genuine citation cannot establish that a paraphrase is true.
            // Use the original card, including its text, attribution and destination.
            guard let index = excerpts.firstIndex(where: { $0.key == response.key }),
                  response.quote.utf8.elementsEqual(snapshot[index].text.utf8),
                  response.claim.utf8.elementsEqual(response.quote.utf8),
                  await current(snapshot[index]) else { return .noMatch }
            return .excerpt(snapshot[index])
        }
    }

    func suggestFilters(for draft: SearchIntent, topics: [Topic], catalog: [Podcast]) {
        guard draft.canApply, !draft.query.term.isEmpty else { return }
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
            self.state = result
            self.request = nil
        }
    }
}
