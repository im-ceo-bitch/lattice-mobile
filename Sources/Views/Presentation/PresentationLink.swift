import SwiftUI

@MainActor
struct PresentationLink: View {
    var compact = false
    @State private var isPresented = false
    @Environment(\.agencyBrand) private var brand

    var body: some View {
        Button { isPresented = true } label: {
            if compact {
                Label("Демонстрация Business", systemImage: "play.circle")
                    .font(.subheadline.weight(.medium)).foregroundStyle(BusinessDesign.ink)
                    .frame(maxWidth: .infinity, minHeight: 44)
            } else {
                BusinessOperatorRow(title: "Демонстрация", subtitle: "Три способа оформления выезда",
                                    symbol: "play.circle", symbolColor: brand.tint)
                    .padding(.horizontal, BusinessDesign.Size.controlInset).businessCard()
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("demo.open")
        .fullScreenCover(isPresented: $isPresented) { PresentationAccessView() }
    }
}

@MainActor
private struct PresentationAccessView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var store: PresentationStore?
    @State private var code = ""
    @State private var message: String?
    @State private var busy = false
    @State private var stored = false
    @State private var restored = false
    @State private var task: Task<Void, Never>?
    @FocusState private var focused: Bool

    var body: some View {
        Group {
            if let store {
                PresentationHub(store: store) { self.store = nil; dismiss() }
            } else {
                NavigationStack {
                    ScrollView {
                        VStack(alignment: .leading, spacing: BusinessDesign.Space.lg) {
                            if !focused {
                                BusinessOrbit(diameter: 152, pinnedSymbol: "airplane", isActive: phase == .active, paletteMode: .platform)
                                    .frame(maxWidth: .infinity).accessibilityHidden(true)
                            }
                            BusinessPageHeading(title: "Демонстрация",
                                subtitle: "Проведите выезд от бронирования до финансового закрытия. Все данные учебные.")
                            if !restored {
                                ProgressView("Проверяем доступ").frame(maxWidth: .infinity)
                            } else { form }
                        }
                        .padding(BusinessDesign.Space.page).businessAdaptiveDetailWidth()
                    }
                    .background(BusinessDesign.background)
                    .scrollDismissesKeyboard(.interactively)
                    .navigationTitle("iUmrah Business").navigationBarTitleDisplayMode(.inline)
                    .businessNavigationSurface()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Закрыть") { task?.cancel(); dismiss() }
                        }
                    }
                }
            }
        }
        .tint(BusinessDesign.ink)
        .overlay { if phase != .active { BusinessDesign.background.ignoresSafeArea() } }
        .onChange(of: phase) { _, phase in if phase == .background { code = "" } }
        .task { if !restored { await open(restore: true) } }
    }

    @ViewBuilder private var form: some View {
        if !stored {
            VStack(alignment: .leading, spacing: 10) {
                Text("Код демонстрации").font(.headline)
                SecureField("Код доступа к стенду", text: $code)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .focused($focused).submitLabel(.go)
                    .businessInputSurface()
                    .onSubmit { submit() }
                    .disabled(busy).privacySensitive()
                    .accessibilityIdentifier("demo.access")
                Text("Код создаётся при настройке стенда и сохраняется на этом iPhone.")
                    .font(.footnote).foregroundStyle(BusinessDesign.muted)
            }
        }
        if let message {
            Text(message).font(.subheadline).foregroundStyle(BusinessDesign.muted)
        }
        Button(stored ? "Повторить" : "Открыть выезды") { submit() }
            .buttonStyle(BusinessActionStyle(isLoading: busy))
            .disabled(busy || (!stored && code.isEmpty))
            .accessibilityIdentifier("demo.connect")
        if stored {
            Button("Другой код") { stored = false; message = nil }
                .buttonStyle(BusinessActionStyle(primary: false)).disabled(busy)
        }
    }

    private func submit() {
        guard restored, !busy else { return }
        focused = false
        task = Task { await open(restore: stored) }
    }

    private func open(restore: Bool) async {
        guard !busy else { return }
        busy = true
        message = nil
        defer { busy = false; restored = true }
        do {
            let cached = try await PresentationVault.shared.load()
            stored = restore && cached != nil
            if restore && cached == nil { return }
            let key = restore ? (cached?.key ?? "") : code.trimmingCharacters(in: .whitespacesAndNewlines)
            let access = PresentationAccess(key: key, device: cached?.device ?? UUID().uuidString.lowercased())
            guard access.isValid else { throw PresentationFailure.unauthorized }
            let loaded = try await PresentationStore.load(PresentationClient(access: access)) { disconnect() }
            try Task.checkCancellation()
            if !restore { try await PresentationVault.shared.save(access) }
            code = ""
            store = loaded
        } catch PresentationFailure.unauthorized {
            stored = false
            code = ""
            message = PresentationFailure.unauthorized.localizedDescription
        } catch {
            message = (error as? PresentationFailure ?? .unavailable).localizedDescription
        }
    }

    private func disconnect() {
        busy = true
        store = nil
        stored = false
        Task {
            do { try await PresentationVault.shared.clear(); code = ""; message = nil }
            catch { message = PresentationFailure.vault.localizedDescription }
            busy = false
        }
    }
}
