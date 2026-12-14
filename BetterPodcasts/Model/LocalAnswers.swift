import Foundation
import Observation

@MainActor @Observable
final class LocalAnswers {
    enum State: Equatable {
        case idle, working, excerpt(String), noMatch, refused, interrupted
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
        cancel()
        refresh()
        guard readiness == .ready, !question.isEmpty, !context.isEmpty else { return }
        state = .working
        request = Task { [weak self, model] in
            guard !Task.isCancelled else { return }
            let result: State
            do {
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
                result = match.map(State.excerpt) ?? .noMatch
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
