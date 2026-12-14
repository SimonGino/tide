import Foundation
import Security

/// Manages the pairing Bearer token used by Tide's loopback HTTP API (`127.0.0.1`).
/// Stored in Tide's own Application Support file with strict `0600` permissions so both
/// `TideApp` and `tide-cli serve` share the same token silently without triggering Keychain prompts.
public struct RemoteAccessTokenStore: Sendable {
    public static func defaultTokenPath() -> String {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return support.appendingPathComponent("Tide/remote-token").path
    }

    private let fileAccess: FileAccessing
    private let tokenPath: String

    public init(
        fileAccess: FileAccessing = LocalFileAccessor(),
        tokenPath: String? = nil
    ) {
        self.fileAccess = fileAccess
        self.tokenPath = tokenPath ?? Self.defaultTokenPath()
    }

    public func loadToken() -> String? {
        guard fileAccess.fileExists(atPath: tokenPath),
              let data = try? fileAccess.readData(atPath: tokenPath),
              let raw = String(data: data, encoding: .utf8) else {
            return nil
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    public func loadOrCreateToken() throws -> String {
        if let existing = loadToken() {
            return existing
        }
        return try rotateToken()
    }

    @discardableResult
    public func rotateToken() throws -> String {
        let token = Self.generateToken()
        try saveToken(token)
        return token
    }

    public func saveToken(_ token: String) throws {
        let cleaned = token.trimmingCharacters(in: .whitespacesAndNewlines)
        try fileAccess.writeDataAtomically(Data((cleaned + "\n").utf8), toPath: tokenPath)
        let expanded = fileAccess.expandPath(tokenPath)
        // Enforce owner-only read/write (0600) on real local files.
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: expanded)
    }

    /// Generates a 256-bit cryptographically random URL-safe Bearer token (`tide_<43 chars>`).
    public static func generateToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        if status != errSecSuccess {
            for i in bytes.indices {
                bytes[i] = UInt8.random(in: 0...255)
            }
        }
        let base64url = Data(bytes)
            .base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return "tide_\(base64url)"
    }

    /// Returns a safe non-secret preview (e.g. `tide_••••a1b2`) suitable for UI/status display.
    public static func maskedPreview(_ token: String) -> String {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > 10 else { return "••••" }
        let prefix = trimmed.prefix(5)
        let suffix = trimmed.suffix(4)
        return "\(prefix)••••\(suffix)"
    }

    /// Constant-time comparison for Bearer tokens to avoid timing leaks.
    public static func constantTimeEquals(_ lhs: String, _ rhs: String) -> Bool {
        let a = Array(lhs.utf8)
        let b = Array(rhs.utf8)
        guard a.count == b.count, !a.isEmpty else {
            return false
        }
        var diff: UInt8 = 0
        for i in a.indices {
            diff |= (a[i] ^ b[i])
        }
        return diff == 0
    }
}
