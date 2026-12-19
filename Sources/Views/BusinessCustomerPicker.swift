import SwiftUI

/// Reads the existing CRM API. Selection copies contact fields only; a server
/// pilgrim ID cannot be bound to a new booking until that endpoint supports it.
@MainActor struct BusinessCustomerPicker: View {
    var planning = false
    var excludedIDs: Set<String> = []
    let select: (PilgrimSummary) -> Void
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var auth: AuthStore
    @EnvironmentObject private var appLock: BusinessAppLockStore
    @State private var query = ""
    @State private var results: [PilgrimSummary] = []
    @State private var loading = true
    @State private var error: String?
    @State private var generation = UUID()
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("Имя, телефон или iumrah ID", text: $query).autocorrectionDisabled()
                        if !query.isEmpty { Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).accessibilityLabel("Очистить") }
                    }.businessInputSurface()
                    Text(planning ? "Выберите человека для предварительного расчёта. Запись клиента не изменится." : "Контакт будет подставлен в форму. Связь с существующим ID проверяет сервер.").font(.footnote).foregroundStyle(.secondary)
                    if loading { ProgressView().frame(maxWidth: .infinity) }
                    else if let error {
                        Text(error).font(.footnote).foregroundStyle(.secondary)
                        Button("Повторить") { Task { await load(query) } }.buttonStyle(BusinessActionStyle(primary: false))
                    } else if results.isEmpty {
                        ContentUnavailableView("Клиенты не найдены", systemImage: "person.2")
                    }
                    ForEach(results) { customer in
                        let selected = excludedIDs.contains(customer.id)
                        Button {
                            guard !selected, !appLock.isLocked && auth.user != nil else { return }
                            select(customer); dismiss()
                        } label: {
                            BusinessOperatorRow(title: customer.displayName, subtitle: [customer.id, customer.phone].filter { !$0.isEmpty }.joined(separator: " · "), symbol: selected ? "checkmark.circle.fill" : "person.crop.circle", chevron: !selected)
                        }.buttonStyle(.plain).disabled(selected)
                            .accessibilityValue(selected ? "Уже выбран" : "")
                        BusinessInlineDivider()
                    }
                }.businessAdaptiveReadableWidth().padding(18)
            }.background(BusinessDesign.background).navigationTitle("Выбрать клиента").navigationBarTitleDisplayMode(.inline)
            .businessNavigationSurface()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } } }
            .task(id: query) {
                results = []; error = nil; loading = true
                let requested = query
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                await load(requested)
            }
            .onChange(of: appLock.isLocked) { _, locked in if locked { results = []; dismiss() } }
            .onChange(of: auth.user?.login) { _, _ in results = []; dismiss() }
        }
    }
    private func load(_ requested: String) async {
        let token = UUID(); generation = token
        let account = auth.user?.login
        guard account != nil, !appLock.isLocked else { return }
        loading = true; error = nil
        defer { if token == generation && requested == query { loading = false } }
        do {
            let trimmed = requested.trimmingCharacters(in: .whitespacesAndNewlines)
            let response = try await APIClient.shared.pilgrims(archiveOnly: false, query: trimmed.isEmpty ? nil : trimmed)
            guard !Task.isCancelled, token == generation, query == requested, account == auth.user?.login, !appLock.isLocked else { return }
            results = response
        } catch {
            guard !Task.isCancelled, token == generation, query == requested, account == auth.user?.login else { return }
            results = []; self.error = error.localizedDescription
        }
    }
}

extension UmrahPackageDraft {
    mutating func applyCRMContact(_ customer: PilgrimSummary) {
        // Only the editable contact (not identity, passport, payment or consent).
        guard requestSecret == nil, receipt == nil, offerReceipt == nil else { return }
        clientName = customer.firstName
        lastName = customer.lastName
        phone = customer.phone
        email = customer.email
        telegram = ""
        sendEmail = false
    }
}
