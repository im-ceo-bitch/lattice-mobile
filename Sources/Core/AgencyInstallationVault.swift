import Foundation
import Security
import UIKit

@MainActor
enum AgencyInstallationVault {
    static func device() throws -> AgencyIdentityTransport.Device {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.iumrah.root.agency-installation",
            kSecAttrAccount as String: "personal-device-v1"
        ]
        struct Identity: Codable { let id, secret: String }
        var lookup = query
        lookup[kSecReturnData as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(lookup as CFDictionary, &result)
        let identity: Identity
        if status == errSecSuccess {
            guard let data = result as? Data, let saved = try? JSONDecoder().decode(Identity.self, from: data),
                  AgencyIdentityPolicy.validSecret(saved.secret),
                  saved.id.range(of: "^[a-zA-Z0-9-]{20,80}$", options: .regularExpression) != nil
            else { throw AgencyIdentityTransport.Failure.invalid }
            identity = saved
        } else {
            guard status == errSecItemNotFound else { throw BusinessSessionSecurityError.keychain(status) }
            var bytes = [UInt8](repeating: 0, count: 32)
            let random = bytes.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, $0.count, $0.baseAddress!) }
            guard random == errSecSuccess else { throw BusinessSessionSecurityError.randomGeneration }
            let token = Data(bytes).base64EncodedString().replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
            identity = Identity(id: UUID().uuidString, secret: token)
            var item = query
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            item[kSecValueData as String] = try JSONEncoder().encode(identity)
            let added = SecItemAdd(item as CFDictionary, nil)
            guard added == errSecSuccess else { throw BusinessSessionSecurityError.keychain(added) }
        }
        #if targetEnvironment(macCatalyst)
        let platform = "macos"
        let model = "Mac"
        #else
        let platform = "ios"
        let model = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        #endif
        return .init(installationID: identity.id, secret: identity.secret,
                     name: model, model: model, platform: platform,
                     osVersion: UIDevice.current.systemVersion,
                     appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
                     locale: Locale.current.identifier)
    }
}
