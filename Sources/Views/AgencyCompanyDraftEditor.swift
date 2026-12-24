import SwiftUI
import UIKit

/// Progressive onboarding on the actual versioned organization draft route.
/// Edits are memory-only, and conflicts never overwrite another window's work.
@MainActor
struct AgencyCompanyDraftEditor: View {
    let client: KeplerOrganizations
    let org: KeplerOrganizations.Organization
    let valid: @MainActor () -> Bool
    let onSaved: @MainActor () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var form: OperatorSetup
    @State private var original: OperatorSetup
    @State private var version: Int
    @State private var page = 0
    @State private var busy = false
    @State private var inspecting = false
    @State private var conflict = false
    @State private var notice: String?
    @State private var pending: Task<Void, Never>?
    @State private var ticket = UUID()
    @State private var discard = false

    init(client: KeplerOrganizations, org: KeplerOrganizations.Organization, remote: KeplerOrganizations.Draft?,
         valid: @escaping @MainActor () -> Bool, onSaved: @escaping @MainActor () -> Void) {
        self.client = client; self.org = org; self.valid = valid; self.onSaved = onSaved
        var profile = remote?.payload.profile() ?? OperatorSetup()
        profile.name = org.name
        profile.slug = org.slug
        _form = State(initialValue: profile)
        _original = State(initialValue: profile)
        _version = State(initialValue: remote?.version ?? 0)
    }
    private var dirty: Bool { form != original || version == 0 }
    private var scopeCurrent: Bool { valid() && phase != .background && org.role == .owner }
    private var eligible: Bool { scopeCurrent && phase == .active }
    private var canSave: Bool {
        eligible && !busy && !conflict && dirty && form.issues.isEmpty &&
            [form.name, form.country, form.legalName, form.phone, form.origins, form.currency].allSatisfy {
                $0.utf8.count <= 512 && !$0.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
            } && form.email.utf8.count <= 254 &&
            (form.capacity.isEmpty || (UInt32(form.capacity) ?? 0) > 0)
    }
    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                BusinessHeaderPills(labels: ["Компания", "Поездки", "Связь"], selected: page) { page = $0 }.disabled(busy)
                ScrollView {
                    VStack(alignment: .leading, spacing: BusinessDesign.Space.md) {
                        Text(org.name).font(BusinessDesign.TypeStyle.hero).accessibilityAddTraits(.isHeader)
                        Text(org.domainAddress ?? "Адрес не выбран").font(.subheadline).foregroundStyle(BusinessDesign.muted)
                        Group {
                            if page == 0 { company }
                            else if page == 1 { travel }
                            else { channels }
                        }.disabled(busy)
                        if let notice { Text(notice).font(.footnote).foregroundStyle(BusinessDesign.muted) }
                        if conflict {
                            Button("Проверить последнюю версию", action: inspectLatest)
                                .buttonStyle(BusinessActionStyle(primary: false, isLoading: busy && inspecting)).disabled(busy || !eligible)
                        }
                    }.padding(BusinessDesign.Space.page).businessAdaptiveReadableWidth()
                }.scrollDismissesKeyboard(.interactively)
                Button {
                    if page < 2 { page += 1 } else { save() }
                } label: {
                    Text(page == 2 ? "Сохранить анкету" : "Продолжить")
                }.buttonStyle(BusinessActionStyle(isLoading: busy && !inspecting))
                    .disabled(busy || !eligible || (page == 2 && !canSave))
                    .padding(.horizontal, BusinessDesign.Space.page).padding(.bottom, 12)
            }
            .background(BusinessDesign.background).privacySensitive()
            .navigationTitle("Анкета компании").navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { if dirty { discard = true } else { dismiss() } }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить", action: save).disabled(!canSave)
                }
            }
            .interactiveDismissDisabled(dirty || busy)
            .confirmationDialog("Закрыть без сохранения?", isPresented: $discard, titleVisibility: .visible) {
                Button("Закрыть", role: .destructive) { close() }
            }
            .onChange(of: phase) { _, next in if next == .background { close() } }
            .onChange(of: valid()) { _, current in if !current { close() } }
            .allowsHitTesting(phase == .active)
            .accessibilityHidden(phase != .active)
            .overlay { if phase != .active { BusinessDesign.background.ignoresSafeArea() } }
            .onDisappear { cancel() }
        }
    }
    private var company: some View {
        VStack(alignment: .leading, spacing: 12) {
            field("Страна", $form.country)
            field("Юридическое название", $form.legalName)
            field("Почта компании", $form.email, keyboard: .emailAddress)
            field("Телефон", $form.phone, keyboard: .phonePad)
            Text("Анкета не подтверждает лицензию. Логотип, оформление сайта и юридическая проверка требуют отдельного подключения.")
                .font(.footnote).foregroundStyle(BusinessDesign.muted)
        }.padding(BusinessDesign.Size.controlInset).businessCard()
    }
    private var travel: some View {
        VStack(alignment: .leading, spacing: 12) {
            field("Города или аэропорты вылета", $form.origins)
            field("Валюта продаж", $form.currency, keyboard: .asciiCapable)
            field("Стандартное количество мест", $form.capacity, keyboard: .numberPad)
            Text("Варианты размещения").font(.headline)
            Toggle("Семейное", isOn: $form.family)
            Toggle("Раздельное", isOn: $form.separate)
            Toggle("Совместное", isOn: $form.shared)
        }.padding(BusinessDesign.Size.controlInset).businessCard()
    }
    private var channels: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Предпочтительные каналы").font(.headline)
            Toggle("Telegram", isOn: $form.telegram)
            Toggle("WhatsApp", isOn: $form.whatsapp)
            Text("Выбор канала сохраняет предпочтение, но не подключает рассылку.").font(.footnote).foregroundStyle(BusinessDesign.muted)
            BusinessInlineDivider()
            Text("Перед сохранением").font(.headline)
            LabeledContent("Страна", value: form.country.isEmpty ? "Не указана" : form.country)
            LabeledContent("Валюта", value: form.currency.isEmpty ? "Не указана" : form.currency)
            LabeledContent("Мест", value: form.capacity.isEmpty ? "Не указано" : form.capacity)
            ForEach(form.issues, id: \.self) { message in
                Label(message, systemImage: "exclamationmark.circle").font(.footnote)
            }
        }.padding(BusinessDesign.Size.controlInset).businessCard()
    }
    private func field(_ title: String, _ value: Binding<String>, keyboard: UIKeyboardType = .default) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline.weight(.semibold))
            TextField(title, text: value).keyboardType(keyboard).autocorrectionDisabled()
                .textInputAutocapitalization(keyboard == .default ? .sentences : .never)
                .businessInputSurface().accessibilityLabel(title).disabled(busy)
        }
    }
    private func cancel() { ticket = UUID(); pending?.cancel(); pending = nil; busy = false }
    private func close() { cancel(); dismiss() }
    private func save() {
        guard canSave else { return }
        var candidate = form
        candidate.country = candidate.country.trimmingCharacters(in: .whitespacesAndNewlines)
        candidate.email = candidate.email.trimmingCharacters(in: .whitespacesAndNewlines)
        candidate.versionID = UUID()
        let expected = version
        inspecting = false
        run {
            try await client.transfer(candidate, to: org, version: expected)
            try Task.checkCancellation()
            guard scopeCurrent else { return }
            onSaved()
            dismiss()
        }
    }
    private func inspectLatest() {
        guard eligible, !busy else { return }
        inspecting = true
        run {
            let latest = try await client.draft(org, policy: .reload)
            try Task.checkCancellation()
            guard scopeCurrent else { return }
            // After an ambiguous write, only consider it confirmed if the
            // complete application payload matches, ignoring the opaque UUID.
            if let latest {
                var server = latest.payload.profile()
                var ours = form
                server.versionID = nil; ours.versionID = nil
                ours.country = ours.country.trimmingCharacters(in: .whitespacesAndNewlines)
                ours.email = ours.email.trimmingCharacters(in: .whitespacesAndNewlines)
                if server == ours {
                    onSaved(); dismiss(); return
                }
                notice = "На сервере версия \(latest.version). Ваши изменения сохранены на этом экране. Закройте анкету, откройте последнюю версию и явно перенесите нужные изменения."
            } else {
                notice = "Сервер не вернул анкету. Закройте экран и проверьте данные компании перед повтором."
            }
            conflict = true
        }
    }
    private func run(_ operation: @escaping @MainActor () async throws -> Void) {
        guard eligible, pending == nil else { return }
        let key = ticket
        busy = true; notice = nil
        pending = Task { @MainActor in
            defer { if ticket == key { pending = nil; busy = false } }
            do { try await operation() } catch {
                guard ticket == key, !Task.isCancelled, scopeCurrent else { return }
                switch error as? KeplerOrganizations.Fault {
                case .invalid: notice = "Проверьте введённые данные."
                default:
                    conflict = true
                    notice = "Сохранение не подтверждено. Не перезаписываем данные. Проверьте последнюю версию."
                }
            }
        }
    }
}
