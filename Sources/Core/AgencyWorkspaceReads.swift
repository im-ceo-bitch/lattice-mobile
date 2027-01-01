import Foundation

/// Local to one view. A poll that doesn't change data should not emit a
/// SwiftUI state change. A suspended response cannot release a later read.
@MainActor
final class AgencyWorkspaceReads {
    private(set) var generation = UUID()
    private(set) var inFlight = false

    func begin() -> UUID? {
        guard !inFlight else { return nil }
        inFlight = true
        return generation
    }

    func finish(_ key: UUID) {
        guard generation == key else { return }
        inFlight = false
    }

    func invalidate() {
        generation = UUID()
        inFlight = false
    }
}

/// A directory check only reconciles access. Versions, names and brand
/// updates are not role changes and cannot dismiss work in progress.
enum AgencyWorkspaceMembership {
    enum Decision: Equatable { case unchanged, removed, changed }

    static func decision(current: KeplerOrganizations.Organization,
                         incoming: KeplerOrganizations.Organization?) -> Decision {
        guard let incoming, incoming.id == current.id else { return .removed }
        return current.role == incoming.role && current.legal == incoming.legal &&
            current.isPendingOwner == incoming.isPendingOwner &&
            current.hasExplicitDuties == incoming.hasExplicitDuties &&
            current.effectiveDuties == incoming.effectiveDuties &&
            current.membershipWitness == incoming.membershipWitness ? .unchanged : .changed
    }
}

/// A scoped denial can be about one operation. Only a fresh directory response
/// can distinguish that case from a revoked membership or a different role.
struct AgencyMembershipAlert: Sendable {
    let sessionID: UUID
    let organizationID: String
    static let name = Notification.Name("iumrah.business.membership.check")

    @MainActor static func post(sessionID: UUID, organizationID: String) {
        NotificationCenter.default.post(name: name, object: Self(sessionID: sessionID, organizationID: organizationID))
    }
}

/// Owned above the navigation stack, so a presented PDF, form or nested screen
/// cannot suspend revocation checks. Nothing here extends the server lease.
@MainActor
final class AgencyWorkspaceProof {
    enum Result: Equatable { case superseded, confirmed, removed, changed, retry, unavailable }
    private(set) var ticket: UUID?
    private(set) var sessionID: UUID?
    static let visibilityChanged = Notification.Name("iumrah.business.membership.visibility")
    private(set) var mustConfirm = false {
        didSet {
            if oldValue != mustConfirm {
                NotificationCenter.default.post(name: Self.visibilityChanged, object: self)
            }
        }
    }
    private var watched: KeplerOrganizations.Organization?
    private var lastConfirmation: TimeInterval = 0
    private var nextCheck: TimeInterval = 0
    private var mutationDeadline: TimeInterval?
    private var mutationDelay: TimeInterval = 0.5

    func select(_ org: KeplerOrganizations.Organization?, session: UUID,
                now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard let org else {
            if sessionID == session { clear() }
            return
        }
        if let watched, sessionID == session,
           AgencyWorkspaceMembership.decision(current: watched, incoming: org) == .unchanged {
            return // Metadata refreshes never reset the deadline or lift the shield.
        }
        sessionID = session
        watched = org
        ticket = UUID()
        mutationDeadline = nil
        lastConfirmation = now
        nextCheck = now + 60
        mustConfirm = false
    }

    func clear() {
        sessionID = nil
        watched = nil
        ticket = nil
        mutationDeadline = nil
        mustConfirm = false
    }

    func challenge(_ alert: AgencyMembershipAlert) {
        guard alert.sessionID == sessionID, alert.organizationID == watched?.id, !mustConfirm else { return }
        suspend()
    }

    func suspend() {
        guard watched != nil else { return }
        // A response started before the background transition cannot unlock a
        // resumed window, even if the same organization is still selected.
        ticket = UUID()
        mutationDeadline = nil
        nextCheck = 0
        mustConfirm = true
    }

    func delay(now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> TimeInterval {
        max(0, nextCheck - now)
    }

    // The repository cancels directory reads while a scoped write is pending.
    // Retry the read, never the write. Keep resumed windows covered throughout.
    func deferForMutation(_ key: UUID, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        guard key == ticket, watched != nil else { return false }
        if mutationDeadline == nil {
            mutationDeadline = mustConfirm ? now + 8 : min(now + 8, lastConfirmation + 120)
            mutationDelay = 0.5
        }
        guard let mutationDeadline, now < mutationDeadline else { return false }
        nextCheck = min(now + mutationDelay, mutationDeadline)
        mutationDelay = min(2, mutationDelay * 2)
        return true
    }

    func finish(_ key: UUID, directory: [KeplerOrganizations.Organization]?,
                now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Result {
        guard key == ticket, let watched else { return .superseded }
        mutationDeadline = nil
        guard let directory else {
            // One missed passive poll does not discard work. A resumed window
            // cannot show an unverified snapshot, nor may stale data live forever.
            guard !mustConfirm, now - lastConfirmation < 120 else { return .unavailable }
            nextCheck = min(lastConfirmation + 120, now + 30)
            return .retry
        }
        let incoming = directory.first { $0.id == watched.id }
        switch AgencyWorkspaceMembership.decision(current: watched, incoming: incoming) {
        case .removed: return .removed
        case .changed: return .changed
        case .unchanged:
            lastConfirmation = now
            nextCheck = now + 60
            if mustConfirm { mustConfirm = false }
            return .confirmed
        }
    }
}
