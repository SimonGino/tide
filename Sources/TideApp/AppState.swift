import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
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

    var isAwaitingCodeInput: Bool {
        if case .awaitingBrowser(_, let acceptsCode, _) = phase {
            return acceptsCode
        }
        return false
    }
}

struct SettingsPresentationRequest: Equatable {
    let id = UUID()
    let tab: SettingsTab
    let focusVerificationCode: Bool
}

enum RemoteServerStatus: Equatable {
    case stopped
    case running(port: UInt16, bindScope: RemoteServerBindScope)
    case failed(String)
}

enum MacPopoverTab: String, CaseIterable, Identifiable {
    case quotas
    case routing
    case today

    var id: Self { self }

    var title: String {
        switch self {
        case .quotas: "配额"
        case .routing: "实时路由"
        case .today: "今日用量"
        }
    }

    var systemImage: String {
        switch self {
        case .quotas: "gauge.with.dots.needle.67percent"
        case .routing: "arrow.triangle.branch"
        case .today: "chart.bar.xaxis"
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
    var settingsPresentationRequest: SettingsPresentationRequest?
    var detectedSystemProxy: String?
    var detectedLocalProxy: String?
    var detectedTailscaleHost: String?
    var reachableAddresses: [ReachableAddress] = []
    var selectedPairingBaseURL: String?
    var remoteServerStatus: RemoteServerStatus = .stopped
    var remoteTokenPreview: String = ""
    var pairingQRRevision: Int = 0
    var webhookTestStatus: String?

    // Read-only popover observability (Stage 2)
    var recentRouting: RemoteRoutingResponse?
    var todayReroutedCount: Int {
        guard let recentRouting, recentRouting.isToday else { return 0 }
        return recentRouting.stats.reroutedCount
    }
    var todayOverviewSummary: RemoteOverviewResponse?
    var todayTopModels: [BreakdownItem] = []
    var todayMismatchCount: Int = 0
    var popoverTab: MacPopoverTab = .quotas
    private(set) var focusedAccountID: UUID?
    private var clearFocusTask: Task<Void, Never>?

    private let store: AccountStore
    private let keychain: KeychainAccessing
    private let tokenStore: RemoteAccessTokenStore
    private let lowQuotaNotifier = LowQuotaNotifier()
    private var coordinator: QuotaRefreshCoordinator
    private var historyStore: UsageHistoryStore?
    private var remoteService: TideRemoteService?
    private var apiRouter: LocalAPIRouter?
    private var apiServer: LocalAPIServer?
    private var pollingTask: Task<Void, Never>?
    private var activeLoginSession: CLILoginSession?
    private var activeRefreshCount = 0
    private var hasBootstrapped = false
    private let demoMode: Bool

    init(
        demoMode: Bool = false,
        store: AccountStore = AccountStore(),
        keychain: KeychainAccessing = SecurityKeychainAccessor(),
        tokenStore: RemoteAccessTokenStore = RemoteAccessTokenStore()
    ) {
        self.demoMode = demoMode
        self.store = store
        self.keychain = keychain
        self.tokenStore = tokenStore
        self.preferences = TidePreferences()
        self.snapshots = demoMode ? PreviewFixtures.multiAccountSnapshots() : []
        self.lastUpdated = demoMode ? Date() : nil
        self.coordinator = QuotaRefreshCoordinator(registry: ProviderRegistry.live(allowClaudeKeychainRead: false))

        if demoMode {
            preferences.accounts = snapshots.map {
                AccountIdentity(id: $0.accountID, provider: $0.provider, alias: $0.alias, source: $0.source)
            }
            let now = Date()
            self.recentRouting = PreviewFixtures.demoRoutingResponse(now: now)
            self.todayOverviewSummary = PreviewFixtures.demoTodayOverview(now: now)
            self.todayTopModels = PreviewFixtures.demoTodayTopModels()
            self.todayMismatchCount = 2
        }

        if !demoMode {
            // Start loading immediately on app launch (independent of popover open/close lifecycle).
            Task { [weak self] in
                await self?.bootstrapIfNeeded()
            }
        }
    }

    var isDemoMode: Bool { demoMode }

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

    var menuBarQuotaPresentation: MenuBarQuotaPresentation {
        MenuBarQuotaResolver.resolveCells(
            slots: preferences.menuBarQuotaSlots,
            snapshots: snapshots,
            selectedAccountByProvider: preferences.selectedAccountByProvider,
            displayMode: preferences.quotaDisplayMode,
            lowThresholdPercent: preferences.lowThresholdPercent,
            hideUnconfiguredAccounts: preferences.hideUnconfiguredAccounts
        )
    }

    func focusAccountFromMenuBar(provider: ProviderID?, accountID: UUID?) {
        popoverTab = .quotas
        guard let accountID, let provider = provider ?? snapshot(for: accountID)?.provider else { return }
        // In compact mode selection itself promotes the account to a full tray.
        selectAccount(provider: provider, id: accountID)
        clearFocusTask?.cancel()
        focusedAccountID = accountID
        clearFocusTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(1400)) } catch { return }
            self?.focusedAccountID = nil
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
            proxyMode: preferences.proxyMode,
            proxyURL: preferences.proxyURL
        )
    }

    func canStartBrowserLogin(for account: AccountIdentity) -> Bool {
        CLILoginCommandSpec.resolve(
            for: account,
            proxyMode: preferences.proxyMode,
            proxyURL: preferences.proxyURL
        ) != nil
    }

    func refreshDetectedLocalProxy() {
        Task.detached(priority: .utility) {
            let system = ProxyConfiguration.systemProxyURL()
            let detected = system ?? ProxyConfiguration.detectLocalProxyURL()
            await MainActor.run { [weak self] in
                self?.detectedSystemProxy = system
                self?.detectedLocalProxy = detected
            }
        }
    }

    func startBrowserLogin(for account: AccountIdentity) {
        cancelBrowserLogin()
        refreshDetectedLocalProxy()

        guard let spec = CLILoginCommandSpec.resolve(
            for: account,
            proxyMode: preferences.proxyMode,
            proxyURL: preferences.proxyURL
        ) else {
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

    func requestSettingsFocus(tab: SettingsTab, focusVerificationCode: Bool = false) {
        settingsPresentationRequest = SettingsPresentationRequest(
            tab: tab,
            focusVerificationCode: focusVerificationCode
        )
    }

    /// Daily budget used by the macOS popover's Today tab. Shared default $25 unless configured.
    var popoverDailyBudgetUSD: Double {
        if let configured = preferences.webhookAlert.dailyBudgetUSD, configured > 0 {
            return configured
        }
        let shared = UserDefaults.standard.double(forKey: "tide.ios.dailyBudgetUSD")
        return shared > 0 ? shared : 25.0
    }

    /// Reads recent routing, today's overview and top models directly in-process (zero HTTP overhead, read-only).
    func refreshPopoverObservability() {
        if demoMode {
            let now = Date()
            recentRouting = PreviewFixtures.demoRoutingResponse(now: now)
            todayOverviewSummary = PreviewFixtures.demoTodayOverview(now: now)
            todayTopModels = PreviewFixtures.demoTodayTopModels()
            todayMismatchCount = 2
            return
        }

        let service = remoteService
        let snapshots = snapshots
        Task { [weak self] in
            let routing: RemoteRoutingResponse
            let overview: RemoteOverviewResponse
            let models: [BreakdownItem]
            let mismatches: Int
            if let service {
                async let routingTask = service.routingResponse(date: nil, limit: 20, afterID: nil)
                async let overviewTask = service.overviewResponse()
                async let analyticsTask = service.analyticsResponse(range: .day1, sessionLimit: 1)
                async let ledgerTask = service.ledgerResponse(period: .today, limit: 120)
                (routing, overview, models, mismatches) = await (routingTask, overviewTask, analyticsTask.byModel,
                                                               ledgerTask.kpis.servedMismatchCount)
            } else {
                (routing, overview, models, mismatches) = await Task.detached(priority: .utility) {
                    Self.fallbackObservability(snapshots: snapshots)
                }.value
            }
            guard let self else { return }
            if routing.generatedAt >= (self.recentRouting?.generatedAt ?? .distantPast) {
                self.recentRouting = routing
            }
            self.todayOverviewSummary = overview
            self.todayTopModels = models
            self.todayMismatchCount = mismatches
        }
    }

    func refreshPopoverRoutingIncremental() async {
        guard !demoMode, popoverTab == .routing else { return }
        let previous = recentRouting
        let isTrace = previous?.liveSource == "trace"
        let afterID = !isTrace && previous?.isToday == true ? previous?.latestID : nil
        let afterSeq = isTrace ? previous?.traceSeq : nil
        let fresh: RemoteRoutingResponse
        if let service = remoteService {
            fresh = await service.routingResponse(
                date: nil, limit: 20, afterID: afterID, afterSeq: afterSeq, wait: false
            )
        } else {
            fresh = await Task.detached(priority: .utility) {
                let pricing = MagpiePricingCatalog.load(fileAccess: LocalFileAccessor())
                return MagpieRoutingReader().buildRouting(date: nil, limit: 20, afterID: afterID, pricing: pricing)
            }.value
        }
        guard !Task.isCancelled, popoverTab == .routing,
              recentRouting?.generatedAt == previous?.generatedAt else { return }
        if let previous, afterID != nil || afterSeq != nil {
            recentRouting = fresh.mergingIncrement(from: previous, limit: 20)
        } else {
            recentRouting = fresh
        }
    }

    private nonisolated static func fallbackObservability(
        snapshots: [AccountSnapshot]
    ) -> (RemoteRoutingResponse, RemoteOverviewResponse, [BreakdownItem], Int) {
        let now = Date()
        let pricing = MagpiePricingCatalog.load(fileAccess: LocalFileAccessor())
        let routing = MagpieRoutingReader().buildRouting(
            date: nil, limit: 20, afterID: nil, pricing: pricing, now: now
        )
        let ledger = MagpieLedgerReader().buildLedger(
            period: .today, limit: 120, pricing: pricing, now: now
        )
        let totalCost = ledger.kpis.totalCostUSD
        let grouped = Dictionary(grouping: ledger.rows, by: \.model)
        let topModels: [BreakdownItem] = grouped.map { model, rows in
            let cost = rows.reduce(0) { $0 + $1.costUSD }
            let savings = rows.reduce(0) { $0 + $1.cacheSavingsUSD }
            let calls = rows.count
            return BreakdownItem(
                id: model,
                name: model,
                subtitle: rows.first?.provider,
                totals: UsageTotals(
                    calls: calls,
                    costUSD: cost,
                    cacheSavingsUSD: savings,
                    pricedCalls: calls
                ),
                shareOfCost: totalCost > 0 ? cost / totalCost : 0,
                shareOfCalls: ledger.kpis.totalCalls > 0 ? Double(calls) / Double(ledger.kpis.totalCalls) : 0
            )
        }
        .sorted { $0.totals.costUSD > $1.totals.costUSD }
        let hero = OverviewHeroSummary(
            todayCostUSD: ledger.kpis.totalCostUSD,
            todayCacheSavingsUSD: ledger.kpis.cacheSavingsUSD,
            todayCalls: ledger.kpis.totalCalls,
            todayEffectiveTokens: ledger.kpis.totalTokens,
            todayTotalTokens: ledger.kpis.totalTokens,
            fxRateCNY: ledger.fxRateCNY
        )
        let overview = RemoteOverviewResponse(
            generatedAt: now,
            hostName: ProcessInfo.processInfo.hostName,
            hero: hero,
            snapshots: snapshots,
            windowDeltas: [],
            balances: [],
            hourlyToday: [],
            dailyLast7Days: [],
            fxRateCNY: ledger.fxRateCNY
        )
        return (routing, overview, Array(topModels.prefix(3)), ledger.kpis.servedMismatchCount)
    }

    func bootstrapIfNeeded() async {
        guard !demoMode, !hasBootstrapped else { return }
        hasBootstrapped = true

        let loaded = await store.load()
        preferences = loaded
        coordinator = QuotaRefreshCoordinator(
            registry: ProviderRegistry.live(
                allowClaudeKeychainRead: loaded.allowClaudeKeychainRead,
                proxyMode: loaded.proxyMode,
                proxyURL: loaded.proxyURL
            )
        )
        refreshDetectedLocalProxy()
        refreshReachableAddresses()
        snapshots = await coordinator.currentSnapshots(for: loaded.accounts)
        setupRemoteAnalyticsIfNeeded()
        await syncRemoteServerState()
        await refreshNow(manual: true)
        restartPollingLoop()
    }

    func refreshNow(manual: Bool) async {
        await performRefresh(targetAccountIDs: nil, manual: manual)
    }

    func refreshAccount(id: UUID) async {
        await performRefresh(targetAccountIDs: [id], manual: true)
    }

    private func performRefresh(targetAccountIDs: Set<UUID>?, manual: Bool) async {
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
            targetAccountIDs: targetAccountIDs,
            manual: manual,
            onUpdate: { [weak self] singleSnapshot in
                await MainActor.run {
                    self?.applyStreamingUpdate(singleSnapshot)
                }
            }
        )
        snapshots = updated
        evaluateLowQuotaNotifications()
        if let service = remoteService {
            let webhookConfig = preferences.webhookAlert
            Task {
                await service.recordSnapshotsAndEvaluateAlerts(
                    snapshots: updated,
                    webhookConfig: webhookConfig
                )
            }
        }
        if let latestFreshFetch = updated.compactMap({ snapshot -> Date? in
            if case .loaded(let payload) = snapshot.state {
                return payload.fetchedAt
            }
            return nil
        }).max() {
            lastUpdated = latestFreshFetch
        } else if lastUpdated == nil,
                  let latestCachedFetch = updated.compactMap({ $0.state.activePayload?.fetchedAt }).max() {
            lastUpdated = latestCachedFetch
        }
    }

    private func applyStreamingUpdate(_ updated: AccountSnapshot) {
        if let idx = snapshots.firstIndex(where: { $0.accountID == updated.accountID }) {
            snapshots[idx] = updated
        } else {
            snapshots.append(updated)
        }
        if case .loaded(let payload) = updated.state {
            lastUpdated = payload.fetchedAt
            evaluateLowQuotaNotifications()
        }
    }

    private func evaluateLowQuotaNotifications() {
        guard !demoMode else { return }
        lowQuotaNotifier.evaluate(
            snapshots: snapshots,
            lowThresholdPercent: preferences.lowThresholdPercent,
            displayMode: preferences.quotaDisplayMode,
            enabled: preferences.lowQuotaNotificationsEnabled
        )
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
        if !demoMode, let existing = preferences.accounts.first(where: { $0.id == id }),
           case .appKeychain(let slotID) = existing.source {
            let service = existing.provider == .claude ? ClaudeProvider.appKeychainService : CodexProvider.appKeychainService
            try? keychain.deleteAppOwnedSecret(service: service, account: slotID)
        }
        preferences.accounts.removeAll { $0.id == id }
        preferences.menuBarQuotaSlots.removeAll { $0 == .account(id) }
        preferences.expandedAccountIDs.removeAll { $0 == id }
        preferences.selectedAccountByProvider = preferences.selectedAccountByProvider.filter { $0.value != id }
        snapshots.removeAll { $0.accountID == id }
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
        evaluateLowQuotaNotifications()
    }

    func updateHideUnconfiguredAccounts(_ hide: Bool) {
        preferences.hideUnconfiguredAccounts = hide
        persistPreferences()
    }

    func updateMultiAccountLayout(_ style: MultiAccountLayoutStyle) {
        preferences.multiAccountLayout = style
        persistPreferences()
    }

    func toggleMenuBarQuotaSlot(_ slot: MenuBarQuotaSlot) {
        if preferences.menuBarQuotaSlots.contains(slot) {
            preferences.menuBarQuotaSlots.removeAll { $0 == slot }
        } else {
            guard preferences.menuBarQuotaSlots.count < MenuBarQuotaSlot.limit else { return }
            preferences.menuBarQuotaSlots.append(slot)
        }
        persistPreferences()
    }

    func clearMenuBarQuotaSlots() {
        preferences.menuBarQuotaSlots = []
        persistPreferences()
    }

    func updateMenuBarShowLogos(_ show: Bool) {
        preferences.menuBarShowLogos = show
        persistPreferences()
    }

    func updateMenuBarShowAppIcon(_ show: Bool) {
        preferences.menuBarShowAppIcon = show
        persistPreferences()
    }

    func toggleAccountExpanded(_ id: UUID) {
        if preferences.expandedAccountIDs.contains(id) {
            preferences.expandedAccountIDs.removeAll { $0 == id }
        } else {
            preferences.expandedAccountIDs.append(id)
        }
        persistPreferences()
    }

    func toggleQuotaDisplayMode() {
        updateQuotaDisplayMode(preferences.quotaDisplayMode == .remaining ? .used : .remaining)
    }

    func updateQuotaDisplayMode(_ mode: QuotaDisplayMode) {
        preferences.quotaDisplayMode = mode
        persistPreferences()
    }

    func updateAutoRefreshEnabled(_ enabled: Bool) {
        preferences.autoRefreshEnabled = enabled
        persistPreferences()
        restartPollingLoop()
    }

    func updateLowQuotaNotificationsEnabled(_ enabled: Bool) {
        preferences.lowQuotaNotificationsEnabled = enabled
        persistPreferences()
        if enabled {
            lowQuotaNotifier.requestAuthorizationIfNeeded()
        }
        evaluateLowQuotaNotifications()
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

    func updateProxyMode(_ mode: ProxyMode) {
        preferences.proxyMode = mode
        rebuildCoordinator()
        persistPreferences()
        Task { await refreshNow(manual: true) }
    }

    func updateProxyURL(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = ProxyConfiguration.normalizedURLString(trimmed) ?? ""
        preferences.proxyURL = normalized
        if !normalized.isEmpty {
            preferences.proxyMode = .custom
        }
        rebuildCoordinator()
        persistPreferences()
        Task { await refreshNow(manual: true) }
    }

    func applyProxyAndRetryLogin(proxyURL: String, account: AccountIdentity) {
        let normalized = ProxyConfiguration.normalizedURLString(proxyURL) ?? ""
        preferences.proxyURL = normalized
        preferences.proxyMode = normalized.isEmpty ? .system : .custom
        rebuildCoordinator()
        persistPreferences()
        startBrowserLogin(for: account)
    }

    // MARK: - Remote API Server & Webhook Alerts

    func updateRemoteServerEnabled(_ enabled: Bool) {
        preferences.remoteServerEnabled = enabled
        persistPreferences()
        Task { await syncRemoteServerState() }
    }

    func updateRemoteServerPort(_ port: Int) {
        preferences.remoteServerPort = TidePreferences.sanitizedPort(port)
        selectedPairingBaseURL = nil
        recomputeReachableAddresses()
        pairingQRRevision += 1
        persistPreferences()
        Task { await syncRemoteServerState() }
    }

    func updateRemoteServerBindScope(_ scope: RemoteServerBindScope) {
        guard preferences.remoteServerBindScope != scope else { return }
        preferences.remoteServerBindScope = scope
        selectedPairingBaseURL = nil
        recomputeReachableAddresses()
        pairingQRRevision += 1
        persistPreferences()
        Task { await syncRemoteServerState() }
    }

    func selectPairingBaseURL(_ url: String?) {
        let normalized = url.map { RemotePairingPayload.normalizeBaseURL($0) }
        let cleaned = (normalized?.isEmpty == false) ? normalized : nil
        if selectedPairingBaseURL != cleaned {
            selectedPairingBaseURL = cleaned
            pairingQRRevision += 1
        }
    }

    func refreshReachableAddresses() {
        recomputeReachableAddresses()
        refreshDetectedTailscaleHost()
    }

    func refreshDetectedTailscaleHost() {
        Task.detached(priority: .utility) {
            let detected = Self.detectTailscaleHostSync()
            await MainActor.run { [weak self] in
                guard let self else { return }
                if self.detectedTailscaleHost != detected {
                    self.detectedTailscaleHost = detected
                    self.recomputeReachableAddresses()
                    self.pairingQRRevision += 1
                }
            }
        }
    }

    private func recomputeReachableAddresses() {
        let discovered = NetworkAddressDiscovery.discoverAddresses(
            port: preferences.remoteServerPort,
            bindScope: preferences.remoteServerBindScope,
            tailscaleHost: detectedTailscaleHost,
            tailscaleHTTPSPort: tailscaleExternalHTTPSPort()
        )
        if reachableAddresses != discovered {
            reachableAddresses = discovered
            if let selected = selectedPairingBaseURL,
               !discovered.contains(where: { $0.url == selected }) {
                selectedPairingBaseURL = nil
            }
            pairingQRRevision += 1
        }
    }

    func effectiveRemoteBaseURL(override: String? = nil) -> String? {
        if let override {
            let normalized = RemotePairingPayload.normalizeBaseURL(override)
            if !normalized.isEmpty {
                return normalized
            }
        }
        if let selected = selectedPairingBaseURL,
           reachableAddresses.contains(where: { $0.url == selected }) {
            return selected
        }
        return NetworkAddressDiscovery.recommendedPairingURL(
            from: reachableAddresses,
            bindScope: preferences.remoteServerBindScope
        )
    }

    func copyPairingPayloadString(customBaseURL: String? = nil) -> Bool {
        guard let baseURL = effectiveRemoteBaseURL(override: customBaseURL),
              let token = try? tokenStore.loadOrCreateToken() else {
            return false
        }
        remoteTokenPreview = RemoteAccessTokenStore.maskedPreview(token)
        let payload = RemotePairingPayload(baseURL: baseURL, token: token)
        guard payload.isValid else { return false }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(payload.encodedString(), forType: .string)
        return true
    }

    func generatePairingQRCodeImage(customBaseURL: String? = nil) -> NSImage? {
        guard let baseURL = effectiveRemoteBaseURL(override: customBaseURL),
              let token = try? tokenStore.loadOrCreateToken() else {
            return nil
        }
        if remoteTokenPreview.isEmpty {
            remoteTokenPreview = RemoteAccessTokenStore.maskedPreview(token)
        }
        let payload = RemotePairingPayload(baseURL: baseURL, token: token)
        guard payload.isValid else { return nil }
        let encoded = payload.encodedString()
        guard let data = encoded.data(using: .utf8) else { return nil }

        let filter = CIFilter.qrCodeGenerator()
        filter.message = data
        filter.correctionLevel = "M"
        guard let outputImage = filter.outputImage else { return nil }

        let scale = 8.0
        let transformed = outputImage.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let ciContext = CIContext()
        guard let cgImage = ciContext.createCGImage(transformed, from: transformed.extent) else {
            return nil
        }
        return NSImage(cgImage: cgImage, size: NSSize(width: transformed.extent.width, height: transformed.extent.height))
    }

    nonisolated private static func detectTailscaleHostSync() -> String? {
        let candidates = [
            "/usr/local/bin/tailscale",
            "/opt/homebrew/bin/tailscale",
            "/Applications/Tailscale.app/Contents/MacOS/Tailscale"
        ]
        guard let bin = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            return nil
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: bin)
        process.arguments = ["status", "--self", "--json"]
        let outPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = Pipe()
        do {
            try process.run()
            let data = outPipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0,
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let selfObj = root["Self"] as? [String: Any] else {
                return nil
            }
            if let dns = selfObj["DNSName"] as? String {
                let cleaned = dns.trimmingCharacters(in: CharacterSet(charactersIn: ". \n\r\t"))
                if !cleaned.isEmpty {
                    return cleaned
                }
            }
            if let ips = selfObj["TailscaleIPs"] as? [String], let first = ips.first, !first.isEmpty {
                return first
            }
        } catch {
            return nil
        }
        return nil
    }

    func copyRemoteAccessToken() -> Bool {
        guard let token = try? tokenStore.loadOrCreateToken() else {
            return false
        }
        remoteTokenPreview = RemoteAccessTokenStore.maskedPreview(token)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(token, forType: .string)
        return true
    }

    func rotateRemoteAccessToken() {
        guard let newToken = try? tokenStore.rotateToken() else { return }
        remoteTokenPreview = RemoteAccessTokenStore.maskedPreview(newToken)
        pairingQRRevision += 1
        if let router = apiRouter {
            Task { await router.updateBearerToken(newToken) }
        }
    }

    /// Uses a distinct Tailscale external HTTPS port (`localPort + 1`) so `tailscaled`
    /// and Tide's loopback `NWListener` never collide on the same port number.
    func tailscaleExternalHTTPSPort() -> Int {
        let local = preferences.remoteServerPort
        return local < 65535 ? (local + 1) : (local - 1)
    }

    func tailscaleServeCommand() -> String {
        let localPort = preferences.remoteServerPort
        let httpsPort = tailscaleExternalHTTPSPort()
        return "tailscale serve --bg --https=\(httpsPort) http://127.0.0.1:\(localPort)"
    }

    func updateWebhookAlert(_ config: WebhookAlertConfig) {
        preferences.webhookAlert = config
        webhookTestStatus = nil
        persistPreferences()
    }

    func sendTestWebhookAlert() {
        setupRemoteAnalyticsIfNeeded()
        guard let service = remoteService else {
            webhookTestStatus = "分析存储尚未初始化。"
            return
        }
        let config = preferences.webhookAlert
        webhookTestStatus = "发送中…"
        Task {
            do {
                try await service.sendTestAlert(config: config)
                await MainActor.run { [weak self] in
                    self?.webhookTestStatus = "测试通知已发送。"
                }
            } catch WebhookDeliveryError.invalidURL {
                await MainActor.run { [weak self] in
                    self?.webhookTestStatus = "URL 格式无效，请填写完整 https:// 地址。"
                }
            } catch WebhookDeliveryError.httpStatus(let code) {
                await MainActor.run { [weak self] in
                    self?.webhookTestStatus = "推送失败（HTTP \(code)）。"
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.webhookTestStatus = "推送失败：\(error.localizedDescription)"
                }
            }
        }
    }

    private func setupRemoteAnalyticsIfNeeded() {
        guard !demoMode else { return }
        if historyStore == nil {
            historyStore = try? UsageHistoryStore()
        }
        if remoteService == nil, let historyStore {
            remoteService = TideRemoteService(
                store: historyStore,
                serverVersion: (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "0.2.0",
                fetchCurrentSnapshots: { [weak self] in
                    await MainActor.run { self?.snapshots ?? [] }
                },
                performManualRefresh: { [weak self] in
                    guard let self else { return [] }
                    await self.refreshNow(manual: true)
                    return await MainActor.run { self.snapshots }
                }
            )
        }
        if let existing = tokenStore.loadToken() {
            remoteTokenPreview = RemoteAccessTokenStore.maskedPreview(existing)
        }
    }

    private func syncRemoteServerState() async {
        guard !demoMode else { return }
        setupRemoteAnalyticsIfNeeded()

        guard preferences.remoteServerEnabled else {
            if let server = apiServer {
                await server.stop()
            }
            remoteServerStatus = .stopped
            return
        }

        guard let service = remoteService else {
            remoteServerStatus = .failed("无法初始化本地分析数据库。")
            return
        }

        do {
            let token = try tokenStore.loadOrCreateToken()
            remoteTokenPreview = RemoteAccessTokenStore.maskedPreview(token)

            let router: LocalAPIRouter
            if let existing = apiRouter {
                await existing.updateBearerToken(token)
                router = existing
            } else {
                router = LocalAPIRouter(provider: service, bearerToken: token)
                apiRouter = router
            }

            let server: LocalAPIServer
            if let existing = apiServer {
                server = existing
            } else {
                server = LocalAPIServer(router: router)
                apiServer = server
            }

            let desiredPort = UInt16(clamping: TidePreferences.sanitizedPort(preferences.remoteServerPort))
            let desiredScope = preferences.remoteServerBindScope
            if await server.isRunning,
               await server.boundPort == desiredPort,
               await server.boundScope == desiredScope {
                remoteServerStatus = .running(port: desiredPort, bindScope: desiredScope)
                recomputeReachableAddresses()
                return
            }

            let bound = try await server.start(port: desiredPort, bindScope: desiredScope)
            remoteServerStatus = .running(port: bound, bindScope: desiredScope)
            recomputeReachableAddresses()
        } catch {
            remoteServerStatus = .failed(error.localizedDescription)
        }
    }

    private func rebuildCoordinator() {
        coordinator = QuotaRefreshCoordinator(
            registry: ProviderRegistry.live(
                allowClaudeKeychainRead: preferences.allowClaudeKeychainRead,
                proxyMode: preferences.proxyMode,
                proxyURL: preferences.proxyURL
            ),
            initialSnapshots: snapshots
        )
    }

    private func persistPreferences() {
        guard !demoMode else { return }
        let snapshot = preferences
        Task { try? await store.save(snapshot) }
    }

    private func restartPollingLoop() {
        pollingTask?.cancel()
        pollingTask = nil
        guard !demoMode, preferences.autoRefreshEnabled else { return }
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
