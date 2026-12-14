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

    public static func live(allowClaudeKeychainRead: Bool = false) -> ProviderRegistry {
        ProviderRegistry(adapters: [
            AntigravityProvider(),
            CodexProvider(),
            PlaceholderClaudeProvider(allowKeychainRead: allowClaudeKeychainRead)
        ])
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

private struct PlaceholderClaudeProvider: QuotaProviderAdapter {
    let providerID: ProviderID = .claude
    let allowKeychainRead: Bool

    func fetch(account: AccountIdentity) async -> AccountSnapshot {
        AccountSnapshot(
            accountID: account.id,
            provider: .claude,
            alias: account.alias,
            source: account.source,
            isActive: account.isDefaultActive,
            state: .unconfigured(hint: "Claude 适配器将在 PR-3 接入")
        )
    }
}
