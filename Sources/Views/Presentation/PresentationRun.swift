import SwiftUI

@MainActor
struct PresentationRun: View {
    @ObservedObject var store: PresentationStore
    let mode: DemoMode

    @Environment(\.agencyBrand) private var brand
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var confirmReset = false
    @State private var showJournal = false
    @State private var preview: PresentationDocument?

    var body: some View {
        let trip = store.trip(mode)
        let prompt = PresentationPrompt.make(trip)
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: BusinessDesign.Space.md) {
                    stage(trip).id("progress")
                    PresentationNotice(store: store, mode: mode)
                    BusinessPageHeading(title: prompt.title, subtitle: prompt.detail)
                    PresentationDetails(trip: trip, preview: $preview)
                        .disabled(store.busy != nil)
                    if !trip.history.isEmpty { receipt(trip) }
                    if trip.next == nil {
                        Button("Начать заново") { confirmReset = true }
                            .buttonStyle(BusinessActionStyle(primary: false))
                            .disabled(store.busy != nil)
                            .accessibilityIdentifier("demo.restart")
                    }
                }
                .foregroundStyle(BusinessDesign.ink)
                .padding(BusinessDesign.Space.page)
                .businessAdaptiveDetailWidth()
            }
            .onChange(of: trip.next) { _, _ in
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.23)) {
                    proxy.scrollTo("progress", anchor: .top)
                }
            }
            .onChange(of: store.message) { _, message in
                if message != nil && !showJournal { proxy.scrollTo("progress", anchor: .top) }
            }
            .refreshable {
                guard !store.uncertain, store.busy == nil, scenePhase == .active else { return }
                await store.refresh(mode)
            }
        }
        .background(BusinessDesign.background)
        .safeAreaInset(edge: .bottom, spacing: 0) { actionBar(trip, prompt) }
        .navigationTitle(mode.presentationTitle).navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
        .toolbar { ToolbarItem(placement: .primaryAction) { actions(trip) } }
        .navigationDestination(isPresented: $showJournal) {
            PresentationJournal(trip: store.trip(mode)).toolbar(.hidden, for: .tabBar)
        }
        .sheet(item: $preview) { file in
            PresentationPreview(store: store, mode: mode, file: file)
        }
        .sensoryFeedback(.selection, trigger: trip.history.count) { before, after in
            after > before && trip.next != nil
        }
        .sensoryFeedback(.success, trigger: trip.next == nil) { before, after in !before && after }
    }

    private func actions(_ trip: DemoTrip) -> some View {
        Menu {
            Button { showJournal = true } label: {
                Label("Журнал выезда", systemImage: "clock.arrow.circlepath")
            }.disabled(trip.history.isEmpty)
            Button { Task { await store.refresh(mode) } } label: {
                Label("Обновить данные", systemImage: "arrow.clockwise")
            }.disabled(store.uncertain)
            Button(role: .destructive) { confirmReset = true } label: {
                Label("Начать заново", systemImage: "arrow.counterclockwise")
            }
            .disabled((trip.history.isEmpty && !store.uncertain && store.messageMode != mode) ||
                      (store.uncertain && store.pendingMode != mode))
        } label: { Image(systemName: "ellipsis") }
        .accessibilityLabel("Действия с выездом")
        .accessibilityIdentifier("demo.menu")
        .disabled(store.busy != nil)
        .confirmationDialog("Начать этот выезд заново?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Начать заново", role: .destructive) { Task { await store.reset(mode) } }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("История выезда «" + mode.presentationTitle + "» будет удалена. Учебная касса и дата вернутся к начальным значениям. Остальные выезды сохранятся.")
        }
    }

    private func stage(_ trip: DemoTrip) -> some View {
        let count = trip.steps.count
        let done = trip.history.count
        return VStack(spacing: BusinessDesign.Space.xs) {
            HStack {
                Text("Демо · " + actorTitle(trip))
                Spacer()
                if trip.next == nil {
                    Image(systemName: "checkmark.circle.fill").accessibilityLabel("Все шаги завершены")
                } else {
                    Text("Шаг \(min(done + 1, count)) из \(count)").monospacedDigit()
                }
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(BusinessDesign.muted)
            ProgressView(value: Double(done), total: Double(max(1, count)))
                .tint(brand.tint)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: done)
                .accessibilityLabel("Выполнено шагов")
                .accessibilityValue("\(done) из \(count)")
        }
    }

    private func actorTitle(_ trip: DemoTrip) -> String {
        switch trip.next {
        case "approve": return "Поставщик"
        case "advance", "balance", "audit": return "Касса"
        case "gather": return "Гид"
        case "reconcile": return "iUmrah Pay"
        default: return "Safa Umrah"
        }
    }

    private func receipt(_ trip: DemoTrip) -> some View {
        Button { showJournal = true } label: {
            BusinessOperatorRow(title: "Журнал выезда", subtitle: trip.history.last.map {
                PresentationCopy.receipt($0.action, mode: mode)
            }, symbol: "clock.arrow.circlepath", symbolColor: brand.tint)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("demo.history")
    }

    private func actionBar(_ trip: DemoTrip, _ prompt: PresentationPrompt) -> some View {
        let waiting = store.busy == mode
        return Button(action: { perform(trip) }) {
            Text(prompt.button)
        }
        .buttonStyle(BusinessActionStyle(isLoading: waiting))
        .disabled(store.busy != nil || scenePhase != .active || store.uncertain)
        .accessibilityIdentifier("demo." + (trip.next ?? "done"))
        .padding(.horizontal, BusinessDesign.Space.page)
        .padding(.vertical, BusinessDesign.Space.sm)
        .businessAdaptiveDetailWidth()
        .background(BusinessDesign.background)
    }

    private func perform(_ trip: DemoTrip) {
        guard trip.next != nil else {
            dismiss()
            return
        }
        guard store.busy == nil, !store.uncertain, scenePhase == .active else { return }
        Task { await store.advance(mode, expectedRevision: trip.revision) }
    }
}

private struct PresentationJournal: View {
    let trip: DemoTrip
    @Environment(\.agencyBrand) private var brand

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: BusinessDesign.Space.md) {
                BusinessPageHeading(title: trip.mode.presentationTitle, subtitle: "События по учебному календарю")
                ForEach(trip.history.indices.reversed(), id: \.self) { index in
                    if index < trip.history.count - 1 { BusinessInlineDivider() }
                    row(index)
                }
            }
            .padding(BusinessDesign.Space.page)
            .businessAdaptiveDetailWidth()
        }
        .background(BusinessDesign.background)
        .navigationTitle("Журнал выезда").navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
    }

    private func row(_ index: Int) -> some View {
        let event = trip.history[index]
        let previous = index > 0 ? trip.history[index - 1] : nil
        let paid = event.paidMinor - (previous?.paidMinor ?? 0)
        let expense = event.expenseMinor - (previous?.expenseMinor ?? 0)
        return HStack(alignment: .top, spacing: BusinessDesign.Space.sm) {
            Image(systemName: PresentationCopy.symbol(event.action))
                .font(.title3).frame(width: 30)
                .foregroundStyle(brand.tint).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(PresentationCopy.receipt(event.action, mode: trip.mode))
                    .font(.headline).foregroundStyle(BusinessDesign.ink)
                Text(PresentationCopy.date(event.day))
                    .font(.subheadline).foregroundStyle(BusinessDesign.muted)
                if paid != 0 { Text("Поступление · " + PresentationCopy.usd(paid)) }
                if expense != 0 { Text("Расход · " + PresentationCopy.usd(expense)) }
            }
            .monospacedDigit()
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}
