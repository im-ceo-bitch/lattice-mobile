import SwiftUI

/// The only navigation stack inside the presentation sheet. A trip can be
/// revisited at any time without restarting it or fetching on every back swipe.
@MainActor
struct PresentationHub: View {
    @ObservedObject var store: PresentationStore
    let onExit: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var selected: DemoMode?
    @State private var confirmDisconnect = false
    @State private var comparing = false

    private var completed: [DemoTrip] {
        DemoMode.allCases.map { store.trip($0) }.filter { $0.next == nil }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: BusinessDesign.Space.md) {
                    heading
                    if let mode = store.pendingMode ?? store.messageMode {
                        PresentationNotice(store: store, mode: mode)
                    }
                    ForEach(DemoMode.allCases) { mode in
                        Button { selected = mode } label: {
                            PresentationChoice(trip: store.trip(mode), busy: store.busy == mode)
                        }
                        .buttonStyle(.plain)
                        .disabled(store.pendingMode.map { $0 != mode } ?? false)
                        .accessibilityIdentifier("demo.pick." + mode.rawValue)
                    }
                    if completed.count >= 2 {
                        Button("Сравнить закрытые выезды") { comparing = true }
                            .buttonStyle(BusinessActionStyle(primary: false))
                            .accessibilityIdentifier("demo.compare")
                    }
                    Text("Каждый сценарий хранится до 24 часов и ведёт отдельную учебную кассу. Деньги не списываются, билеты не выпускаются.")
                        .font(.footnote)
                        .foregroundStyle(BusinessDesign.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(BusinessDesign.Space.page)
                .businessAdaptiveReadableWidth()
            }
            .background(BusinessDesign.background)
            .navigationTitle("Демонстрация").navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(action: onExit) { Image(systemName: "xmark") }
                        .accessibilityLabel("Закрыть демонстрацию")
                        .disabled(store.busy != nil)
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button(role: .destructive) { confirmDisconnect = true } label: {
                            Label("Отключить доступ на iPhone", systemImage: "key.slash")
                        }
                    } label: { Image(systemName: "ellipsis") }
                    .accessibilityLabel("Доступ к демонстрации")
                    .disabled(store.busy != nil)
                    .confirmationDialog("Отключить доступ на этом устройстве?", isPresented: $confirmDisconnect,
                                        titleVisibility: .visible) {
                        Button("Отключить доступ", role: .destructive) {
                            store.disconnect()
                        }
                        Button("Отмена", role: .cancel) {}
                    } message: {
                        Text("Для следующего показа потребуется снова подключиться. Рабочий аккаунт останется без изменений.")
                    }
                }
            }
            .navigationDestination(isPresented: $comparing) {
                PresentationComparison(trips: completed).toolbar(.hidden, for: .tabBar)
            }
            .navigationDestination(item: $selected) { mode in
                PresentationRun(store: store, mode: mode)
                    .toolbar(.hidden, for: .tabBar)
            }
        }
        .interactiveDismissDisabled(store.busy != nil)
    }

    private var heading: some View {
        HStack(spacing: BusinessDesign.Space.sm) {
            BusinessPageHeading(title: "Выезды", subtitle: "Safa Umrah · Ташкент")
            if !typeSize.isAccessibilitySize {
                BusinessOrganic(diameter: 68, playback: .once,
                                symbols: ["airplane", "bed.double", "banknote"], isActive: selected == nil && !comparing)
            }
        }
    }
}

private struct PresentationChoice: View {
    let trip: DemoTrip
    let busy: Bool
    @Environment(\.agencyBrand) private var brand

    var body: some View {
        VStack(alignment: .leading, spacing: BusinessDesign.Space.sm) {
            HStack(spacing: BusinessDesign.Space.sm) {
                Image(systemName: trip.mode.presentationIcon)
                    .font(.title2.weight(.medium))
                    .foregroundStyle(brand.tint)
                    .accessibilityHidden(true)
                Text(trip.mode.presentationTitle)
                    .font(BusinessDesign.TypeStyle.title)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if busy {
                    ProgressView().accessibilityLabel("Обновляем выезд")
                } else {
                    Image(systemName: "chevron.forward").font(.subheadline.weight(.medium))
                        .foregroundStyle(BusinessDesign.muted).accessibilityHidden(true)
                }
            }
            Text(trip.mode.presentationSummary)
                .font(.subheadline)
                .foregroundStyle(BusinessDesign.muted)
                .fixedSize(horizontal: false, vertical: true)
            if trip.next == nil {
                Label("Закрыт · Прибыль " + PresentationCopy.usd(trip.profitMinor),
                      systemImage: "checkmark.circle.fill")
                    .foregroundStyle(brand.tint).font(.subheadline.weight(.medium))
                    .fixedSize(horizontal: false, vertical: true)
            } else if !trip.history.isEmpty {
                Text("Продолжить · " + PresentationPrompt.make(trip).title)
                    .font(.subheadline.weight(.medium))
                    .fixedSize(horizontal: false, vertical: true)
                ProgressView(value: Double(trip.history.count), total: Double(max(1, trip.steps.count)))
                    .tint(brand.tint)
            }
        }
        .foregroundStyle(BusinessDesign.ink)
        .padding(BusinessDesign.Space.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .businessCard()
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

// An ambiguous response can only be resolved by replaying the same request.
// The store preserves its idempotency key, even if the user leaves the trip.
@MainActor
struct PresentationNotice: View {
    @ObservedObject var store: PresentationStore
    let mode: DemoMode

    var body: some View {
        if store.uncertain || (store.message != nil && store.messageMode == mode) {
            VStack(alignment: .leading, spacing: BusinessDesign.Space.xs) {
                Label((store.pendingMode ?? store.messageMode ?? mode).presentationTitle,
                      systemImage: "exclamationmark.circle")
                    .font(.headline)
                Text(store.message ?? "Проверим, сохранилось ли последнее действие.")
                    .font(.subheadline).foregroundStyle(BusinessDesign.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Button(action: retry) {
                    Text(store.uncertain ? "Проверить операцию" : "Обновить данные")
                }
                .buttonStyle(BusinessActionStyle(primary: false, isLoading: store.busy != nil))
                .disabled(store.busy != nil)
                .accessibilityIdentifier("demo.recover")
            }
            .padding(BusinessDesign.Size.controlInset)
            .businessCard()
        }
    }

    private func retry() {
        guard store.busy == nil else { return }
        Task {
            if store.uncertain { await store.retry() }
            else { await store.refresh(mode) }
        }
    }
}

/// Compares like-for-like closed departures. Each trip has an independent
/// opening balance, so these results must never be summed as one company.
private struct PresentationComparison: View {
    let trips: [DemoTrip]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: BusinessDesign.Space.md) {
                BusinessPageHeading(title: "Один пакет", subtitle: "Выезды «Комфорт» с одним клиентом. Комиссия зависит от того, какие услуги оплачены через iUmrah.")
                ForEach(trips, id: \.mode) { trip in
                    breakdown(trip)
                }
            }
            .padding(BusinessDesign.Space.page)
            .businessAdaptiveDetailWidth()
        }
        .background(BusinessDesign.background)
        .navigationTitle("Сравнение выездов").navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
    }

    private func breakdown(_ trip: DemoTrip) -> some View {
        let routed = trip.orders.filter { $0.route == "iumrah" }
        let direct = trip.orders.filter { $0.route == "manual" }
        return VStack(alignment: .leading, spacing: BusinessDesign.Space.sm) {
            Label(trip.mode.presentationTitle, systemImage: trip.mode.presentationIcon)
                .font(BusinessDesign.TypeStyle.title).accessibilityAddTraits(.isHeader)
            LabeledContent("Оплата клиента", value: PresentationCopy.usd(trip.paidMinor))
            LabeledContent("Напрямую · \(direct.count) из \(trip.orders.count)",
                           value: PresentationCopy.usd(direct.reduce(0) { $0 + $1.amountMinor }))
            LabeledContent("iUmrah · \(routed.count) из \(trip.orders.count)",
                           value: PresentationCopy.usd(routed.reduce(0) { $0 + $1.amountMinor }))
            LabeledContent("Комиссия", value: PresentationCopy.usd(trip.feeMinor))
            BusinessInlineDivider()
            LabeledContent("Прибыль", value: PresentationCopy.usd(trip.profitMinor)).font(.headline)
        }
        .monospacedDigit()
        .padding(BusinessDesign.Size.controlInset)
        .businessCard()
    }
}
