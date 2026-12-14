import Foundation
import LocalAuthentication
import Security

public enum KeychainReadPolicy: Equatable, Sendable {
    /// Background refresh path: never allow macOS to show a Keychain password dialog.
    case failClosedNoUI
    /// Explicit user-initiated action (e.g. clicking "Authorize" in Settings).
    case allowInteractive
}

public protocol KeychainAccessing: Sendable {
    func readGenericPassword(service: String, account: String?, policy: KeychainReadPolicy) throws -> String?
    func writeAppOwnedSecret(service: String, account: String, value: String) throws
    func deleteAppOwnedSecret(service: String, account: String) throws
}

/// Central Keychain boundary ensuring Tide never prompts for foreign Keychain passwords during background polls.
public struct SecurityKeychainAccessor: KeychainAccessing {
    public static let appServicePrefix = "com.tide.secrets."

    public init() {}

    public func readGenericPassword(
        service: String,
        account: String? = nil,
        policy: KeychainReadPolicy
    ) throws -> String? {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        if let account {
            query[kSecAttrAccount as String] = account
        }
        if policy == .failClosedNoUI {
            let context = LAContext()
            context.interactionNotAllowed = true
            query[kSecUseAuthenticationContext as String] = context
        }

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound || status == errSecInteractionNotAllowed {
            return nil
        }
        guard status == errSecSuccess else {
            throw ProviderFailure(.authentication, "Keychain read failed (OSStatus \(status)).")
        }
        guard let data = item as? Data, let value = String(data: data, encoding: .utf8) else {
            return nil
        }
        return value
    }

    public func writeAppOwnedSecret(service: String, account: String, value: String) throws {
        precondition(service.hasPrefix(Self.appServicePrefix), "Tide may only write to app-owned Keychain services.")
        let data = Data(value.utf8)
        let matchQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data
        ]
        let updateStatus = SecItemUpdate(matchQuery as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }
        if updateStatus == errSecItemNotFound {
            var addQuery = matchQuery
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw ProviderFailure(.authentication, "Keychain add failed (OSStatus \(addStatus)).")
            }
            return
        }
        throw ProviderFailure(.authentication, "Keychain update failed (OSStatus \(updateStatus)).")
    }

    public func deleteAppOwnedSecret(service: String, account: String) throws {
        precondition(service.hasPrefix(Self.appServicePrefix), "Tide may only delete app-owned Keychain services.")
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw ProviderFailure(.authentication, "Keychain delete failed (OSStatus \(status)).")
        }
    }
}
