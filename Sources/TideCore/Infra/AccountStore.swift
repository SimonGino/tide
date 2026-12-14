import Foundation

public struct TidePreferences: Codable, Equatable, Sendable {
    public var accounts: [AccountIdentity]
    public var allowClaudeKeychainRead: Bool
    public var lowThresholdPercent: Double
    public var refreshIntervalSeconds: Int
    public var selectedAccountByProvider: [ProviderID: UUID]

    public init(
        accounts: [AccountIdentity] = AccountIdentity.defaultAccounts(),
        allowClaudeKeychainRead: Bool = false,
        lowThresholdPercent: Double = 15.0,
        refreshIntervalSeconds: Int = 300,
        selectedAccountByProvider: [ProviderID: UUID] = [:]
    ) {
        self.accounts = accounts
        self.allowClaudeKeychainRead = allowClaudeKeychainRead
        self.lowThresholdPercent = lowThresholdPercent
        self.refreshIntervalSeconds = refreshIntervalSeconds
        self.selectedAccountByProvider = selectedAccountByProvider
    }
}

/// Persists non-secret account metadata and UI preferences in Application Support.
public actor AccountStore {
    private let fileAccess: FileAccessing
    private let storagePath: String

    public init(
        fileAccess: FileAccessing = LocalFileAccessor(),
        storagePath: String? = nil
    ) {
        self.fileAccess = fileAccess
        if let storagePath {
            self.storagePath = storagePath
        } else {
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
            self.storagePath = support.appendingPathComponent("Tide/preferences.json").path
        }
    }

    public func load() -> TidePreferences {
        guard fileAccess.fileExists(atPath: storagePath),
              let data = try? fileAccess.readData(atPath: storagePath) else {
            return TidePreferences()
        }
        let decoder = JSONDecoder()
        return (try? decoder.decode(TidePreferences.self, from: data)) ?? TidePreferences()
    }

    public func save(_ preferences: TidePreferences) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(preferences)
        try fileAccess.writeDataAtomically(data, toPath: storagePath)
    }
}
