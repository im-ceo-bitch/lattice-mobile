import SwiftUI

@MainActor
struct DepartureCloseView: View {
    private let client: KeplerOrganizations
    private let org: KeplerOrganizations.Organization
    private let fromFinance: Bool
    private let plan: AgencyDepartureWork.Summary?
    private let onMutation: @MainActor () -> Void
    @State private var session: DepartureCloseSession
    @State private var selection: DepartureCloseSelection?
    @State private var finance = false
    @State private var cashChanged = false
    @Environment(\.agencyBrand) private var brand
    @Environment(\.scenePhase) private var phase

    init(client: KeplerOrganizations, org: KeplerOrganizations.Organization, id: String,
         fromFinance: Bool = false, plan: AgencyDepartureWork.Summary? = nil,
         onMutation: @escaping @MainActor () -> Void = {},
         valid: @escaping @MainActor () -> Bool) {
        self.client = client
        self.org = org
        self.fromFinance = fromFinance
        self.plan = plan
        self.onMutation = onMutation
        _session = State(initialValue: DepartureCloseSession(client: client, org: org, id: id, valid: valid))
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: BusinessDesign.Space.md) {
                if let message = session.message {
                    Text(message).font(.subheadline)
                    if session.current {
                        Button("Обновить") { Task { await session.run() } }
                            .frame(minHeight: 44).disabled(session.busy)
                    }
                }
                if let data = session.snapshot, session.current {
                    contents(data)
                } else if session.busy {
                    ProgressView("Загрузка выезда").frame(maxWidth: .infinity)
                } else if !session.current && session.message == nil {
                    Text("Доступ к выезду закрыт.").foregroundStyle(BusinessDesign.muted)
                }
            }.padding(BusinessDesign.Space.page).businessAdaptiveReadableWidth()
        }
        .background(BusinessDesign.background).privacySensitive()
        .navigationTitle("Проведение выезда").navigationBarTitleDisplayMode(.large).businessNavigationSurface()
        .toolbar {
            if session.busy && session.snapshot != nil {
                ToolbarItem(placement: .primaryAction) { ProgressView() }
            }
        }
        .refreshable {
            if selection == nil && !finance { await session.run() }
        }
        .task(id: phase == .active && !finance && session.current) {
            guard phase == .active, !finance, selection == nil, session.current else { return }
            if cashChanged || (session.snapshot == nil && session.message == nil) {
                await session.run()
                if !Task.isCancelled { cashChanged = false }
            }
        }
        .sensoryFeedback(.success, trigger: session.feedback)
        .onChange(of: session.feedback) { _, _ in onMutation() }
        .onChange(of: session.snapshot?.stamp) { _, _ in
            guard let plan, let current = session.snapshot else { return }
            if (plan.phase ?? "planned") != current.phase.rawValue {
                onMutation()
            } else if current.phase == .planned, let report = current.financial,
                      (plan.modeLocked == true) != !report.issues.isEmpty {
                onMutation()
            }
        }
        .onChange(of: session.needsReload || session.denied) { _, stale in
            if stale && plan != nil { onMutation() }
        }
        .navigationDestination(isPresented: $finance) {
            if !fromFinance, let data = session.snapshot, data.isOwner, session.current {
                AgencyFinanceView(client: client, org: org, valid: { session.current && finance },
                                  groupID: data.id, fromClose: true) {
                    cashChanged = true
                }
                .toolbar(.hidden, for: .tabBar)
            }
        }
        .sheet(item: $selection, onDismiss: { session.dismissValidation() }) { target in
            if session.current, session.snapshot != nil {
                DepartureCloseEditor(session: session, target: target)
                    .interactiveDismissDisabled(session.busy).agencyBrand(brand).privacySensitive()
                    .overlay {
                        if phase != .active || !session.current { BusinessDesign.background.ignoresSafeArea() }
                    }
            }
        }
        .onChange(of: session.current) { _, active in
            if !active { reset() }
        }
        .onChange(of: session.snapshot == nil) { _, missing in
            if missing { selection = nil; finance = false }
        }
        .onChange(of: phase) { _, next in
            if next == .inactive { session.suspendReads() }
            if next == .background { reset() }
        }
        .overlay { if phase != .active { BusinessDesign.background.ignoresSafeArea() } }
    }

    private func reset() {
        selection = nil
        finance = false
        cashChanged = false
        session.clear()
    }

    @ViewBuilder private func contents(_ data: DepartureClose) -> some View {
        Text(data.name.isEmpty ? "Выезд" : data.name).font(BusinessDesign.TypeStyle.section).accessibilityAddTraits(.isHeader)
        Text(AgencyDepartureWork.dateText(data.startDay) + " — " + AgencyDepartureWork.dateText(data.endDay))
            .foregroundStyle(BusinessDesign.muted)
        status(data)
        if data.phase != .returned && data.phase != .closed { readiness(data) }
        if let report = data.financial, data.isOwner {
            DepartureCloseReport(data: data, report: report, selection: $selection)
                .disabled(!session.ready)
            if !fromFinance {
                Button { finance = true } label: {
                    BusinessOperatorRow(title: "Касса выезда", subtitle: "Брони, платежи и счета поставщиков",
                        symbol: "creditcard", symbolColor: brand.tint)
                        .padding(.horizontal, BusinessDesign.Size.controlInset).businessCard()
                }.buttonStyle(.plain).disabled(!session.ready)
            }
        }
        if data.phase == .returned || data.phase == .closed { readiness(data) }
        if !data.history.isEmpty { DepartureCloseHistory(data: data) }
    }

    private func status(_ data: DepartureClose) -> some View {
        let action = data.phase.next
        return VStack(alignment: .leading, spacing: BusinessDesign.Space.sm) {
            Text(data.phase.title).font(BusinessDesign.TypeStyle.section).accessibilityAddTraits(.isHeader)
            if action.financial && !data.isOwner {
                Text(data.phase == .returned ? "Расчёты по выезду закрывает владелец." : "Выезд завершён.")
                    .foregroundStyle(BusinessDesign.muted)
            } else {
                if data.phase == .gathering {
                    Text("Проверьте документы и проведите перекличку в разделе «Сопровождение поездки» в плане работ.")
                        .font(.subheadline).foregroundStyle(BusinessDesign.muted)
                }
                if data.phase == .returned {
                    Text("Сверьте поступления, расходы и долги. Возвращение группы уже подтверждено.")
                        .font(.subheadline).foregroundStyle(BusinessDesign.muted)
                }
                if !data.blockers.isEmpty {
                    Text("Что осталось сделать").font(.headline)
                    ForEach(data.blockers, id: \.self) { code in
                        Label(blocker(code, data), systemImage: "circle")
                            .font(.subheadline).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Button(action.title) { selection = DepartureCloseSelection(data: data, action: action) }
                    .buttonStyle(BusinessActionStyle(primary: action != .reopen))
                    .disabled(!session.ready || !data.allows(action))
                if data.allows(.regroup) {
                    Button(DepartureClose.Action.regroup.title) {
                        selection = DepartureCloseSelection(data: data, action: .regroup)
                    }
                    .buttonStyle(BusinessActionStyle(primary: false))
                    .disabled(!session.ready)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(BusinessDesign.Size.controlInset).businessCard()
    }

    private func readiness(_ data: DepartureClose) -> some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: BusinessDesign.Space.sm) {
                LabeledContent("Анкеты проверены", value: "\(data.verified) из \(data.people)")
                LabeledContent("Назначены группы", value: "\(data.assigned) из \(data.people)")
                LabeledContent("На перекличке", value: "\(data.present) из \(data.people)")
                LabeledContent("Билеты", value: "\(data.tickets) из \(data.people)")
                LabeledContent("Ваучеры", value: "\(data.vouchers) из \(data.people)")
                LabeledContent("Визы", value: "\(data.visas) из \(data.people)")
                LabeledContent("Сбор назначен", value: "\(data.scheduled) из \(data.groups) групп")
                LabeledContent("Инциденты", value: String(data.issues))
                LabeledContent("Незавершённые задачи", value: String(data.openTasks))
                LabeledContent("Без ответственного", value: String(data.unassigned))
            }.font(.subheadline).monospacedDigit().padding(.top, 8)
        } label: {
            Text("Участники · \(data.people)").font(.headline)
        }
        .padding(BusinessDesign.Size.controlInset).businessCard()
    }

    private func blocker(_ code: String, _ data: DepartureClose) -> String {
        switch code {
        case "EMPTY": return "Оформите первую бронь на этот выезд."
        case "STALE": return "Сверьте программу и сохраните актуальный план работ."
        case "DATE":
            let day = data.phase == .departed ? data.endDay : data.startDay
            return "Подтверждение доступно с \(AgencyDepartureWork.dateText(day)) по времени Мекки."
        case "VERIFY": return "Проверьте анкеты в бронях."
        case "ASSIGN": return "Распределите участников по группам."
        case "ATTEND": return "Завершите перекличку в сопровождении поездки."
        case "INCIDENT": return "Разберите инциденты в карточках участников."
        case "TICKET": return "Добавьте недостающие билеты."
        case "VOUCHER": return "Добавьте недостающие ваучеры."
        case "VISA": return "Добавьте недостающие визы."
        case "SCHEDULE": return "Укажите автобус, программу и место сбора. Назначьте сбор в день выезда, накануне или на следующий день."
        case "SUPPLY" where data.mode == "iumrah":
            return data.isOwner
                ? "Откройте «Оформление группы» в плане работ. Проверьте подтверждения поставщиков, сроки и покрытие расходов."
                : "Сверьте заказы с поставщиками. Попросите владельца проверить лимиты и оплату."
        case "SUPPLY": return "Завершите открытые заказы и отмены. Проверьте счета и переводы в разделе «Расчёты с поставщиками»."
        case "TASKS" where data.mode == "hybrid" || data.mode == "iumrah": return "До сбора завершите все задачи выезда. После начала сбора план будет закрыт для изменений."
        case "TASKS": return "Завершите задачи в плане работ."
        case "TEAM": return "Назначьте ответственного каждой задаче и гида каждой группе."
        case "SERVICES": return "Добавьте задачи по перелёту, отелю, трансферу и визам. Учтите питание и зияраты из программы."
        case "PAY": return "Проверьте зачисления, возвраты и споры в iumrah Pay по броням выезда."
        case "CASH": return "Завершите открытые операции с наличными в кассе."
        case "UNCOUNTED": return "Сверьте наличные у ответственных за кассу."
        case "DEBT": return "Погасите задолженности по броням."
        case "INVOICE": return "Закройте счета поставщиков."
        case "OPEN_ISSUE": return "Урегулируйте споры и возвраты."
        case "REVIEW": return "Сверьте данные клиентов и подтверждения платежей."
        case "RECONCILE": return "Сверьте суммы по броням с журналом платежей."
        default: return "Обновите сведения о выезде и ещё раз проверьте готовность."
        }
    }
}
