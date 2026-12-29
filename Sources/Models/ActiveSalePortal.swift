import Foundation

/// Manual evidence and company scope returned by the authenticated sale API.
/// No local switch overrides a known Uzbek organization or marks a sale paid.
struct ActiveSalePortal: Codable, Equatable, Sendable {
    enum Scope: String, Codable, Sendable { case unknown, uz, other }
    struct Documents: Codable, Equatable, Sendable {
        let registration, contract, invoice: String
        let day, amountMinor: Int
    }
    struct Payment: Codable, Equatable, Sendable {
        let receipt: String
        let day, amountMinor: Int
    }
    let region: Scope
    let scope: Scope?
    let checked, paymentChecked: Int?
    let paidMinor: Int
    let documents: Documents?
    let payment: Payment?
    let canReserve, canFinish: Bool

    var needsReceipt: Bool {
        canReserve && scope == .uz && paidMinor > 0 && !canFinish
    }

    static var timeZone: TimeZone { TimeZone(identifier: "Asia/Tashkent") ?? TimeZone(secondsFromGMT: 18000) ?? .gmt }
    static func day(_ date: Date) -> Int { Int(floor((date.timeIntervalSince1970 + 18000) / 86400)) }
    static func date(_ day: Int) -> Date { Date(timeIntervalSince1970: Double(day) * 86400 - 18000) }

    static func reference(_ raw: String) -> String? {
        let ref = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...80).contains(ref.utf8.count), ref.range(of: #"[A-Za-z0-9]"#, options: .regularExpression) != nil,
              ref.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "-/._".contains($0)) }) else { return nil }
        return ref
    }

    static func minor(_ raw: String) -> Int? {
        let number = raw.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        guard number.range(of: #"^[0-9]{1,10}(\.[0-9]{1,2})?$"#, options: .regularExpression) != nil else { return nil }
        let parts = number.components(separatedBy: ".")
        guard let whole = Int(parts[0]),
              let cents = Int(((parts.count == 2 ? parts[1] : "") + "00").prefix(2)) else { return nil }
        return whole*100 + cents
    }

    struct Command: Encodable, Sendable {
        let expectedRevision, amountMinor: Int
        let kind: String
        let confirmed: Bool
        var registration, contract, invoice, receipt: String?
        var day: Int?
    }

    struct Draft: Equatable {
        var choice: Scope
        var registration = "", contract = "", invoice = "", receipt = "", amount = ""
        var date = Date()
        var confirmed = false

        init(_ state: ActiveSalePortal) {
            choice = state.region == .unknown ? state.scope ?? .unknown : state.region
            if !state.needsReceipt, let docs = state.documents {
                registration = docs.registration
                contract = docs.contract
                invoice = docs.invoice
                date = ActiveSalePortal.date(docs.day)
            }
        }

        func command(state: ActiveSalePortal, revision: Int, total: Int, now: Date = Date()) -> Command? {
            guard confirmed, revision > 0, total > 0, state.region != .other,
                  (state.region == .unknown || choice == .uz) else { return nil }
            if choice == .other, state.region == .unknown, !state.needsReceipt {
                return Command(expectedRevision: revision, amountMinor: total, kind: "other", confirmed: true)
            }
            let day = ActiveSalePortal.day(date)
            guard choice == .uz, day >= 0, day <= ActiveSalePortal.day(now),
                  let value = ActiveSalePortal.minor(amount), value > 0 else { return nil }
            if state.needsReceipt {
                guard let number = ActiveSalePortal.reference(receipt), value == state.paidMinor else { return nil }
                return Command(expectedRevision: revision, amountMinor: value, kind: "payment", confirmed: true,
                               receipt: number, day: day)
            }
            guard value == total, let reg = ActiveSalePortal.reference(registration),
                  let doc = ActiveSalePortal.reference(contract), let bill = ActiveSalePortal.reference(invoice) else { return nil }
            return Command(expectedRevision: revision, amountMinor: value, kind: "uz", confirmed: true,
                           registration: reg, contract: doc, invoice: bill, day: day)
        }
    }
}
