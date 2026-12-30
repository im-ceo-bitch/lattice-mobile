import Foundation

/// Presentation-only filter. Published flights remain in the unified iumrah API.
/// No price observation from an offline monitor is presented as an Ignav quote.
enum BusinessFlightSource {
    static func isVisible(_ provider: String) -> Bool {
        provider.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "ignav"
    }
}
