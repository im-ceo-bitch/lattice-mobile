import SwiftUI
import CryptoKit

enum OperatorPalette: String, CaseIterable, Identifiable {
    case ink, blue, green, violet
    var id: String { rawValue }
    var title: String {
        switch self {
        case .ink: return "Графит"
        case .blue: return "Синий"
        case .green: return "Зелёный"
        case .violet: return "Фиолетовый"
        }
    }
    var color: Color {
        switch self {
        case .ink: return BusinessDesign.ink
        case .blue: return BusinessDesign.securityBlue
        case .green: return Color(red: 0.04, green: 0.48, blue: 0.35)
        case .violet: return Color(red: 0.49, green: 0.32, blue: 0.81)
        }
    }
    static func key(_ owner: String) -> String {
        let scope = AppConfig.apiBaseURL.absoluteString + "\n" + owner
        return "business.palette." + SHA256.hash(data: Data(scope.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

struct OperatorBrandSettings: View {
    @AppStorage private var palette: String
    init(owner: String) {
        _palette = AppStorage(wrappedValue: OperatorPalette.ink.rawValue, OperatorPalette.key(owner))
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Акцент интерфейса").font(.title2.bold())
                Text("Выбор сохраняется для вашего аккаунта на этом устройстве. Фирменный стиль публичного сайта не меняется.").font(.subheadline).foregroundStyle(.secondary)
                ForEach(OperatorPalette.allCases) { choice in
                    Button {
                        palette = choice.rawValue
                    } label: {
                        HStack(spacing: 14) {
                            Circle().fill(choice.color).frame(width: 28, height: 28)
                            Text(choice.title).foregroundStyle(BusinessDesign.ink)
                            Spacer()
                            if palette == choice.rawValue { Image(systemName: "checkmark").foregroundStyle(choice.color) }
                        }.padding(18).businessCard()
                    }.buttonStyle(.plain).accessibilityAddTraits(palette == choice.rawValue ? .isSelected : [])
                }
            }.businessAdaptiveReadableWidth().padding(18)
        }.background(BusinessDesign.background).navigationTitle("Оформление")
        .navigationBarTitleDisplayMode(.inline).businessNavigationSurface().toolbar(.visible, for: .navigationBar)
    }
}

struct OperatorAccent: ViewModifier {
    @AppStorage private var palette: String
    init(owner: String) {
        _palette = AppStorage(wrappedValue: OperatorPalette.ink.rawValue, OperatorPalette.key(owner))
    }
    func body(content: Content) -> some View {
        content.tint((OperatorPalette(rawValue: palette) ?? .ink).color)
    }
}

#if DEBUG
// Entirely synthetic walkthrough. No network, account, persistent draft or checkout.
struct OperatorWalkthroughState {
    let capacity = 50
    var initial = 43
    var party = 2
    var reserved = 0
    var accepted = false
    var checked = Set<Int>()
    var rooms = BusinessCapacityPlan()
    var used: Int { initial + reserved }
    var available: Int { capacity - used }
    var pending: [Int] { [49, 50].filter { !checked.contains($0) } }
    init() {
        rooms.flightSeats = 50; rooms.returnSeats = 50
        rooms.makkah.twin = 25; rooms.madinah.quad = 12
        rooms.vehicles = [BusinessVehiclePlan(count: 2, seats: 25)]
    }
    // Local presentation states only. They never authorize a real transaction.
    var expiresAt: Date?
    var notice: String?
    var waiting = false
    var reviewed = false
    var priceChanged = false
    var unitPrice = 1250
    var acceptedPrice: Int?
    var invitation = DemoInvitation()
    var total: Int { (acceptedPrice ?? unitPrice) * party }
    var people: [String] {
        (1...party).map { index in
            switch index {
            case 1: return "Амина · D001"
            case 2: return "Марьям · D002"
            default: return "Паломник · D" + String(index)
            }
        }
    }

    mutating func hold(now: Date = Date()) {
        if reserved > 0 {
            if expire(now: now) { return }
            notice = "Повтор запроса · состав и число мест не изменились."
            return
        }
        guard reserved == 0, party > 0, party <= available, !waiting else { return }
        reserved = party
        expiresAt = now.addingTimeInterval(120)
        notice = nil
    }
    @discardableResult mutating func expire(now: Date) -> Bool {
        guard !accepted, let deadline = expiresAt, now >= deadline else { return false }
        release()
        notice = "Время истекло. Для продолжения проверьте места заново."
        return true
    }
    mutating func complete(now: Date = Date()) {
        guard !expire(now: now), reserved > 0, !accepted, reviewed,
              !priceChanged, expiresAt != nil else { return }
        accepted = true
        acceptedPrice = unitPrice
        expiresAt = nil
        notice = nil
    }
    mutating func release() {
        reserved = 0
        accepted = false
        expiresAt = nil
        acceptedPrice = nil
        reviewed = false
        priceChanged = false
        invitation = DemoInvitation()
        notice = nil
    }
    mutating func lastSeatTaken() {
        guard reserved == 0, !waiting else { return }
        party = 1
        initial = capacity
        notice = "Последнее место занял другой оператор. Бронь не создана."
    }
}

struct DemoInvitation {
    enum Phase { case absent, issued, revoked, joined }
    private(set) var phase: Phase = .absent
    private(set) var revision = 0
    private(set) var feedback = "Общий QR не раскрывает состав группы."
    mutating func issue() {
        guard phase != .joined else { return }
        revision += 1
        phase = .issued
        feedback = "Личное приглашение · версия " + String(revision)
    }
    mutating func revoke() {
        guard phase == .issued else { return }
        phase = .revoked
        feedback = "Приглашение отозвано."
    }
    mutating func respond(version: Int, personal: Bool) {
        guard phase != .joined else { return }
        guard personal, phase == .issued, version == revision else {
            feedback = "Доступ закрыт. Нужны действующее приглашение и личное подтверждение."
            return
        }
        phase = .joined
        feedback = "Участие подтверждено в демо."
    }
}

struct OperatorWalkthrough: View {
    @Environment(\.dismiss) private var dismiss
    @State private var scenario = OperatorWalkthroughState()
    @State private var manager = DemoInvitation()
    @State private var closing = DemoClosing()
    @State private var demoVersion = UUID()
    @State private var tab = 0
    @State private var reset = false
    var body: some View {
        NavigationStack {
            VStack(spacing: 10) {
                Label("Локальное демо · вымышленные данные", systemImage: "play.rectangle")
                    .font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                BusinessHeaderPills(labels: ["Продажи", "Группа", "Размещение", "Компания", "Закрытие"], selected: tab) { tab = $0 }
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        Text("Safa Comfort").font(.largeTitle.bold())
                        Text("Safa Umrah · группа #0021").foregroundStyle(.secondary)
                        if tab == 0 { sale }
                        GroupOperationsExample(capacity: scenario.rooms)
                            .id(demoVersion)
                            .frame(height: tab == 1 ? nil : 0)
                            .clipped().opacity(tab == 1 ? 1 : 0)
                            .allowsHitTesting(tab == 1).accessibilityHidden(tab != 1)
                        if tab == 2 { accommodation }
                        if tab == 3 { company }
                        if tab == 4 { settlement }
                        Button("Начать показ заново") { reset = true }.buttonStyle(BusinessActionStyle(primary: false))
                    }.businessAdaptiveReadableWidth().padding(18)
                }
            }.background(BusinessDesign.background)
            .navigationTitle("Демонстрация").navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
            .toolbar { ToolbarItem(placement: .cancellationAction) {
                Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("Закрыть")
            } }
            .task(id: scenario.expiresAt) {
                guard let deadline = scenario.expiresAt else { return }
                while !Task.isCancelled && scenario.expiresAt == deadline {
                    if scenario.expire(now: Date()) { break }
                    do { try await Task.sleep(for: .seconds(1)) } catch { break }
                }
            }
            .confirmationDialog("Сбросить демонстрацию?", isPresented: $reset) {
                Button("Сбросить", role: .destructive) { scenario = OperatorWalkthroughState(); manager = DemoInvitation(); closing = DemoClosing(); demoVersion = UUID(); tab = 0 }
            }
        }
    }
    private var company: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Safa Umrah").font(.title2.bold())
            Text("Учебная организация · Узбекистан · без юридической проверки")
            Text("Владелец · доступ к команде").font(.headline)
            Text("manager@example.invalid").foregroundStyle(.secondary)
            switch manager.phase {
            case .absent, .revoked:
                if manager.phase == .revoked { Text("Приглашение отозвано") }
                Button("Пригласить менеджера в демо") { manager.issue() }.buttonStyle(BusinessActionStyle())
            case .issued:
                Text("Ожидает принятия · версия \(manager.revision)")
                Button("Принять как менеджер") { manager.respond(version: manager.revision, personal: true) }
                    .buttonStyle(BusinessActionStyle())
                Button("Отозвать приглашение") { manager.revoke() }.buttonStyle(BusinessActionStyle(primary: false))
            case .joined:
                Text("Менеджер принял приглашение. Роль в примере · оператор.")
                Button("Перейти к продажам") { tab = 0 }.buttonStyle(BusinessActionStyle())
            }
            Text("Письма не отправляются. Доступ к настоящей компании не меняется.").font(.footnote).foregroundStyle(.secondary)
        }
    }

    private var settlement: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Учебная сверка").font(.title2.bold())
            Text("Отдельный пример на двух человек. Цифры заданы заранее. Платежей и записей в реестре нет.").font(.footnote).foregroundStyle(.secondary)
            Text(closing.stage.title).font(.headline)
            LabeledContent("Начислено", value: "2 500 USD")
            LabeledContent("Поступило", value: closing.stage == .initial ? "—" : "2 500 USD")
            LabeledContent("Возврат", value: closing.stage >= .refund ? "250 USD" : "—")
            LabeledContent("Поездка", value: closing.stage >= .finished ? "Завершена" : "Открыта")
            LabeledContent("Финансы", value: closing.stage >= .closed ? "Закрыты" : "Открыты")
            Text(closing.stage.note).font(.subheadline).foregroundStyle(.secondary)
            if let next = closing.stage.next {
                Button(next) { closing.advance() }.buttonStyle(BusinessActionStyle())
            }
            if closing.stage != .initial {
                Button("Начать сверку заново") { closing = DemoClosing() }.buttonStyle(BusinessActionStyle(primary: false))
            }
        }
    }

    private var sale: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("\(scenario.used) из \(scenario.capacity) мест").font(.title.bold()).monospacedDigit()
            ProgressView(value: Double(scenario.used), total: Double(scenario.capacity))
            Text("Свободно · \(scenario.available)").foregroundStyle(.secondary)
            if let notice = scenario.notice { Text(notice).font(.subheadline) }
            if scenario.accepted {
                Text("Демо-бронирование · #0021–01").font(.headline)
                Text("Участников · \(scenario.reserved) · Оплата не проводилась")
                DisclosureGroup("Группа и карточки клиентов") {
                    ForEach(scenario.people, id: \.self) { person in
                        NavigationLink(person) {
                            VStack(alignment: .leading, spacing: 12) {
                                Text("Демонстрационные данные").font(.footnote)
                                Text(person).font(.title.bold())
                                Text("Safa Comfort · #0021")
                                Text("Бронирование #0021–01 · участник")
                                Text("Цена на человека · " + String(scenario.acceptedPrice ?? scenario.unitPrice) + " USD")
                            }.padding(18).navigationTitle("Клиент").navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
                        }.frame(minHeight: 44)
                    }
                }
                invitation
            } else if scenario.reserved == 0 {
                availability
            } else {
                held
            }
            Text("Стоимость в демо · " + String(scenario.total) + " USD").font(.headline)
            Text("Брони, платежи и запросы поставщикам не создаются.").font(.footnote).foregroundStyle(.secondary)
        }.padding(18).businessCard()
    }

    private var availability: some View {
        VStack(alignment: .leading, spacing: 12) {
            if scenario.waiting {
                Text("В листе ожидания · место не удерживается")
                Button("Показать доступное место") {
                    scenario.initial = scenario.capacity - scenario.party
                    scenario.waiting = false
                    scenario.notice = "Появились места. Подтвердите выбор вручную."
                }.buttonStyle(BusinessActionStyle())
                Button("Выйти из очереди") { scenario.waiting = false }.buttonStyle(BusinessActionStyle(primary: false))
            } else {
                if scenario.initial == 43 && scenario.available == 7 {
                    Button("Выбрать последние семь мест") { scenario.party = 7 }.buttonStyle(BusinessActionStyle(primary: false))
                }
                Stepper("Паломников · \(scenario.party)", value: $scenario.party, in: 1...10)
                if scenario.party == 2 { Text("Сёстры · Амина и Марьям").font(.subheadline) }
                if scenario.party > scenario.available {
                    Text("Недостаточно мест").foregroundStyle(.orange)
                    Button("Встать в лист ожидания") {
                        scenario.waiting = true
                        scenario.notice = nil
                    }.buttonStyle(BusinessActionStyle())
                } else {
                    Button("Удержать места в демо") { scenario.hold() }.buttonStyle(BusinessActionStyle())
                    Button("Показать спор за последнее место") { scenario.lastSeatTaken() }
                        .buttonStyle(BusinessActionStyle(primary: false))
                }
            }
        }
    }

    private var held: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let deadline = scenario.expiresAt {
                HStack {
                    Text("Удержание · \(scenario.reserved)")
                    Spacer()
                    Text(deadline, style: .timer).monospacedDigit().multilineTextAlignment(.trailing)
                }
            }
            if scenario.priceChanged {
                Text("Тариф изменился. Проверьте новую стоимость.").foregroundStyle(.orange)
                Button("Принять \(scenario.total) USD") { scenario.priceChanged = false }
                    .buttonStyle(BusinessActionStyle())
            } else {
                Toggle("Состав и сумма проверены", isOn: $scenario.reviewed)
                Button("Оформить в демо") { scenario.complete() }
                    .buttonStyle(BusinessActionStyle()).disabled(!scenario.reviewed)
            }
            DisclosureGroup("Проверить исключения") {
                Button("Повторить запрос") { scenario.hold() }
                Button("Изменить тариф") {
                    scenario.unitPrice += 50
                    scenario.reviewed = false
                    scenario.priceChanged = true
                }
                Button("Показать истечение срока") {
                    if let deadline = scenario.expiresAt { scenario.expire(now: deadline) }
                }
            }.buttonStyle(BusinessActionStyle(primary: false))
            Button("Освободить места") { scenario.release() }.buttonStyle(BusinessActionStyle(primary: false))
        }
    }

    private var invitation: some View {
        DisclosureGroup("Личное приглашение · D001") {
            VStack(alignment: .leading, spacing: 10) {
                Text(scenario.invitation.feedback).font(.subheadline)
                if scenario.invitation.phase != .joined {
                    Button("Проверить общий QR") { scenario.invitation.respond(version: 0, personal: false) }
                    Button(scenario.invitation.revision == 0 ? "Выпустить приглашение" : "Переиздать приглашение") {
                        scenario.invitation.issue()
                    }
                    if scenario.invitation.revision > 0 {
                        Button("Проверить прежнее приглашение") {
                            let old = scenario.invitation.revision - (scenario.invitation.phase == .revoked ? 0 : 1)
                            scenario.invitation.respond(version: old, personal: true)
                        }
                    }
                    if scenario.invitation.phase == .issued {
                        Button("Отозвать приглашение") { scenario.invitation.revoke() }
                        Button("Подтвердить от лица участника") {
                            let current = scenario.invitation.revision
                            scenario.invitation.respond(version: current, personal: true)
                        }
                    }
                }
            }.buttonStyle(BusinessActionStyle(primary: false))
        }
    }
    private var accommodation: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("План на весь выезд").font(.title2.bold())
            BusinessCapacitySummary(plan: scenario.rooms, target: scenario.capacity, medina: true)
            Stepper("Двухместные в Медине · \(scenario.rooms.madinah.twin)", value: $scenario.rooms.madinah.twin, in: 0...25)
            Text("В Медине запланировано 12 четырёхместных номеров. Измените количество двухместных, чтобы проверить остаток.").font(.footnote).foregroundStyle(.secondary)
        }
    }
}

/// Scripted snapshots for a training exercise. No provider, ledger or booking state.
struct DemoClosing {
    enum Stage: Int, Comparable {
        case initial, received, duplicate, refund, finished, closed, archived, repeated
        static func < (lhs: Stage, rhs: Stage) -> Bool { lhs.rawValue < rhs.rawValue }
        var title: String {
            switch self {
            case .initial: return "Ожидаем подтверждение"
            case .received: return "Поступление учтено"
            case .duplicate: return "Повтор события"
            case .refund: return "Частичный возврат"
            case .finished: return "Поездка завершена"
            case .closed: return "Сверка завершена"
            case .archived: return "Выезд в архиве"
            case .repeated: return "Новый черновик"
            }
        }
        var note: String {
            switch self {
            case .initial: return "Сумма продажи известна. Поступление пока не подтверждено."
            case .received: return "Показано одно поступление по событию D001."
            case .duplicate: return "В этом примере D001 пришло повторно. Итог остался прежним."
            case .refund: return "Одна услуга отменена. В примере возврат подтверждён."
            case .finished: return "Группа вернулась. Сверка сумм ещё открыта."
            case .closed: return "После возврата осталось 2 250 USD до расходов и комиссий."
            case .archived: return "Данные исходной поездки сохранены в учебном примере."
            case .repeated: return "Выше показана исходная поездка. В новом примере нет пассажиров, оплат и подтверждений."
            }
        }
        var next: String? {
            switch self {
            case .initial: return "Показать поступление"
            case .received: return "Повторить событие"
            case .duplicate: return "Показать возврат"
            case .refund: return "Завершить поездку"
            case .finished: return "Показать результат сверки"
            case .closed: return "Перейти в архив"
            case .archived: return "Показать повторный выезд"
            case .repeated: return nil
            }
        }
    }
    private(set) var stage = Stage.initial
    mutating func advance() {
        if let next = Stage(rawValue: stage.rawValue + 1) { stage = next }
    }
}

#endif
