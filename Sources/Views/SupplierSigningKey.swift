import Foundation
import CryptoKit
import LocalAuthentication
import Security

/// Each owner and organization enrolls one device-bound P-256 key. The only
/// exportable key material is the public point and an enclave-wrapped handle.
enum SupplierSigningKey {
    private static let vault = Vault()

    enum Failure: LocalizedError {
        case unavailable, keychain, wrongDevice, cancelled, invalidReview, rejected

        var errorDescription: String? {
            switch self {
            case .unavailable:
                return "Для подписи нужен Secure Enclave и установленный код-пароль устройства."
            case .keychain:
                return "Не удалось открыть связку ключей. Разблокируйте устройство и повторите попытку."
            case .wrongDevice:
                return "Ключ этой компании недоступен. Подпишите договор на устройстве, где подтвердили партнёрство."
            case .cancelled:
                return "Подписание отменено."
            case .invalidReview:
                return "Редакция или подписант изменились. Откройте условия заново."
            case .rejected:
                return "Устройство не подтвердило подпись. Проверьте настройки защиты и повторите попытку."
            }
        }
    }

    static func publicKey(org: String, actor: String) async throws -> String {
        try await vault.enroll(org: org, actor: actor)
    }

    static func sign(challenge: String, pinnedKey: String, org: String, actor: String) async throws -> String {
        guard let document = SupplierProof.parse(challenge: challenge),
              let signer = document.signer(org: org, actor: actor),
              signer.key == pinnedKey else { throw Failure.invalidReview }
        return try await vault.sign(challenge: challenge, pin: pinnedKey, org: org, actor: actor)
    }

    static func sha256(_ bytes: Data) -> String {
        SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }

    /// Verify the original challenge without JSON reserialization, prehashing
    /// or a second round trip. This works on devices without an enclave too.
    static func verify(challenge: String, key: String, signature: String) -> Bool {
        guard (1...32_768).contains(challenge.utf8.count),
              let point = decode(key, bytes: 65), point.first == 4,
              let raw = decode(signature, bytes: 64),
              let publicKey = try? P256.Signing.PublicKey(x963Representation: point),
              let evidence = try? P256.Signing.ECDSASignature(rawRepresentation: raw) else { return false }
        return publicKey.isValidSignature(evidence, for: Data(challenge.utf8))
    }

    private static func encode(_ bytes: Data) -> String {
        bytes.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    private static func decode(_ text: String, bytes: Int) -> Data? {
        guard text.utf8.count == (8 * bytes + 5) / 6 else { return nil }
        let value = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        let padding = String(repeating: "=", count: (4 - value.utf8.count % 4) % 4)
        guard let data = Data(base64Encoded: value + padding), data.count == bytes,
              encode(data) == text else { return nil }
        return data
    }

    /// Serializes enrollment and private-key operations outside the main actor.
    private actor Vault {
        typealias Key = SecureEnclave.P256.Signing.PrivateKey

        func enroll(org: String, actor: String) throws -> String {
            try Task.checkCancellation()
            let context = LAContext()
            defer { context.invalidate() }
            context.localizedReason = "Подтвердите ключ компании для договоров iumrah Business"
            let key = try handle(org: org, actor: actor, context: context, create: true)
            try Task.checkCancellation()
            return encode(key.publicKey.x963Representation)
        }

        func sign(challenge: String, pin: String, org: String, actor: String) throws -> String {
            try Task.checkCancellation()
            // A fresh context for each signature. The enclave enforces local
            // owner presence at the point where the private key is used.
            let context = LAContext()
            defer { context.invalidate() }
            context.localizedReason = "Подтвердите подписание этой редакции договора в iumrah Business"
            let key = try handle(org: org, actor: actor, context: context, create: false)
            guard encode(key.publicKey.x963Representation) == pin else { throw Failure.wrongDevice }
            try Task.checkCancellation()
            let signature: String
            do {
                signature = encode(try key.signature(for: Data(challenge.utf8)).rawRepresentation)
            } catch {
                if let la = error as? LAError, [.userCancel, .systemCancel, .appCancel].contains(la.code) {
                    throw Failure.cancelled
                }
                let status = error as NSError
                if status.domain == NSOSStatusErrorDomain && status.code == Int(errSecUserCanceled) {
                    throw Failure.cancelled
                }
                throw Failure.rejected
            }
            try Task.checkCancellation()
            guard verify(challenge: challenge, key: pin, signature: signature) else { throw Failure.rejected }
            return signature
        }

        private func handle(org: String, actor: String, context: LAContext, create: Bool) throws -> Key {
            guard !org.isEmpty, !actor.isEmpty else { throw Failure.invalidReview }
            guard SecureEnclave.isAvailable,
                  context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else {
                throw Failure.unavailable
            }
            let scope = Data("\(org.utf8.count):\(org)\(actor.utf8.count):\(actor)".utf8)
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: "com.iumrah.root.business.supplier-signing.p256.v1",
                kSecAttrAccount as String: sha256(scope),
                kSecAttrSynchronizable as String: false,
                kSecUseDataProtectionKeychain as String: true
            ]
            var lookup = query
            lookup[kSecMatchLimit as String] = kSecMatchLimitOne
            lookup[kSecReturnData as String] = true
            var result: CFTypeRef?
            let status = SecItemCopyMatching(lookup as CFDictionary, &result)
            if status == errSecSuccess {
                guard let data = result as? Data,
                      let key = try? Key(dataRepresentation: data, authenticationContext: context) else {
                    throw Failure.wrongDevice
                }
                return key
            }
            guard status == errSecItemNotFound else { throw Failure.keychain }
            // Never rotate a key as a side effect of trying to sign.
            guard create else { throw Failure.wrongDevice }
            let protection = kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly
            guard let policy = SecAccessControlCreateWithFlags(nil, protection,
                                                               [.privateKeyUsage, .userPresence], nil),
                  let key = try? Key(accessControl: policy, authenticationContext: context) else {
                throw Failure.unavailable
            }
            var item = query
            item[kSecAttrAccessible as String] = protection
            item[kSecValueData as String] = key.dataRepresentation
            let added = SecItemAdd(item as CFDictionary, nil)
            if added == errSecDuplicateItem {
                return try handle(org: org, actor: actor, context: context, create: false)
            }
            guard added == errSecSuccess else { throw Failure.keychain }
            return key
        }
    }
}
