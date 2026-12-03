import SwiftUI
import Foundation
import Security

private enum BusinessKelvinLinkError: LocalizedError {
    case unauthorized, unavailable, invalid, storage
    var errorDescription: String? {
        switch self {
        case .unauthorized: return "Код или сеанс недействителен либо истёк."
        case .unavailable: return "Сервер Kelvin Account недоступен или ещё не обновлён."
        case .invalid: return "Не удалось подтвердить ответ Kelvin Account."
        case .storage: return "Не удалось безопасно сохранить сеанс в Keychain."
        }
    }
}
private final class BusinessKelvinNoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}
private struct BusinessKelvinIdentity: Decodable {
    let accountId: UUID
    let expiresAt: Int64
    let sessionToken: String?
}
private enum BusinessKelvinLink {
    static func valid(_ token: String) -> Bool { token.range(of: "^[a-f0-9]{64}$", options: .regularExpression) != nil }
    private static func key(_ login: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.iumrah.root.kelvin.business-session.v1",
         kSecAttrAccount as String: login.lowercased()]
    }
    static func read(_ login: String) throws -> String? {
        var query = key(login); query[kSecReturnData as String] = true; query[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &value)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = value as? Data, let token = String(data: data, encoding: .utf8), valid(token) else { throw BusinessKelvinLinkError.storage }
        return token
    }
    static func save(_ token: String, login: String) throws {
        guard valid(token) else { throw BusinessKelvinLinkError.invalid }
        let query = key(login); let data = Data(token.utf8)
        let update = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if update == errSecSuccess { return }
        guard update == errSecItemNotFound else { throw BusinessKelvinLinkError.storage }
        var item = query; item[kSecValueData as String] = data; item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw BusinessKelvinLinkError.storage }
    }
    static func clear(_ login: String) throws {
        let status = SecItemDelete(key(login) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw BusinessKelvinLinkError.storage }
    }
    private static func call(_ endpoint: String, method: String, token: String) async throws -> Data {
        guard valid(token), let url = URL(string: "https://api.kelvin.ac/v1/business/" + endpoint) else { throw BusinessKelvinLinkError.invalid }
        let config = URLSessionConfiguration.ephemeral; config.timeoutIntervalForRequest = 15; config.timeoutIntervalForResource = 25; config.httpShouldSetCookies = false; config.urlCache = nil
        let session = URLSession(configuration: config, delegate: BusinessKelvinNoRedirect(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        var req = URLRequest(url: url); req.httpMethod = method; req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization"); req.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: req); try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse, http.url == url else { throw BusinessKelvinLinkError.invalid }
        if http.statusCode == 401 { throw BusinessKelvinLinkError.unauthorized }
        guard (200..<300).contains(http.statusCode) else { throw BusinessKelvinLinkError.unavailable }
        guard data.count <= 16_384 else { throw BusinessKelvinLinkError.invalid }; return data
    }
    static func identity(_ token: String, exchange: Bool = false) async throws -> BusinessKelvinIdentity {
        let value = try JSONDecoder().decode(BusinessKelvinIdentity.self, from: try await call(exchange ? "exchange" : "session", method: exchange ? "POST" : "GET", token: token))
        guard value.expiresAt > Int64(Date().timeIntervalSince1970 * 1000), !exchange || value.sessionToken.map(valid) == true else { throw BusinessKelvinLinkError.invalid }
        return value
    }
    static func revoke(_ token: String) async throws {
        let data = try await call("session", method: "DELETE", token: token)
        guard (try JSONSerialization.jsonObject(with: data) as? [String: Bool])?["revoked"] == true else { throw BusinessKelvinLinkError.invalid }
    }
}

@MainActor struct BusinessKelvinAccountView: View {
    @EnvironmentObject private var auth: AuthStore
    @EnvironmentObject private var appLock: BusinessAppLockStore
    @Environment(\.scenePhase) private var phase
    @State private var code = ""
    @State private var identity: BusinessKelvinIdentity?
    @State private var hasSession = false
    @State private var busy = false
    @State private var notice = ""
    @State private var confirmRevoke = false
    @State private var work: Task<Void, Never>?
    private var owner: String? { auth.user?.role.lowercased() == "superadmin" && !appLock.isLocked && phase == .active ? auth.user?.login : nil }
    var body: some View {
        Group {
            if owner != nil {
                Form {
                    Section {
                        HStack(spacing: 14) {
                            BusinessKelvinPresence().frame(width: 56, height: 56)
                            VStack(alignment: .leading, spacing: 5) {
                                Text("Kelvin Account").font(.headline)
                                Text(identity != nil ? "Аккаунт подтверждён" : hasSession ? "Требуется проверка" : "Не подключён").font(.caption).foregroundStyle(.secondary)
                            }; Spacer()
                        }
                        if let identity {
                            LabeledContent("Account ID", value: identity.accountId.uuidString.lowercased()).font(.caption)
                            LabeledContent("Действует до", value: Date(timeIntervalSince1970: Double(identity.expiresAt)/1000).formatted(date: .abbreviated, time: .shortened))
                        }
                    }
                    Section("Подключение") {
                        if !hasSession {
                            Text("В приложении Kelvin открой You → iUmrah Business и создай одноразовый код. Вставь его сюда.")
                            SecureField("Код подключения", text: $code).textInputAutocapitalization(.never).autocorrectionDisabled()
                            Button("Подключить аккаунт") { run(.connect) }.disabled(busy || !BusinessKelvinLink.valid(code.trimmingCharacters(in: .whitespacesAndNewlines)))
                        } else {
                            Button("Проверить аккаунт") { run(.verify) }.disabled(busy)
                            Button("Отключить", role: .destructive) { confirmRevoke = true }.disabled(busy)
                        }
                        if busy { ProgressView() }
                        if !notice.isEmpty { Text(notice).font(.footnote).foregroundStyle(.secondary) }
                    }
                    Section("Рабочее пространство") {
                        Text("Привязка подтверждает общую учётную запись Kelvin. Диалоги iUmrah пока работают через существующий защищённый Business Bridge. Личная память и Vault не передаются в бизнес-приложение.").font(.footnote)
                    }
                }
            } else { ContentUnavailableView("Kelvin Account", systemImage: "lock", description: Text("Доступно только владельцу разблокированного бизнес-приложения.")) }
        }.navigationTitle("Kelvin Account").navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
        .onAppear { run(.verify) }
        .onDisappear { work?.cancel(); generation = UUID(); busy = false; code = ""; identity = nil }
        .onChange(of: owner) { _, login in
            work?.cancel(); generation = UUID(); busy = false; code = ""; identity = nil; hasSession = false; notice = ""
            if login != nil { busy = false; run(.verify) }
        }
        .confirmationDialog("Отключить этот бизнес-сеанс?", isPresented: $confirmRevoke) { Button("Отключить", role: .destructive) { run(.disconnect) } }
    }
    private enum Operation { case connect, verify, disconnect }
    @State private var generation = UUID()
    private func run(_ operation: Operation) {
        guard let login = owner, !busy else { return }
        let id = UUID(); generation = id; busy = true; notice = ""; identity = nil
        let input = code.trimmingCharacters(in: .whitespacesAndNewlines); code = ""
        work = Task {
            defer { if generation == id { busy = false } }
            do {
                let existing = try BusinessKelvinLink.read(login); hasSession = existing != nil
                switch operation {
                case .connect:
                    guard existing == nil else { return }
                    let response = try await BusinessKelvinLink.identity(input, exchange: true)
                    guard let token = response.sessionToken else { throw BusinessKelvinLinkError.invalid }
                    guard !Task.isCancelled, owner == login, generation == id else { return }
                    try BusinessKelvinLink.save(token, login: login); identity = BusinessKelvinIdentity(accountId: response.accountId, expiresAt: response.expiresAt, sessionToken: nil); hasSession = true
                case .verify:
                    guard let existing else { return }
                    let value = try await BusinessKelvinLink.identity(existing)
                    guard !Task.isCancelled, owner == login, generation == id else { return }; identity = value
                case .disconnect:
                    if let existing { try await BusinessKelvinLink.revoke(existing) }
                    guard !Task.isCancelled, owner == login, generation == id else { return }
                    try BusinessKelvinLink.clear(login); hasSession = false; notice = "Сеанс отключён."
                }
            } catch is CancellationError {} catch {
                guard !Task.isCancelled, owner == login, generation == id else { return }
                if let issue = error as? BusinessKelvinLinkError, case .unauthorized = issue, operation != .connect {
                    do { try BusinessKelvinLink.clear(login); hasSession = false } catch { notice = error.localizedDescription; return }
                }
                notice = error.localizedDescription
            }
        }
    }
}
