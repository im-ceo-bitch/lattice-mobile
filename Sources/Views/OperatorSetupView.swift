import SwiftUI
import PhotosUI
import ImageIO
import UIKit

private enum OperatorLogo {
    static func thumbnail(_ data: Data) -> Data? {
        guard data.count <= 12 * 1024 * 1024,
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 384
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: image).pngData()
    }
}

struct OperatorSetupView: View {
    @EnvironmentObject private var store: OperatorSetupStore
    @EnvironmentObject private var auth: AuthStore
    @EnvironmentObject private var lock: BusinessAppLockStore
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var editor: OperatorSetupEditor
    @State private var started = false
    @State private var image: PhotosPickerItem?
    @State private var importing = false
    @State private var logoError = false
    @State private var discard = false
    @State private var deleting = false
    @State private var notice: String?
    private var dirty: Bool { editor.dirty }
    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                BusinessHeaderPills(labels: ["Компания", "Бренд", "Поездки", "Проверка"], selected: editor.page) { editor.page = $0 }
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text("Черновик хранится на устройстве. До сохранения изменения доступны только в этом окне до выхода из аккаунта. Проверка и публикация пока недоступны.").font(.footnote).foregroundStyle(.secondary)
                        switch editor.page {
                        case 0: identity
                        case 1: branding
                        case 2: preferences
                        default: summary
                        }
                    }.businessAdaptiveReadableWidth().padding(18)
                }.id(editor.page).scrollDismissesKeyboard(.interactively)
                if let original = editor.original, store.problem == nil, original.versionID != store.saved.versionID {
                    Text("Данные изменены в другом окне. Чтобы открыть последнюю версию, закройте анкету без сохранения.")
                        .font(.footnote).foregroundStyle(.secondary).padding(.horizontal)
                } else if let notice { Text(notice).font(.footnote).foregroundStyle(.red).padding(.horizontal) }
                if editor.page < 3 {
                    Button("Продолжить") { editor.page += 1 }.buttonStyle(BusinessActionStyle()).padding(.horizontal, 18)
                } else {
                    Button("Сохранить черновик") { save() }.buttonStyle(BusinessActionStyle()).disabled(!dirty || importing).padding(.horizontal, 18)
                }
            }.padding(.bottom, 12).background(BusinessDesign.background)
            .navigationTitle("Анкета компании").navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { if dirty || importing { discard = true } else { finish() } } label: { Image(systemName: "xmark") }.accessibilityLabel("Закрыть")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить") { save() }.disabled(!dirty || importing)
                }
            }
            .interactiveDismissDisabled(dirty || importing)
            .confirmationDialog("Закрыть без сохранения?", isPresented: $discard, titleVisibility: .visible) {
                Button("Закрыть без сохранения", role: .destructive) { finish() }
            }
            .onAppear {
                guard !started else { return }
                started = true; editor.begin(store.saved)
            }
            .task(id: image) {
                guard let item = image else { importing = false; return }
                importing = true; logoError = false
                let bytes = try? await item.loadTransferable(type: Data.self)
                guard !Task.isCancelled, image == item else { return }
                let normalized = await Task.detached(priority: .userInitiated) { bytes.flatMap(OperatorLogo.thumbnail) }.value
                guard !Task.isCancelled, image == item else { return }
                if let normalized { editor.form.logo = normalized } else { logoError = true }
                importing = false
            }
        }
    }
    private func finish() {
        editor.clear()
        dismiss()
    }

    private func save() {
        guard !lock.isLocked, auth.user?.role.lowercased() == "superadmin", !importing else { return }
        if store.save(editor.form) {
            finish()
        } else {
            store.reload()
            notice = store.problem ?? "Не удалось сохранить. Проверьте изменения и повторите попытку."
        }
    }
    private func field(_ name: String, _ value: Binding<String>, _ keyboard: UIKeyboardType = .default) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(name).font(.subheadline.weight(.semibold))
            TextField(name, text: value).keyboardType(keyboard).autocorrectionDisabled()
                .textInputAutocapitalization(keyboard == .default ? .sentences : .never)
                .businessInputSurface().accessibilityLabel(name)
        }
    }
    private var identity: some View {
        VStack(alignment: .leading, spacing: 14) {
            field("Название компании", $editor.form.name)
            field("Страна", $editor.form.country)
            field("Контактная почта", $editor.form.email, .emailAddress)
            field("Телефон", $editor.form.phone, .phonePad)
            field("Юридическое название", $editor.form.legalName)
        }
    }
    private var branding: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let data = editor.form.logo, let logo = UIImage(data: data) {
                Image(uiImage: logo).resizable().scaledToFit().frame(maxWidth: 180, maxHeight: 88).accessibilityLabel("Логотип компании")
                Button("Удалить логотип", role: .destructive) { image = nil; editor.form.logo = nil; logoError = false }
            }
            PhotosPicker(selection: $image, matching: .images) { Text("Выбрать логотип") }
                .buttonStyle(BusinessActionStyle(primary: false))
            if importing { ProgressView() }
            if logoError { Text("Выберите другое изображение до 12 МБ.").foregroundStyle(.red) }
            field("Желаемый поддомен", $editor.form.slug, .asciiCapable)
            if !editor.form.slug.isEmpty && editor.form.slugValid { Text(editor.form.slug + ".iumrah.app").font(.headline) }
            Text("Доступность адреса не проверена.").font(.footnote).foregroundStyle(.secondary)
            if let owner = auth.user?.login {
                NavigationLink { OperatorBrandSettings(owner: owner) } label: {
                    BusinessOperatorRow(title: "Акцент интерфейса", subtitle: "Сохраняется отдельно на устройстве", symbol: "paintpalette")
                }.buttonStyle(.plain)
            }
        }
    }
    private var preferences: some View {
        VStack(alignment: .leading, spacing: 14) {
            field("Города или аэропорты вылета", $editor.form.origins)
            field("Валюта продаж", $editor.form.currency, .asciiCapable)
            field("Мест в группе", $editor.form.capacity, .numberPad)
            Text("Варианты размещения").font(.headline)
            Toggle("Семейное", isOn: $editor.form.family)
            Toggle("Раздельное", isOn: $editor.form.separate)
            Toggle("Совместное", isOn: $editor.form.shared)
            Text("Желаемые каналы связи").font(.headline)
            Text("iUmrah").font(.body)
            Toggle("Telegram", isOn: $editor.form.telegram)
            Toggle("WhatsApp", isOn: $editor.form.whatsapp)
            Text("Выбор не подключает каналы и не даёт согласия на рассылку.").font(.footnote).foregroundStyle(.secondary)
        }
    }
    private var reviewRows: [(String, String)] {
        let rooms = [editor.form.family ? "Семейное" : nil, editor.form.separate ? "Раздельное" : nil,
                     editor.form.shared ? "Совместное" : nil].compactMap { $0 }.joined(separator: ", ")
        let channels = ["iUmrah", editor.form.telegram ? "Telegram" : nil, editor.form.whatsapp ? "WhatsApp" : nil]
            .compactMap { $0 }.joined(separator: ", ")
        return [("Страна", editor.form.country), ("Юридическое название", editor.form.legalName),
                ("Почта", editor.form.email), ("Телефон", editor.form.phone), ("Поддомен", editor.form.slug),
                ("Логотип", editor.form.logo == nil ? "Нет" : "Добавлен"), ("Вылет", editor.form.origins),
                ("Валюта", editor.form.currency), ("Вместимость", editor.form.capacity),
                ("Размещение", rooms), ("Каналы", channels)]
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(editor.form.trimmedName.isEmpty ? "Анкета" : editor.form.trimmedName).font(.title.bold())
            ForEach(reviewRows.indices, id: \.self) { index in
                let row = reviewRows[index]
                LabeledContent(row.0, value: row.1.isEmpty ? "—" : row.1)
            }
            ForEach(editor.form.issues, id: \.self) { text in Label(text, systemImage: "exclamationmark.circle").foregroundStyle(.orange) }
            Text("Незаполненную анкету можно сохранить и дополнить позже.").font(.footnote).foregroundStyle(.secondary)
            if let original = editor.original, original.versionID != nil {
                Button("Удалить черновик с устройства", role: .destructive) { deleting = true }
                    .disabled(importing)
                    .confirmationDialog("Удалить анкету, включая логотип и несохранённые изменения?", isPresented: $deleting, titleVisibility: .visible) {
                        Button("Удалить черновик", role: .destructive) {
                            guard !lock.isLocked, auth.user?.role.lowercased() == "superadmin" else { return }
                            if store.remove(original) { finish() } else { notice = store.problem }
                        }
                    }
            }
        }
    }
}
