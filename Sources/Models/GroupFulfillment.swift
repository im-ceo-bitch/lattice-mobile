import Foundation

/// The supplier, the invoice and the traveler's documents are independent proofs.
/// Never infer a confirmation from an employee finishing a task or from a payment.
struct GroupFulfillment: Decodable, Equatable, Sendable {
    typealias Work = AgencyDepartureWork

    let ok: Bool
    let org, uid, departure, name, currency: String
    let phase: DepartureClose.Phase
    let witness: String
    let now, budgetMinor, limitMinor, bankMinor, committedMinor, neededMinor: Int
    let ready: Bool
    let people, assigned: Int
    let services: [Service]

    struct Service: Decodable, Equatable, Identifiable, Sendable {
        let groupID, groupName: String
        let component: Work.Component
        let assignee: String?
        let dueDay: Int?
        let people, covered, documents: Int
        let required, confirmed: Bool
        let orders: [Order]
        var id: String { groupID + "/" + component.rawValue }

        var proof: JourneyWork.Filter? {
            switch component {
            case .flight: return .ticket
            case .hotel: return .voucher
            case .visa: return .visa
            default: return nil
            }
        }

        var complete: Bool {
            confirmed && assignee != nil && (proof == nil || documents == people) &&
                !orders.isEmpty && orders.allSatisfy { $0.issue == .ready }
        }

        var summary: String {
            if assignee == nil { return "Назначьте сотрудника" }
            if orders.isEmpty { return required ? "Нужен заказ" : "Группа пока без участников" }
            if let issue = orders.first(where: { $0.issue != .ready })?.issue { return issue.title }
            if !confirmed { return "Нужно подтверждение" }
            if proof != nil && documents < people { return "Нужны документы" }
            return "Оформлено"
        }
    }

    enum Issue: String, Decodable, Sendable {
        case unassigned, assignment, missing, currency, manual, supplier, limit, price, cancellation,
             funds, expired, quote, confirmation, cancelPending, deposit, payment, quantity,
             documents, ready, eligible, channel, deadline, plan, policy

        var title: String {
            switch self {
            case .assignment, .unassigned: return "Назначьте сотрудника"
            case .missing: return "Нужен заказ"
            case .currency: return "Нужен тариф в USD"
            case .manual: return "Нужен заказ через iUmrah"
            case .supplier: return "Проверьте поставщика"
            case .limit: return "Проверьте лимит"
            case .price: return "Цена выросла"
            case .cancellation: return "Проверьте условия отмены"
            case .funds: return "Недостаточно средств"
            case .expired: return "Срок истёк"
            case .quote: return "Ждём предложение"
            case .confirmation: return "Ждём подтверждение"
            case .cancelPending: return "Идёт отмена"
            case .deposit: return "Внесите предоплату"
            case .payment: return "Сверьте оплату"
            case .quantity: return "Проверьте количество"
            case .documents: return "Выдайте документы"
            case .ready: return "Оформлено"
            case .eligible: return "Можно отправить"
            case .channel: return "Платёжный канал недоступен"
            case .deadline: return "Проверьте срок"
            case .plan: return "Обновите план"
            case .policy: return "Нужно покрытие всей квоты"
            }
        }
    }

    struct Order: Decodable, Equatable, Identifiable, Sendable {
        let id, status, supplierName, title, currency: String
        let reference: String?
        let totalMinor, initialMinor, depositMinor, paidMinor, feeMinor, paymentAt, cancelAt: Int
        let expires: Int?
        let approved: Bool
        let issue: Issue

        func reviewable(at time: Int) -> Bool {
            (status == "held" || status == "quoted") && currency == "USD" && (expires.map { time < $0 } ?? true)
        }

        func nextChange(after time: Int) -> Int? {
            [paymentAt, cancelAt, expires ?? 0].filter { $0 > time }.min()
        }

        func needsApproval(at time: Int) -> Bool {
            reviewable(at: time) && !approved && (issue == .price || issue == .cancellation)
        }

        var valid: Bool {
            guard UUID(uuidString: id) != nil, !supplierName.isEmpty, !title.isEmpty,
                  ["held", "pending", "requested", "quoted", "confirmed", "cancelPending", "recorded", "expired"].contains(status),
                  Work.currencies.contains(currency),
                  [totalMinor,initialMinor,feeMinor].allSatisfy(GroupFulfillment.amount),
                  (0...totalMinor).contains(depositMinor), (0...totalMinor).contains(paidMinor),
                  (0...253_402_300_799).contains(paymentAt), (0...253_402_300_799).contains(cancelAt),
                  expires.map({ (1...253_402_300_799).contains($0) }) ?? true else { return false }
            if issue == .ready { return status == "confirmed" && reference?.isEmpty == false }
            return true
        }
    }

    private static func amount(_ v: Int) -> Bool { (0...9_007_199_254_740_991).contains(v) }

    func valid(org: String, uid: String, departure: String) -> Bool {
        guard ok, !org.isEmpty, !uid.isEmpty, self.org == org, self.uid == uid,
              UUID(uuidString: departure) != nil, self.departure == departure.uppercased(),
              witness.utf8.count == 64, witness.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              (1...253_402_300_799).contains(now), Work.currencies.contains(currency),
              [budgetMinor, limitMinor, bankMinor, committedMinor, neededMinor].allSatisfy(Self.amount),
              (0...1000).contains(people), (0...people).contains(assigned), services.count <= 400,
              Set(services.map(\.id)).count == services.count else { return false }
        var orders = Set<String>()
        for service in services {
            guard UUID(uuidString: service.groupID) != nil, !service.groupName.isEmpty,
                  service.component != .cash, service.component != .sales,
                  (0...1000).contains(service.people), (0...service.people).contains(service.documents),
                  service.covered >= 0, service.dueDay.map({ (0...100000).contains($0) }) ?? true,
                  service.orders.allSatisfy({ $0.valid && orders.insert($0.id).inserted }),
                  orders.count <= 500 else { return false }
            if service.confirmed && !service.orders.contains(where: { $0.status == "confirmed" && $0.reference?.isEmpty == false }) {
                return false
            }
        }
        return !ready || (people > 0 && assigned == people && services.contains(where: \.required) &&
            services.filter(\.required).allSatisfy { $0.confirmed && ($0.proof == nil || $0.documents == $0.people) })
    }

    var canDecide: Bool { phase == .planned && currency == "USD" }

    var eligible: [Order] {
        services.flatMap(\.orders).filter { $0.issue == .eligible && $0.reviewable(at: now) }
    }

    /// Identifiers and a server projection stamp only. The server re-reads the
    /// policy and quote, including fees and cancellation dates, before writing.
    struct Command: Identifiable, Encodable, Sendable {
        enum Action: String, Encodable, Sendable { case limit, approve, run }
        let id: String
        let witness: String
        let action: Action
        let limitMinor: Int?
        let orderID: String?

        init?(_ snapshot: GroupFulfillment, action: Action, limit: String? = nil, orderID: String? = nil) {
            id = UUID().uuidString.lowercased()
            witness = snapshot.witness
            self.action = action
            limitMinor = limit.flatMap(Work.parseBudget)
            self.orderID = orderID
            guard limit == nil || limitMinor != nil, valid(for: snapshot, now: snapshot.now) else { return nil }
        }

        func valid(for data: GroupFulfillment, now: Int) -> Bool {
            guard data.canDecide, data.witness == witness else { return false }
            switch action {
            case .limit:
                guard let limitMinor, orderID == nil else { return false }
                return limitMinor >= data.committedMinor && limitMinor <= data.budgetMinor && limitMinor != data.limitMinor
            case .approve:
                guard let orderID, limitMinor == nil else { return false }
                return data.services.contains { item in
                    item.orders.contains { order in
                        order.id == orderID && order.needsApproval(at: now) &&
                            (order.nextChange(after: data.now) ?? Int.max) > now
                    }
                }
            case .run:
                let submitted = data.eligible
                return orderID == nil && limitMinor == nil && data.limitMinor > 0 &&
                    !submitted.isEmpty && submitted.allSatisfy {
                        $0.reviewable(at: now) && ($0.nextChange(after: data.now) ?? Int.max) > now
                    }
            }
        }
    }
}
