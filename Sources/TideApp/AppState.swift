import AppKit
import Foundation
import Observation
import TideCore

struct ActiveBrowserLogin: Equatable {
    enum Phase: Equatable {
        case starting
        case awaitingBrowser(url: URL, acceptsCode: Bool, deviceCode: String?)
        case submitting(url: URL)
        case failed(String)
    }

    let accountID: UUID
    let provider: ProviderID
    let alias: String
    var phase: Phase

    var isInProgress: Bool {
        switch phase {
        case .starting, .awaitingBrowser, .submitting:
            return true
        case .failed:
            return false
        }
    }
}

@MainActor
@Observable
final class TideAppState {
    var preferences: TidePreferences
    var snapshots: [AccountSnapshot]
    var isRefreshing: Bool = false
    var lastUpdated: Date?
    var activeBrowserLogin: ActiveBrowserLogin?
    var detectedLocalProxy: String?

    private let store: AccountStore
    private let keychain: KeychainAccessing
    private var coordinator: QuotaRefreshCoordinator
    private var pollingTask: Task<Void, Never>?
    private var activeLoginSession: CLILoginSession?
    private var activeRefreshCount = 0
    private var hasBootstrapped = false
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

        if !demoMode {
            // Start loading immediately on app launch (independent of popover open/close lifecycle).
            Task { [weak self] in
                await self?.bootstrapIfNeeded()
            }
        }
    }

    var providerGroups: [ProviderGroup] {
        ProviderID.allCases.compactMap { provider in
            let list = snapshots.filter { $0.provider == provider }
            guard !list.isEmpty else { return nil }
            return ProviderGroup(provider: provider, accounts: list)
        }
    }

    var visibleProviderGroups: [ProviderGroup] {
        let hideUnconfigured = preferences.hideUnconfiguredAccounts
        return ProviderID.allCases.compactMap { provider in
            let list = snapshots.filter {
                $0.provider == provider && !$0.shouldHideInPopover(hideUnconfigured: hideUnconfigured)
            }
            guard !list.isEmpty else { return nil }
            return ProviderGroup(provider: provider, accounts: list)
        }
    }

    func snapshot(for accountID: UUID) -> AccountSnapshot? {
        snapshots.first(where: { $0.accountID == accountID })
    }

    func loginCommand(for account: AccountIdentity) -> String? {
        let agyPath = AntigravityProvider().resolveCLIPath() ?? "agy"
        return ProfileLoginCommand.command(
            for: account,
            agyPath: agyPath,
            proxyURL: preferences.proxyURL
        )
    }

    func canStartBrowserLogin(for account: AccountIdentity) -> Bool {
        CLILoginCommandSpec.resolve(for: account, proxyURL: preferences.proxyURL) != nil
    }

    func refreshDetectedLocalProxy() {
        Task.detached(priority: .utility) {
            let detected = ProxyConfiguration.detectLocalProxyURL()
            await MainActor.run { [weak self] in
                self?.detectedLocalProxy = detected
            }
        }
    }

    func startBrowserLogin(for account: AccountIdentity) {
        cancelBrowserLogin()
        refreshDetectedLocalProxy()

        guard let spec = CLILoginCommandSpec.resolve(for: account, proxyURL: preferences.proxyURL) else {
            activeBrowserLogin = ActiveBrowserLogin(
                accountID: account.id,
                provider: account.provider,
                alias: account.alias,
                phase: .failed("未检测到 \(account.provider.displayName) CLI，请先安装对应 CLI 工具。")
            )
            return
        }

        let session = CLILoginSession()
        activeLoginSession = session
        activeBrowserLogin = ActiveBrowserLogin(
            accountID: account.id,
            provider: account.provider,
            alias: account.alias,
            phase: .starting
        )

        let autoOpen = spec.autoOpenBrowserInApp
        let acceptsCode = spec.acceptsCodeInput

        session.start(spec: spec) { [weak self] event in
            Task { @MainActor [weak self] in
                guard let self, self.activeLoginSession === session else { return }
                switch event {
                case .authURL(let url, let deviceCode):
                    self.activeBrowserLogin?.phase = .awaitingBrowser(
                        url: url,
                        acceptsCode: acceptsCode,
                        deviceCode: deviceCode
                    )
                    if autoOpen {
                        NSWorkspace.shared.open(url)
                    }
                case .completed:
                    self.activeLoginSession = nil
                    self.activeBrowserLogin = nil
                    self.preferences.selectedAccountByProvider[account.provider] = account.id
                    self.persistPreferences()
                    Task { await self.refreshNow(manual: true) }
                case .failed(let message):
                    self.activeLoginSession = nil
                    self.activeBrowserLogin?.phase = .failed(message)
                }
            }
        }
    }

    func submitBrowserLoginCode(_ code: String) {
        guard let session = activeLoginSession,
              let current = activeBrowserLogin else { return }
        if case .awaitingBrowser(let url, _, _) = current.phase {
            activeBrowserLogin?.phase = .submitting(url: url)
        }
        if !session.submitCode(code) {
            activeBrowserLogin?.phase = .failed("无法提交验证码，登录会话已结束，请重新开始。")
        }
    }

    func cancelBrowserLogin() {
        activeLoginSession?.cancel()
        activeLoginSession = nil
        activeBrowserLogin = nil
    }

    func bootstrapIfNeeded() async {
        guard !demoMode, !hasBootstrapped else { return }
        hasBootstrapped = true

        let loaded = await store.load()
        preferences = loaded
        coordinator = QuotaRefreshCoordinator(
            registry: ProviderRegistry.live(
                allowClaudeKeychainRead: loaded.allowClaudeKeychainRead,
                proxyURL: loaded.proxyURL
            )
        )
        refreshDetectedLocalProxy()
        snapshots = await coordinator.currentSnapshots(for: loaded.accounts)
        await refreshNow(manual: true)
        restartPollingLoop()
    }

    func refreshNow(manual: Bool) async {
        guard !demoMode else {
            lastUpdated = Date()
            return
        }
        activeRefreshCount += 1
        isRefreshing = true
        defer {
            activeRefreshCount = max(0, activeRefreshCount - 1)
            isRefreshing = activeRefreshCount > 0
        }

        let accountsToRefresh = preferences.accounts
        let updated = await coordinator.refresh(
            accounts: accountsToRefresh,
            manual: manual,
            onUpdate: { [weak self] singleSnapshot in
                await MainActor.run {
                    self?.applyStreamingUpdate(singleSnapshot)
                }
            }
        )
        snapshots = updated
        if updated.contains(where: { snapshot in
            if case .loading = snapshot.state { return false }
            if case .idle = snapshot.state { return false }
            return true
        }) {
            lastUpdated = Date()
        }
    }

    private func applyStreamingUpdate(_ updated: AccountSnapshot) {
        if let idx = snapshots.firstIndex(where: { $0.accountID == updated.accountID }) {
            snapshots[idx] = updated
        } else {
            snapshots.append(updated)
        }
        if case .loaded = updated.state {
            lastUpdated = Date()
        }
    }

    func selectAccount(provider: ProviderID, id: UUID) {
        preferences.selectedAccountByProvider[provider] = id
        persistPreferences()
    }

    func addAccount(_ account: AccountIdentity, secretToken: String?, startBrowserLoginAfterAdd: Bool = false) {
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
        if startBrowserLoginAfterAdd {
            startBrowserLogin(for: account)
        } else {
            Task { await refreshNow(manual: true) }
        }
    }

    func removeAccount(id: UUID) {
        if activeBrowserLogin?.accountID == id {
            cancelBrowserLogin()
        }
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

    func updateHideUnconfiguredAccounts(_ hide: Bool) {
        preferences.hideUnconfiguredAccounts = hide
        persistPreferences()
    }

    func updateRefreshInterval(_ seconds: Int) {
        preferences.refreshIntervalSeconds = seconds
        persistPreferences()
        restartPollingLoop()
    }

    func updateClaudeKeychainConsent(_ allowed: Bool) {
        preferences.allowClaudeKeychainRead = allowed
        rebuildCoordinator()
        persistPreferences()
        Task { await refreshNow(manual: true) }
    }

    func updateProxyURL(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = ProxyConfiguration.normalizedURLString(trimmed) ?? ""
        preferences.proxyURL = normalized
        rebuildCoordinator()
        persistPreferences()
        Task { await refreshNow(manual: true) }
    }

    func applyProxyAndRetryLogin(proxyURL: String, account: AccountIdentity) {
        let normalized = ProxyConfiguration.normalizedURLString(proxyURL) ?? ""
        preferences.proxyURL = normalized
        rebuildCoordinator()
        persistPreferences()
        startBrowserLogin(for: account)
    }

    private func rebuildCoordinator() {
        coordinator = QuotaRefreshCoordinator(
            registry: ProviderRegistry.live(
                allowClaudeKeychainRead: preferences.allowClaudeKeychainRead,
                proxyURL: preferences.proxyURL
            )
        )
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
