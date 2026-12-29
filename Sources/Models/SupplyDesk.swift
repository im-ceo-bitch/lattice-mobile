import Foundation

/// API records are immutable snapshots. Dates are service days in Arabia;
/// expiry, cancellation and payment cutoffs are absolute server timestamps.
enum SupplyDesk {
    struct Desk: Codable, Equatable, Sendable {
        let ok: Bool
        let org, uid: String
        let owner, verified: Bool
        let now: Int
        let items: [Order]
        let more: Bool

        func valid(org: String, actor: String, owner: Bool) -> Bool {
            ok && self.org == org && uid == actor && self.owner == owner && now > 0 &&
            items.count <= 100 && Set(items.map(\.id)).count == items.count &&
            items.allSatisfy { $0.valid && ($0.agency == org || $0.supplier == org) }
        }
    }

    struct Catalog: Codable, Equatable, Sendable {
        let ok: Bool
        let org, uid: String
        let owner, verified: Bool
        let now: Int
        let items: [Stock]
        let more: Bool

        func valid(org: String, actor: String, owner: Bool) -> Bool {
            ok && self.org == org && uid == actor && self.owner == owner && now > 0 &&
            items.count <= 100 && Set(items.map(\.id)).count == items.count &&
            items.allSatisfy { $0.valid && (!$0.archived || $0.supplier == org) }
        }
    }

    struct Saved: Codable, Equatable, Sendable {
        let ok: Bool
        let org, uid: String
        let now: Int
        let stock: Stock

        func valid(org: String, actor: String) -> Bool {
            ok && self.org == org && uid == actor && now > 0 && stock.valid && stock.supplier == org
        }
    }

    struct Receipt: Codable, Equatable, Sendable {
        let ok: Bool
        let org, uid: String
        let now: Int
        let order: Order

        func valid(org: String, actor: String) -> Bool {
            ok && self.org == org && uid == actor && now > 0 && order.valid &&
            (order.agency == org || order.supplier == org)
        }
    }

    struct Stock: Codable, Equatable, Identifiable, Sendable {
        let id: String
        let revision: Int
        let supplier, supplierName, component, code, title, unit, currency: String
        let capacity, tariffMinor, startDay, endDay: Int
        let releaseDays, paymentDays, cancelDays, depositBps, holdMinutes: Int
        let published, archived: Bool
        let exceptions: [Exception]
        // nil keeps the provider's all-contracts policy. An explicit empty
        // list is distinct and must never authorize a private rate.
        var contractIDs: [String]? = nil

        var unitTitle: String { SupplyDesk.unitTitle(unit) }
        var componentTitle: String { AgencyPartner.Kind(rawValue: component)?.title ?? component }
        var symbol: String { AgencyPartner.Kind(rawValue: component)?.symbol ?? "building.2" }

        var valid: Bool {
            guard uuid(id), revision > 0, !supplier.isEmpty, !supplierName.isEmpty,
                  AgencyPartner.Kind(rawValue: component) != nil,
                  code.utf8.count <= 48, !code.isEmpty,
                  code.utf8.allSatisfy({ (65...90).contains($0) || (48...57).contains($0) || [45, 46, 95].contains($0) }),
                  text(title, max: 120), unitAllowed(unit, component: component),
                  AgencyDepartureWork.currencies.contains(currency), (0...100_000).contains(capacity),
                  (1...1_000_000_000).contains(tariffMinor), dates(startDay, endDay, maxSpan: 730),
                  [releaseDays, paymentDays, cancelDays].allSatisfy({ (0...3650).contains($0) }),
                  (0...10000).contains(depositBps), (5...1440).contains(holdMinutes), exceptions.count <= 32 else {
                return false
            }
            if let contractIDs {
                guard contractIDs.count <= 100, Set(contractIDs).count == contractIDs.count,
                      contractIDs.allSatisfy(AgencyPartnerRules.identifier) else { return false }
            }
            var last = startDay - 1
            for row in exceptions.sorted(by: { $0.startDay < $1.startDay }) {
                guard row.startDay > last, row.endDay >= row.startDay, row.endDay <= endDay,
                      (0...100_000).contains(row.capacity), (1...1_000_000_000).contains(row.tariffMinor) else { return false }
                last = row.endDay
            }
            return true
        }
    }

    struct Exception: Codable, Equatable, Sendable {
        let startDay, endDay, capacity, tariffMinor: Int
    }

    struct Order: Codable, Identifiable, Equatable, Sendable {
        let id: String
        let revision: Int
        let agency, agencyName: String
        let supplier: String?
        let supplierName: String
        let spec: Spec
        let status: String
        let created, changed: Int
        let expires: Int?
        let reference, note: String?
        let quote: Quote
        let events: [Event]

        var valid: Bool {
            uuid(id) && revision > 0 && !agency.isEmpty && !agencyName.isEmpty &&
            !supplierName.isEmpty && supplier != agency && supplier?.isEmpty != true &&
            (supplier == nil) == (spec.listingID == nil) && spec.valid &&
            ["held", "pending", "requested", "quoted", "confirmed", "cancelPending", "cancelled",
             "rejected", "expired", "recorded"].contains(status) &&
            changed >= created && created > 0 && quote.valid(for: spec) &&
            revision == events.count && events.allSatisfy { $0.org == agency || $0.org == supplier }
        }

        var statusTitle: String {
            switch status {
            case "held": "Временный резерв"
            case "pending": "Ожидает поставщика"
            case "requested": "Запрошены условия"
            case "quoted": "Получено предложение"
            case "confirmed": "Подтверждено"
            case "cancelPending": "Ожидает отмены"
            case "cancelled": "Отменено"
            case "rejected": "Отклонено"
            case "expired": "Срок истёк"
            case "recorded": "Оформлено вручную"
            default: "Обновите заказ"
            }
        }
    }

    struct Event: Codable, Equatable, Sendable {
        let action, org: String
        let created: Int
        let reference: String?
        let tariffMinor: Int?
    }

    struct Spec: Codable, Equatable, Sendable {
        let departure, groupID, component, source: String
        let startDay, endDay, quantity: Int
        var listingID: String?
        var listingRevision: Int?
        var contractID: String?
        var contractRevision: Int?
        var manualName, manualUnit, manualCurrency: String?
        var manualTariffMinor: Int?

        var valid: Bool {
            guard uuid(departure), uuid(groupID), AgencyPartner.Kind(rawValue: component) != nil,
                  dates(startDay, endDay, maxSpan: component == "flight" ? 0 : 30),
                  (1...1000).contains(quantity),
                  validPair(listingID, listingRevision), validPair(contractID, contractRevision) else { return false }
            let noManualFields = manualName == nil && manualUnit == nil && manualCurrency == nil && manualTariffMinor == nil
            switch source {
            case "catalog": return noManualFields && listingID != nil && contractID == nil
            case "contract": return noManualFields && contractID != nil
            case "manual":
                guard listingID == nil, contractID == nil, let manualName, let manualUnit, let manualCurrency, let manualTariffMinor else { return false }
                return text(manualName, max: 120) && unitAllowed(manualUnit, component: component) &&
                    AgencyDepartureWork.currencies.contains(manualCurrency) && (1...1_000_000_000).contains(manualTariffMinor)
            default: return false
            }
        }

        private func validPair(_ id: String?, _ revision: Int?) -> Bool {
            if let id, let revision { return uuid(id) && revision > 0 }
            return id == nil && revision == nil
        }
    }

    struct Preview: Codable, Equatable, Sendable {
        let ok: Bool
        let org, uid: String
        let now: Int
        let quote: Quote

        func valid(org: String, actor: String, spec: Spec) -> Bool {
            ok && self.org == org && uid == actor && now > 0 && spec.valid && quote.valid(for: spec) &&
            !quote.token.isEmpty && (!quote.canRecord || spec.listingID == nil) &&
            (!quote.canHold || (!quote.canRecord && quote.days.allSatisfy { $0.deficit == 0 })) &&
            (!quote.canRequest || !quote.canRecord)
        }
    }

    struct Quote: Codable, Equatable, Sendable {
        let title: String
        let code: String?
        let unit, currency: String
        let days: [Day]
        let totalMinor, depositMinor, commitmentMinor, cancelAt, releaseAt, paymentAt, holdMinutes: Int
        let canHold, canRequest, canRecord: Bool
        let token: String

        var unitTitle: String { SupplyDesk.unitTitle(unit) }
        var valid: Bool {
            guard !title.isEmpty, AgencyPartnerContract.Unit(rawValue: unit) != nil,
                  AgencyDepartureWork.currencies.contains(currency),
                  (1...31).contains(days.count), totalMinor > 0, (0...totalMinor).contains(depositMinor),
                  commitmentMinor >= 0, (0...1440).contains(holdMinutes) else { return false }
            return days.allSatisfy { day in
                (0...47846).contains(day.day) && (day.capacity ?? 0) >= 0 && (day.available ?? 0) >= 0 &&
                (0...1000).contains(day.deficit) && (1...1_000_000_000_000).contains(day.tariffMinor)
            }
        }

        func valid(for spec: Spec) -> Bool {
            guard valid, spec.valid, days.count == spec.endDay - spec.startDay + 1,
                  days.enumerated().allSatisfy({ index, row in row.day == spec.startDay + index }) else { return false }
            return days.reduce(0) { $0 + $1.tariffMinor * spec.quantity } == totalMinor
        }
    }

    struct Day: Codable, Identifiable, Equatable, Sendable {
        let day: Int
        let capacity, available: Int?
        let deficit, tariffMinor: Int
        var id: Int { day }
    }

    struct Create: Codable, Equatable, Sendable {
        var id = UUID().uuidString.lowercased()
        let action: String
        let spec: Spec
        var note, reference: String?
        let token: String
    }

    struct Change: Codable, Equatable, Sendable {
        var id = UUID().uuidString.lowercased()
        let revision: Int
        let action: String
        var reference: String?
        var tariffMinor: Int?
    }

    static func unitTitle(_ unit: String) -> String {
        AgencyPartnerContract.Unit(rawValue: unit)?.title ?? unit
    }

    static func unitAllowed(_ unit: String, component: String) -> Bool {
        switch component {
        case "hotel": return unit == "room_night"
        case "flight": return unit == "person"
        default: return AgencyPartnerContract.Unit(rawValue: unit) != nil
        }
    }

    static func uuid(_ value: String) -> Bool {
        UUID(uuidString: value) != nil && value != "00000000-0000-0000-0000-000000000000"
    }

    static func dates(_ start: Int, _ end: Int, maxSpan: Int) -> Bool {
        (0...47846).contains(start) && start <= end && end <= min(47846, start + maxSpan)
    }

    static func text(_ value: String, max: Int, multiline: Bool = false) -> Bool {
        !value.isEmpty && value == value.trimmingCharacters(in: .whitespacesAndNewlines) &&
        value.unicodeScalars.count <= max && !value.unicodeScalars.contains {
            (CharacterSet.controlCharacters.contains($0) && !(multiline && $0 == "\n")) ||
            (0x202A...0x202E).contains($0.value) || (0x2066...0x2069).contains($0.value)
        }
    }
}

/// The guest-facing picker uses check-in and check-out. The inventory API
/// consumes inclusive occupied days, so checkout is excluded exactly once.
struct SupplyPurchaseDraft: Equatable {
    typealias Work = AgencyDepartureWork
    typealias D = SupplyDesk

    enum Source: String, CaseIterable {
        case contract, catalog, manual
        var title: String {
            switch self {
            case .contract: "Договор"
            case .catalog: "Каталог"
            case .manual: "Вручную"
            }
        }
    }

    struct Focus: Hashable {
        let groupID, component: String
        let people: Int
        let orderID: String?
    }
    private let managed: Bool
    var groupID: String
    var component = AgencyPartner.Kind.hotel
    var source: Source
    var start, end: Int
    var count = "1"
    var unit = "room_night"
    var supplier = ""
    var price = ""
    var currency = "USD"
    var contract: Work.Contract?
    var listing: D.Stock?

    init(plan: Work.Detail, today: Int, verified: Bool, focus: Focus? = nil) {
        let info = plan.departure
        managed = info.mode == .iumrah
        groupID = plan.groups.first?.id ?? ""
        start = min(info.endDay, max(today, info.startDay))
        if start >= info.endDay { component = .flight; unit = "person" }
        let nights = max(1, min(31, info.makkahNights ?? 1))
        end = min(info.endDay, start + (component == .hotel ? nights : 0))
        let chosen = component.rawValue, first = start
        let candidates = plan.contracts.filter { $0.component.rawValue == chosen && $0.endDay >= first }
        if candidates.contains(where: { verified || $0.supplierOrg == nil }) { source = .contract }
        else { source = verified ? .catalog : .manual }
        currency = plan.currency ?? "USD"
        if info.mode == .iumrah {
            source = .catalog
            currency = "USD"
            if let focus, plan.groups.contains(where: { $0.id == focus.groupID }),
               let kind = AgencyPartner.Kind(rawValue: focus.component), kind != .hotel || start < info.endDay {
                groupID = focus.groupID
                if let date = plan.tasks.filter({ $0.component.rawValue == focus.component &&
                    ($0.groupID == nil || $0.groupID == focus.groupID) }).map(\.serviceDay).min() {
                    start = min(info.endDay - (kind == .hotel ? 1 : 0), max(start, date))
                }
                end = kind == .hotel ? min(info.endDay, start + nights) : start
                select(kind, last: info.endDay)
                if kind == .flight, (1...1000).contains(focus.people) { count = String(focus.people) }
            }
        }
    }

    var lastDay: Int { component == .hotel ? end - 1 : end }
    var interval: String {
        let label = SupplyVendor.dayRange(start, end)
        return component == .hotel ? label + " · ночей " + String(end - start) : label
    }
    var requiresListing: Bool { source == .catalog || (source == .contract && contract?.supplierOrg != nil) }
    var effectiveUnit: String { source == .manual ? unit : contract?.unit ?? listing?.unit ?? unit }

    mutating func resetSelection() {
        contract = nil
        listing = nil
    }

    mutating func select(_ kind: AgencyPartner.Kind, last: Int) {
        component = kind
        unit = kind == .hotel ? "room_night" : kind == .flight ? "person" : "group"
        resetSelection()
        clampEnd(last: last)
    }

    mutating func clampEnd(last: Int) {
        let minimum = start + (component == .hotel ? 1 : 0)
        end = component == .flight ? start : max(minimum, min(end, min(last, minimum + 30)))
    }

    func matches(_ item: Work.Contract) -> Bool {
        item.startDay <= start && lastDay <= item.endDay && item.validProvenance &&
        (item.component.rawValue == component.rawValue || (item.component == .other && item.supplierOrg == nil))
    }

    func matches(_ product: D.Stock, org: String) -> Bool {
        guard !managed || product.currency == "USD", product.supplier != org, !product.archived, product.component == component.rawValue,
              product.startDay <= start, product.endDay >= lastDay else { return false }
        if source == .catalog { return product.published }
        guard source == .contract, let contract, matches(contract) else { return false }
        return product.supplier == contract.supplierOrg && product.unit == contract.unit && product.currency == contract.currency &&
            (product.contractIDs?.contains(contract.id) ?? true)
    }

    func specification(plan: Work.Detail, org: String, verified: Bool, today: Int) -> D.Spec? {
        let info = plan.departure
        guard plan.canManage, info.revision > 0, info.allowsPlanChanges, !info.stale,
              plan.groups.contains(where: { $0.id == groupID }), start >= max(today, info.startDay),
              end <= info.endDay, lastDay >= start,
              let quantity = Int(count), count.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        if info.mode == .iumrah {
            guard verified, requiresListing, listing?.currency == "USD", info.phase == nil || info.phase == "planned",
                  source == .catalog || (source == .contract && contract?.supplierOrg != nil && contract?.currency == "USD") else { return nil }
        }
        var value = D.Spec(departure: info.id.uppercased(), groupID: groupID, component: component.rawValue,
                           source: source.rawValue, startDay: start, endDay: lastDay, quantity: quantity)
        if source == .contract {
            guard let contract, matches(contract), plan.contracts.contains(contract) else { return nil }
            value.contractID = contract.id
            value.contractRevision = contract.revision
        }
        if requiresListing {
            guard verified, let listing, matches(listing, org: org), listing.valid else { return nil }
            value.listingID = listing.id
            value.listingRevision = listing.revision
        }
        if source == .manual {
            value.manualName = supplier.trimmingCharacters(in: .whitespacesAndNewlines)
            value.manualUnit = unit
            value.manualCurrency = currency
            value.manualTariffMinor = SupplyVendor.price(price)
        }
        return value.valid ? value : nil
    }
}
