import Foundation
import CryptoKit
import Combine

/// A private application draft. No tenant identifier, privileges or publication state.
struct OperatorSetup: Codable, Equatable {
    var name = ""
    var country = ""
    var legalName = ""
    var email = ""
    var phone = ""
    var slug = ""
    var origins = ""
    var currency = ""
    var capacity = ""
    var family = false
    var separate = false
    var shared = false
    var telegram = false
    var whatsapp = false
    var logo: Data?
    var versionID: UUID?
    var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    var slugValid: Bool {
        slug.isEmpty || slug.range(of: #"^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$"#, options: .regularExpression) != nil
    }
    var issues: [String] {
        var list = [String]()
        if trimmedName.isEmpty { list.append("Введите название.") }
        if country.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { list.append("Укажите страну.") }
        if !email.isEmpty && !StaffRecoveryInput.isValidEmail(email) { list.append("Проверьте адрес почты.") }
        if !slugValid { list.append("Поддомен допускает до 63 латинских букв, цифр и внутренних дефисов.") }
        if !capacity.isEmpty && ((Int(capacity) ?? 0) < 1 || !capacity.allSatisfy({ $0.isASCII && $0.isNumber })) {
            list.append("Укажите целое положительное число мест.")
        }
        return list
    }
}

@MainActor final class OperatorSetupStore: ObservableObject {
    @Published private(set) var saved = OperatorSetup()
    @Published private(set) var problem: String?
    private let url: URL?
    init(owner: String) {
        let key = SHA256.hash(data: Data((AppConfig.apiBaseURL.absoluteString + "\n" + owner).utf8))
            .map { String(format: "%02x", $0) }.joined()
        url = owner.isEmpty ? nil : FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("OperatorSetup", isDirectory: true).appendingPathComponent(key + ".json")
        reload()
    }
    private func read() throws -> OperatorSetup {
        guard let url else { throw CocoaError(.fileReadNoPermission) }
        do { return try JSONDecoder().decode(OperatorSetup.self, from: Data(contentsOf: url)) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile { return OperatorSetup() }
    }
    func reload() {
        do { saved = try read(); problem = nil }
        catch { saved = OperatorSetup(); problem = "Черновик недоступен. Проверьте доступ к устройству." }
    }
    func remove(_ original: OperatorSetup) -> Bool {
        guard let url else { return false }
        do {
            guard try read() == original else {
                problem = "Анкета изменилась в другом окне. Откройте её заново."
                return false
            }
            try FileManager.default.removeItem(at: url)
            saved = OperatorSetup()
            problem = nil
            return true
        } catch { problem = "Не удалось удалить черновик."; return false }
    }

    func save(_ candidate: OperatorSetup) -> Bool {
        guard let url else { return false }
        do {
            let current = try read()
            guard current.versionID == candidate.versionID else {
                problem = "В другом окне сохранены изменения. Откройте анкету заново."
                return false
            }
            var next = candidate
            next.name = next.trimmedName
            next.versionID = UUID()
            var folder = url.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var flags = URLResourceValues(); flags.isExcludedFromBackup = true
            try folder.setResourceValues(flags)
            try JSONEncoder().encode(next).write(to: url, options: [.atomic, .completeFileProtection])
            saved = next; problem = nil
            return true
        } catch { problem = "Не удалось сохранить анкету. Предыдущий файл не перезаписан."; return false }
    }
}

/// No disk persistence. A fresh scene or a new sign-in starts a clean edit.
@MainActor final class OperatorSetupEditor: ObservableObject {
    @Published var form = OperatorSetup()
    @Published var page = 0
    @Published private(set) var original: OperatorSetup?
    var dirty: Bool { original.map { $0 != form } ?? false }

    func begin(_ saved: OperatorSetup) {
        guard !dirty else { return }
        original = saved
        form = saved
        page = 0
    }

    func clear() {
        original = nil
        form = OperatorSetup()
        page = 0
    }
}
