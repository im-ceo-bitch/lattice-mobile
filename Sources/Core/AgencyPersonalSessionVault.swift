import Foundation
import Security

/// Only the personal bearer is persisted. Device proof stays in the separate
/// installation vault; company leases and passwords never reach this store.
struct AgencyStoredSession: Codable, Sendable {
    let bearer, installationID, iumrahID, email: String
    let expiry: Date
}

@MainActor protocol AgencySessionPersisting {
    func load() throws -> AgencyStoredSession?
    func save(_ value: AgencyStoredSession) throws
    func clear() throws
}

@MainActor struct AgencyPersonalSessionVault: AgencySessionPersisting {
    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.iumrah.root.agency-personal-session",
         kSecAttrAccount as String: "v1"]
    }
    private func marker() throws -> URL {
        let base = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                               appropriateFor: nil, create: true)
        var directory = base.appendingPathComponent("AgencySession", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        return directory.appendingPathComponent("installation-v1")
    }
    private func prepare() throws {
        let file = try marker()
        // Keychain can survive deletion of an iOS app. The excluded sandbox
        // marker does not; never restore a bearer from a previous installation.
        if !FileManager.default.fileExists(atPath: file.path) {
            try deleteItem()
            try Data([1]).write(to: file, options: [.atomic, .completeFileProtection])
        }
    }
    private func deleteItem() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw BusinessSessionSecurityError.keychain(status)
        }
    }
    func load() throws -> AgencyStoredSession? {
        try prepare()
        var lookup = query
        lookup[kSecReturnData as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne
        var raw: CFTypeRef?
        let status = SecItemCopyMatching(lookup as CFDictionary, &raw)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw BusinessSessionSecurityError.keychain(status) }
        guard let data = raw as? Data, let value = try? JSONDecoder().decode(AgencyStoredSession.self, from: data),
              AgencyIdentityPolicy.validSecret(value.bearer), AgencyIdentityPolicy.validIdentityID(value.iumrahID),
              AgencyIdentityPolicy.validEmail(value.email) else {
            try deleteItem()
            return nil
        }
        return value
    }
    func save(_ value: AgencyStoredSession) throws {
        try prepare()
        let data = try JSONEncoder().encode(value)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecSuccess { return }
        guard status == errSecItemNotFound else { throw BusinessSessionSecurityError.keychain(status) }
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let added = SecItemAdd(item as CFDictionary, nil)
        guard added == errSecSuccess else { throw BusinessSessionSecurityError.keychain(added) }
    }
    func clear() throws {
        // Remove the marker first. Even if deleting the item fails, a later
        // launch cannot restore it without first successfully deleting it.
        let file = try marker()
        if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
        try deleteItem()
    }
}
