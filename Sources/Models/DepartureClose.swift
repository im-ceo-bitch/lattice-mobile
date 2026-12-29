import Foundation

/// One server projection, scoped to the current organization, actor and departure.
/// The stamp covers mutable dependencies outside the lifecycle revision.
struct DepartureClose: Decodable, Equatable, Sendable {
    enum Phase: String, Decodable, Sendable {
        case planned, gathering, departed, returned, closed
        var title: String {
            switch self {
            case .planned: return "По плану"
            case .gathering: return "Идёт сбор"
            case .departed: return "Группа в пути"
            case .returned: return "Группа вернулась"
            case .closed: return "Расчёты закрыты"
            }
        }
        var next: Action {
            switch self {
            case .planned: return .gather
            case .gathering: return .depart
            case .departed: return .return
            case .returned: return .close
            case .closed: return .reopen
            }
        }
    }

    enum Action: String, Codable, Sendable {
        case gather, depart, `return`, close, reopen, regroup, dispute, refundDue, resolve
        var financial: Bool { self != .gather && self != .depart && self != .return }
        var opensIssue: Bool { self == .dispute || self == .refundDue }
        var title: String {
            switch self {
            case .gather: return "Начать сбор"
            case .depart: return "Подтвердить отправление"
            case .return: return "Подтвердить возвращение"
            case .close: return "Закрыть расчёты"
            case .regroup: return "Вернуть к подготовке"
            case .reopen: return "Открыть расчёты заново"
            case .dispute: return "Открыть спор"
            case .refundDue: return "Отметить возврат"
            case .resolve: return "Подтвердить решение"
            }
        }
    }

    struct Issue: Decodable, Equatable, Identifiable, Sendable {
        let id, note: String
        let kind: Action
        let saleID: String?
        let amountMinor, created: Int
    }

    struct Invoice: Decodable, Equatable, Identifiable, Sendable {
        let id, note: String
        let remainingMinor: Int
    }

    struct Debt: Decodable, Equatable, Identifiable, Sendable {
        let saleID: String
        let dueMinor: Int
        var id: String { saleID }
    }

    struct History: Decodable, Equatable, Identifiable, Sendable {
        let id, actorID, note: String
        let action: Action
        let created: Int
        let amountMinor, paidMinor, expenseMinor, profitMinor: Int?
        let reference: String?

        func valid(owner: Bool) -> Bool {
            guard UUID(uuidString: id) != nil, !actorID.isEmpty, created > 0, !note.isEmpty,
                  owner || !action.financial, (amountMinor != nil) == action.opensIssue,
                  reference == nil || action.opensIssue || action == .resolve,
                  reference.map({ UUID(uuidString: $0) != nil }) ?? true else { return false }
            if action == .close {
                guard let paidMinor, let expenseMinor, let profitMinor,
                      DepartureClose.validMoney(paidMinor), DepartureClose.validMoney(expenseMinor) else { return false }
                return profitMinor == paidMinor - expenseMinor
            }
            return paidMinor == nil && expenseMinor == nil && profitMinor == nil
        }
    }

    struct Finance: Decodable, Equatable, Sendable {
        let currency: String
        let sales, paidSales, totalMinor, paidMinor, dueMinor, refundedMinor: Int
        let expenseMinor, payableMinor, profitMinor, openInvoices, pendingCash, uncounted: Int
        let review, reconcile: Bool
        let saleIDs: [String]
        func bookingCode(_ id: String) -> String {
            let code = id.suffix(8)
            if saleIDs.contains(where: { $0 != id && $0.hasSuffix(code) }) { return id.uppercased() }
            return code.uppercased()
        }
        let issues: [Issue]
        let invoices: [Invoice]
        let debts: [Debt]

        var reconciled: Bool {
            dueMinor == 0 && payableMinor == 0 && openInvoices == 0 && pendingCash == 0
                && !review && !reconcile && sales > 0 && sales == paidSales
                && uncounted == 0 && issues.isEmpty && debts.isEmpty && invoices.isEmpty
        }

        var valid: Bool {
            guard currency == "USD", sales >= 0, (0...sales).contains(paidSales),
                  openInvoices >= 0, pendingCash >= 0, uncounted >= 0,
                  saleIDs.count == min(sales, 1_000), Set(saleIDs).count == saleIDs.count,
                  saleIDs.allSatisfy({ UUID(uuidString: $0) != nil && $0 == $0.lowercased() }),
                  [totalMinor, dueMinor, refundedMinor, expenseMinor, payableMinor].allSatisfy(DepartureClose.validMoney),
                  (-9_007_199_254_740_991...9_007_199_254_740_991).contains(paidMinor),
                  reconcile || (paidMinor >= 0 && paidMinor + dueMinor == totalMinor),
                  profitMinor == paidMinor - expenseMinor - payableMinor,
                  Set(issues.map(\.id)).count == issues.count, Set(debts.map(\.id)).count == debts.count,
                  Set(invoices.map(\.id)).count == invoices.count else { return false }
            return issues.allSatisfy {
                UUID(uuidString: $0.id) != nil && $0.kind.opensIssue && (1...500_000_000).contains($0.amountMinor)
                    && $0.created > 0 && !$0.note.isEmpty && ($0.saleID.map { UUID(uuidString: $0) != nil } ?? true)
            } && debts.allSatisfy {
                UUID(uuidString: $0.id) != nil && $0.dueMinor > 0 && $0.dueMinor <= dueMinor
            } && invoices.allSatisfy {
                !$0.id.isEmpty && $0.remainingMinor > 0 && $0.remainingMinor <= payableMinor
            }
        }
    }

    let ok: Bool
    let org, uid, id, name, mode: String
    let isOwner: Bool
    let revision: Int
    let stamp: String
    let phase: Phase
    let startDay, endDay, people, verified, assigned, present, issues: Int
    let tickets, vouchers, visas, openTasks, unassigned, groups, scheduled: Int
    let blockers: [String]
    let financial: Finance?
    let history: [History]

    private static func validMoney(_ value: Int) -> Bool { (0...9_007_199_254_740_991).contains(value) }

    func valid(organization: String, actor: String, departure: String, owner: Bool) -> Bool {
        guard ok, org == organization, uid == actor, !org.isEmpty, !uid.isEmpty,
              UUID(uuidString: id) != nil, id == departure.uppercased(), AgencyDepartureWork.Mode(rawValue: mode) != nil,
              revision >= 0, stamp.utf8.count == 64, stamp.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              (0...100_000).contains(startDay), (startDay...100_000).contains(endDay),
              people >= 0, groups >= 0, (0...groups).contains(scheduled),
              openTasks >= 0, unassigned >= 0,
              [verified, assigned, present, issues, tickets, vouchers, visas].allSatisfy({ (0...people).contains($0) }),
              Set(history.map(\.id)).count == history.count, history.allSatisfy({ $0.valid(owner: owner) }),
              isOwner == owner, isOwner == (financial != nil) else { return false }
        return financial?.valid ?? true
    }

    func allows(_ action: Action, issueID: String? = nil) -> Bool {
        guard !action.financial || (isOwner && financial != nil) else { return false }
        if action == .regroup { return mode == "iumrah" && phase == .gathering }
        if action.opensIssue { return phase != .closed }
        if action == .resolve {
            return phase != .closed && financial?.issues.contains(where: { $0.id == issueID }) == true
        }
        return action == phase.next && blockers.isEmpty && (action != .close || financial?.reconciled == true)
    }

    struct Change: Encodable, Equatable, Sendable {
        let id: String
        let action: Action
        let revision: Int
        let stamp, note: String
        let amountMinor: Int?
        let reference: String?

        init?(snapshot: DepartureClose, action: Action, note: String, amount: String = "", reference: String = "") {
            let text = note.trimmingCharacters(in: .whitespacesAndNewlines)
            let ref = reference.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard snapshot.allows(action, issueID: ref), (3...160).contains(text.unicodeScalars.count),
                  !text.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { return nil }
            if action.opensIssue {
                guard let cents = FinanceAmount.cents(amount), cents > 0,
                      ref.isEmpty || snapshot.financial?.saleIDs.contains(ref) == true else { return nil }
                amountMinor = cents
            } else {
                guard amount.isEmpty, ref.isEmpty || action == .resolve else { return nil }
                amountMinor = nil
            }
            self.id = UUID().uuidString.lowercased()
            self.action = action
            revision = snapshot.revision
            stamp = snapshot.stamp
            self.note = text
            self.reference = ref.isEmpty ? nil : ref
        }
    }
}
