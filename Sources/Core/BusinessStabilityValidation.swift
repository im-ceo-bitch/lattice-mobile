import Foundation

/// Untrusted wire values must not reach a trapping Dictionary or integer addition.
/// This is a client integrity check, not an authorization or pricing authority.
enum BusinessStabilityValidation {
    static func uniqueNonEmptyIDs(_ ids: [String]) -> Bool {
        ids.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            && Set(ids).count == ids.count
    }

    static func nonnegativeSum(_ values: [Int]) -> Int? {
        var total = 0
        for value in values {
            guard value >= 0 else { return nil }
            let (next, overflow) = total.addingReportingOverflow(value)
            guard !overflow else { return nil }
            total = next
        }
        return total
    }

    static func percentageInteger(_ rate: Double) -> Int? {
        guard rate.isFinite, rate >= 0 else { return nil }
        return Int(exactly: (rate * 100).rounded())
    }
}
