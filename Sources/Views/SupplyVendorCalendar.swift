import SwiftUI

/// A server snapshot of one resource. Paging and date jumps are local.
@MainActor
struct SupplyVendorCalendar: View {
    @ObservedObject var store: PartnerDirectoryStore
    let inventory: SupplyVendorInventory
    let id: String
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    @State private var data: SupplyVendor.Calendar?
    @State private var editor: SupplyVendor.Draft?
    @State private var day = 0
    @State private var pageJump = 0
    @State private var reading = false
    @State private var epoch = UUID()
    @State private var notice: String?
    private let pageSize = 14
    private var valid: Bool { store.authorized && inventory.session.current }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: BusinessDesign.Space.md) {
                    if let notice {
                        Text(notice).font(.subheadline)
                        Button("Обновить наличие") { Task { await read() } }
                            .buttonStyle(BusinessActionStyle(primary: false)).disabled(reading)
                    }
                    if let data, valid {
                        heading(data)
                        calendar(data)
                    } else if reading { ProgressView().frame(maxWidth: .infinity) }
                }
                .padding(BusinessDesign.Space.page).businessAdaptiveReadableWidth()
            }
            .onChange(of: pageJump) { _, _ in
                proxy.scrollTo("supply-days", anchor: .top)
            }
        }
        .background(BusinessDesign.background)
        .navigationTitle("Наличие").navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
        .toolbar(.hidden, for: .tabBar)
        .refreshable { await read() }
        .task(id: phase == .background) { if phase != .background && data == nil { await read() } }
        .onChange(of: phase) { _, next in if next == .background { clear(); dismiss() } }
        .onChange(of: valid) { _, active in if !active { clear(); dismiss() } }
        .onChange(of: inventory.session.feedback) { old, next in
            if old != next { editor = nil; dismiss() }
        }
        .sheet(item: $editor) { draft in
            SupplyVendorEditor(inventory: inventory, initial: draft, editable: inventory.mayPublish)
        }
        .privacySensitive()
        .overlay { if !valid || phase != .active { BusinessDesign.background.ignoresSafeArea() } }
    }

    private func heading(_ value: SupplyVendor.Calendar) -> some View {
        let stock = value.stock
        return VStack(alignment: .leading, spacing: 8) {
            Text(stock.title).font(BusinessDesign.TypeStyle.section)
            Text(stock.code + " · " + stock.componentTitle)
            Text(SupplyVendor.dayRange(stock.startDay, stock.endDay))
            if stock.archived {
                Text("Услуга в архиве. Остатки показаны для сверки.").font(.subheadline)
            }
            Button(inventory.mayPublish ? (stock.archived ? "Вернуть из архива" : "Изменить условия") : "Условия") {
                editor = .init(stock)
            }.buttonStyle(BusinessActionStyle(primary: false))
                .disabled(reading || notice != nil || !inventory.session.ready)
            Text("Данные на " + SupplyVendor.deadline(value.now) + " · Мекка")
                .font(.footnote).foregroundStyle(BusinessDesign.muted)
            Text("В резерв включены предложения и заявки на подтверждении. До завершения отмены места остаются занятыми.")
                .font(.footnote).foregroundStyle(BusinessDesign.muted)
        }
    }

    @ViewBuilder private func calendar(_ value: SupplyVendor.Calendar) -> some View {
        let first = value.stock.startDay
        let last = value.stock.endDay
        let rows = value.days.dropFirst(max(0, day - first)).prefix(pageSize)
        HStack {
            Button { day = max(first, day - pageSize) } label: {
                Image(systemName: "chevron.backward").frame(width: 44, height: 44)
            }.disabled(day <= first).accessibilityLabel("Предыдущие две недели")
            VendorDate("Перейти к дате", day: $day, range: first...last).labelsHidden()
                .frame(maxWidth: .infinity)
            Button { day = min(last, day + pageSize) } label: {
                Image(systemName: "chevron.forward").frame(width: 44, height: 44)
            }.disabled(day + pageSize > last).accessibilityLabel("Следующие две недели")
        }.id("supply-days")
        ForEach(rows) { row in
            VStack(alignment: .leading, spacing: 6) {
                LabeledContent(AgencyPartnerRules.label(row.day),
                               value: SupplyVendor.amount(row.tariffMinor, value.stock.currency)).font(.headline)
                if row.capacity == 0 {
                    Label("Продажи закрыты", systemImage: "lock")
                } else {
                    LabeledContent("Свободно", value: String(row.available) + " из " + String(row.capacity))
                    LabeledContent("В резерве", value: String(row.held))
                    LabeledContent("Подтверждено", value: String(row.committed))
                }
            }
            .padding(BusinessDesign.Size.controlInset).businessCard()
            .accessibilityElement(children: .combine)
        }
        if day + pageSize <= last {
            Button("Следующие две недели") {
                day += pageSize
                pageJump += 1
            }
                .buttonStyle(BusinessActionStyle(primary: false))
        }
    }

    private func clear() {
        epoch = UUID()
        reading = false
        editor = nil
        data = nil
        notice = nil
    }

    private func read() async {
        guard valid, !reading, !Task.isCancelled else { return }
        let key = epoch
        reading = true
        defer { if epoch == key { reading = false } }
        do {
            let result: SupplyVendor.Calendar = try await store.client.masterRequest(
                "GET", org: store.org, path: ["supply", "calendar", id])
            guard valid, key == epoch, !Task.isCancelled else { return }
            guard result.valid(org: store.org.id, actor: store.client.uid, id: id),
                  !inventory.items.contains(where: { $0.id == id && $0.revision > result.stock.revision }) else {
                data = nil
                notice = "Не удалось сверить календарь с услугой."
                return
            }
            let today = AgencyPartnerRules.day(Date(timeIntervalSince1970: Double(result.now)))
            day = min(result.stock.endDay, max(result.stock.startDay, data == nil ? today : day))
            data = result
            notice = nil
        } catch {
            guard key == epoch, !Task.isCancelled else { return }
            let status = (error as? AgencySalesContract.Rejected)?.status
            let fault = error as? KeplerOrganizations.Fault
            if status == 403 || status == 401 || fault == .denied || fault == .login {
                clear()
                inventory.session.reject(error)
            } else {
                data = nil
                notice = "Не удалось загрузить наличие. Повторите попытку."
            }
        }
    }
}
