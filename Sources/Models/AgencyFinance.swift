import Foundation

struct AgencyFinance: Decodable, Equatable, Sendable {
    let ok: Bool
    let org, uid, mode: String
    let revision, now: Int
    let owner, cashier, canCollect, canRequest: Bool
    let totals: Totals?
    // Actor-specific projection of reserved practice sales. It is never a source
    // of funds for a cash, transfer, reconciliation or settlement command.
    let sandbox: SandboxSummary?
    let members: [Member]
    let accounts: [Account]
    let groups: [GroupRow]
    let sales: [Sale]
    let pending, entries: [Entry]
    let moreEntries, moreSales, morePending: Bool

    let shift: Shift
    let pockets: [Pocket]?
    let checks: [Check]?
    let recentDays: [Day]?

    struct SandboxSummary: Decodable, Equatable, Sendable {
        let revision, bookings, closed: Int
        let totalMinor, cashMinor, onlineMinor, dueMinor: Int
        let directMinor, platformMinor, feeMinor: Int

        var valid: Bool {
            let amounts = [totalMinor, cashMinor, onlineMinor, dueMinor, directMinor, platformMinor, feeMinor]
            guard revision >= 0, bookings >= 0, closed >= 0, closed <= bookings,
                  amounts.allSatisfy({ (0...FinanceAmount.maxMinor).contains($0) }),
                  totalMinor - dueMinor == cashMinor + onlineMinor,
                  closed < bookings || dueMinor == 0 else { return false }
            return bookings > 0 || amounts.allSatisfy { $0 == 0 }
        }
    }

    struct Day: Decodable, Equatable, Sendable {
        let day, receivedMinor, refundedMinor, expenseMinor: Int
        var supplierRefundMinor: Int? = nil
    }

    struct Pocket: Decodable, Equatable, Sendable {
        let account, currency: String
        let amountMinor, bookMinor, pendingMinor, pendingBookMinor: Int
    }
    struct Check: Decodable, Equatable, Sendable {
        let account: String
        let changed: Int?
        let balanced, dirty: Bool
        let note: String
        let differenceMinor: Int
        let discrepancies: [Discrepancy]
    }
    struct Discrepancy: Decodable, Equatable, Sendable {
        let currency: String
        let expectedMinor, actualMinor: Int
    }

    struct Shift: Decodable, Equatable, Sendable {
        let since: Int?
        let openingMinor, incomingMinor, outgoingMinor, expectedMinor: Int
    }
    struct Totals: Decodable, Equatable, Sendable {
        let salesMinor, receivedMinor, refundedMinor, dueMinor, expenseMinor, bankMinor, cashMinor: Int
        let payableMinor, openingMinor: Int
        let paidGroups, partialGroups, unpaidGroups: Int
        let dayMinor, weekMinor, monthMinor: Int
    }
    struct Member: Decodable, Equatable, Identifiable, Sendable {
        let id, label, role: String
        let cashier: Bool
    }
    struct Account: Decodable, Equatable, Identifiable, Sendable {
        let id: String
        let canOpen, canRecover: Bool
        let balanceMinor, pendingMinor: Int
    }
    struct GroupRow: Decodable, Equatable, Identifiable, Sendable {
        let id, title: String
        let startDay, party, count, paidCount, totalMinor, paidMinor, dueMinor, expenseMinor: Int
        let manual: Bool?
        var hybrid: Bool? = nil
        var iumrah: Bool? = nil
        var phase: String? = nil
    }
    struct Sale: Decodable, Equatable, Identifiable, Sendable {
        let id, groupID, title, actor: String
        let startDay, party, totalMinor, paidMinor, dueMinor: Int
        let requestID: String?
        let requestedMinor: Int?
        var phase: String? = nil
    }
    struct Entry: Decodable, Equatable, Identifiable, Sendable {
        let id, kind, actor, note: String
        let expectedMinor: Int?
        let seq, created, amountMinor: Int
        let saleID, groupID, source, target, reference: String?
        let currency, bankReference, splitID: String?
        let nativeMinor, rateMicros: Int?
        let discrepancies: [Discrepancy]?
    }
}

struct FinanceCommand: Encodable, Equatable, Sendable {
    let id = UUID().uuidString.lowercased()
    let revision: Int
    let kind: String
    var amountMinor: Int = 0
    var note: String = ""
    var saleID: String? = nil
    var groupID: String? = nil
    var reference: String? = nil
    var target: String? = nil
    var source: String? = nil
    var currency: String? = nil
    var nativeMinor: Int? = nil
    var rateMicros: Int? = nil
    var bankReference: String? = nil
    var bankPartMinor: Int? = nil
    var counts: [String: Int]? = nil
}

extension AgencyFinance {
    private static func recognizes(_ phase: String?) -> Bool {
        guard let phase else { return true }
        return ["planned", "gathering", "departed", "returned", "closed"].contains(phase)
    }

    // A manager need not have access to group totals. Their own sale carries the same lock.
    // An older snapshot may lack one of the projections. A visible lock always wins.
    func closed(group: String?, sale: String? = nil) -> Bool {
        let booking = sale.flatMap { id in sales.first { $0.id.caseInsensitiveCompare(id) == .orderedSame } }
        if booking?.phase == "closed" { return true }
        guard let key = group ?? booking?.groupID else { return false }
        return groups.contains { $0.phase == "closed" && $0.id.caseInsensitiveCompare(key) == .orderedSame }
            || sales.contains { $0.phase == "closed" && $0.groupID.caseInsensitiveCompare(key) == .orderedSame }
    }

    // Reject mismatched tenants and inconsistent financial snapshots before showing any action.
    func valid(for organization: String, actor: String, sale: String?, group: String?) -> Bool {
        guard ok, org == organization, uid == actor, revision >= 0, now > 0,
              ["owner", "cashier", "managers", "hybrid"].contains(mode),
              owner == (totals != nil), owner || groups.isEmpty,
              let actorMember = members.first(where: { $0.id == uid }),
              accounts.contains(where: { $0.id == uid }),
              Set(members.map(\.id)).count == members.count, Set(accounts.map(\.id)).count == accounts.count,
              Set(groups.map(\.id)).count == groups.count, Set(sales.map(\.id)).count == sales.count,
              Set(entries.map(\.id)).count == entries.count, Set(pending.map(\.id)).count == pending.count,
              entries.count <= 50, pending.count <= 50, sales.count <= 50 else { return false }
        if let sandbox {
            guard sale == nil, group == nil, sandbox.valid else { return false }
        }
        // Accept only the capabilities of the caller in this same snapshot.
        // A supplementary cashier grant never turns a viewer into a seller.
        let seller = ["admin", "operator"].contains(actorMember.role)
        let receivesRequests = cashier && ["cashier", "hybrid"].contains(mode)
        let takesDirectCash = seller && ["managers", "hybrid"].contains(mode)
        guard owner == (actorMember.role == "owner"), cashier == actorMember.cashier,
              owner || seller || (actorMember.role == "viewer" && cashier),
              owner || seller || (sandbox?.bookings ?? 0) == 0,
              canRequest == (owner || seller),
              canCollect == (owner || takesDirectCash || receivesRequests) else { return false }
        let bound = 9_007_199_254_740_991
        func money(_ n: Int) -> Bool { (0...bound).contains(n) }
        guard [shift.openingMinor, shift.incomingMinor, shift.outgoingMinor, shift.expectedMinor].allSatisfy(money),
              shift.openingMinor + shift.incomingMinor - shift.outgoingMinor == shift.expectedMinor,
              accounts.first(where: { $0.id == uid })?.balanceMinor == shift.expectedMinor else { return false }
        var cash = 0
        for account in accounts {
            guard money(account.balanceMinor), (0...account.balanceMinor).contains(account.pendingMinor),
                  owner || account.id == uid else { return false }
            if account.id != "bank" {
                guard cash <= bound - account.balanceMinor else { return false }
                cash += account.balanceMinor
            }
        }
        if let totals {
            guard cash == totals.cashMinor, accounts.first(where: { $0.id == "bank" })?.balanceMinor == totals.bankMinor
            else { return false }
        }
        for row in sales {
            guard Self.recognizes(row.phase), owner || (seller && row.actor == uid) || (receivesRequests && row.requestID != nil),
                  sale == nil || row.id == sale, group == nil || row.groupID == group,
                  // Finance reports the adjusted price. A full voluntary
                  // reduction can leave a zero-priced, fully refunded sale.
                  (1...20).contains(row.party), (0...500_000_000).contains(row.totalMinor),
                  (0...row.totalMinor).contains(row.paidMinor), row.dueMinor == row.totalMinor - row.paidMinor,
                  (row.requestID == nil) == (row.requestedMinor == nil) else { return false }
            if let request = row.requestedMinor, request <= 0 || request > row.dueMinor { return false }
        }
        for item in entries + pending {
            guard sale == nil || item.saleID == sale, group == nil || item.groupID == group,
                  item.seq > 0, item.created > 0, money(item.amountMinor),
                  (["count", "bankCheck"].contains(item.kind) || item.amountMinor <= 500_000_000),
                  item.validCurrency,
                  money(item.expectedMinor ?? 0), UUID(uuidString: item.id) != nil else { return false }
        }
        for row in groups {
            guard Self.recognizes(row.phase), [row.manual, row.hybrid, row.iumrah].filter({ $0 == true }).count <= 1, money(row.totalMinor), money(row.paidMinor), money(row.expenseMinor), row.paidMinor <= row.totalMinor,
                  row.dueMinor == row.totalMinor - row.paidMinor, row.count > 0,
                  (0...row.count).contains(row.paidCount), row.party >= row.count else { return false }
        }
        if let t = totals {
            guard [t.salesMinor, t.receivedMinor, t.refundedMinor, t.dueMinor, t.expenseMinor, t.bankMinor,
                   t.cashMinor, t.openingMinor, t.payableMinor, t.dayMinor, t.weekMinor, t.monthMinor, t.paidGroups,
                   t.partialGroups, t.unpaidGroups].allSatisfy(money),
                  t.refundedMinor <= t.receivedMinor, t.dueMinor <= t.salesMinor,
                  t.salesMinor - t.dueMinor == t.receivedMinor - t.refundedMinor,
                  t.cashMinor + t.bankMinor == t.openingMinor + t.salesMinor - t.dueMinor - t.expenseMinor,
                  t.dayMinor <= t.weekMinor, t.weekMinor <= t.monthMinor, t.monthMinor <= t.receivedMinor,
                  t.paidGroups + t.partialGroups + t.unpaidGroups == groups.count else { return false }
        }
        if let days = recentDays {
            guard owner || days.isEmpty, days.count <= 30, Set(days.map(\.day)).count == days.count else { return false }
            for row in days {
                guard (0...now / 86_400 + 1).contains(row.day),
                      [row.receivedMinor, row.refundedMinor, row.expenseMinor, row.supplierRefundMinor ?? 0].allSatisfy(money) else { return false }
            }
        }
        return validTreasury
    }
}

enum FinanceAmount {
    static let currencies = ["USD", "UZS", "SAR", "EUR"]
    static let maxMinor = 9_007_199_254_740_991

    // Parse a decimal keyboard entry without rounding or accepting scientific notation.
    static func cents(_ input: String, counting: Bool = false) -> Int? {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count), (1...14).contains(parts[0].count),
              parts.allSatisfy({ $0.utf8.allSatisfy { (48...57).contains($0) } }),
              let whole = Int(parts[0]) else { return nil }
        var amount = whole * 100
        if parts.count == 2 {
            guard (1...2).contains(parts[1].count), let fraction = Int(parts[1]) else { return nil }
            amount += fraction * (parts[1].count == 1 ? 10 : 1)
        }
        return amount <= (counting ? 9_007_199_254_740_991 : 500_000_000) ? amount : nil
    }
    static func text(_ cents: Int) -> String {
        String(cents / 100) + "." + String(format: "%02d", cents % 100)
    }
}

extension FinanceAmount {
    // One input unit is the quantity of foreign currency for USD 1.
    static func rate(_ text: String) -> Int? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count), (1...10).contains(parts[0].count),
              parts.allSatisfy({ $0.utf8.allSatisfy { (48...57).contains($0) } }),
              let whole = Int(parts[0]) else { return nil }
        var micros = whole * 1_000_000
        if parts.count == 2 {
            guard (1...6).contains(parts[1].count),
                  let fraction = Int(String(parts[1]).padding(toLength: 6, withPad: "0", startingAt: 0)) else { return nil }
            micros += fraction
        }
        return (1...1_000_000_000_000).contains(micros) ? micros : nil
    }

    // The intermediate product can exceed Int64 even for an ordinary remittance in UZS.
    // Divide a full-width integer product, then round the remainder half up exactly once.
    static func prorate(_ amount: Int, by numerator: Int, over denominator: Int) -> Int? {
        guard [amount, numerator, denominator].allSatisfy({ (1...maxMinor).contains($0) }) else { return nil }
        let product = UInt64(amount).multipliedFullWidth(by: UInt64(numerator))
        let divisor = UInt64(denominator)
        guard product.high < divisor else { return nil }
        let (whole, remainder) = divisor.dividingFullWidth(product)
        guard whole <= UInt64(maxMinor) else { return nil }
        let result = Int(whole) + (2 * remainder >= divisor ? 1 : 0)
        return (1...maxMinor).contains(result) ? result : nil
    }

    static func validBankReference(_ value: String) -> Bool {
        let key = value.lowercased()
        guard !key.hasPrefix("iu8."), !key.hasPrefix("iu9.") else { return false }
        return (3...80).contains(value.utf8.count) && value.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || [45, 46, 47, 95].contains($0)
        }
    }

    static func display(_ minor: Int, in currency: String) -> String {
        (Decimal(minor) / 100).formatted(.number.precision(.fractionLength(2))) + " " + currency
    }

    static func rateLabel(_ micros: Int, in currency: String) -> String {
        "1 USD = " + (Decimal(micros) / 1_000_000).formatted(.number.precision(.fractionLength(0...6))) + " " + currency
    }
}

extension AgencyFinance.Totals {
    var bankGap: Int { max(0, payableMinor - bankMinor) }
}

extension AgencyFinance.Pocket {
    var availableMinor: Int { amountMinor - pendingMinor }
    var availableBookMinor: Int { bookMinor - pendingBookMinor }

    var isValid: Bool {
        FinanceAmount.currencies.contains(currency) &&
        (0...FinanceAmount.maxMinor).contains(amountMinor) && (0...FinanceAmount.maxMinor).contains(bookMinor) &&
        (0...amountMinor).contains(pendingMinor) && (0...bookMinor).contains(pendingBookMinor) &&
        (amountMinor == 0) == (bookMinor == 0) && (pendingMinor == 0) == (pendingBookMinor == 0) &&
        (availableMinor == 0) == (availableBookMinor == 0) &&
        (currency != "USD" || (amountMinor == bookMinor && pendingMinor == pendingBookMinor))
    }

    func cost(of native: Int) -> Int? {
        guard isValid, native > 0, native <= availableMinor,
              let cost = FinanceAmount.prorate(native, by: availableBookMinor, over: availableMinor),
              cost <= availableBookMinor, (native == availableMinor) == (cost == availableBookMinor) else { return nil }
        return cost
    }
}

extension AgencyFinance.Entry {
    var validCurrency: Bool {
        if let discrepancies {
            guard ["count", "bankCheck"].contains(kind), AgencyFinance.validDifferences(discrepancies) else { return false }
        }
        if let currency, !FinanceAmount.currencies.contains(currency) { return false }
        if let nativeMinor, !(0...FinanceAmount.maxMinor).contains(nativeMinor) { return false }
        if let rateMicros, !(1...1_000_000_000_000).contains(rateMicros) { return false }
        if let currency, currency != "USD" {
            guard let nativeMinor, nativeMinor > 0 else { return false }
            if let rateMicros, FinanceAmount.prorate(nativeMinor, by: 1_000_000, over: rateMicros) != amountMinor { return false }
        }
        return true
    }
}

extension AgencyFinance {
    // Accept legacy USD snapshots, but never silently fall back to all-USD if part of a new snapshot is missing.
    private var validTreasury: Bool {
        guard let pockets, let checks else { return pockets == nil && checks == nil }
        let byAccount = Dictionary(grouping: pockets, by: \.account)
        let visible = Set(accounts.map(\.id))
        guard Set(byAccount.keys).isSubset(of: visible),
              Set(checks.map(\.account)).count == checks.count else { return false }
        for account in accounts {
            let rows = byAccount[account.id] ?? []
            guard rows.count <= FinanceAmount.currencies.count, rows.allSatisfy(\.isValid),
                  Set(rows.map(\.currency)).count == rows.count,
                  rows.reduce(0, { $0 + $1.bookMinor }) == account.balanceMinor,
                  rows.reduce(0, { $0 + $1.pendingBookMinor }) == account.pendingMinor else { return false }
        }
        for check in checks {
            guard visible.contains(check.account), (check.changed ?? 1) > 0,
                  (-FinanceAmount.maxMinor...FinanceAmount.maxMinor).contains(check.differenceMinor),
                  check.balanced == check.discrepancies.isEmpty,
                  Self.validDifferences(check.discrepancies) else { return false }
        }
        return true
    }

    static func validDifferences(_ rows: [Discrepancy]) -> Bool {
        guard rows.count <= FinanceAmount.currencies.count,
              Set(rows.map(\.currency)).count == rows.count else { return false }
        return rows.allSatisfy {
            FinanceAmount.currencies.contains($0.currency) &&
            (0...FinanceAmount.maxMinor).contains($0.expectedMinor) &&
            (0...FinanceAmount.maxMinor).contains($0.actualMinor) &&
            $0.actualMinor != $0.expectedMinor
        }
    }

    func balances(for id: String) -> [Pocket] {
        guard let account = accounts.first(where: { $0.id == id }) else { return [] }
        var rows = pockets?.filter { $0.account == id && ($0.amountMinor > 0 || $0.currency == "USD") } ?? []
        if !rows.contains(where: { $0.currency == "USD" }) {
            let balance = pockets == nil ? account.balanceMinor : 0
            let pending = pockets == nil ? account.pendingMinor : 0
            rows.append(Pocket(account: id, currency: "USD", amountMinor: balance, bookMinor: balance,
                               pendingMinor: pending, pendingBookMinor: pending))
        }
        return FinanceAmount.currencies.compactMap { currency in rows.first { $0.currency == currency } }
    }

    struct CountResult: Equatable {
        let counts: [String: Int]
        let amountMinor: Int
        let mismatch: Bool
    }

    // Actual notes and coins are recorded in their own currencies. Counting does not revalue the ledger.
    func reconcile(account: String, text: [String: String]) -> CountResult? {
        let rows = balances(for: account)
        guard !rows.isEmpty, rows.count == text.count else { return nil }
        var counts: [String: Int] = [:]
        var amountMinor = 0
        var mismatch = false
        for row in rows {
            guard let input = text[row.currency], let actual = FinanceAmount.cents(input, counting: true) else { return nil }
            counts[row.currency] = actual
            amountMinor += row.currency == "USD" ? actual : row.bookMinor
            mismatch = mismatch || actual != row.amountMinor
        }
        guard amountMinor <= FinanceAmount.maxMinor else { return nil }
        return CountResult(counts: counts, amountMinor: amountMinor, mismatch: mismatch)
    }
}

/// A split is one command and one retry identifier. Only the server posts both entries.
struct FinanceTender: Equatable {
    var amount = ""
    var currency = "USD"
    var rate = ""
    var split = false
    var bankPart = ""
    var reference = ""

    var bankReference: String { reference.trimmingCharacters(in: .whitespacesAndNewlines) }
    var bankMinor: Int? { split ? FinanceAmount.cents(bankPart) : nil }
    var nativeMinor: Int? { FinanceAmount.cents(amount, counting: currency != "USD") }

    func bookValue(from pocket: AgencyFinance.Pocket?) -> Int? {
        guard let nativeMinor, nativeMinor > 0, FinanceAmount.currencies.contains(currency) else { return nil }
        if let pocket {
            guard pocket.currency == currency else { return nil }
            return pocket.cost(of: nativeMinor)
        }
        if currency == "USD" { return nativeMinor }
        guard let micros = FinanceAmount.rate(rate) else { return nil }
        return FinanceAmount.prorate(nativeMinor, by: 1_000_000, over: micros)
    }

    func apply(to command: inout FinanceCommand, incoming: Bool, requiresReference: Bool) {
        if currency != "USD" {
            command.nativeMinor = nativeMinor
            command.currency = currency
            if incoming { command.rateMicros = FinanceAmount.rate(rate) }
        }
        if split { command.bankPartMinor = bankMinor }
        if requiresReference { command.bankReference = bankReference }
    }
}
