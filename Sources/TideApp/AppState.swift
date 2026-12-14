import Foundation
import Observation
import TideCore

@MainActor
@Observable
final class TideAppState {
    var preferences: TidePreferences
    var snapshots: [AccountSnapshot]
    var isRefreshing: Bool = false
    var lastUpdated: Date?

    private let store: AccountStore
    private let keychain: KeychainAccessing
    private var coordinator: QuotaRefreshCoordinator
    private var pollingTask: Task<Void, Never>?
    private let demoMode: Bool

    init(
        demoMode: Bool = false,
        store: AccountStore = AccountStore(),
        keychain: KeychainAccessing = SecurityKeychainAccessor()
    ) {
        self.demoMode = demoMode
        self.store = store
        self.keychain = keychain
        self.preferences = TidePreferences()
        self.snapshots = demoMode ? PreviewFixtures.multiAccountSnapshots() : []
        self.lastUpdated = demoMode ? Date() : nil
        self.coordinator = QuotaRefreshCoordinator(registry: ProviderRegistry.live(allowClaudeKeychainRead: false))
    }

    var providerGroups: [ProviderGroup] {
        ProviderID.allCases.compactMap { provider in
            let list = snapshots.filter { $0.provider == provider }
            guard !list.isEmpty else { return nil }
            return ProviderGroup(provider: provider, accounts: list)
        }
    }

    func bootstrap() async {
        guard !demoMode else { return }
        let loaded = await store.load()
        preferences = loaded
        coordinator = QuotaRefreshCoordinator(
            registry: ProviderRegistry.live(allowClaudeKeychainRead: loaded.allowClaudeKeychainRead)
        )
        snapshots = await coordinator.currentSnapshots(for: loaded.accounts)
        await refreshNow(manual: true)
        restartPollingLoop()
    }

    func refreshNow(manual: Bool) async {
        guard !demoMode else {
            lastUpdated = Date()
            return
        }
        isRefreshing = true
        defer { isRefreshing = false }
        let updated = await coordinator.refresh(accounts: preferences.accounts, manual: manual)
        snapshots = updated
        lastUpdated = Date()
    }

    func selectAccount(provider: ProviderID, id: UUID) {
        preferences.selectedAccountByProvider[provider] = id
        persistPreferences()
    }

    func addAccount(_ account: AccountIdentity, secretToken: String?) {
        if case .appKeychain(let slotID) = account.source,
           let token = secretToken, !token.isEmpty {
            switch account.provider {
            case .claude:
                if let data = try? JSONEncoder().encode(ClaudeOAuthCredentials(accessToken: token)),
                   let str = String(data: data, encoding: .utf8) {
                    try? keychain.writeAppOwnedSecret(service: ClaudeProvider.appKeychainService, account: slotID, value: str)
                }
            case .codex:
                if let data = try? JSONEncoder().encode(CodexCredentials(accessToken: token)),
                   let str = String(data: data, encoding: .utf8) {
                    try? keychain.writeAppOwnedSecret(service: CodexProvider.appKeychainService, account: slotID, value: str)
                }
            case .antigravity:
                break
            }
        }

        preferences.accounts.append(account)
        preferences.selectedAccountByProvider[account.provider] = account.id
        persistPreferences()
        Task { await refreshNow(manual: true) }
    }

    func removeAccount(id: UUID) {
        if let existing = preferences.accounts.first(where: { $0.id == id }),
           case .appKeychain(let slotID) = existing.source {
            let service = existing.provider == .claude ? ClaudeProvider.appKeychainService : CodexProvider.appKeychainService
            try? keychain.deleteAppOwnedSecret(service: service, account: slotID)
        }
        preferences.accounts.removeAll { $0.id == id }
        persistPreferences()
        Task { await refreshNow(manual: true) }
    }

    func setAccountEnabled(id: UUID, enabled: Bool) {
        guard let idx = preferences.accounts.firstIndex(where: { $0.id == id }) else { return }
        preferences.accounts[idx].isEnabled = enabled
        persistPreferences()
        Task { await refreshNow(manual: true) }
    }

    func renameAccount(id: UUID, alias: String) {
        guard let idx = preferences.accounts.firstIndex(where: { $0.id == id }) else { return }
        preferences.accounts[idx].alias = alias
        persistPreferences()
        if let sIdx = snapshots.firstIndex(where: { $0.accountID == id }) {
            let old = snapshots[sIdx]
            snapshots[sIdx] = AccountSnapshot(
                accountID: old.accountID,
                provider: old.provider,
                alias: alias,
                source: old.source,
                isActive: old.isActive,
                state: old.state
            )
        }
    }

    func updateLowThreshold(_ value: Double) {
        preferences.lowThresholdPercent = value
        persistPreferences()
    }

    func updateRefreshInterval(_ seconds: Int) {
        preferences.refreshIntervalSeconds = seconds
        persistPreferences()
        restartPollingLoop()
    }

    func updateClaudeKeychainConsent(_ allowed: Bool) {
        preferences.allowClaudeKeychainRead = allowed
        coordinator = QuotaRefreshCoordinator(
            registry: ProviderRegistry.live(allowClaudeKeychainRead: allowed)
        )
        persistPreferences()
        Task { await refreshNow(manual: true) }
    }

    private func persistPreferences() {
        let snapshot = preferences
        Task { try? await store.save(snapshot) }
    }

    private func restartPollingLoop() {
        pollingTask?.cancel()
        guard !demoMode else { return }
        let interval = max(60, preferences.refreshIntervalSeconds)
        pollingTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(interval))
                guard !Task.isCancelled, let self else { break }
                await self.refreshNow(manual: false)
            }
        }
    }
}
