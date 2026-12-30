import Foundation
import Security

// A separate credential, no association with the staff or customer session.
actor PresentationVault {
    static let shared = PresentationVault()
    private var item: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.iumrah.root.presentation.v1",
         kSecAttrAccount as String: "access",
         kSecAttrSynchronizable as String: false]
    }
    func load() throws -> PresentationAccess? {
        var query = item
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        let result = SecItemCopyMatching(query as CFDictionary, &value)
        if result == errSecItemNotFound { return nil }
        guard result == errSecSuccess, let data = value as? Data,
              let access = try? JSONDecoder().decode(PresentationAccess.self, from: data),
              access.isValid else { throw PresentationFailure.vault }
        return access
    }
    func save(_ access: PresentationAccess) throws {
        let attributes: [String: Any] = [
            kSecValueData as String: try JSONEncoder().encode(access),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        let status = SecItemUpdate(item as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            let payload = item.merging(attributes) { _, new in new }
            guard SecItemAdd(payload as CFDictionary, nil) == errSecSuccess else { throw PresentationFailure.vault }
        } else if status != errSecSuccess { throw PresentationFailure.vault }
    }
    func clear() throws {
        let status = SecItemDelete(item as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw PresentationFailure.vault }
    }
}
