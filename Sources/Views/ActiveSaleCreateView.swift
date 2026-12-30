import SwiftUI

/// Reads seats only while this sheet is active. The chosen departure is a
/// quote snapshot. A newer price, new date or smaller party needs user input.
@MainActor
struct ActiveSaleCreateView: View {
    let client: KeplerOrganizations
    let org: KeplerOrganizations.Organization
    let valid: () -> Bool
    let onAccessDenied: @MainActor () async -> Void
    let opened: (String) -> Void

    private struct Offer: Identifiable, Equatable {
        let plan: BusinessDeparturePlan
        let subtitle: String
        let search: String
        var id: UUID { plan.id }

        init(_ plan: BusinessDeparturePlan) {
            self.plan = plan
            let category = BusinessPackageCategory.title(plan.product.category)
            let date = BusinessPlanningRules.dateText(plan.startDate)
            subtitle = category + " · " + date
            search = [plan.displayName, plan.product.displayName, category, date].joined(separator: " ")
        }
    }

    // Exclude the changing server clock and other sales' private details.
    private struct Seats: Equatable {
        let revision, capacity, available: Int
        let open: Bool

        func limit(for plan: BusinessDeparturePlan) -> Int {
            guard open, plan.revision == revision, plan.maximum == capacity else { return 0 }
            return min(20, available)
        }
    }

    private struct Attempt {
        let id = UUID()
        let plan: BusinessDeparturePlan
        let party: Int
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @StateObject private var cadence = AgencyPollingCadence(interval: 6)
    @State private var reads = AgencyWorkspaceReads()
    @State private var offers: [Offer] = []
    @State private var inventory: [UUID: Seats] = [:]
    @State private var selection: Offer?
    @State private var party = 1
    @State private var search = ""
    @State private var searching = false
    @State private var attempt: Attempt?
    @State private var sample = false
    @State private var sampleMode: SaleFulfillmentMode = .manual
    @State private var sampleAttempt: String?
    private var submitted: Bool { attempt != nil || sampleAttempt != nil }
    @State private var accessDenied = false
    @State private var busy = false
    @State private var ready = false
    @State private var readIssue: String?
    @State private var saleIssue: String?
    @State private var confirmClose = false

    private var filtered: [Offer] {
        let text = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? offers : offers.filter { $0.search.localizedCaseInsensitiveContains(text) }
    }

    private var latest: Offer? { offers.first { $0.id == selection?.id } }

    private var limit: Int {
        guard let selection, selection == latest, readIssue == nil, ready else { return 0 }
        return inventory[selection.id]?.limit(for: selection.plan) ?? 0
    }

    private var canCreate: Bool {
        !busy && !accessDenied && phase == .active && valid() && (submitted || (sample ? (1...20).contains(party) : party <= limit))
    }

    var body: some View {
        Form {
            if let readIssue {
                Section {
                    Text(readIssue).font(.footnote).foregroundStyle(.secondary)
                    Button("Обновить данные") { Task { await refresh(force: true) } }
                }
            }
            departures
            if sample { sampleOptions }
            else if let selection { travelers(selection) }
            if let saleIssue { Text(saleIssue).font(.footnote).foregroundStyle(.secondary) }
            Section {
                Button(!submitted || busy ? "Начать продажу" : "Проверить и повторить") {
                    Task { await create() }
                }.buttonStyle(BusinessActionStyle(isLoading: busy)).disabled(!canCreate)
                    .accessibilityIdentifier("sale.start")
                if submitted && !busy {
                    Text("Повтор отправит тот же запрос. Вторая продажа не создастся.")
                        .font(.footnote).foregroundStyle(.secondary)
                } else if sample {
                    Text("Готовые анкеты и тестовые расчёты. Места в компании и деньги на её счёте не изменятся.")
                        .font(.footnote).foregroundStyle(.secondary)
                } else {
                    Text("После начала продажи места в группе будут закреплены за вами на 15 минут.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Новая продажа").navigationBarTitleDisplayMode(.large).businessNavigationSurface()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Закрыть") { if !submitted { dismiss() } else { confirmClose = true } }
                    .disabled(busy)
            }
            ToolbarItem(placement: .primaryAction) {
                Button { Task { await refresh(force: true) } } label: { Image(systemName: "arrow.clockwise") }
                    .accessibilityLabel("Обновить выезды и места").disabled(busy || submitted)
            }
        }
        .searchable(text: $search, isPresented: $searching, prompt: "Пакет или дата")
        .scrollDismissesKeyboard(.interactively)
        .interactiveDismissDisabled(busy || submitted)
        .confirmationDialog("Результат ещё не подтверждён", isPresented: $confirmClose, titleVisibility: .visible) {
            Button("Закрыть", role: .destructive) { dismiss() }
            Button("Остаться", role: .cancel) {}
        } message: {
            Text("Перед новой продажей обновите список активных продаж и проверьте, появился ли черновик.")
        }
        .refreshable { await refresh(force: true) }
        .task(id: phase) {
            guard phase == .active else { return }
            while valid() && !Task.isCancelled {
                await refresh(force: false)
                do { try await Task.sleep(for: .seconds(selection == nil ? 12 : 6)) }
                catch { return }
            }
        }
        .onChange(of: phase) { _, next in
            if next != .active { reads.invalidate() }
            if next == .background || !ready { cadence.reset() }
        }
        .privacySensitive()
        .allowsHitTesting(phase == .active)
        .accessibilityHidden(phase != .active)
        .overlay { if phase != .active || !valid() { BusinessDesign.background.ignoresSafeArea() } }
    }

    private var departures: some View {
        Section("Пакет и дата") {
            if !ready && readIssue == nil { ProgressView("Проверяем места") }
            ForEach(filtered) { offer in
                let seats = inventory[offer.id]
                Button { choose(offer) } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(offer.plan.displayName).font(.headline).foregroundStyle(.primary)
                            Text(offer.subtitle).font(.subheadline).foregroundStyle(.secondary)
                            Text("$" + offer.plan.targetPrice + " / чел. · " + availability(offer, seats))
                                .font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if selection == offer { Image(systemName: "checkmark.circle.fill") }
                    }.contentShape(Rectangle())
                }
                .disabled(submitted || readIssue != nil || (seats?.limit(for: offer.plan) ?? 0) == 0)
                .accessibilityAddTraits(selection == offer ? .isSelected : [])
            }
            if search.isEmpty || "Пример выезда Умра · Комфорт Ташкент Джидда Медина".localizedCaseInsensitiveContains(search) {
                Button {
                    selection = nil
                    searching = false
                    sample = true
                    party = min(20, max(1, party))
                    saleIssue = nil
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("Умра · Комфорт").font(.headline).foregroundStyle(.primary)
                            Text("Пример выезда · через 30 дней").font(.subheadline).foregroundStyle(.secondary)
                            Text(ActiveSale.money(150_000) + " / чел.").font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if sample { Image(systemName: "checkmark.circle.fill") }
                    }.contentShape(Rectangle())
                }
                .accessibilityIdentifier("sale.sample")
                .accessibilityAddTraits(sample ? .isSelected : [])
                .disabled(submitted || busy || accessDenied)
            } else if ready && filtered.isEmpty && readIssue == nil {
                ContentUnavailableView.search(text: search)
            }
        }
    }

    private var sampleOptions: some View {
        Group {
            Section("Оформление выезда") {
                ForEach(SaleFulfillmentMode.allCases) { level in
                    Button { sampleMode = level } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(level.title).foregroundStyle(.primary).font(.headline)
                                Text(level.subtitle).foregroundStyle(.secondary).font(.subheadline)
                            }
                            Spacer()
                            Image(systemName: sampleMode == level ? "checkmark.circle.fill" : "circle")
                        }.contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("sale.mode." + level.rawValue)
                    .accessibilityAddTraits(sampleMode == level ? .isSelected : [])
                }
            }
            Section("Клиенты") {
                Stepper("Путешественников · \(party)", value: $party, in: 1...20)
                LabeledContent("Итого", value: ActiveSale.money(150_000 * party)).monospacedDigit()
            }
        }.disabled(submitted || busy || accessDenied)
    }

    private func availability(_ offer: Offer, _ seats: Seats?) -> String {
        guard readIssue == nil else { return "Требуется обновление" }
        guard let seats, offer.plan.revision == seats.revision, offer.plan.maximum == seats.capacity else {
            return "Проверьте версию выезда"
        }
        guard seats.open else { return "Продажи закрыты" }
        return seats.available == 0 ? "Мест нет" : "Свободно \(seats.available) из \(seats.capacity)"
    }

    private func travelers(_ offer: Offer) -> some View {
        Section("Клиенты") {
            Text(offer.plan.displayName + " · " + BusinessPlanningRules.dateText(offer.plan.startDate))
                .font(.subheadline).foregroundStyle(.secondary)
            if limit > 0 && party <= limit {
                Stepper("Путешественников · \(party)", value: $party, in: 1...limit)
                    .disabled(submitted)
                    .onChange(of: party) { _, _ in saleIssue = nil }
            } else {
                Text("Путешественников · \(party)")
            }
            if !submitted && readIssue == nil {
                if let latest, latest != offer {
                    Text("Выезд изменился. Проверьте дату и цену перед продолжением.")
                    Button("Выбрать \(latest.subtitle) · $\(latest.plan.targetPrice) за человека") { choose(latest) }
                        .disabled((inventory[latest.id]?.limit(for: latest.plan) ?? 0) == 0)
                } else if latest == nil {
                    Text("Этот выезд больше не предлагается. Выберите другой.")
                } else if limit == 0 {
                    Text(availability(offer, inventory[offer.id])).foregroundStyle(.secondary)
                } else if party > limit {
                    Text("Для всей группы мест не хватает. Выберите другой выезд или измените количество.")
                    Button("Уменьшить количество до \(limit)") { party = limit; saleIssue = nil }
                }
            }
            if let price = offer.plan.price {
                let total = price * Decimal(party)
                LabeledContent("Итого", value: total.formatted(.currency(code: "USD")))
                    .monospacedDigit()
            }
        }
    }

    private func choose(_ offer: Offer) {
        guard !submitted, (inventory[offer.id]?.limit(for: offer.plan) ?? 0) > 0 else { return }
        sample = false
        selection = offer
        searching = false
        saleIssue = nil
    }

    private func refresh(force: Bool) async {
        guard valid(), phase == .active, !busy, !submitted, !sample || force, !reads.inFlight,
              cadence.begin(force: force), let key = reads.begin() else { return }
        defer { reads.finish(key) }
        do {
            let rows = try await client.saleInventory(org)
            guard accepts(key) else { return }
            var counts = [UUID: Seats]()
            for row in rows {
                guard let id = UUID(uuidString: row.groupID), counts[id] == nil, row.current else {
                    throw KeplerOrganizations.Fault.unavailable
                }
                counts[id] = Seats(revision: row.groupRevision, capacity: row.capacity,
                                   available: row.available, open: row.open)
            }
            // Seat changes alone never trigger a second request for the catalog.
            let changed = counts.count != inventory.count || counts.contains { id, value in
                inventory[id]?.revision != value.revision || inventory[id]?.open != value.open
            }
            if !ready || force || changed {
                let result = try await client.remotePlans(in: org, policy: .reload)
                guard accepts(key) else { return }
                let next = result.departures.filter {
                    !$0.archived && $0.directSales && $0.revision > 0 && $0.product.currency == "USD" &&
                    $0.price != nil && $0.issues.isEmpty
                }.sorted {
                    if $0.startDate != $1.startDate { return $0.startDate < $1.startDate }
                    return $0.id.uuidString < $1.id.uuidString
                }.map(Offer.init)
                if offers != next { offers = next }
            }
            accessDenied = false
            if inventory != counts { inventory = counts }
            if readIssue != nil { readIssue = nil }
            if !ready { ready = true }
            cadence.succeed()
        } catch {
            guard accepts(key) else { return }
            let lost = accessLost(error)
            cadence.fail(accessLost: lost)
            if lost { await denyAccess() }
            else {
                let warning = "Не удалось проверить свободные места. Обновите данные."
                if readIssue != warning { readIssue = warning }
            }
        }
    }

    private func accepts(_ key: UUID) -> Bool {
        valid() && !Task.isCancelled && phase == .active && reads.generation == key && !busy && !submitted
    }

    private func create() async {
        guard canCreate else { return }
        if sample {
            let id = sampleAttempt ?? SaleSandbox.saleID()
            sampleAttempt = id
            busy = true
            reads.invalidate()
            defer { busy = false }
            do {
                let result = try await client.startSampleSale(org, id: id, mode: sampleMode, party: party)
                guard valid(), !Task.isCancelled, phase != .background else { return }
                opened(result.sale.id)
            } catch {
                guard valid(), !Task.isCancelled, phase != .background else { return }
                if accessLost(error) { await denyAccess(); return }
                if let rejection = error as? AgencySalesContract.Rejected,
                   [400,404,409,422].contains(rejection.status) {
                    sampleAttempt = nil
                    saleIssue = "Выезд недоступен. Обновите данные перед повтором."
                } else {
                    saleIssue = "Сервер не подтвердил создание. Проверьте продажу ещё раз."
                }
            }
            return
        }
        guard let selection else { return }
        let command = attempt ?? Attempt(plan: selection.plan, party: party)
        attempt = command
        busy = true
        reads.invalidate()
        defer { busy = false }
        do {
            let result = try await client.createSale(org, id: command.id, group: command.plan, party: command.party)
            guard result.ok, UUID(uuidString: result.sale.id) == command.id,
                  UUID(uuidString: result.sale.groupID) == command.plan.id, result.sale.party == command.party else {
                throw KeplerOrganizations.Fault.unavailable
            }
            guard valid(), !Task.isCancelled, phase != .background else { return }
            opened(result.sale.id)
        } catch {
            guard valid(), !Task.isCancelled, phase != .background else { return }
            if accessLost(error) { await denyAccess(); return }
            if let rejection = error as? AgencySalesContract.Rejected,
               [400, 404, 409, 413, 422].contains(rejection.status) {
                attempt = nil
                busy = false
                saleIssue = "Проверьте свободные места, цену и дату выезда."
                readIssue = "Проверяем изменения выезда."
                await refresh(force: true)
            } else {
                // Unknown receipt: freeze the original UUID, date, revision and
                // party. Trying again must not consume a second block of seats.
                saleIssue = "Результат запроса не подтверждён. Проверьте продажу ещё раз."
            }
        }
    }

    private func accessLost(_ error: Error) -> Bool {
        if let rejected = error as? AgencySalesContract.Rejected { return [401, 403].contains(rejected.status) }
        if let fault = error as? KeplerOrganizations.Fault {
            switch fault { case .denied, .login: return true; default: return false }
        }
        return false
    }

    private func denyAccess() async {
        accessDenied = true
        offers = []; inventory = [:]; selection = nil; search = ""
        attempt = nil; sampleAttempt = nil; sample = false; saleIssue = nil; ready = false
        readIssue = "Доступ к продажам закрыт."
        await onAccessDenied()
    }
}
