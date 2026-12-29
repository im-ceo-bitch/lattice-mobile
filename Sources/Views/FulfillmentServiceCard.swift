import SwiftUI

/// Compact service list first. Detailed terms are only expanded on demand.
@MainActor
struct FulfillmentServiceCard: View {
    typealias S = GroupFulfillment

    let item: S.Service
    let data: S
    let canEdit: Bool
    let edit: @MainActor () -> Void
    let approve: @MainActor (S.Order) -> Void
    let documents: @MainActor (JourneyWork.Filter) -> Void
    let order: @MainActor (String?) -> Void
    let payment: @MainActor (String) -> Void

    @Environment(\.agencyBrand) private var brand

    private var ownerLine: String {
        let name = item.assignee ?? "Нет ответственного"
        guard let due = item.dueDay else { return name }
        return name + " · до " + AgencyDepartureWork.dateText(due)
    }

    var body: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: BusinessDesign.Space.sm) {
                if item.required {
                    LabeledContent("Мест подтверждено", value: "\(min(item.covered, item.people)) из \(item.people)")
                }
                if canEdit && data.phase == .planned {
                    Button(item.assignee == nil ? "Назначить сотрудника" : "Изменить назначение или срок",
                           action: edit).frame(minHeight: 44)
                    if item.component == .guide && item.assignee == nil {
                        Text("В задаче гида укажите именно эту группу.").foregroundStyle(BusinessDesign.muted)
                    }
                }
                ForEach(item.orders) { line in
                    BusinessInlineDivider()
                    orderRow(line)
                }
                if data.phase == .planned {
                    BusinessInlineDivider()
                    Button(item.orders.isEmpty ? "Подобрать услугу" : "Добавить заказ") { order(nil) }
                        .frame(minHeight: 44)
                }
                if let kind = item.proof {
                    BusinessInlineDivider()
                    Button {
                        documents(item.documents < item.people ? kind : .all)
                    } label: {
                        BusinessOperatorRow(title: "Документы участников",
                                            subtitle: "Выдано · \(item.documents) из \(item.people)",
                                            symbol: "doc.text", symbolColor: brand.tint)
                    }.buttonStyle(.plain)
                    if !item.confirmed {
                        Text("Выдача откроется после подтверждения услуги для группы.")
                            .font(.footnote).foregroundStyle(BusinessDesign.muted)
                    }
                }
            }
            .font(.subheadline).padding(.top, BusinessDesign.Space.sm)
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                Label(item.component.title + " · " + item.groupName, systemImage: item.component.symbol)
                    .font(.headline).foregroundStyle(BusinessDesign.ink)
                Text(ownerLine).font(.subheadline).foregroundStyle(BusinessDesign.muted)
                Label(item.summary, systemImage: item.complete ? "checkmark.circle.fill" : "circle")
                    .font(.subheadline.weight(.medium)).foregroundStyle(brand.tint)
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)
        }
        .tint(brand.tint).padding(BusinessDesign.Size.controlInset).businessCard()
    }

    @ViewBuilder private func orderRow(_ line: S.Order) -> some View {
        Button { order(line.id) } label: {
            BusinessOperatorRow(title: line.supplierName, subtitle: line.title + " · " + String(line.id.suffix(6)).uppercased(),
                                symbol: "shippingbox", symbolColor: brand.tint)
        }.buttonStyle(.plain)
        Text(line.issue.title).font(.headline)
        if let code = line.reference, !code.isEmpty {
            LabeledContent("Подтверждение", value: code).textSelection(.enabled)
        }
        FulfillmentTerms(line: line, now: data.now)
        if line.approved {
            Label("Условия согласованы владельцем", systemImage: "checkmark.seal")
                .font(.footnote).foregroundStyle(BusinessDesign.muted)
        }
        if line.needsApproval(at: data.now) && data.canDecide {
            Button("Проверить условия") { approve(line) }.buttonStyle(BusinessActionStyle(primary: false))
        }
        if line.status == "confirmed" {
            LabeledContent("Оплачено", value: AgencyDepartureWork.amount(line.paidMinor, line.currency))
            Button("Счёт и расчёты") { payment(line.id) }.frame(minHeight: 44)
        }
    }
}

@MainActor
struct FulfillmentTerms: View {
    let line: GroupFulfillment.Order
    let now: Int
    private func money(_ value: Int) -> String { AgencyDepartureWork.amount(value, line.currency) }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if line.initialMinor != line.totalMinor {
                LabeledContent("Первая цена", value: money(line.initialMinor))
            }
            LabeledContent("Сумма", value: money(line.totalMinor)).fontWeight(.semibold)
            if line.issue == .channel {
                Text("Комиссия пока неизвестна. Проверьте подключение поставщика.")
            } else if line.currency == "USD" {
                LabeledContent("Комиссия до", value: money(line.feeMinor))
            }
            if line.depositMinor > 0 {
                LabeledContent("Предоплата", value: money(line.depositMinor))
            }
            if line.paymentAt > 0 {
                LabeledContent("Оплата до", value: SupplyVendor.deadline(line.paymentAt))
            }
            if line.cancelAt > now {
                LabeledContent("Отмена до", value: SupplyVendor.deadline(line.cancelAt))
            } else {
                Label("Срок отмены истёк", systemImage: "exclamationmark.circle")
            }
            if let expires = line.expires {
                LabeledContent("Решение до", value: SupplyVendor.deadline(expires))
            }
            Text("Время Мекки").font(.footnote).foregroundStyle(BusinessDesign.muted)
        }.font(.subheadline).monospacedDigit()
    }
}
