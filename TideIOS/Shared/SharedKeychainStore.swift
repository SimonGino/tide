import Foundation
import Security
import TideModels

/// Shares pairing config (`baseURL` + `token`) between `TideIOS` and `TideWidgetsExtension`
/// via the shared `keychain-access-groups` entitlement (works even with a free Personal Team,
/// without requiring paid App Groups).
enum SharedKeychainStore {
    private static let pairingService = "com.tide.ios.shared.pairing"
    private static let pairingAccount = "default"
    private static let legacyTokenService = "com.tide.ios.remote-api"
    private static let legacyTokenAccount = "pairing-token"

    static func savePairing(_ config: TidePairingConfig) {
        guard config.isValid, let data = try? JSONEncoder().encode(config) else {
            deleteItem(service: pairingService, account: pairingAccount)
            return
        }
        upsert(data: data, service: pairingService, account: pairingAccount)
    }

    static func loadPairing() -> TidePairingConfig? {
        guard let data = readData(service: pairingService, account: pairingAccount),
              let config = try? JSONDecoder().decode(TidePairingConfig.self, from: data),
              config.isValid else {
            return nil
        }
        return config
    }

    static func loadLegacyToken() -> String? {
        guard let data = readData(service: legacyTokenService, account: legacyTokenAccount),
              let text = String(data: data, encoding: .utf8) else {
            return nil
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func clearPairing() {
        deleteItem(service: pairingService, account: pairingAccount)
        deleteItem(service: legacyTokenService, account: legacyTokenAccount)
    }

    private static func readData(service: String, account: String) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else {
            return nil
        }
        return data
    }

    private static func upsert(data: Data, service: String, account: String) {
        let matchQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemUpdate(matchQuery as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var addQuery = matchQuery
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(addQuery as CFDictionary, nil)
        }
    }

    private static func deleteItem(service: String, account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}
