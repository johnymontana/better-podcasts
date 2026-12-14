import XCTest

func milliseconds(_ start: DispatchTime) -> Double {
    Double(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1_000_000
}

// Only fixed metric names and integer values enter the scheduled summary.
@MainActor
func recordBaseline(_ metric: String, value: Int) {
    XCTContext.runActivity(named: "BP_METRIC \(metric) \(value)") { _ in }
}

@MainActor @discardableResult
func recordBaseline(_ metric: String, since start: DispatchTime) -> Int {
    let elapsed = Int(milliseconds(start))
    recordBaseline(metric, value: elapsed)
    return elapsed
}
