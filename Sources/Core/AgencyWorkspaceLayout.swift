/// Tags are stable across layouts. A role change invalidates the membership
/// before a new layout is installed, so the selected root is always available.
enum AgencyWorkspaceLayout {
    static let cash = 5
    static let calendar = 6

    static func tabs(for org: KeplerOrganizations.Organization, standalone: Bool,
                     registryEnabled: Bool) -> [Int] {
        guard standalone, org.legal != "suspended" else { return [0, 4] }
        var work = [Int]()
        if org.canBook { work.append(1) }
        if org.canSell {
            work += [2, 3]
        } else if registryEnabled && org.registryOnly {
            // Read-only members get the summary, never a client directory.
            work.append(2)
        }
        // Reserve one slot each for Home and Management. Extra duties always
        // remain accessible there without making iOS insert a More tab.
        if org.canCollect && org.showsFinance && !org.isPendingOwner && work.count < 3 {
            work.append(cash)
        }
        if org.seesDepartureWork && work.count < 3 { work.append(calendar) }
        return [0] + work + [4]
    }
}

extension KeplerOrganizations.Organization {
    var registryOnly: Bool {
        role == .viewer && !hasExplicitDuties && !isGuide && !isCashier && legal != "suspended"
    }
}
