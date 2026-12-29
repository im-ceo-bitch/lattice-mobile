import Foundation

/// The supplier's ledger is independent of the family's payments. Amounts are
/// in minor units. Paid principal is historical, while refunds reduce net cost.
struct Payables: Decodable, Sendable {
    enum Channel: String, Codable, CaseIterable, Sendable {
        case manual, kepler
        var title: String { self == .manual ? "Самостоятельно" : "iUmrah Pay · тест" }
    }
    enum Account: String, Codable, Sendable {
        case cash, bank
        var title: String { self == .cash ? "Наличные владельца" : "Счёт компании" }
    }
    struct Partner: Decodable, Equatable, Sendable {
        let recipient: String
        let feeBps, fixMinor: Int
        func fee(_ cents: Int) -> Int? {
            guard (0...10_000).contains(feeBps), (0...500_000_000).contains(fixMinor),
                  (1...500_000_000).contains(cents) else { return nil }
            return fixMinor + (cents * feeBps + 9_999) / 10_000
        }
    }
    struct Order: Decodable, Identifiable, Sendable {
        let id, departure, departureName, supplier, supplierName, title, component, currency, mode: String
        let partner: Partner?
        let invoiceID: String?
        let totalMinor, depositMinor, paidMinor, refundedMinor, heldMinor: Int
        let blocked, cancelled, closed: Bool
        var due: Int { cancelled ? 0 : totalMinor - paidMinor - heldMinor }
        var depositDue: Int { min(due, max(0, depositMinor - paidMinor - heldMinor)) }
        var channels: [Channel] {
            guard currency == "USD", !blocked, !closed, !cancelled else { return [] }
            return Channel.allCases.filter { $0 == .manual ? mode != "iumrah" : mode != "manual" && partner != nil }
        }
        var label: String { title + " · " + departureName + " · " + id.suffix(6).uppercased() }
    }
    struct Invoice: Decodable, Identifiable, Sendable {
        let id, supplier, number: String
        let orderIDs: [String]
        let dueDay: Int
        let terms: String?
        let channel: Channel
        let totalMinor, paidMinor, refundedMinor, heldMinor: Int
        var due: Int { totalMinor - paidMinor - heldMinor }
    }
    struct Allocation: Decodable, Identifiable, Sendable {
        let orderID: String
        let amountMinor, refundedMinor: Int
        var id: String { orderID }
    }
    struct Refund: Decodable, Identifiable, Sendable {
        enum Status: String, Decodable, Sendable { case pending, received }
        let id: String
        let amountMinor: Int
        let orderID, reference: String?
        let created: Int
        let status: Status
    }
    struct Payment: Decodable, Identifiable, Sendable {
        enum Status: String, Decodable, Sendable { case preparing, reserved, paid }
        let id, supplier: String
        let channel: Channel
        let account: Account
        let status: Status
        let amountMinor, feeMinor, availableMinor, refundedMinor: Int
        let reference: String?
        let recipient: String
        let created: Int
        let allocations: [Allocation]
        let refunds: [Refund]
        var awaitingRefund: Bool { refunds.contains { $0.status == .pending } }
        func refundable(_ orderID: String?) -> Int {
            guard status == .paid, !awaitingRefund else { return 0 }
            guard let orderID else { return availableMinor }
            guard let line = allocations.first(where: { $0.orderID == orderID }) else { return 0 }
            return line.amountMinor - line.refundedMinor
        }
    }
    let ok: Bool
    let org, uid: String
    let revision, now, bankMinor, cashMinor: Int
    let orders: [Order]
    let invoices: [Invoice]
    let payments: [Payment]
    var today: Int { (now + 10_800) / 86_400 }
    func order(_ id: String) -> Order? { orders.first { $0.id == id } }
    func invoice(_ id: String?) -> Invoice? { invoices.first { $0.id == id } }
    func payment(_ id: String?) -> Payment? { payments.first { $0.id == id } }
    func name(_ supplier: String) -> String { orders.first { $0.supplier == supplier }?.supplierName ?? supplier }

    private static func validText(_ s: String, max: Int) -> Bool {
        !s.isEmpty && s.unicodeScalars.count <= max && s.trimmingCharacters(in: .whitespacesAndNewlines) == s &&
        !s.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) || (0x202A...0x202E).contains($0.value) || (0x2066...0x2069).contains($0.value) }
    }
    func valid(org agency: String, uid actor: String) -> Bool {
        func unique(_ ids: [String]) -> Bool {
            ids.allSatisfy { UUID(uuidString: $0) != nil } && Set(ids.map { $0.lowercased() }).count == ids.count
        }
        guard ok, !org.isEmpty, org == agency, !uid.isEmpty, uid == actor,
              (1...253_402_300_799).contains(now), revision >= 0,
              [bankMinor,cashMinor].allSatisfy({ (0...FinanceAmount.maxMinor).contains($0) }),
              orders.count <= 2000, invoices.count + payments.count <= 4000,
              unique(orders.map(\.id)), unique(invoices.map(\.id)), unique(payments.map(\.id)),
              unique(payments.flatMap { $0.refunds.map(\.id) }) else { return false }
        let channels = Dictionary(uniqueKeysWithValues: invoices.map { ($0.id, $0.channel) })
        let index = Dictionary(uniqueKeysWithValues: orders.map { ($0.id, $0) })
        var outstanding = 0
        for row in orders {
            guard UUID(uuidString: row.departure) != nil, !row.supplier.isEmpty, !row.supplierName.isEmpty,
                  !row.title.isEmpty, ["manual","hybrid","iumrah"].contains(row.mode),
                  (1...FinanceAmount.maxMinor).contains(row.totalMinor),
                  (0...row.totalMinor).contains(row.depositMinor), (0...row.totalMinor).contains(row.paidMinor),
                  (0...row.paidMinor).contains(row.refundedMinor),
                  (0...row.totalMinor-row.paidMinor).contains(row.heldMinor),
                  row.partner.map({ !$0.recipient.isEmpty && $0.fee(1) != nil }) ?? true else { return false }
            if row.currency == "USD" {
                guard row.totalMinor <= Int.max - outstanding else { return false }
                outstanding += row.totalMinor
            }
        }
        var linked = Set<String>()
        for bill in invoices {
            guard (1...25).contains(bill.orderIDs.count), Self.validText(bill.number, max: 64),
                  (0...110_000).contains(bill.dueDay) else { return false }
            var total = 0, paid = 0, held = 0, returned = 0
            for id in bill.orderIDs {
                guard linked.insert(id).inserted, let row = index[id], row.invoiceID == bill.id,
                      row.supplier == bill.supplier, row.currency == "USD" else { return false }
                total += row.cancelled ? row.paidMinor : row.totalMinor
                paid += row.paidMinor
                held += row.heldMinor
                returned += row.refundedMinor
            }
            guard total == bill.totalMinor, paid == bill.paidMinor, held == bill.heldMinor,
                  returned == bill.refundedMinor, held + paid <= total else { return false }
        }
        guard orders.allSatisfy({ ($0.invoiceID != nil) == linked.contains($0.id) }) else { return false }
        var gross: [String:Int] = [:], held: [String:Int] = [:], returned: [String:Int] = [:]
        for p in payments {
            guard (1...500_000_000).contains(p.amountMinor), (0...500_000_000-p.amountMinor).contains(p.feeMinor),
                  (0...p.amountMinor).contains(p.availableMinor), (0...p.amountMinor).contains(p.refundedMinor),
                  (1...now).contains(p.created), !p.recipient.isEmpty, !p.supplier.isEmpty,
                  p.channel == .manual ? p.status == .paid : p.account == .bank,
                  p.account != .cash || p.feeMinor == 0,
                  p.refunds.count <= 128, p.refunds.filter({ $0.status == .pending }).count <= 1,
                  p.allocations.count <= 250, Set(p.allocations.map(\.orderID)).count == p.allocations.count,
                  p.status == .paid || (p.refunds.isEmpty && p.availableMinor == 0) else { return false }
            var allocated = 0, refunded = 0, advanceReturns = 0
            for line in p.allocations {
                guard let row = index[line.orderID], row.supplier == p.supplier,
                      let bill = row.invoiceID, channels[bill] == p.channel,
                      line.amountMinor > 0, line.amountMinor <= p.amountMinor - allocated,
                      (0...line.amountMinor).contains(line.refundedMinor) else { return false }
                let credits = p.refunds.filter { $0.orderID == line.orderID && $0.status == .received }
                guard credits.allSatisfy({ (1...p.amountMinor).contains($0.amountMinor) }),
                      credits.reduce(0, { $0 + $1.amountMinor }) == line.refundedMinor else { return false }
                allocated += line.amountMinor
                if p.status == .paid {
                    gross[row.id, default: 0] += line.amountMinor
                    returned[row.id, default: 0] += line.refundedMinor
                } else { held[row.id, default: 0] += line.amountMinor }
            }
            for item in p.refunds {
                guard (1...p.amountMinor).contains(item.amountMinor), (1...now).contains(item.created),
                      item.orderID.map({ id in p.allocations.contains { $0.orderID == id } }) ?? true else { return false }
                if item.orderID == nil { advanceReturns += item.amountMinor }
                if item.status == .received { refunded += item.amountMinor }
            }
            guard refunded == p.refundedMinor, p.status != .paid || p.availableMinor + allocated + advanceReturns == p.amountMinor else { return false }
        }
        return orders.allSatisfy {
            $0.paidMinor == gross[$0.id, default: 0] && $0.heldMinor == held[$0.id, default: 0] &&
            $0.refundedMinor == returned[$0.id, default: 0]
        }
    }
}

extension Payables {
    enum Action: String, Encodable, Sendable {
        case invoice, `defer`, pay, allocate, retry, reconcile, refund, reconcileRefund
    }
    struct Share: Encodable, Equatable, Sendable {
        let orderID: String
        let amountMinor: Int
    }
    struct Command: Encodable, Identifiable, Sendable {
        let id: String
        let revision: Int
        let action: Action
        var number, terms, invoiceID, supplier, recipient, reference, paymentID, orderID, refundID, statementID: String?
        var dueDay, amountMinor, feeMinor: Int?
        var orderIDs: [String]?
        var channel: Channel?
        var account: Account?
        var allocations: [Share]?
    }
    struct Draft: Identifiable, Sendable {
        let id = UUID().uuidString.lowercased()
        let action: Action
        let supplier: String
        var channel: Channel
        var account: Account = .bank
        var invoiceID: String?
        var paymentID: String?
        var refundID: String?
        var orderID: String?
        var selected: Set<String> = []
        var amounts: [String:String] = [:]
        var day = 0
        var number = ""
        var terms = ""
        var reference = ""
        var amount = ""
        var fee = ""
        var statement = ""
        var advance = false

        var title: String {
            switch action {
            case .invoice: return "Счёт поставщика"
            case .defer: return "Перенести срок"
            case .pay: return advance ? "Аванс поставщику" : "Оплата заказов"
            case .allocate: return "Зачесть аванс"
            case .retry: return "Проверить резерв"
            case .reconcile: return "Сверить перевод"
            case .refund: return "Возврат от поставщика"
            case .reconcileRefund: return "Сверить возврат"
            }
        }
    }

    func choices(_ draft: Draft) -> [Order] {
        orders.filter { row in
            guard row.supplier == draft.supplier, row.channels.contains(draft.channel), row.due > 0 else { return false }
            if draft.action == .invoice { return row.invoiceID == nil }
            return invoice(row.invoiceID)?.channel == draft.channel
        }
    }

    func canDefer(_ bill: Invoice) -> Bool {
        bill.due > 0 && bill.heldMinor == 0 && bill.dueDay < today + 3_650 &&
        bill.orderIDs.allSatisfy { order($0)?.blocked == false } &&
        !payments.contains { p in p.awaitingRefund && p.allocations.contains { bill.orderIDs.contains($0.orderID) } }
    }

    func command(_ d: Draft) -> Command? {
        let manual = d.channel == .manual
        let terms = d.terms.trimmingCharacters(in: .whitespacesAndNewlines)
        let number = d.number.trimmingCharacters(in: .whitespacesAndNewlines)
        let ref = d.reference.trimmingCharacters(in: .whitespacesAndNewlines)
        let statement = d.statement.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let payment = payment(d.paymentID)
        var cmd = Command(id: d.id, revision: revision, action: d.action)
        if d.action == .invoice || d.action == .defer {
            guard (today...today+3650).contains(d.day), terms.isEmpty || Self.validText(terms, max: 200) else { return nil }
            cmd.dueDay = d.day
            cmd.terms = terms.isEmpty ? nil : terms
        }
        if d.action == .invoice {
            let rows = choices(d).filter { d.selected.contains($0.id) }
            guard Set(rows.map(\.supplierName)).count == 1,
                  rows.reduce(0, { $0 + $1.totalMinor }) <= FinanceAmount.maxMinor else { return nil }
            let ids = rows.map(\.id)
            guard Self.validText(number, max: 64), (1...25).contains(ids.count), ids.count == d.selected.count,
                  !invoices.contains(where: { $0.supplier == d.supplier && $0.number.caseInsensitiveCompare(number) == .orderedSame }) else { return nil }
            cmd.orderIDs = ids
            cmd.channel = d.channel
            cmd.number = number
            return cmd
        }
        if d.action == .defer {
            guard let bill = invoice(d.invoiceID), bill.supplier == d.supplier, canDefer(bill),
                  d.day > bill.dueDay, !terms.isEmpty else { return nil }
            cmd.invoiceID = bill.id
            return cmd
        }
        if d.action != .pay {
            guard let payment, payment.supplier == d.supplier, payment.channel == d.channel else { return nil }
            cmd.paymentID = payment.id
        }
        if [.pay, .refund].contains(d.action), manual {
            guard ref.utf8.count <= 64, FinanceAmount.validBankReference(ref) else { return nil }
            cmd.reference = ref
        }
        switch d.action {
        case .pay, .allocate:
            let eligible = choices(d)
            var lines: [Share] = []
            var total = 0
            if !d.advance {
                guard (1...25).contains(d.selected.count) else { return nil }
                for order in eligible where d.selected.contains(order.id) {
                    guard let n = FinanceAmount.cents(d.amounts[order.id] ?? ""), n > 0, n <= order.due else { return nil }
                    lines.append(Share(orderID: order.id, amountMinor: n))
                    total += n
                }
                guard d.selected.count == lines.count else { return nil }
            } else {
                guard d.action == .pay, let n = FinanceAmount.cents(d.amount), n > 0 else { return nil }
                total = n
            }
            guard (1...500_000_000).contains(total) else { return nil }
            cmd.allocations = lines
            if d.action == .allocate {
                guard let payment, payment.status == .paid, !payment.awaitingRefund, total <= payment.availableMinor,
                      Set(payment.allocations.map(\.orderID)).union(d.selected).count <= 250,
                      manual || eligible.filter({ d.selected.contains($0.id) }).allSatisfy({ $0.partner?.recipient == payment.recipient }) else { return nil }
                return cmd
            }
            guard let source = orders.first(where: { $0.supplier == d.supplier && $0.channels.contains(d.channel) }) else { return nil }
            let commission: Int?
            if manual {
                commission = d.account == .cash || d.fee.isEmpty ? 0 : FinanceAmount.cents(d.fee)
                cmd.recipient = source.supplierName
            } else {
                guard let partner = source.partner, d.account == .bank,
                      eligible.filter({ d.selected.contains($0.id) }).allSatisfy({ $0.partner == partner }) else { return nil }
                commission = partner.fee(total)
                cmd.recipient = partner.recipient
            }
            guard let fee = commission, total + fee <= 500_000_000,
                  total + fee <= (d.account == .bank ? bankMinor : cashMinor) else { return nil }
            cmd.amountMinor = total
            cmd.feeMinor = fee
            cmd.supplier = d.supplier
            cmd.channel = d.channel
            cmd.account = d.account
        case .refund:
            guard let payment, let n = FinanceAmount.cents(d.amount), n > 0,
                  n <= payment.refundable(d.orderID),
                  d.orderID.map({ order($0)?.closed == false }) ?? true else { return nil }
            cmd.orderID = d.orderID
            cmd.amountMinor = n
        case .retry:
            guard !manual, payment?.status == .preparing else { return nil }
        case .reconcile, .reconcileRefund:
            guard !manual, AgencyPartnerRules.identifier(statement) else { return nil }
            cmd.statementID = statement
            if d.action == .reconcileRefund {
                guard payment?.refunds.contains(where: { $0.id == d.refundID && $0.status == .pending }) == true else { return nil }
                cmd.refundID = d.refundID
            } else if payment?.status != .reserved { return nil }
        case .invoice, .defer: return nil
        }
        return cmd
    }
}
