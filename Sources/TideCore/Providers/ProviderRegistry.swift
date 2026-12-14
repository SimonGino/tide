import Foundation

public struct ProviderRegistry: Sendable {
    private let adapters: [ProviderID: any QuotaProviderAdapter]

    public init(adapters: [any QuotaProviderAdapter]) {
        var map: [ProviderID: any QuotaProviderAdapter] = [:]
        for adapter in adapters {
            map[adapter.providerID] = adapter
        }
        self.adapters = map
    }

    public static func live(
        allowClaudeKeychainRead: Bool = false,
        proxyMode: ProxyMode = .system,
        proxyURL: String? = nil
    ) -> ProviderRegistry {
        let http = URLSessionHTTPClient(proxyMode: proxyMode, proxyURL: proxyURL)
        return ProviderRegistry(adapters: [
            AntigravityProvider(proxyMode: proxyMode, proxyURL: proxyURL),
            CodexProvider(http: http),
            ClaudeProvider(http: http, allowForeignKeychainRead: allowClaudeKeychainRead)
        ])
    }

    public func fetch(account: AccountIdentity) async -> AccountSnapshot {
        if let adapter = adapters[account.provider] {
            return await adapter.fetch(account: account)
        }
        return AccountSnapshot(
            accountID: account.id,
            provider: account.provider,
            alias: account.alias,
            source: account.source,
            isActive: account.isDefaultActive,
            state: .unconfigured(hint: "该厂商适配器尚未启用")
        )
    }

    public func fetchAll(accounts: [AccountIdentity]) async -> [AccountSnapshot] {
        let enabled = accounts.filter(\.isEnabled)
        return await withTaskGroup(of: (Int, AccountSnapshot).self) { group in
            for (index, account) in enabled.enumerated() {
                let adapter = adapters[account.provider]
                group.addTask {
                    if let adapter {
                        return (index, await adapter.fetch(account: account))
                    }
                    return (
                        index,
                        AccountSnapshot(
                            accountID: account.id,
                            provider: account.provider,
                            alias: account.alias,
                            source: account.source,
                            isActive: account.isDefaultActive,
                            state: .unconfigured(hint: "该厂商适配器尚未启用")
                        )
                    )
                }
            }

            var indexed: [(Int, AccountSnapshot)] = []
            for await item in group {
                indexed.append(item)
            }
            return indexed.sorted { $0.0 < $1.0 }.map(\.1)
        }
    }
}
