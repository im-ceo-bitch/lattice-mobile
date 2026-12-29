import Foundation

/// Vendor edits and mutation payloads stay separate from the API's read models.
/// Only a publishable draft can become a command. Prices are integer minor units.
enum SupplyVendor {
    typealias Rules = AgencyPartnerRules
    typealias Stock = SupplyDesk.Stock

    static func amount(_ minor: Int, _ currency: String) -> String {
        (Decimal(minor) / 100).formatted(.currency(code: currency).precision(.fractionLength(0...2)))
    }

    static func dayRange(_ startDay: Int, _ endDay: Int) -> String {
        if startDay == endDay { return Rules.label(startDay) }
        return Rules.label(startDay) + " – " + Rules.label(endDay)
    }

    static func deadline(_ timestamp: Int) -> String {
        Date(timeIntervalSince1970: Double(timestamp))
            .formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, timeZone: Rules.timeZone))
    }

    private static func integer(_ text: String, in range: ClosedRange<Int>) -> Int? {
        guard text.utf8.allSatisfy({ (48...57).contains($0) }), let n = Int(text), range.contains(n) else { return nil }
        return n
    }
    static func price(_ text: String) -> Int? {
        guard let n = Rules.minor(text), n <= 1_000_000_000 else { return nil }
        return n
    }
    static func percent(_ text: String) -> Int? {
        let normalized = text.replacingOccurrences(of: ",", with: ".")
        if ["0", "0.0", "0.00"].contains(normalized) { return 0 }
        guard let value = Rules.minor(normalized), value <= 10_000 else { return nil }
        return value
    }

    struct Period: Identifiable, Equatable {
        let id = UUID()
        var startDay, endDay: Int
        var capacity, amount: String

        var exception: SupplyDesk.Exception? {
            guard endDay >= startDay, let units = integer(capacity, in: 0...100_000),
                  let tariff = price(amount) else { return nil }
            return .init(startDay: startDay, endDay: endDay, capacity: units, tariffMinor: tariff)
        }
    }

    enum ContractScope: String, CaseIterable {
        case none = "Без договорных тарифов"
        case selected = "Только выбранные"
        case all = "Все подходящие договоры"
    }

    struct Rate: Equatable {
        let component, unit, currency: String
        let startDay, endDay: Int
        let number: String
        let tariffMinor: Int

        func fits(_ draft: Draft) -> Bool {
            component == draft.component && unit == draft.unit && currency == draft.currency &&
            startDay <= draft.endDay && endDay >= draft.startDay
        }
    }

    struct Draft: Identifiable, Equatable {
        let id: String
        let prior: Stock?
        var component, code, title, unit, currency: String
        var capacity, amount: String
        var startDay, endDay: Int
        var release, payment, cancellation, deposit, hold: String
        var published: Bool
        var periods: [Period]
        var contractIDs: [String]?
        var contractScope: ContractScope
        var reviewed: [String: Rate] = [:]

        mutating func setScope(_ scope: ContractScope) {
            guard scope != contractScope else { return }
            contractScope = scope
            contractIDs = scope == .all ? nil : []
            reviewed.removeAll()
        }
        mutating func removeContract(_ id: String) {
            contractIDs?.removeAll { $0 == id }
            reviewed[id] = nil
        }
        mutating func allowContract(_ id: String, rate: Rate) -> Bool {
            guard contractScope == .selected, Rules.identifier(id), rate.fits(self),
                  var ids = contractIDs, ids.count < 100, !ids.contains(id) else { return false }
            ids.append(id)
            contractIDs = ids.sorted()
            reviewed[id] = rate
            return true
        }

        init(_ stock: Stock? = nil, today: Int = Rules.day(.now)) {
            id = stock?.id ?? UUID().uuidString.lowercased()
            prior = stock
            component = stock?.component ?? "hotel"
            code = stock?.code ?? ""
            title = stock?.title ?? ""
            unit = stock?.unit ?? "room_night"
            currency = stock?.currency ?? "USD"
            capacity = stock.map { String($0.capacity) } ?? ""
            amount = stock.map { Rules.editAmount($0.tariffMinor) } ?? ""
            startDay = stock?.startDay ?? today
            endDay = stock?.endDay ?? min(today + 29, Rules.dateRange.upperBound)
            release = String(stock?.releaseDays ?? 0)
            payment = String(stock?.paymentDays ?? 0)
            cancellation = String(stock?.cancelDays ?? 0)
            deposit = Rules.editAmount(stock?.depositBps ?? 0)
            hold = String(stock?.holdMinutes ?? 60)
            published = stock?.published ?? true
            // New public items opt into contract tariffs only on explicit selection.
            // Existing unrestricted resources preserve the absence of the field.
            if let stock {
                contractIDs = stock.contractIDs?.sorted()
                if let ids = stock.contractIDs { contractScope = ids.isEmpty ? .none : .selected }
                else { contractScope = .all }
            } else {
                contractIDs = []
                contractScope = .none
            }
            periods = (stock?.exceptions ?? []).map {
                Period(startDay: $0.startDay, endDay: $0.endDay, capacity: String($0.capacity),
                       amount: Rules.editAmount($0.tariffMinor))
            }
        }

        var resourceCode: String { code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }
        var label: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
        var canEditIdentity: Bool { prior == nil }

        var issue: String? {
            if let prior, prior.component != component || prior.code != resourceCode ||
                prior.unit != unit || prior.currency != currency {
                return "Для другого кода, типа услуги, единицы или валюты добавьте отдельную позицию."
            }
            guard AgencyPartner.Kind(rawValue: component) != nil,
                  AgencyPartnerContract.Unit(rawValue: unit) != nil,
                  Rules.currencies.contains(currency),
                  component != "hotel" || unit == "room_night", component != "flight" || unit == "person"
            else { return "Проверьте единицу цены и валюту." }
            guard SupplyDesk.text(label, max: 120)
            else { return "Укажите название до 120 знаков." }
            guard (1...48).contains(resourceCode.utf8.count), resourceCode.utf8.allSatisfy({
                (65...90).contains($0) || (48...57).contains($0) || [45, 46, 95].contains($0)
            }) else { return "Укажите код до 48 знаков. Допустимы A–Z, цифры, точка, дефис и подчёркивание." }
            guard Rules.dateRange.contains(startDay), Rules.dateRange.contains(endDay),
                  startDay <= endDay, endDay - startDay <= 730
            else { return "Проверьте период. Между первой и последней датами допустимо до 730 дней." }
            guard integer(capacity, in: 0...100_000) != nil else { return "Укажите количество от 0 до 100 000." }
            guard price(amount) != nil else { return "Введите цену от 0,01 до 10 млн с точностью до сотых." }
            guard integer(hold, in: 5...1440) != nil else { return "Укажите срок резерва от 5 до 1 440 минут." }
            guard [release, payment, cancellation].allSatisfy({ integer($0, in: 0...3650) != nil })
            else { return "Сроки указываются в днях от 0 до 3 650." }
            guard percent(deposit) != nil else { return "Введите депозит от 0 до 100 % с точностью до сотых." }
            switch contractScope {
            case .all:
                guard contractIDs == nil else { return "Проверьте доступ по договорам." }
            case .none:
                guard published, contractIDs?.isEmpty == true else { return "Для закрытой услуги выберите договоры." }
            case .selected:
                guard let ids = contractIDs, (1...100).contains(ids.count), Set(ids).count == ids.count,
                      ids.allSatisfy(Rules.identifier) else { return "Выберите от 1 до 100 договоров." }
                for id in ids where prior?.contractIDs?.contains(id) != true {
                    guard reviewed[id]?.fits(self) == true
                    else { return "Сверьте даты, тип услуги и валюту выбранных договоров." }
                }
            }
            guard periods.count <= 32 else { return "Допустимо до 32 особых периодов." }
            var through = startDay - 1
            for period in periods.sorted(by: { $0.startDay < $1.startDay }) {
                guard period.startDay >= startDay, period.endDay <= endDay, period.endDay >= period.startDay
                else { return "Проверьте даты особых периодов. Они должны попадать в основной период." }
                guard period.startDay > through
                else { return "Особые периоды пересекаются " + Rules.label(period.startDay) + "." }
                guard period.exception != nil else { return "Проверьте количество и цену на " + Rules.label(period.startDay) + "." }
                through = period.endDay
            }
            return nil
        }

        var canAddPeriod: Bool { firstFreeDay != nil }

        private var firstFreeDay: Int? {
            guard periods.count < 32, startDay <= endDay else { return nil }
            var first = startDay
            for p in periods.sorted(by: { $0.startDay < $1.startDay }) where p.startDay <= first {
                first = max(first, p.endDay + 1)
            }
            return first <= endDay ? first : nil
        }

        mutating func addPeriod() {
            guard let first = firstFreeDay else { return }
            periods.append(Period(startDay: first, endDay: first, capacity: capacity, amount: amount))
        }

        func command(archived: Bool = false) -> Publication? {
            guard issue == nil, let capacity = Int(capacity), let tariff = price(amount), let release = Int(release),
                  let payment = Int(payment), let cancel = Int(cancellation), let bps = percent(deposit), let hold = Int(hold)
            else { return nil }
            return Publication(id: id, revision: prior?.revision ?? 0, component: component,
                               code: resourceCode, title: label, unit: unit, currency: currency,
                               capacity: capacity, tariffMinor: tariff, startDay: startDay, endDay: endDay,
                               releaseDays: release, paymentDays: payment, cancelDays: cancel,
                               depositBps: bps, holdMinutes: hold, published: published, archived: archived,
                               exceptions: periods.compactMap(\.exception).sorted { $0.startDay < $1.startDay },
                               contractIDs: contractIDs?.sorted())
        }
    }

    struct Publication: Encodable, Equatable {
        let id: String
        var revision: Int
        let component, code, title, unit, currency: String
        let capacity, tariffMinor, startDay, endDay: Int
        let releaseDays, paymentDays, cancelDays, depositBps, holdMinutes: Int
        let published, archived: Bool
        let exceptions: [SupplyDesk.Exception]
        let contractIDs: [String]?

        var contractSummary: String {
            guard let ids = contractIDs else { return ContractScope.all.rawValue }
            return ids.isEmpty ? ContractScope.none.rawValue : "Выбрано договоров · " + String(ids.count)
        }

        func matches(_ stock: Stock) -> Bool {
            guard stock.id == id, stock.revision == revision + 1 else { return false }
            var expected = self
            expected.revision = stock.revision
            return Draft(stock).command(archived: stock.archived) == expected
        }
    }

    enum Action: String, Identifiable, Equatable {
        case submit, cancel, confirm, reject, quote, approveCancel, refuseCancel
        var id: String { rawValue }
        var destructive: Bool { [.cancel, .reject, .approveCancel, .refuseCancel].contains(self) }

        func title(for order: SupplyDesk.Order) -> String {
            switch self {
            case .submit: return order.status == "quoted" ? "Принять и отправить" : "Отправить поставщику"
            case .cancel:
                switch order.status {
                case "confirmed": return "Запросить отмену"
                case "recorded": return "Внести отмену"
                case "requested": return "Отозвать запрос"
                case "held": return "Снять резерв"
                case "quoted": return "Отказаться от предложения"
                default: return "Отменить заявку"
                }
            case .confirm: return "Подтвердить заказ"
            case .reject: return "Отклонить"
            case .quote: return "Предложить цену"
            case .approveCancel: return "Подтвердить отмену"
            case .refuseCancel: return "Отклонить отмену"
            }
        }

        var referenceTitle: String? {
            switch self {
            case .confirm: return "Номер подтверждения поставщика"
            case .approveCancel, .cancel: return "Номер подтверждения отмены"
            case .reject, .refuseCancel: return "Причина отказа"
            case .submit, .quote: return nil
            }
        }

        func input(for order: SupplyDesk.Order) -> String? {
            self == .cancel && order.status != "recorded" ? nil : referenceTitle
        }

        func command(order: SupplyDesk.Order, org: String, now: Int, text: String) -> SupplyDesk.Change? {
            guard actions(order, org: org, now: now).contains(self) else { return nil }
            var command = SupplyDesk.Change(revision: order.revision, action: rawValue)
            if self == .quote {
                guard let tariff = price(text) else { return nil }
                command.tariffMinor = tariff
            } else if input(for: order) != nil {
                let reference = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard SupplyDesk.text(reference, max: 120) else { return nil }
                command.reference = reference
            }
            return command
        }
    }

    static func outsideQuota(_ order: SupplyDesk.Order) -> Bool {
        order.spec.source == "contract" && (order.status == "quoted" || order.events.contains { $0.action == "quote" })
    }

    static func status(_ order: SupplyDesk.Order, org: String) -> String {
        guard order.supplier == org else { return order.statusTitle }
        switch order.status {
        case "pending": return "Нужно подтвердить"
        case "requested": return "Запрос от агентства"
        case "quoted": return "Цена предложена"
        case "cancelPending": return "Запрос на отмену"
        default: return order.statusTitle
        }
    }

    static func actions(_ order: SupplyDesk.Order, org: String, now: Int) -> [Action] {
        guard now > 0 else { return [] }
        if ["requested", "held", "quoted", "pending"].contains(order.status),
           (order.expires ?? 0) <= now { return [] }
        switch (org == order.agency, org == order.supplier, order.status) {
        case (true, false, "held"), (true, false, "quoted"): return [.submit, .cancel]
        case (true, false, "requested"), (true, false, "pending"): return [.cancel]
        case (true, false, "recorded"):
            return now < order.quote.cancelAt ? [.cancel] : []
        case (true, false, "confirmed"):
            return now < order.quote.cancelAt && order.revision < 30 ? [.cancel] : []
        case (false, true, "requested"): return [.quote, .reject]
        case (false, true, "pending"): return [.confirm, .reject]
        case (false, true, "cancelPending"): return [.approveCancel, .refuseCancel]
        default: return []
        }
    }
}

extension SupplyVendor {
    struct CalendarDay: Decodable, Equatable, Identifiable {
        let day, capacity, held, committed, available, tariffMinor: Int
        var id: Int { day }
    }

    struct Calendar: Decodable, Equatable {
        let ok: Bool
        let org, uid: String
        let now: Int
        let stock: Stock
        let days: [CalendarDay]

        func valid(org: String, actor: String, id: String) -> Bool {
            guard ok, self.org == org, uid == actor, now > 0,
                  stock.valid, stock.id == id, stock.supplier == org,
                  days.count == stock.endDay - stock.startDay + 1 else { return false }
            return days.enumerated().allSatisfy { index, row in
                let special = stock.exceptions.first { row.day >= $0.startDay && row.day <= $0.endDay }
                return row.day == stock.startDay + index &&
                    row.capacity == (special?.capacity ?? stock.capacity) &&
                    row.tariffMinor == (special?.tariffMinor ?? stock.tariffMinor) &&
                    (0...row.capacity).contains(row.held) && (0...row.capacity).contains(row.committed) &&
                    row.available >= 0 && row.available == row.capacity - row.held - row.committed
            }
        }
    }

    static func serviceRange(_ spec: SupplyDesk.Spec) -> String {
        if spec.component == "hotel" {
            return dayRange(spec.startDay, spec.endDay + 1) + " · ночей " + String(spec.endDay - spec.startDay + 1)
        }
        return dayRange(spec.startDay, spec.endDay)
    }
}
