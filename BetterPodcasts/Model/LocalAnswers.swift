import Foundation
import Observation

@MainActor @Observable
final class LocalAnswers {
    enum State: Equatable {
        case idle, working, excerpt(String), filters(SearchIntent), noMatch, refused, interrupted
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

    func ask(_ question: String, context: String) {
        guard !question.isEmpty, !context.isEmpty else { cancel(); return }
        perform { model in
            let text = String(context.prefix(1024))
            let response = try await model.respond(to: String(question.prefix(256)), context: text)
            let answer = response.trimmingCharacters(in: .whitespacesAndNewlines)
            // Show only an exact local sentence. Never render model-authored prose or links.
            var match: String?
            text.enumerateSubstrings(in: text.startIndex..., options: .bySentences) { sentence, _, _, stop in
                if sentence?.trimmingCharacters(in: .whitespacesAndNewlines) == answer {
                    match = sentence
                    stop = true
                }
            }
            return match.map(State.excerpt) ?? .noMatch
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
