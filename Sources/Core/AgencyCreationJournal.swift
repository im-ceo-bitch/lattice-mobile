import Foundation
import CryptoKit
import Security

/// A single unresolved command per server-minted personal UID. Never stores a
/// password, bearer, OTP or device secret. Keychain survives process eviction;
/// another account cannot see or resume this command. No automatic replay.
@MainActor
enum AgencyCreationJournal {
    enum Failure: Error { case invalid, storage, unresolved }

    static func accountKey(uid: String) throws -> String {
        guard AgencyIdentityPolicy.validIdentityID(uid) else { throw Failure.invalid }
        return SHA256.hash(data: Data(uid.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private static func query(uid: String) throws -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.iumrah.root.agency-creation-v1",
         kSecAttrAccount as String: try accountKey(uid: uid),
         kSecAttrSynchronizable as String: false]
    }

    private static func file(uid: String) throws -> URL {
        let directory = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                   appropriateFor: nil, create: true).appendingPathComponent("AgencyCreation", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.protectionKey: FileProtectionType.complete])
        var protectedDirectory = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try protectedDirectory.setResourceValues(values)
        return directory.appendingPathComponent(try accountKey(uid: uid) + ".json")
    }

    static func load(uid: String) throws -> KeplerOrganizations.Creation? {
        let url = try file(uid: uid)
        let small = try loadKeychain(uid: uid)
        let data: Data
        do { data = try Data(contentsOf: url) }
        catch let error as NSError {
            if error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoSuchFileError { return small }
            throw Failure.storage
        }
        guard small == nil, data.count <= 65536,
              let value = try? JSONDecoder().decode(KeplerOrganizations.Creation.self, from: data),
              AgencyIdentityPolicy.validCompany(name: value.name, slug: value.slug),
              value.workspace?.valid == true else { throw Failure.storage }
        return value
    }

    private static func loadKeychain(uid: String) throws -> KeplerOrganizations.Creation? {
        var lookup = try query(uid: uid)
        lookup[kSecReturnData as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(lookup as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data, data.count <= 1024,
              let value = try? JSONDecoder().decode(KeplerOrganizations.Creation.self, from: data),
              AgencyIdentityPolicy.validCompany(name: value.name, slug: value.slug),
              value.domainRoot == nil || AgencyIdentityPolicy.validDomainLabel(value.slug)
        else { throw Failure.storage }
        return value
    }

    static func save(_ value: KeplerOrganizations.Creation, uid: String) throws {
        guard AgencyIdentityPolicy.validCompany(name: value.name, slug: value.slug),
              value.domainRoot == nil || AgencyIdentityPolicy.validDomainLabel(value.slug) else { throw Failure.invalid }
        if let existing = try load(uid: uid) {
            guard existing == value else { throw Failure.unresolved }
            return
        }
        if value.workspace != nil {
            guard value.workspace?.valid == true else { throw Failure.invalid }
            let data = try JSONEncoder().encode(value)
            guard data.count <= 65536 else { throw Failure.invalid }
            try data.write(to: file(uid: uid), options: [.atomic, .completeFileProtection])
            return
        }
        var item = try query(uid: uid)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let data = try JSONEncoder().encode(value)
        guard data.count <= 1024 else { throw Failure.invalid }
        item[kSecValueData as String] = data
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw Failure.storage }
    }

    static func resolve(_ value: KeplerOrganizations.Creation, uid: String) throws {
        guard let existing = try load(uid: uid) else { return }
        guard existing == value else { throw Failure.unresolved }
        if existing.workspace != nil {
            try FileManager.default.removeItem(at: file(uid: uid))
            return
        }
        let status = SecItemDelete(try query(uid: uid) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure.storage }
    }
}
