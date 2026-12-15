import Foundation
import Observation

/// Read once with the library identity, before a window or background session is attached.
@MainActor @Observable
final class NetworkPolicy {
    enum State { case online, stopping, offline }
    private(set) var state: State
    var allowsNetwork: Bool { state == .online }

    private let suite: String?
    nonisolated private static let key = "offlineMode"
    @ObservationIgnored private var requests: [UUID: (cancel: () -> Void, drain: () async -> Void)] = [:]

    nonisolated init(suite: String?) {
        self.suite = suite
        let defaults = suite.flatMap(UserDefaults.init(suiteName:)) ?? .standard
        _state = defaults.bool(forKey: Self.key) ? .stopping : .online
    }

    func setOffline(_ offline: Bool) {
        let defaults = suite.flatMap(UserDefaults.init(suiteName:)) ?? .standard
        defaults.set(offline, forKey: Self.key)
        state = offline ? .stopping : .online
        if offline {
            for request in requests.values { request.cancel() }
        }
    }

    func confirmOffline() async {
        guard state == .stopping else { return }
        for request in requests.values { await request.drain() }
        state = .offline
    }

    /// Foreground fetches, including future transcript and model requests, must enter
    /// here before constructing a request. Cancellation follows either owner.
    func request<Value: Sendable>(
        _ operation: @escaping @Sendable () async throws -> Value
    ) async throws -> Value {
        guard allowsNetwork else { throw CancellationError() }
        try Task.checkCancellation()
        let id = UUID()
        let task = Task {
            try Task.checkCancellation()
            return try await operation()
        }
        requests[id] = ({ task.cancel() }, { _ = await task.result })
        defer { requests[id] = nil }
        return try await withTaskCancellationHandler {
            let result = await task.result
            guard !task.isCancelled else { throw CancellationError() }
            try Task.checkCancellation()
            return try result.get()
        } onCancel: {
            task.cancel()
        }
    }
}
