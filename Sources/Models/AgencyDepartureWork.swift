import Foundation

/// One work plan belongs to one departure revision. It never mutates its product.
enum AgencyDepartureWork {
    enum Mode: String, Codable, CaseIterable {
        case manual, hybrid, iumrah
        var title: String {
            switch self {
            case .manual: return "Свои поставщики"
            case .hybrid: return "Гибридный"
            case .iumrah: return "Через iumrah"
            }
        }
        var explanation: String {
            switch self {
            case .manual: return "Команда самостоятельно договаривается с поставщиками."
            case .hybrid: return "Для каждой услуги выберите, кто её оформляет."
            case .iumrah: return "Услуги запланированы через iumrah. Сохранение плана не создаёт заказов и платежей."
            }
        }
    }
    enum Route: String, Codable, CaseIterable {
        case manual, iumrah
        var title: String { self == .manual ? "Самостоятельно" : "Через iumrah" }
    }
    enum Component: String, Codable, CaseIterable {
        case flight, hotel, transfer, meal, guide, visa, ziyarat, sales, cash, other
        var title: String {
            switch self {
            case .flight: return "Перелёт"
            case .hotel: return "Отель"
            case .transfer: return "Трансфер"
            case .meal: return "Питание"
            case .guide: return "Гид"
            case .visa: return "Визы"
            case .ziyarat: return "Зияраты"
            case .sales: return "Продажи"
            case .cash: return "Касса"
            case .other: return "Другое"
            }
        }
        var symbol: String {
            switch self {
            case .flight: return "airplane"
            case .hotel: return "bed.double"
            case .transfer: return "bus"
            case .meal: return "fork.knife"
            case .guide: return "person.2"
            case .visa: return "doc.text"
            case .ziyarat: return "map"
            case .sales: return "ticket"
            case .cash: return "banknote"
            case .other: return "checklist"
            }
        }
    }
    enum Status: String, Codable, CaseIterable {
        case todo, doing, done
        var title: String {
            switch self {
            case .todo: return "К выполнению"
            case .doing: return "В работе"
            case .done: return "Выполнено"
            }
        }
        var symbol: String {
            switch self {
            case .todo: return "circle"
            case .doing: return "circle.lefthalf.filled"
            case .done: return "checkmark.circle.fill"
            }
        }
    }
    static let currencies = ["USD", "SAR", "UZS", "EUR"]
    static let maximumMinor = 999_999_999_999_999
    static func parseBudget(_ text: String) -> Int? {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        guard clean.range(of: #"^[0-9]{1,13}(\.[0-9]{1,2})?$"#, options: .regularExpression) != nil else { return nil }
        let parts = clean.components(separatedBy: ".")
        guard let whole = Int(parts[0]), let cents = Int(((parts.count == 2 ? parts[1] : "") + "00").prefix(2)) else { return nil }
        let value = whole * 100 + cents
        return value <= maximumMinor ? value : nil
    }
    static func amountText(_ amount: Int) -> String {
        amount % 100 == 0 ? String(amount / 100) : String(amount / 100) + "." + String(format: "%02d", amount % 100)
    }
    static func amount(_ minor: Int, _ currency: String) -> String {
        (Decimal(minor) / 100).formatted(.currency(code: currency))
    }
    static func day(_ date: Date) -> Int {
        Int(floor((date.timeIntervalSince1970 + 10_800) / 86_400))
    }
    static func date(_ day: Int) -> Date {
        Date(timeIntervalSince1970: Double(day) * 86_400 - 10_800)
    }
    static func dateText(_ day: Int) -> String { BusinessPlanningRules.dateText(date(day)) }
    static func clean(_ text: String, length: Int) -> Bool {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return !value.isEmpty && value.unicodeScalars.count <= length && value == text &&
            !value.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
    }

    struct Summary: Codable, Equatable, Identifiable {
        let id, name, productName: String
        let startDay, endDay, capacity, planRevision, revision: Int
        let mode: Mode
        let archived, stale: Bool
        let totalTasks, doneTasks: Int
        let makkahNights, madinahNights: Int?
        let hasMeals, hasZiyarat: Bool?
        // Optional while older calendar and detail responses are still in flight.
        var phase: String? = nil
        var modeLocked: Bool? = nil
        var allowsPlanChanges: Bool {
            !archived && (phase == nil || phase == "planned" || phase == "gathering")
        }
        // The hybrid work book is frozen once gathering begins. The sales
        // desk and the guide use separate schedules and remain accessible.
        var allowsTaskEdits: Bool {
            allowsPlanChanges && (mode == .manual || (phase != "gathering" && modeLocked != true))
        }
        var allowsModeChange: Bool {
            allowsPlanChanges && modeLocked != true && phase != "gathering"
        }
        var allowsReassignment: Bool {
            mode == .manual && !archived && !stale && (phase == "departed" || phase == "returned")
        }
        var allowsGuide: Bool { allowsPlanChanges || (!archived && phase == "departed") }
        func allowsStatus(_ task: Item) -> Bool {
            !stale && task.assignmentValid && (allowsTaskEdits || (allowsReassignment && task.component == .cash))
        }
        var dates: String { dateText(startDay) + " — " + dateText(endDay) }
        var valid: Bool {
            UUID(uuidString: id) != nil && (1...1000).contains(capacity) &&
            (0...100000).contains(startDay) && (startDay...100000).contains(endDay) &&
            revision >= 0 && planRevision > 0 && (0...100).contains(totalTasks) && (0...totalTasks).contains(doneTasks)
        }
        var title: String { name.isEmpty ? (productName.isEmpty ? "Выезд" : productName) : name }
    }
    struct Index: Decodable, Equatable {
        let ok, canManage: Bool
        let items: [Summary]
        var valid: Bool {
            ok && items.count <= 500 && items.allSatisfy { $0.valid } &&
            Set(items.map { $0.id.lowercased() }).count == items.count
        }
    }
    struct Group: Codable, Equatable, Identifiable {
        var id = UUID().uuidString.lowercased()
        var name: String
        var seats: Int
    }
    struct Member: Codable, Identifiable, Equatable {
        let id, label, role, token: String
        let version: Int
        let cashier, guide: Bool
        var manager: Bool? = nil
        var duties: [StaffDuty]? = nil
        var canManage: Bool {
            if let duties, role != "owner" {
                return manager == true && ["admin", "operator"].contains(role) && duties.contains(.booking)
            }
            if let manager { return manager && ["owner", "admin", "operator"].contains(role) }
            return role == "owner" || role == "admin"
        }
        func canTake(_ part: Component) -> Bool {
            if let duties, role != "owner" {
                switch part {
                case .cash: return duties.contains(.cashier)
                case .guide: return duties.contains(.guide)
                default: return duties.contains(.booking) || duties.contains(.sales)
                }
            }
            return ["owner", "admin", "operator"].contains(role) || (part == .cash && cashier) || (part == .guide && guide)
        }
        var roleTitle: String {
            if let duties, role != "owner" {
                return duties.isEmpty ? "Наблюдатель" : StaffDuty.label(Set(duties))
            }
            switch role {
            case "owner": return "Владелец"
            case "admin": return "Администратор"
            case "operator": return cashier ? "Менеджер и кассир" : "Менеджер"
            default: return guide ? "Гид" : cashier ? "Кассир" : "Наблюдатель"
            }
        }
    }
    struct Contract: Codable, Equatable, Identifiable {
        let id: String
        let revision, partnerRevision: Int
        let number, partnerID, partnerName: String
        let component: Component
        let kind, unit: String
        let startDay, endDay: Int
        let currency: String
        let tariffMinor, releaseDays, paymentDays, quota: Int
        // Older plans carry a private PDF snapshot without a signed edition.
        var editionDigest, supplierOrg, importID: String?
        var provenance: String {
            let origin = editionDigest == nil ? "Документ компании" : "Подписан обеими сторонами"
            return origin + " · ред. " + String(revision)
        }
        var validProvenance: Bool {
            guard let digest = editionDigest else { return supplierOrg == nil && importID == nil }
            guard let supplierOrg, !supplierOrg.isEmpty, id == partnerID, partnerRevision == 1,
                  revision > 0, UUID(uuidString: id) != nil,
                  digest.utf8.count == 64,
                  digest.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) })
            else { return false }
            return importID.map { UUID(uuidString: $0) != nil } ?? true
        }
        func applies(_ task: Item) -> Bool {
            task.component != .cash && task.component != .sales && task.route == .manual && startDay <= task.serviceDay && task.serviceDay <= endDay &&
            (component == task.component || component == .other)
        }
        var unitTitle: String { unit == "room_night" ? "номер за ночь" : unit == "person" ? "человека" : "группу" }
    }
    struct Item: Codable, Identifiable, Equatable {
        var id = UUID().uuidString.lowercased()
        var title: String
        var component: Component
        var route: Route
        var dueDay, serviceDay: Int
        var status: Status = .todo
        var assigneeID: String
        var memberToken: String?
        var groupID, contractID: String?
        var contractRevision, partnerRevision: Int?
        var editionDigest: String?
        var tariff: Contract?
        var assignmentValid: Bool = true

        func assignedMember(in members: [Member]) -> Member? {
            members.first { $0.id == assigneeID && $0.token == memberToken && $0.canTake(component) }
        }
        mutating func assign(_ member: Member) {
            if assigneeID != member.id || memberToken != member.token { status = .todo }
            assigneeID = member.id; memberToken = member.token; assignmentValid = true
        }
        mutating func bind(_ contract: Contract?) {
            if tariff != contract { status = .todo }
            tariff = contract
            editionDigest = contract?.editionDigest
            contractID = contract?.id; contractRevision = contract?.revision; partnerRevision = contract?.partnerRevision
        }
        mutating func setRoute(_ value: Route) {
            guard value != route else { return }
            route = value; status = .todo
            if route != .manual { bind(nil) }
        }
        var validBinding: Bool {
            guard let tariff else {
                return contractID == nil && contractRevision == nil && partnerRevision == nil && editionDigest == nil
            }
            return tariff.validProvenance && tariff.id == contractID && tariff.revision == contractRevision &&
                tariff.partnerRevision == partnerRevision && tariff.editionDigest == editionDigest
        }
        // A superseded price belongs to the exact saved service, never to
        // another group, date or a new task with a copied contract number.
        func rateIssue(in detail: Detail) -> String? {
            guard let tariff else { return nil }
            if let saved = detail.tasks.first(where: { $0.id == id }), saved.groupID == groupID,
               saved.component == component, saved.serviceDay == serviceDay, saved.tariff == tariff { return nil }
            if detail.contracts.contains(tariff) { return nil }
            return "Прежний тариф действует только для исходной задачи. Выберите договор или «Без договора»."
        }
        func issue(plan: Summary, members: [Member], groups: [Group]) -> String? {
            guard clean(title, length: 100) else { return "Укажите название задачи до 100 символов без переносов и лишних пробелов." }
            guard assignmentValid, assignedMember(in: members) != nil else { return "Выберите действующего сотрудника." }
            if let groupID, !groups.contains(where: { $0.id == groupID }) { return "Выберите существующую группу." }
            guard serviceDay >= plan.startDay, serviceDay <= plan.endDay, dueDay >= max(0, plan.startDay - 730), dueDay <= serviceDay
            else { return "Проверьте дату услуги и срок задачи." }
            guard validBinding, tariff?.applies(self) != false else {
                return "Выберите договор для этой услуги и даты или укажите «Без договора»."
            }
            return nil
        }
        // PUT carries only identifiers and optimistic revisions, never client prices.
        var command: Item {
            var copy = self
            copy.tariff = nil
            return copy
        }
    }

    struct Detail: Decodable, Equatable {
        let ok, canManage: Bool
        let actor: String
        let departure: Summary
        let budgetMinor: Int?
        let currency: String?
        let groups: [Group]
        let members: [Member]
        let contracts: [Contract]
        let tasks: [Item]
        var repairOnly: Bool {
            canManage && departure.allowsReassignment && tasks.contains { !$0.assignmentValid }
        }
        var canEditPlan: Bool { canManage && (departure.allowsTaskEdits || repairOnly) }
        func valid(id: String, uid: String) -> Bool {
            guard ok, actor == uid, departure.valid, departure.id.uppercased() == id.uppercased(),
                  groups.count <= 50, tasks.count <= 100, Set(groups.map(\.id)).count == groups.count,
                  Set(members.map(\.id)).count == members.count, Set(contracts.map(\.id)).count == contracts.count,
                  Set(tasks.map(\.id)).count == tasks.count, groups.allSatisfy({ (1...1000).contains($0.seats) }),
                  tasks.allSatisfy({ (0...100000).contains($0.serviceDay) && (0...100000).contains($0.dueDay) &&
                      UUID(uuidString: $0.id) != nil && $0.validBinding }) else { return false }
            if canManage {
                return members.count <= 501 && contracts.count <= 1000 && contracts.allSatisfy { $0.validProvenance } &&
                    members.contains(where: { $0.id == uid && $0.canManage }) &&
                    currencies.contains(currency ?? "") && (0...maximumMinor).contains(budgetMinor ?? -1)
            }
            return budgetMinor == nil && currency == nil && members.isEmpty && contracts.isEmpty &&
                tasks.allSatisfy { $0.assigneeID == uid && $0.assignmentValid && $0.tariff == nil && $0.contractID == nil && $0.memberToken == nil && $0.contractRevision == nil && $0.partnerRevision == nil }
        }
    }

    struct Update: Encodable, Equatable {
        let expectedRevision, planRevision: Int
        let status: Status
    }

    struct Plan: Encodable, Equatable {
        let expectedRevision, planRevision: Int
        var mode: Mode
        var budgetMinor: Int
        var currency: String
        var groups: [Group]
        var tasks: [Item]

        init?(_ detail: Detail) {
            let data = detail.departure
            guard detail.canEditPlan, data.valid, !data.archived,
                  let actor = detail.members.first(where: { $0.id == detail.actor && $0.canManage }) else { return nil }
            expectedRevision = data.revision; planRevision = data.planRevision
            mode = data.mode; budgetMinor = detail.budgetMinor ?? 0
            currency = detail.currency ?? "USD"; groups = detail.groups; tasks = detail.tasks
            guard data.revision == 0 else { return }
            groups = [Group(name: "Группа 1", seats: data.capacity)]
            let madinah = min(max(0, data.makkahNights ?? 0), data.endDay - data.startDay)
            func make(_ component: Component, _ title: String, _ lead: Int, _ offset: Int = 0) -> Item {
                // Never silently assign a restricted task to someone else.
                let eligible = actor.canTake(component)
                return Item(title: title, component: component, route: .manual, dueDay: max(0, data.startDay - lead),
                            serviceDay: data.startDay + offset, assigneeID: eligible ? actor.id : "",
                            memberToken: eligible ? actor.token : nil, assignmentValid: eligible)
            }
            tasks = [make(.flight, "Согласовать места на рейсах", 21),
                     make(.hotel, "Подтвердить номера в Мекке", 14)]
            if (data.madinahNights ?? 0) > 0 { tasks.append(make(.hotel, "Подтвердить номера в Медине", 14, madinah)) }
            tasks += [make(.visa, "Проверить визы", 7), make(.transfer, "Подтвердить автобус", 3), make(.guide, "Назначить встречу группы", 2)]
            if data.hasMeals == true { tasks.append(make(.meal, "Подтвердить питание", 5)) }
            if data.hasZiyarat == true { tasks.append(make(.ziyarat, "Согласовать зияраты", 3)) }
        }

        var allocated: Int { groups.reduce(0) { $0 + $1.seats } }
        var command: Plan {
            var copy = self
            copy.tasks = tasks.map(\.command)
            return copy
        }
        mutating func switchMode(_ next: Mode) {
            guard mode != next else { return }
            mode = next
            for i in tasks.indices {
                switch next {
                case .manual: tasks[i].setRoute(.manual)
                case .iumrah: tasks[i].setRoute(.iumrah)
                case .hybrid:
                    let usePlatform = tasks[i].component == .hotel && tasks[i].tariff == nil
                    tasks[i].setRoute(usePlatform ? .iumrah : .manual)
                }
            }
        }
        // Replacing an inactive employee after departure does not reopen work
        // already performed. Only the assignment witness may change.
        mutating func replaceInactive(_ id: String, with member: Member, in detail: Detail) {
            guard detail.repairOnly, detail.members.contains(member),
                  let old = detail.tasks.first(where: { $0.id == id && !$0.assignmentValid }),
                  let i = tasks.firstIndex(where: { $0.id == id }), member.canTake(old.component) else { return }
            tasks[i].assign(member)
            tasks[i].status = old.status
        }

        private func repairsOnly(_ detail: Detail) -> Bool {
            guard detail.repairOnly, budgetMinor == detail.budgetMinor, currency == detail.currency,
                  groups == detail.groups, tasks.count == detail.tasks.count else { return false }
            for (old, current) in zip(detail.tasks, tasks) {
                var allowed = old
                if !old.assignmentValid {
                    guard let member = current.assignedMember(in: detail.members) else { return false }
                    allowed.assign(member)
                    allowed.status = old.status
                }
                if allowed != current { return false }
            }
            return true
        }

        func issue(for detail: Detail) -> String? {
            let departure = detail.departure
            guard detail.canManage && !departure.archived && departure.revision == expectedRevision &&
                    departure.planRevision == planRevision else { return "Откройте новую версию выезда." }
            guard departure.allowsModeChange || mode == departure.mode else { return "Способ оформления уже зафиксирован." }
            guard departure.allowsTaskEdits || repairsOnly(detail) else {
                return detail.repairOnly ? "Замените всех недоступных сотрудников." : "Изменение плана недоступно."
            }
            guard currencies.contains(currency), (0...maximumMinor).contains(budgetMinor) else { return "Проверьте бюджет." }
            guard (1...50).contains(groups.count), groups.allSatisfy({ clean($0.name, length: 60) && (1...1000).contains($0.seats) }) else {
                return "Для каждой группы нужны название и хотя бы одно место."
            }
            guard allocated == departure.capacity else {
                return allocated < departure.capacity ? "Осталось распределить мест: \(departure.capacity - allocated)." : "Лишних мест: \(allocated - departure.capacity)."
            }
            guard Set(groups.map { $0.name.lowercased() }).count == groups.count else { return "Названия групп должны различаться." }
            guard (1...100).contains(tasks.count) else { return "Добавьте от 1 до 100 задач." }
            if mode == .hybrid {
                guard Set(tasks.map(\.route)).count == 2 else { return "В гибридном режиме нужны оба способа оформления." }
            } else if !tasks.allSatisfy({ $0.route.rawValue == mode.rawValue }) { return "Уточните способ оформления услуг." }
            for task in tasks {
                if let reason = task.issue(plan: departure, members: detail.members, groups: groups) ?? task.rateIssue(in: detail) {
                    return task.title.isEmpty ? reason : task.title + " · " + reason
                }
            }
            return nil
        }
    }
}


extension KeplerOrganizations.Organization {
    var managesDepartureWork: Bool {
        guard legal != "suspended", !isPendingOwner else { return false }
        // A legacy operator can edit package drafts but has no mandate to
        // commit supplier orders or manage the assignments of other staff.
        return hasExplicitDuties ? canBook : (role == .owner || role == .admin)
    }
    var seesDepartureWork: Bool {
        legal != "suspended" && !isPendingOwner &&
            (managesDepartureWork || canSell || canBook || canCollect || canGuide)
    }
}

extension AgencyDepartureWork.Plan {
    /// Split the largest group unless there are new seats to distribute.
    var canAddGroup: Bool {
        groups.count < 50 && groups.contains { $0.seats > 1 }
    }
    mutating func split(capacity: Int) {
        guard groups.count < min(capacity, 50) else { return }
        let places: Int
        if allocated < capacity {
            places = capacity - allocated
        } else {
            guard let i = groups.indices.max(by: { groups[$0].seats < groups[$1].seats }),
                  groups[i].seats > 1 else { return }
            places = groups[i].seats / 2
            groups[i].seats -= places
        }
        var n = groups.count + 1
        while groups.contains(where: { $0.name == "Группа \(n)" }) { n += 1 }
        groups.append(.init(name: "Группа \(n)", seats: places))
    }
    mutating func removeGroup(id: String, capacity: Int) {
        guard groups.count > 1, let i = groups.firstIndex(where: { $0.id == id }),
              !tasks.contains(where: { $0.groupID == id }) else { return }
        groups.remove(at: i)
        groups[0].seats += max(0, capacity - allocated)
    }
}
