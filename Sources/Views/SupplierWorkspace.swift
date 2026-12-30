import SwiftUI

@MainActor
private extension PartnerDirectoryStore {
    func makeSupplierSession() -> SupplierSession {
        let actor = client.uid
        return SupplierSession(org: org.id, actor: actor, owner: org.role == .owner,
            valid: { [self] in authorized && actor == client.uid },
            read: { [self] page in
                let path = page == 0 ? ["suppliers"] : ["suppliers", "page", String(page)]
                return try await client.masterRequest("GET", org: org, path: path)
            }, request: { [self] id, command in
                let path = id.map { ["suppliers", $0] } ?? ["suppliers"]
                let body = try command.map { try JSONEncoder().encode($0) }
                return try await client.masterRequest(command == nil ? "GET" : "POST", org: org, path: path, body: body)
            }, enroll: { [org] in
                try await SupplierSigningKey.publicKey(org: org.id, actor: actor)
            }, sign: { [org] challenge, key in
                try await SupplierSigningKey.sign(challenge: challenge, pinnedKey: key, org: org.id, actor: actor)
            }, verify: { SupplierSigningKey.verify(challenge: $0, key: $1, signature: $2) },
            changed: { [self] in invalidate() })
    }
}

@MainActor
struct SupplierWorkspace: View {
    @ObservedObject var store: PartnerDirectoryStore
    let preferred: String?
    @State private var session: SupplierSession
    @Environment(\.scenePhase) private var phase
    @State private var selected: String?
    @State private var invite = false
    @State private var inbox = false
    @State private var search = ""

    init(store: PartnerDirectoryStore, preferred: String? = nil) {
        self.store = store
        self.preferred = preferred
        _session = State(initialValue: store.makeSupplierSession())
    }

    private var rows: [SupplierDesk.Card] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return session.cards.filter { card in
            let party = card.other(session.org)
            return (!inbox || card.inbound(session.org)) && (query.isEmpty ||
                [card.title, card.component.title, party.name, party.slug].contains { $0.localizedStandardContains(query) })
        }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: BusinessDesign.Space.md) {
                if let slug = session.slug {
                    Text("Ваш адрес в iumrah · " + slug).textSelection(.enabled)
                        .font(.subheadline).foregroundStyle(BusinessDesign.muted)
                    if !session.verified {
                        Text("Можно обсудить условия. Перед подписанием каждой компании нужно пройти проверку.")
                            .font(.footnote).foregroundStyle(BusinessDesign.muted)
                    }
                    if preferred != nil {
                        Text("Выберите переговоры с поставщиком или пригласите его. PDF можно передать после принятия приглашения.")
                            .font(.subheadline)
                    }
                    if session.owner {
                        Button("Пригласить компанию") { invite = true }
                            .buttonStyle(BusinessActionStyle()).disabled(!session.ready)
                    }
                    let count = session.cards.filter { $0.inbound(session.org) }.count
                    BusinessHeaderPills(labels: ["Все", "Входящие · \(count)"], selected: inbox ? 1 : 0) { inbox = $0 == 1 }
                }
                if let message = session.message {
                    Text(message).font(.footnote)
                    if session.current {
                        Button("Обновить") { Task { await session.list(force: true) } }
                            .buttonStyle(BusinessActionStyle(primary: false)).disabled(session.busy)
                    }
                }
                if rows.isEmpty && session.slug != nil && !session.busy {
                    ContentUnavailableView(inbox ? "Нет новых приглашений" : "Переговоров пока нет",
                        systemImage: "bubble.left.and.bubble.right",
                        description: Text(session.more ? "Проверьте следующие записи." : "Проверьте поиск или сообщите партнёру адрес компании."))
                }
                ForEach(rows) { card in
                    let party = card.other(session.org)
                    Button { selected = card.id } label: {
                        BusinessOperatorRow(title: card.title, subtitle: party.name + " · " + card.status(session.org),
                                            symbol: card.component.symbol)
                            .padding(.horizontal, BusinessDesign.Size.controlInset).businessCard()
                    }.buttonStyle(.plain).disabled(session.busy)
                }
                if session.busy { ProgressView().frame(maxWidth: .infinity) }
                else if session.more {
                    Button("Показать ещё") { Task { await session.list(append: true) } }
                        .buttonStyle(BusinessActionStyle(primary: false))
                }
            }.padding(BusinessDesign.Space.page).businessAdaptiveReadableWidth()
        }.background(BusinessDesign.background)
        .navigationTitle("Переговоры").navigationBarTitleDisplayMode(.large).businessNavigationSurface()
        .toolbar(.hidden, for: .tabBar)
        .searchable(text: $search, prompt: "Компания, услуга или договор")
        .scrollDismissesKeyboard(.interactively)
        .refreshable { await session.list(force: true) }
        .navigationDestination(item: $selected) {
            SupplierThread(store: store, id: $0, existing: session, preferred: preferred)
        }
        .sheet(isPresented: $invite) {
            SupplierEditor(store: store, session: session, action: .invite, preferred: preferred)
        }
        .task(id: phase == .background) {
            if phase != .background && selected == nil { await session.list() }
        }
        .onChange(of: selected) { _, next in
            if next == nil {
                session.leaveDetail()
                if session.slug == nil && phase == .active { Task { await session.list() } }
            }
        }
        .onChange(of: phase) { _, value in
            if value == .background { invite = false; search = ""; session.clear() }
        }
        .onChange(of: session.current) { _, value in
            if !value { invite = false; search = ""; selected = nil }
        }
        .privacySensitive()
        .overlay { if phase != .active || !store.authorized { BusinessDesign.background.ignoresSafeArea() } }
    }
}

@MainActor
struct SupplierThread: View {
    @ObservedObject var store: PartnerDirectoryStore
    let id: String
    let preferred: String?
    @State private var session: SupplierSession
    @Environment(\.scenePhase) private var phase
    @State private var action: SupplierDesk.Action?
    @State private var review: SupplierDesk.Edition?
    @State private var tab = 0

    init(store: PartnerDirectoryStore, id: String, existing: SupplierSession? = nil, preferred: String? = nil) {
        self.store = store
        self.id = id
        self.preferred = preferred
        _session = State(initialValue: existing ?? store.makeSupplierSession())
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: BusinessDesign.Space.md) {
                if let message = session.message {
                    Text(message).font(.footnote)
                    if session.current {
                        Button("Обновить") { Task { await session.load(id, force: true) } }
                            .buttonStyle(BusinessActionStyle(primary: false)).disabled(session.busy)
                    }
                }
                if let info = session.detail, info.card.id == id, session.current {
                    header(info)
                    BusinessHeaderPills(labels: ["Условия","История"], selected: tab) { tab = $0 }
                    if tab == 0 { overview(info) }
                    else { timeline(info) }
                } else if session.busy { ProgressView().frame(maxWidth: .infinity) }
            }.padding(BusinessDesign.Space.page).businessAdaptiveReadableWidth()
        }.background(BusinessDesign.background)
        .navigationTitle("Договор").navigationBarTitleDisplayMode(.large).businessNavigationSurface()
        .toolbar(.hidden, for: .tabBar)
        .refreshable { await session.load(id, force: true) }
        .task(id: phase == .background) {
            if phase != .background { await session.load(id) }
        }
        .sensoryFeedback(.success, trigger: session.feedback)
        .sheet(item: $action) { action in
            SupplierEditor(store: store, session: session, action: action, preferred: preferred)
        }
        .sheet(item: $review) { edition in
            if let info = session.detail {
                SupplierReview(store: store, session: session, detail: info, edition: edition)
            }
        }
        .onChange(of: phase) { _, value in
            if value == .background { action = nil; review = nil; session.clear() }
        }
        .onChange(of: session.current) { _, value in if !value { action = nil; review = nil } }
        .privacySensitive()
        .overlay { if phase != .active || !store.authorized { BusinessDesign.background.ignoresSafeArea() } }
    }

    private func header(_ info: SupplierDesk.Detail) -> some View {
        let card = info.card
        let party = card.other(info.org)
        return VStack(alignment: .leading, spacing: 8) {
            Text(card.title).font(BusinessDesign.TypeStyle.section)
            BusinessOperatorRow(title: party.name, subtitle: party.slug + " · " + (info.agency ? "Поставщик" : "Агентство"),
                                symbol: card.component.symbol, chevron: false)
            Label(party.verified ? "Компания подтверждена" : "Компания не подтверждена",
                  systemImage: party.verified ? "checkmark.seal" : "info.circle").font(.footnote)
            BusinessInlineDivider()
            Text(card.component.title + " · " + card.status(info.org)).font(.subheadline)
            if card.state == "invited" {
                Text("Действует до " + Date(timeIntervalSince1970: Double(card.expiry)).formatted())
                    .font(.footnote).foregroundStyle(BusinessDesign.muted)
            }
        }.padding(BusinessDesign.Size.controlInset).businessCard()
    }

    @ViewBuilder private func overview(_ info: SupplierDesk.Detail) -> some View {
        if info.card.state == "invited" && !info.owner {
            Text("Управлять приглашениями может владелец компании.").font(.subheadline)
        }
        controls([.join, .decline, .withdraw], info)
        if let active = info.active, info.card.state != "ended" {
            editionRow(active, title: "Подписанные условия")
            if !info.canNegotiate || !info.card.agency.verified || !info.card.supplier.verified {
                Text("Тариф временно недоступен для новых выездов.").font(.footnote)
            } else if active.version < info.card.version {
                Text("До подписания новой версии действует прежний тариф.").font(.footnote)
            }
        }
        if let latest = info.latest, info.active?.version != latest.version,
           ["offered","accepted"].contains(info.card.state) {
            editionRow(latest, title: latest.proposer == info.org ? "Ваше предложение" : "Предложение партнёра")
            if info.allows(.accept) || info.allows(.sign) {
                Button(info.allows(.sign) ? "Проверить и подписать" : "Проверить и согласовать") { review = latest }
                    .buttonStyle(BusinessActionStyle()).disabled(!session.ready)
            } else if info.card.state == "accepted" {
                Text(!info.card.agency.verified || !info.card.supplier.verified
                     ? "Для подписания обе компании должны пройти проверку."
                     : "Ожидаем подписи владельцев, подтвердивших партнёрство.")
                    .font(.footnote).foregroundStyle(BusinessDesign.muted)
            }
        }
        if let request = info.events.last(where: { $0.action == .request }), info.card.state == "requested" {
            eventRow(request, info)
        }
        if ["open", "requested", "offered", "accepted", "active"].contains(info.card.state) {
            if !info.canNegotiate {
                Text("Проверьте владельцев и реквизиты компаний. Возобновить переговоры можно с новым приглашением.")
                    .font(.footnote).foregroundStyle(BusinessDesign.muted)
            } else if info.card.version == 30 || info.card.revision >= 246 {
                Text("Лимит версий исчерпан. Для новых условий отправьте новое приглашение.")
                    .font(.footnote).foregroundStyle(BusinessDesign.muted)
            } else if info.card.revision >= 240 {
                Text("Лимит сообщений исчерпан. Согласование договоров ещё доступно.")
                    .font(.footnote).foregroundStyle(BusinessDesign.muted)
            }
        }
        controls([.request, .offer, .importPDF, .message], info)
        if !info.editions.isEmpty {
            DisclosureGroup("Все версии · \(info.editions.count)") {
                ForEach(info.editions.reversed()) { edition in
                    editionRow(edition, title: edition.signed ? "Подписано" : (edition.accepted ? "Согласовано" : "Предложено"))
                }
            }
        }
        controls([.end], info)
    }

    private func controls(_ options: [SupplierDesk.Action], _ info: SupplierDesk.Detail) -> some View {
        ForEach(options.filter { info.allows($0) }) { choice in
            let isCounter = choice == .offer && info.latest != nil
            Button(isCounter ? "Предложить новую версию" : choice.label) {
                session.dismissNotice()
                action = choice
            }.buttonStyle(BusinessActionStyle(primary: choice == .join)).disabled(!session.ready)
        }
    }

    private func editionRow(_ edition: SupplierDesk.Edition, title: String) -> some View {
        let terms = edition.terms
        let label = AgencyPartnerRules.editAmount(terms.tariffMinor) + " " + terms.currency
        let unit = AgencyPartnerContract.Unit(rawValue: terms.unit)?.title ?? ""
        return Button { review = edition } label: {
            BusinessOperatorRow(title: title + " · \(edition.version)", subtitle: label + " · " + unit,
                                symbol: edition.signed ? "checkmark.seal" : "doc.text")
                .padding(.horizontal, BusinessDesign.Size.controlInset).businessCard()
        }.buttonStyle(.plain).disabled(session.busy)
    }

    @ViewBuilder private func timeline(_ info: SupplierDesk.Detail) -> some View {
        controls([.message], info)
        ForEach(info.events.reversed()) { event in eventRow(event, info) }
    }

    private func eventRow(_ event: SupplierDesk.Event, _ info: SupplierDesk.Detail) -> some View {
        let own = event.actor == info.uid ? "Вы" : "Ваша компания"
        let party = event.org == info.org ? own : info.card.other(info.org).name
        return VStack(alignment: .leading, spacing: 8) {
            Text(event.action.history + " · " + party).font(.headline)
            if let message = event.text { Text(message).textSelection(.enabled) }
            Text(Date(timeIntervalSince1970: Double(event.created)).formatted() + " · " + event.actor)
                .font(.footnote).foregroundStyle(BusinessDesign.muted)
            if [.offer,.importPDF,.accept,.sign].contains(event.action),
               let item = info.editions.first(where: { $0.version == event.version }) {
                Button("Версия № \(item.version)") { review = item }.frame(minHeight: 44).disabled(session.busy)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
        .padding(BusinessDesign.Size.controlInset).businessCard()
    }
}
