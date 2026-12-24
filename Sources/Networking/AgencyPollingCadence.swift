import Foundation
import Combine

/// Scheduling only: no @Published state, no UI invalidations on unchanged polls.
/// Uses monotonic time; failures back off, and access errors pause until retry.
@MainActor
final class AgencyPollingCadence: ObservableObject {
    let interval: TimeInterval
    private let maximum: TimeInterval
    private var failures = 0
    private var nextEligibleAt: TimeInterval = 0
    private var paused = false

    init(interval: TimeInterval, maximum: TimeInterval = 60) {
        self.interval = interval; self.maximum = maximum
    }

    func begin(force: Bool, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        guard force || (!paused && now >= nextEligibleAt) else { return false }
        if force { paused = false }
        nextEligibleAt = now + interval
        return true
    }

    func succeed(now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        failures = 0; paused = false; nextEligibleAt = now + interval
    }

    func fail(accessLost: Bool, now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        failures = min(failures + 1, 6)
        paused = accessLost
        nextEligibleAt = now + min(maximum, interval * pow(2, Double(failures)))
    }

    func reset() { failures = 0; paused = false; nextEligibleAt = 0 }
}
