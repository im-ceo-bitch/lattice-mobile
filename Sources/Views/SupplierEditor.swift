import SwiftUI

@MainActor
struct SupplierEditor: View {
    @ObservedObject var store: PartnerDirectoryStore
    let session: SupplierSession
    let action: SupplierDesk.Action
    let base: SupplierDesk.Detail?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var title = ""
    @State private var slug = ""
    @State private var side = "agency"
    @State private var component: AgencyPartner.Kind
    @State private var text = ""
    @State private var draft: SupplierTermsDraft
    @State private var importID: String
    @State private var original: AgencyPartnerContract?
    @State private var consent = false
    @State private var confirm = false
    @State private var discard = false

    init(store: PartnerDirectoryStore, session: SupplierSession, action: SupplierDesk.Action, preferred: String?) {
        self.store = store
        self.session = session
        self.action = action
        self.base = session.detail
        let partner = store.directory?.contracts.first { $0.id == preferred }?.partner
        let kind = store.directory?.partners.first { $0.id == partner }?.kind
        _component = State(initialValue: kind ?? .hotel)
        _draft = State(initialValue: SupplierTermsDraft(previous: session.detail?.latest?.terms,
                                                       hotel: session.detail?.card.component == .hotel))
        _importID = State(initialValue: preferred ?? "")
    }

    private var recipient: String {
        if action == .invite { return slug.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        guard let party = base?.card.other(session.org) else { return "" }
        return party.name + " · " + party.slug
    }

    private var imports: [AgencyPartnerContract] {
        guard let directory = store.directory else { return [] }
        let allowed = Set(directory.partners.filter { $0.kind == base?.card.component && !$0.archived }.map(\.id))
        return directory.contracts.filter { !$0.archived && allowed.contains($0.partner) }
    }

    private var selected: AgencyPartnerContract? { imports.first { $0.id == importID } }

    private func partnerName(_ item: AgencyPartnerContract) -> String {
        store.directory?.partners.first { $0.id == item.partner }?.name ?? ""
    }

    private var command: SupplierDesk.Command? {
        var value = SupplierDesk.Command(action: action, revision: base?.card.revision)
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch action {
        case .invite:
            let label = title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard AgencyIdentityPolicy.validDomainLabel(recipient), recipient != session.slug,
                  SupplierDesk.validText(label, limit: 100, multiline: false) else { return nil }
            value.revision = nil
            value.targetSlug = recipient
            value.title = label
            value.component = component
            value.side = side
        case .message, .request:
            guard SupplierDesk.validText(body, limit: 1000) else { return nil }
            value.text = body
        case .offer:
            guard let terms = draft.terms else { return nil }
            value.terms = terms
        case .importPDF:
            guard consent, let item = selected, store.notice == nil,
                  SupplierDesk.validText(body, limit: 1200, required: false) else { return nil }
            value.importID = item.id
            value.importRevision = item.revision
            value.conditions = body
        case .join, .decline, .withdraw, .end: break
        case .accept, .sign: return nil
        }
        return value
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                ScrollView {
                    VStack(alignment: .leading, spacing: BusinessDesign.Space.md) {
                        if action != .invite { Text(recipient).font(BusinessDesign.TypeStyle.section) }
                        fields
                    }.disabled(!session.ready).padding(BusinessDesign.Space.page).businessAdaptiveReadableWidth()
                }.scrollDismissesKeyboard(.interactively)
                VStack(spacing: 10) {
                    if let message = session.message { Text(message).font(.footnote) }
                    if session.retryable {
                        Button("Повторить отправку") { send(retry: true) }.buttonStyle(BusinessActionStyle())
                    } else {
                        Button(buttonTitle) {
                            if action == .request || action == .message { send() } else { confirm = true }
                        }.buttonStyle(BusinessActionStyle(isLoading: session.busy))
                            .disabled(command == nil || !session.ready || phase != .active)
                    }
                }.padding(.horizontal, BusinessDesign.Space.page).padding(.bottom, 12)
            }.background(BusinessDesign.background)
            .navigationTitle(action.label).navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") {
                        if session.retryable || action == .offer || !text.isEmpty || !slug.isEmpty || !title.isEmpty {
                            discard = true
                        } else { dismiss() }
                    }.disabled(session.busy)
                }
            }
            .interactiveDismissDisabled(session.busy || session.retryable || action == .offer ||
                                        !text.isEmpty || !slug.isEmpty || !title.isEmpty)
            .confirmationDialog("Закрыть без сохранения?", isPresented: $discard, titleVisibility: .visible) {
                Button("Закрыть", role: .destructive) { dismiss() }
            }
            .confirmationDialog(action.label + "?", isPresented: $confirm, titleVisibility: .visible) {
                Button(buttonTitle, role: destructive ? .destructive : nil) { send() }
            } message: {
                Text(action == .importPDF ? "Оригинал договора и его условия получит " + recipient : recipient)
            }
            .sheet(item: $original) { PartnerOriginal(store: store, contract: $0) }
            .task { if action == .importPDF { await store.refresh(force: false) } }
            .onChange(of: selected) { _, _ in consent = false }
            .onChange(of: phase) { _, next in if next == .background { dismiss() } }
            .onChange(of: session.current) { _, active in if !active { dismiss() } }
            .privacySensitive()
            .overlay { if phase != .active || !session.current { BusinessDesign.background.ignoresSafeArea() } }
        }
    }

    private var destructive: Bool { [.end,.decline,.withdraw].contains(action) }
    private var buttonTitle: String {
        switch action {
        case .message, .request: "Отправить"
        case .offer: "Отправить предложение"
        case .importPDF: "Передать PDF и условия"
        default: action.label
        }
    }

    private func send(retry: Bool = false) {
        guard phase == .active else { return }
        let payload = command
        Task {
            let sent: Bool
            if retry { sent = await session.retry() }
            else if let payload { sent = await session.submit(payload) }
            else { return }
            if sent { dismiss() }
        }
    }

    @ViewBuilder private var fields: some View {
        switch action {
        case .invite:
            Picker("Моя компания", selection: $side) {
                Text("Агентство").tag("agency")
                Text("Поставщик").tag("supplier")
            }.pickerStyle(.segmented)
            field("Адрес партнёра в iumrah", $slug, keyboard: .asciiCapable)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            caption("Укажите только первую часть адреса. Например, для safar.iumrah.uz введите safar.")
            field("Тема переговоров", $title)
            Picker("Услуга", selection: $component) {
                ForEach(AgencyPartner.Kind.allCases, id: \.self) { Text($0.title).tag($0) }
            }.pickerStyle(.menu)
            caption("Приглашение доступно владельцу компании 7 дней.")
            enrollment
        case .join:
            if let card = base?.card { Text(card.title + " · " + card.component.title) }
            caption("Вы участвуете как " + (base?.agency == true ? "агентство." : "поставщик."))
            enrollment
        case .message, .request:
            multiline(action == .request ? "Даты, объём и пожелания к тарифу" : "Сообщение", $text, 1000)
            caption("Переписку видят сотрудники обеих компаний с доступом к переговорам.")
        case .offer: offer
        case .importPDF: documents
        case .end:
            Text("Договор станет недоступен для новых выездов. История, прежние назначения и обязательства сохранятся.")
        case .withdraw, .decline: Text("Чтобы вернуться к переговорам, потребуется новое приглашение.")
        case .sign, .accept: EmptyView()
        }
    }

    private var enrollment: some View {
        caption("Для подписи закрепим ключ этого устройства за владельцем. Подписывать версии нужно здесь. Приглашение не создаёт бронь или платёж.")
    }

    @ViewBuilder private var documents: some View {
        if let notice = store.notice {
            Text(notice)
            Button("Обновить договоры") { Task { await store.refresh(force: true) } }
        } else if imports.isEmpty {
            Text("В справочнике нет договоров для этой услуги. Добавьте PDF в карточке партнёра.")
        } else {
            Picker("Договор", selection: $importID) {
                Text("Выберите договор").tag("")
                ForEach(imports) { item in
                    Text(partnerName(item) + " · № " + item.number).tag(item.id)
                }
            }.pickerStyle(.menu)
            if let item = selected {
                Text(partnerName(item)).font(.headline)
                SupplierTermsSummary(terms: .init(item))
                Button("Открыть оригинал PDF") { original = item }.buttonStyle(BusinessActionStyle(primary: false))
                multiline("Дополнительные условия", $text, 1200)
                Toggle("Передать оригинал PDF и условия компании «" + recipient + "»", isOn: $consent)
                caption("Сверьте получателя с реквизитами договора. Переданный PDF останется в истории этой версии даже после архивации.")
            }
        }
    }

    @ViewBuilder private var offer: some View {
        if base?.latest != nil {
            caption("Партнёр получит новую версию. Обе стороны должны заново согласовать и подписать её. PDF из прошлой версии не переносится.")
        }
        field("Номер договора", $draft.number)
        calendar("Начало", $draft.startDay)
        calendar("Окончание", $draft.endDay)
        if draft.startDay > draft.endDay { caption("Окончание не может быть раньше начала.") }
        Picker("Условия", selection: $draft.kind) {
            ForEach(AgencyPartnerContract.Kind.allCases, id: \.self) { Text($0.title).tag($0.rawValue) }
        }.pickerStyle(.menu)
        Picker("Единица тарифа", selection: $draft.unit) {
            ForEach(AgencyPartnerContract.Unit.allCases, id: \.self) { Text($0.title).tag($0.rawValue) }
        }.pickerStyle(.menu)
        HStack(alignment: .bottom) {
            field("Тариф", $draft.amount, keyboard: .decimalPad)
            Picker("Валюта", selection: $draft.currency) {
                ForEach(AgencyPartnerRules.currencies, id: \.self) { Text($0).tag($0) }
            }.pickerStyle(.menu).frame(minHeight: 48)
        }
        if !draft.amount.isEmpty && AgencyPartnerRules.minor(draft.amount) == nil {
            caption("Введите сумму от 0,01 до 10 млрд с точностью до сотых.")
        }
        if draft.kind != "price" {
            field("Количество единиц до 100 000", $draft.quota, keyboard: .numberPad)
            field("Снятие квоты за сколько дней", $draft.release, keyboard: .numberPad)
        }
        field("Оплата за сколько дней", $draft.payment, keyboard: .numberPad)
        caption("Сроки от 0 до 3650 дней до услуги. Ноль означает день услуги.")
        multiline("Дополнительные условия", $draft.conditions, 1200)
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(.footnote).foregroundStyle(BusinessDesign.muted)
    }
    private func multiline(_ label: String, _ value: Binding<String>, _ limit: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.subheadline.weight(.medium))
            TextField(label, text: value, axis: .vertical).lineLimit(3...10).accessibilityLabel(label)
                .padding(BusinessDesign.Size.controlInset).businessCard()
            caption("\(value.wrappedValue.unicodeScalars.count) / \(limit)")
        }
    }
    private func field(_ label: String, _ value: Binding<String>, keyboard: UIKeyboardType = .default) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.subheadline.weight(.medium))
            TextField(label, text: value).keyboardType(keyboard).businessInputSurface()
        }
    }
    private func calendar(_ label: String, _ day: Binding<Int>) -> some View {
        let range = AgencyPartnerRules.dateRange
        let date = Binding<Date>(get: { AgencyPartnerRules.date(day.wrappedValue) },
                                 set: { day.wrappedValue = AgencyPartnerRules.day($0) })
        return DatePicker(label, selection: date,
                   in: AgencyPartnerRules.date(range.lowerBound)...AgencyPartnerRules.date(range.upperBound),
                   displayedComponents: .date)
            .environment(\.timeZone, AgencyPartnerRules.timeZone)
            .environment(\.calendar, Calendar(identifier: .gregorian))
    }
}
