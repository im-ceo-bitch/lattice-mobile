import SwiftUI
import CoreImage.CIFilterBuiltins
import UIKit

/// Family payment, separate from the customer invitation QR. Only a
/// server-supplied, unexpired link is shareable. There is no local "paid".
@MainActor
struct PayCollectionView: View {
    private let company: String
    private let booking: String
    private let onMutation: @MainActor () -> Void
    @Environment(\.scenePhase) private var phase
    @State private var session: PayCollectionSession
    @State private var statement = ""
    @State private var decision: PayCollection.Command?
    @FocusState private var editing: Bool

    init(client: KeplerOrganizations, org: KeplerOrganizations.Organization, saleID: String,
         valid: @escaping @MainActor () -> Bool, onMutation: @escaping @MainActor () -> Void = {}) {
        company = org.name
        booking = String(saleID.suffix(8)).uppercased()
        self.onMutation = onMutation
        _session = State(initialValue: PayCollectionSession(client: client, org: org, saleID: saleID, valid: valid))
    }

    private var active: Bool { session.current && phase == .active }

    var body: some View {
        surface
            .task(id: active) { if active { await session.load() } }
            .onChange(of: phase) { _, next in
                if next == .background { clear(background: true) }
            }
            .onChange(of: session.current) { _, current in if !current { clear() } }
            .onDisappear { clear() }
            .onChange(of: session.receipt) { _, _ in
                statement = ""
                onMutation()
            }
            .sensoryFeedback(.success, trigger: session.settlement)
            .privacySensitive()
            .allowsHitTesting(phase == .active)
            .accessibilityHidden(phase != .active)
            .overlay { if phase != .active { BusinessDesign.background.ignoresSafeArea() } }
            .alert("Подтвердите действие", isPresented: prompt, presenting: decision) { command in
                Button("Назад", role: .cancel) {}
                Button(command.action.title) { send(command) }
            } message: { command in
                Text(confirmation(command))
            }
    }

    private var prompt: Binding<Bool> {
        Binding(get: { decision != nil }, set: { if !$0 { decision = nil } })
    }

    private var surface: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: BusinessDesign.Space.md) {
                if !session.current {
                    ContentUnavailableView("Нет доступа к платежам", systemImage: "lock",
                        description: Text("Вернитесь к брони и проверьте права в компании."))
                } else {
                    Text(company + " · Бронь " + booking).font(.subheadline).foregroundStyle(BusinessDesign.muted)
                    if let message = session.message { warning(message) }
                    if let data = session.snapshot {
                        content(data)
                    } else if session.message == nil {
                        ProgressView("Проверяем состояние брони").frame(maxWidth: .infinity).padding(.vertical)
                    }
                }
            }.padding(BusinessDesign.Space.page).businessAdaptiveReadableWidth()
        }
        .background(BusinessDesign.background)
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("iUmrah Pay").navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { Task { await reload() } } label: { Image(systemName: "arrow.clockwise") }
                    .accessibilityLabel("Обновить данные брони").disabled(session.busy || !active)
            }
        }
        .refreshable { await reload() }
    }

    @ViewBuilder private func content(_ data: PayCollection) -> some View {
        if !data.enabled && data.item == nil {
            ContentUnavailableView("Онлайн-оплата отключена", systemImage: "creditcard",
                description: Text(data.explanation ?? "Для этой компании платёжный канал не настроен."))
        } else {
            Label("Тестовый режим. Реальные деньги не списываются.", systemImage: "testtube.2")
                .font(.subheadline.weight(.medium)).accessibilityElement(children: .combine)
            balance(data)
            if let text = data.explanation {
                Text(text).font(.subheadline).foregroundStyle(BusinessDesign.muted)
            }
            if let item = data.item {
                payment(item, data)
            } else if data.allowed.contains(.create) {
                Text("Ссылка будет на весь остаток. Наличный аванс внесите в кассу до создания ссылки.")
                    .font(.subheadline).foregroundStyle(BusinessDesign.muted)
                action(.create, data)
            } else if data.enabled && data.issue == nil && data.dueMinor > 0 {
                Text("Проверьте права и сумму заявки кассиру. Для ссылки нужен весь остаток брони.")
                    .font(.subheadline).foregroundStyle(BusinessDesign.muted)
            }
        }
    }

    private func balance(_ data: PayCollection) -> some View {
        VStack(alignment: .leading, spacing: BusinessDesign.Space.sm) {
            Text(data.netTotalMinor == 0 ? "Оплата не требуется" :
                 (data.dueMinor == 0 ? "Оплачено полностью" : "Остаток по брони"))
                .font(.subheadline.weight(.medium))
            Text(ActiveSale.money(data.dueMinor == 0 ? data.paidMinor : data.dueMinor))
                .font(BusinessDesign.TypeStyle.hero).monospacedDigit().minimumScaleFactor(0.74)
            Divider()
            if let reduction = data.reductionMinor, reduction > 0 {
                LabeledContent("Изначально", value: ActiveSale.money(data.totalMinor))
                LabeledContent("Снижение стоимости", value: ActiveSale.money(reduction))
            }
            LabeledContent("Стоимость", value: ActiveSale.money(data.netTotalMinor))
            LabeledContent("Учтено всего", value: ActiveSale.money(data.paidMinor))
            if let item = data.item, item.netMinor > 0 {
                LabeledContent("Из них через iUmrah Pay", value: ActiveSale.money(item.netMinor))
            }
        }
        .monospacedDigit()
        .padding(BusinessDesign.Size.controlInset).businessCard()
    }

    @ViewBuilder private func payment(_ item: PayCollection.Item, _ data: PayCollection) -> some View {
        if item.status == .open {
            TimelineView(.explicit(checkpoints(item))) { _ in
                checkout(item, data, now: session.serverNow())
            }
        } else {
            Text(data.allowed.contains(.capture) ? "Сумма авторизована" : item.status.title)
                .font(BusinessDesign.TypeStyle.section).accessibilityAddTraits(.isHeader)
        }
        if data.allowed.contains(.capture) {
            Text("Авторизация резервирует сумму. В кассу она попадёт только после сверки с банковской выпиской.")
                .font(.subheadline).foregroundStyle(BusinessDesign.muted)
            action(.capture, data)
        }
        if data.allowed.contains(.renew) { action(.renew, data) }
        if data.allowed.contains(.reconcile) { bankStatement(data) }
        if data.allowed.contains(.refresh) {
            action(.refresh, data, primary: false)
        }
        if !item.returns.isEmpty { cases(item) }
        details(item)
    }

    // Reevaluate only at expiry. No timer-driven requests or device clock
    // comparisons against the UTC expiration value.
    private func checkpoints(_ item: PayCollection.Item) -> [Date] {
        let now = session.serverNow()
        let start = Date()
        guard let limit = item.expires, limit > now else { return [start] }
        return [start, start.addingTimeInterval(Double(limit - now) + 0.1)]
    }

    @ViewBuilder private func checkout(_ item: PayCollection.Item, _ data: PayCollection, now: Int) -> some View {
        if let expires = item.expires, expires <= now {
            Text("Срок ссылки истёк").font(BusinessDesign.TypeStyle.title)
            if !data.allowed.contains(.renew) {
                Text("Обновите данные брони перед выпуском новой ссылки.").font(.subheadline)
                Button("Обновить данные") { Task { await reload() } }
                    .buttonStyle(BusinessActionStyle()).disabled(!session.ready)
            }
        } else if let link = item.paymentLink(at: now), let expires = item.expires {
            if session.ready {
                PayCheckoutCode(link: link, amount: item.amountMinor, expires: expires)
                    .id(data.revision)
            } else if session.busy {
                ProgressView("Проверяем платёж").frame(maxWidth: .infinity, minHeight: 254)
            }
        } else {
            Text(item.status.title).font(BusinessDesign.TypeStyle.section)
        }
    }

    private func bankStatement(_ data: PayCollection) -> some View {
        VStack(alignment: .leading, spacing: BusinessDesign.Space.sm) {
            Text("Банковская выписка").font(BusinessDesign.TypeStyle.title).accessibilityAddTraits(.isHeader)
            Text("Вставьте идентификатор проверенной выписки из Payments. Совпадение суммы, валюты и операции проверит сервер.")
                .font(.subheadline).foregroundStyle(BusinessDesign.muted)
            TextField("Идентификатор выписки", text: $statement, axis: .vertical)
                .lineLimit(1...3).font(.body.monospaced())
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .businessInputSurface().focused($editing).disabled(!session.ready)
            if !statement.isEmpty && !data.permits(.reconcile, statement: statement) {
                Text("Нужен UUID выписки, включая дефисы.").font(.footnote)
            }
            action(.reconcile, data)
        }
    }

    private func cases(_ item: PayCollection.Item) -> some View {
        VStack(alignment: .leading, spacing: BusinessDesign.Space.sm) {
            Text("Возвраты и споры").font(BusinessDesign.TypeStyle.title).accessibilityAddTraits(.isHeader)
            ForEach(item.returns) { record in
                DisclosureGroup {
                    Text(record.id).textSelection(.enabled).font(.caption.monospaced())
                        .frame(maxWidth: .infinity, alignment: .leading)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        LabeledContent(record.title, value: ActiveSale.money(record.amountMinor)).font(.headline)
                        Text(record.detail).font(.subheadline).foregroundStyle(BusinessDesign.muted)
                    }
                }
            }
            Text("Операции оформляются в Payments. В остатке брони учтены только проведённые по выписке суммы.")
                .font(.footnote).foregroundStyle(BusinessDesign.muted)
        }.padding(BusinessDesign.Size.controlInset).businessCard()
    }

    private func details(_ item: PayCollection.Item) -> some View {
        DisclosureGroup("Детали платежа") {
            VStack(alignment: .leading, spacing: BusinessDesign.Space.sm) {
                Text(item.id).textSelection(.enabled).font(.caption.monospaced())
                LabeledContent("Платёж", value: ActiveSale.money(item.amountMinor))
                if item.capturedMinor > 0 {
                    LabeledContent("Списано у клиента", value: ActiveSale.money(item.capturedMinor))
                }
                if item.disputedMinor > 0 {
                    LabeledContent("Сумма спора", value: ActiveSale.money(item.disputedMinor))
                }
                LabeledContent("Зачислено по выписке", value: ActiveSale.money(item.onlineMinor))
                if item.refundedMinor > 0 {
                    LabeledContent("Списано по выписке", value: ActiveSale.money(item.refundedMinor))
                }
                let date = Date(timeIntervalSince1970: TimeInterval(item.updated))
                LabeledContent("Обновлено", value: date.formatted(date: .abbreviated, time: .shortened))
            }.font(.subheadline).monospacedDigit().padding(.vertical, 8)
        }.padding(BusinessDesign.Size.controlInset).businessCard()
    }

    private func action(_ action: PayCollection.Action, _ data: PayCollection, primary: Bool = true) -> some View {
        Button {
            guard active, session.ready, let command = data.command(action, statement: statement) else { return }
            editing = false
            if action == .refresh { send(command) } else { decision = command }
        } label: {
            Text(action.title)
        }
        .buttonStyle(BusinessActionStyle(primary: primary))
        .disabled(!session.ready || !data.permits(action, statement: statement))
    }

    private func warning(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: BusinessDesign.Space.sm) {
            Label(message, systemImage: "exclamationmark.circle").font(.subheadline)
            if let retry = session.retryAction {
                Text(retry.title).font(.headline)
                Button("Повторить эту операцию") {
                    Task { if active { await session.retry() } }
                }.buttonStyle(BusinessActionStyle())
            }
            Button("Обновить данные брони") { Task { await reload() } }
                .buttonStyle(BusinessActionStyle(primary: false)).disabled(session.busy)
        }
    }

    private func confirmation(_ command: PayCollection.Command) -> String {
        guard let data = session.snapshot else { return "Обновите данные брони." }
        let amount = ActiveSale.money(command.amountMinor ?? data.item?.amountMinor ?? data.dueMinor)
        let scope = company + " · Бронь " + booking + "\n"
        switch command.action {
        case .create: return scope + "Оформить тестовый платёж на " + amount + "? До завершения проверки касса по этой брони будет ограничена."
        case .renew: return scope + "Выпустить новую тестовую ссылку на " + amount + "? Старая ссылка перестанет работать."
        case .capture: return scope + "Отправить в Payments запрос на тестовое списание " + amount + "? Зачисление будет проверено отдельно."
        case .reconcile:
            return scope + "Сверить платёж с выпиской " + (command.statementID ?? "") + "? Подтверждённая операция изменит баланс брони."
        case .refresh: return scope
        }
    }

    private func clear(background: Bool = false) {
        session.clear(background: background)
        statement = ""
        decision = nil
    }

    private func reload() async {
        guard active, !session.busy, decision == nil else { return }
        editing = false
        statement = ""
        await session.load(force: true)
    }

    private func send(_ command: PayCollection.Command) {
        guard active, session.ready else { return }
        Task { if active { await session.submit(command) } }
    }
}

/// No local token generation, disk cache or share-sheet URL preview. Render
/// at an integer module scale and leave a white quiet zone in both themes.
@MainActor
private struct PayCheckoutCode: View {
    let link: URL
    let amount: Int
    let expires: Int
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        VStack(spacing: BusinessDesign.Space.sm) {
            Text("Тестовый QR для оплаты").font(BusinessDesign.TypeStyle.title)
            Group {
                if let image {
                    Image(uiImage: image).resizable().interpolation(.none).scaledToFit()
                        .frame(maxWidth: 202).padding(22)
                        .background(.white, in: RoundedRectangle(cornerRadius: BusinessDesign.Radius.compact))
                        .accessibilityLabel("Тестовая оплата на " + ActiveSale.money(amount))
                } else if failed {
                    Text("QR не удалось отобразить. Отправьте ссылку.").font(.subheadline)
                } else {
                    ProgressView().frame(minHeight: 246).accessibilityLabel("Готовим QR")
                }
            }
            let end = Date(timeIntervalSince1970: TimeInterval(expires))
            Text("Ссылка действует до " + end.formatted(date: .abbreviated, time: .shortened))
                .font(.footnote).foregroundStyle(BusinessDesign.muted)
            ShareLink(item: "iUmrah Pay · Тестовая оплата " + ActiveSale.money(amount) +
                      ". Не вводите данные карты.\n" + link.absoluteString) {
                Text("Поделиться ссылкой")
            }
            .buttonStyle(BusinessActionStyle())
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .task(id: link) {
            image = nil
            failed = false
            let input = Data(link.absoluteString.utf8)
            let png = await Task.detached(priority: .userInitiated) { Self.render(input) }.value
            guard !Task.isCancelled else { return }
            image = png.flatMap { UIImage(data: $0) }
            failed = image == nil
        }
    }

    private nonisolated static func render(_ input: Data) -> Data? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = input
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let pixels = output.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        let context = CIContext(options: [.cacheIntermediates: false])
        return context.pngRepresentation(of: pixels, format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
    }
}
