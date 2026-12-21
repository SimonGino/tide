import Foundation
import Observation
import TideModels
import UserNotifications
import WidgetKit

@MainActor
@Observable
final class TideIOSStore {
    var serverURL: String {
        didSet {
            UserDefaults.standard.set(serverURL, forKey: Keys.serverURL)
            syncSharedPairingToWidget()
        }
    }
    var bearerToken: String {
        didSet {
            syncSharedPairingToWidget()
        }
    }
    var currency: CurrencyMode {
        didSet { UserDefaults.standard.set(currency.rawValue, forKey: Keys.currency) }
    }
    var quotaDisplayMode: QuotaDisplayMode {
        didSet { UserDefaults.standard.set(quotaDisplayMode.rawValue, forKey: Keys.quotaDisplayMode) }
    }
    var lowThresholdPercent: Double {
        didSet { UserDefaults.standard.set(lowThresholdPercent, forKey: Keys.lowThreshold) }
    }
    var localNotificationsEnabled: Bool {
        didSet {
            UserDefaults.standard.set(localNotificationsEnabled, forKey: Keys.localNotifications)
            if localNotificationsEnabled {
                requestLocalNotificationPermission()
            }
        }
    }
    var strictAccountMasking: Bool {
        didSet { UserDefaults.standard.set(strictAccountMasking, forKey: Keys.strictAccountMasking) }
    }
    static let defaultDailyBudgetUSD: Double = 25.0

    var dailyBudgetUSD: Double {
        didSet { UserDefaults.standard.set(dailyBudgetUSD, forKey: Keys.dailyBudgetUSD) }
    }

    private(set) var isDemoMode = false
    private var modeGeneration = 0
    enum Section { case analytics, ledger, quotaHistory, recap, context, routing }
    private var requests: [Section: UUID] = [:]
    private(set) var sectionErrors: [Section: String] = [:]
    private(set) var routingRetryAfterDate: Date?
    var isLoadingAnalytics: Bool { requests[.analytics] != nil || isLoading }
    var isLoadingLedger: Bool { requests[.ledger] != nil }
    var isLoadingQuotaHistory: Bool { requests[.quotaHistory] != nil }
    var isLoadingRecap: Bool { requests[.recap] != nil }
    var isLoadingContext: Bool { requests[.context] != nil }
    var isLoadingRouting: Bool { requests[.routing] != nil }
    var selectedRange: AnalyticsRange = .day7
    var overview: RemoteOverviewResponse?
    var analyticsByRange: [AnalyticsRange: RemoteAnalyticsResponse] = [:]
    var heatmap: RemoteHeatmapResponse?
    var billCache: [String: RemoteBillResponse] = [:]
    var lastSyncedAt: Date?
    var isLoading = false
    var isTriggeringRemoteRefresh = false
    var isOffline = false
    var errorMessage: String?
    var connectionTestMessage: String?
    var isPresentingBillSheet = false

    // Stage 2 read-only observability state
    var ledgerPeriod: LedgerPeriod = .day7
    var ledgerFilter: LedgerStatusFilter = .all
    var ledger: RemoteLedgerResponse?
    var quotaHistoryByDays: [Int: RemoteQuotaHistoryResponse] = [:]
    var recapByYear: [Int: RemoteRecapResponse] = [:]
    var contextOverview: RemoteContextOverviewResponse?
    var routing: RemoteRoutingResponse?
    var selectedRoutingDate: String? = nil
    var isRoutingPulseActive: Bool = false

    private var notifiedResetDates: [String: Date?] = [:]

    private enum Keys {
        static let serverURL = "tide.ios.serverURL"
        static let currency = "tide.ios.currency"
        static let quotaDisplayMode = "tide.ios.quotaDisplayMode"
        static let lowThreshold = "tide.ios.lowThreshold"
        static let localNotifications = "tide.ios.localNotifications"
        static let lastSyncedAt = "tide.ios.lastSyncedAt"
        static let strictAccountMasking = "tide.ios.strictAccountMasking"
        static let dailyBudgetUSD = "tide.ios.dailyBudgetUSD"
    }

    init() {
        let defaults = UserDefaults.standard
        if let shared = SharedKeychainStore.loadPairing() {
            self.serverURL = shared.baseURL
            self.bearerToken = shared.token
        } else {
            self.serverURL = defaults.string(forKey: Keys.serverURL) ?? ""
            self.bearerToken = SharedKeychainStore.loadLegacyToken() ?? ""
        }
        self.currency = CurrencyMode(rawValue: defaults.string(forKey: Keys.currency) ?? "") ?? .usd
        self.quotaDisplayMode = QuotaDisplayMode(rawValue: defaults.string(forKey: Keys.quotaDisplayMode) ?? "") ?? .remaining
        let savedThreshold = defaults.double(forKey: Keys.lowThreshold)
        self.lowThresholdPercent = savedThreshold > 0 ? savedThreshold : 15.0
        self.localNotificationsEnabled = defaults.bool(forKey: Keys.localNotifications)
        self.strictAccountMasking = defaults.bool(forKey: Keys.strictAccountMasking)
        let savedBudget = defaults.double(forKey: Keys.dailyBudgetUSD)
        self.dailyBudgetUSD = savedBudget > 0 ? savedBudget : Self.defaultDailyBudgetUSD
        if let ts = defaults.object(forKey: Keys.lastSyncedAt) as? Double {
            self.lastSyncedAt = Date(timeIntervalSince1970: ts)
        }

        let launchDemo = ProcessInfo.processInfo.arguments.contains("--demo")
            || ProcessInfo.processInfo.environment["TIDE_DEMO"] == "1"
        self.isDemoMode = launchDemo

        if !launchDemo { loadDiskCache() }
        // Migrate any existing pairing into the shared App+Widget Keychain group on launch.
        syncSharedPairingToWidget()
        if launchDemo {
            loadDemoFixtures()
        }
    }

    // MARK: - Demo Mode (Read-Only Prototype Data)

    func enableDemoMode() {
        resetInMemoryState()
        isDemoMode = true
        loadDemoFixtures()
    }

    func exitDemoMode() {
        resetInMemoryState()
        isDemoMode = false
        if isConfigured {
            let gen = modeGeneration
            Task {
                guard gen == modeGeneration else { return }
                await refreshAll()
            }
        }
    }

    private func resetInMemoryState() {
        modeGeneration += 1
        requests.removeAll()
        sectionErrors.removeAll()
        routingRetryAfterDate = nil
        isLoading = false
        isTriggeringRemoteRefresh = false
        isRoutingPulseActive = false
        isPresentingBillSheet = false
        lastSyncedAt = nil
        connectionTestMessage = nil
        overview = nil
        analyticsByRange.removeAll()
        heatmap = nil
        billCache.removeAll()
        ledger = nil
        contextOverview = nil
        routing = nil
        quotaHistoryByDays.removeAll()
        recapByYear.removeAll()
        selectedRoutingDate = nil
        isOffline = false
        errorMessage = nil
    }

    private func loadDemoFixtures() {
        let now = Date()
        overview = TideIOSDemoFixtures.overview(now: now)
        analyticsByRange = TideIOSDemoFixtures.analyticsByRange(now: now)
        heatmap = TideIOSDemoFixtures.heatmap(now: now)
        ledger = TideIOSDemoFixtures.ledger(period: ledgerPeriod, filter: ledgerFilter, now: now)
        quotaHistoryByDays[7] = TideIOSDemoFixtures.quotaHistory(days: 7, now: now)
        quotaHistoryByDays[30] = TideIOSDemoFixtures.quotaHistory(days: 30, now: now)
        contextOverview = TideIOSDemoFixtures.contextOverview(now: now)
        routing = TideIOSDemoFixtures.routing(date: selectedRoutingDate, now: now)
        let recap = TideIOSDemoFixtures.recap(year: 2026, now: now)
        recapByYear[recap.year] = recap
        billCache.removeAll()
        lastSyncedAt = now
        isOffline = false
        errorMessage = nil
    }

    private func syncSharedPairingToWidget() {
        let config = pairingConfig
        if config.isValid {
            SharedKeychainStore.savePairing(config)
        }
        WidgetCenter.shared.reloadAllTimelines()
    }

    var pairingConfig: TidePairingConfig {
        TidePairingConfig(baseURL: serverURL, token: bearerToken)
    }

    var isConfigured: Bool {
        pairingConfig.isValid
    }

    var currentAnalytics: RemoteAnalyticsResponse? {
        analyticsByRange[selectedRange]
    }

    var effectiveFXRateCNY: Double? {
        overview?.fxRateCNY ?? currentAnalytics?.fxRateCNY
    }

    func applyPairingString(_ raw: String) -> Bool {
        guard let decoded = TidePairingConfig.decode(from: raw) else {
            return false
        }
        serverURL = decoded.baseURL
        bearerToken = decoded.token
        errorMessage = nil
        return true
    }

    func exportWidgetPairingString() -> String? {
        guard pairingConfig.isValid else { return nil }
        return pairingConfig.encodedString()
    }

    func refreshAll() async {
        let gen = modeGeneration
        if isDemoMode {
            loadDemoFixtures()
            return
        }
        guard isConfigured else {
            errorMessage = TideAPIError.missingConfiguration.localizedDescription
            return
        }
        isLoading = true
        defer { if gen == modeGeneration { isLoading = false } }

        let client = TideAPIClient(config: pairingConfig)
        let range = selectedRange

        do {
            async let overviewTask = client.fetchOverview()
            async let analyticsTask = client.fetchAnalytics(range: range, sessionLimit: 10)
            async let heatmapTask = try? client.fetchHeatmap(days: 371)
            let (freshOverview, freshAnalytics) = try await (overviewTask, analyticsTask)
            let freshHeatmap = await heatmapTask
            guard gen == modeGeneration, !Task.isCancelled else { return }
            sectionErrors[.analytics] = nil

            overview = freshOverview
            analyticsByRange[range] = freshAnalytics
            if let freshHeatmap {
                heatmap = freshHeatmap
            }
            billCache.removeAll()
            lastSyncedAt = Date()
            UserDefaults.standard.set(lastSyncedAt?.timeIntervalSince1970, forKey: Keys.lastSyncedAt)
            isOffline = false
            errorMessage = nil

            saveDiskCache(overview: freshOverview, analytics: freshAnalytics, heatmap: freshHeatmap ?? heatmap, range: range)
            evaluateFallbackLocalNotifications(snapshots: freshOverview.snapshots)
            WidgetCenter.shared.reloadAllTimelines()
        } catch is CancellationError {
            return
        } catch {
            guard gen == modeGeneration, !Task.isCancelled else { return }
            sectionErrors[.analytics] = error.localizedDescription
            reportFailure(error)
        }
    }

    private func reportFailure(_ error: Error) {
        isOffline = (error as? TideAPIError)?.isConnectionFailure ?? true
        errorMessage = error.localizedDescription
    }

    func refreshAnalytics(for range: AnalyticsRange) async {
        let gen = modeGeneration
        selectedRange = range
        if isDemoMode {
            let now = Date()
            analyticsByRange[range] = TideIOSDemoFixtures.analytics(range: range, now: now)
            heatmap = TideIOSDemoFixtures.heatmap(now: now)
            return
        }
        await fetchSection(.analytics, generation: gen) { client in
            async let analytics = client.fetchAnalytics(range: range, sessionLimit: 10)
            async let heatmap = try? client.fetchHeatmap(days: 371)
            return try await (analytics, heatmap)
        } apply: { fresh, freshHeatmap in
            analyticsByRange[range] = fresh
            if let freshHeatmap { heatmap = freshHeatmap }
            saveDiskCache(overview: overview, analytics: fresh, heatmap: heatmap, range: range)
        }
    }

    func triggerRemoteMacRefresh() async {
        let gen = modeGeneration
        guard isDemoMode || isConfigured else { return }
        isTriggeringRemoteRefresh = true
        defer { if gen == modeGeneration { isTriggeringRemoteRefresh = false } }
        do {
            if isDemoMode {
                try await Task.sleep(for: .milliseconds(450))
                guard gen == modeGeneration, !Task.isCancelled else { return }
                loadDemoFixtures()
                return
            }
            let client = TideAPIClient(config: pairingConfig)
            let freshOverview = try await client.triggerRefresh()
            guard gen == modeGeneration, !Task.isCancelled else { return }
            overview = freshOverview
            lastSyncedAt = Date()
            UserDefaults.standard.set(lastSyncedAt?.timeIntervalSince1970, forKey: Keys.lastSyncedAt)
            isOffline = false
            errorMessage = nil
            billCache.removeAll()
            saveDiskCache(overview: freshOverview, analytics: analyticsByRange[selectedRange], heatmap: heatmap, range: selectedRange)
            evaluateFallbackLocalNotifications(snapshots: freshOverview.snapshots)
            await refreshAnalytics(for: selectedRange)
        } catch is CancellationError {
            return
        } catch {
            guard gen == modeGeneration, !Task.isCancelled else { return }
            reportFailure(error)
        }
    }

    func testConnection() async {
        let gen = modeGeneration
        guard !isDemoMode else { return }
        guard isConfigured else {
            connectionTestMessage = "请先填写 Mac 地址与配对 Token。"
            return
        }
        connectionTestMessage = "连接测试中…"
        let client = TideAPIClient(config: pairingConfig)
        do {
            let health = try await client.fetchHealth()
            guard gen == modeGeneration, !Task.isCancelled else { return }
            let magpieNote = health.magpieAvailable
                ? "Magpie 已接入（\(health.magpieIngestedRecords) 条）"
                : "未检测到 Magpie"
            connectionTestMessage = "已连上 \(health.hostName)（v\(health.serverVersion)）· \(magpieNote)"
            isOffline = false
            errorMessage = nil
        } catch is CancellationError {
            return
        } catch {
            guard gen == modeGeneration, !Task.isCancelled else { return }
            connectionTestMessage = error.localizedDescription
        }
    }

    func fetchBill(dateKey: String?, period: BillPeriodKind) async -> RemoteBillResponse? {
        let gen = modeGeneration
        if isDemoMode { return TideIOSDemoFixtures.demoBill(dateKey: dateKey, period: period) }
        let cacheKey = "\(period.rawValue)|\(dateKey ?? "today")"
        guard isConfigured else {
            return billCache[cacheKey]
        }
        let client = TideAPIClient(config: pairingConfig)
        do {
            let fresh = try await client.fetchBill(dateKey: dateKey, period: period)
            guard gen == modeGeneration, !Task.isCancelled else { return nil }
            billCache[cacheKey] = fresh
            isOffline = false
            errorMessage = nil
            return fresh
        } catch is CancellationError {
            return nil
        } catch {
            guard gen == modeGeneration, !Task.isCancelled else { return nil }
            reportFailure(error)
            return billCache[cacheKey]
        }
    }

    // A newer request (e.g. a filter change) owns the loading flag and is the only one
    // allowed to publish a response or an error. Mode changes invalidate every section.
    private func fetchSection<Value: Sendable>(
        _ section: Section, generation gen: Int,
        fetch: (TideAPIClient) async throws -> Value, apply: (Value) -> Void
    ) async {
        guard gen == modeGeneration, !Task.isCancelled, isConfigured, !isDemoMode else { return }
        let request = UUID()
        requests[section] = request
        defer {
            if gen == modeGeneration, requests[section] == request { requests[section] = nil }
        }
        do {
            let fresh = try await fetch(TideAPIClient(config: pairingConfig))
            guard gen == modeGeneration, requests[section] == request, !Task.isCancelled else { return }
            apply(fresh)
            sectionErrors[section] = nil
            isOffline = false
            errorMessage = nil
        } catch is CancellationError {
            return
        } catch {
            guard gen == modeGeneration, requests[section] == request, !Task.isCancelled else { return }
            if section == .routing, case TideAPIError.rateLimited(let seconds) = error {
                routingRetryAfterDate = Date().addingTimeInterval(Double(max(1, seconds ?? 2)))
            }
            sectionErrors[section] = error.localizedDescription
            reportFailure(error)
        }
    }

    // MARK: - Stage 2 Read-Only Observability

    func refreshLedger() async {
        let gen = modeGeneration
        if isDemoMode {
            ledger = TideIOSDemoFixtures.ledger(period: ledgerPeriod, filter: ledgerFilter, now: Date())
            return
        }
        await fetchSection(.ledger, generation: gen) { client in
            try await client.fetchLedger(period: ledgerPeriod, statusFilter: ledgerFilter, limit: 120)
        } apply: { ledger = $0 }
    }

    func refreshQuotaHistory(days: Int) async {
        let gen = modeGeneration
        if isDemoMode {
            quotaHistoryByDays[days] = TideIOSDemoFixtures.quotaHistory(days: days, now: Date())
            return
        }
        await fetchSection(.quotaHistory, generation: gen) { client in
            try await client.fetchQuotaHistory(days: days)
        } apply: { quotaHistoryByDays[days] = $0 }
    }

    func refreshRecap(year: Int? = nil) async {
        let gen = modeGeneration
        if isDemoMode {
            let fresh = TideIOSDemoFixtures.recap(year: year ?? 2026, now: Date())
            recapByYear[fresh.year] = fresh
            return
        }
        await fetchSection(.recap, generation: gen) { client in
            try await client.fetchRecap(year: year)
        } apply: { recapByYear[$0.year] = $0 }
    }

    func refreshContextOverview(date: String? = nil) async {
        let gen = modeGeneration
        if isDemoMode {
            contextOverview = TideIOSDemoFixtures.contextOverview(date: date, now: Date())
            return
        }
        await fetchSection(.context, generation: gen) { client in
            try await client.fetchContextOverview(date: date)
        } apply: { contextOverview = $0 }
    }

    func refreshRouting(date: String? = nil, incremental: Bool = false, wait: Bool = false) async {
        let gen = modeGeneration
        if isDemoMode {
            if incremental, routing?.selectedDate == TideIOSDemoFixtures.dateKey(for: Date()) { return }
            routing = TideIOSDemoFixtures.routing(date: date, now: Date())
            return
        }
        if let deadline = routingRetryAfterDate, deadline > Date() { return }
        let previous = routing
        let sameSelection = date.map { $0 == previous?.selectedDate } ?? (previous?.isToday == true)
        let isTrace = previous?.liveSource == "trace"
        let afterSeq: Int64? = (incremental && sameSelection && isTrace) ? previous?.traceSeq : nil
        let afterID: Int64? = (incremental && sameSelection && !isTrace) ? previous?.latestID : nil
        // Only issue a blocking long-poll once we already have a trace sequence cursor.
        let useWait = wait && date == nil && afterSeq != nil
        await fetchSection(.routing, generation: gen) { client in
            try await client.fetchRouting(date: date, limit: 80, afterID: afterID, afterSeq: afterSeq, wait: useWait)
        } apply: { fresh in
            routingRetryAfterDate = nil
            if incremental, let previous, sameSelection, afterSeq != nil || afterID != nil {
                routing = fresh.mergingIncrement(from: previous, limit: 160)
            } else {
                routing = fresh
            }
        }
    }

    /// Demo-only helper: spawns an in-flight route, optionally fails over at 1.1s (429 → speedbear),
    /// and completes to 200 OK at 3.2s so the live topology is felt end-to-end.
    func simulateDemoRoute(failover: Bool) async {
        guard isDemoMode else { return }
        let gen = modeGeneration
        let startedAt = Date()
        let todayKey = TideIOSDemoFixtures.dateKey(for: startedAt)
        if selectedRoutingDate != nil { selectedRoutingDate = nil }
        var base = routing ?? TideIOSDemoFixtures.routing(date: nil, now: startedAt)
        if base.selectedDate != todayKey || !base.isToday {
            base = TideIOSDemoFixtures.routing(date: nil, now: startedAt)
        }
        let nextID = max(base.latestID, base.routes.map(\.id).max() ?? 0) + 1

        let pending = TideIOSDemoFixtures.synthesizedRoute(
            id: nextID, failover: failover, now: startedAt, phase: .pending
        )
        routing = Self.demoUpserting(base: base, route: pending, now: startedAt)
        isRoutingPulseActive = true

        if failover {
            try? await Task.sleep(for: .milliseconds(1100))
            guard gen == modeGeneration, !Task.isCancelled else { return }
            let moved = TideIOSDemoFixtures.synthesizedRoute(
                id: nextID, failover: true, now: startedAt, phase: .failover
            )
            if let current = routing {
                routing = Self.demoUpserting(base: current, route: moved, now: Date())
            }
            let remaining = 3.2 - Date().timeIntervalSince(startedAt)
            if remaining > 0 {
                try? await Task.sleep(for: .milliseconds(Int(remaining * 1000)))
            }
        } else {
            let remaining = 3.2 - Date().timeIntervalSince(startedAt)
            if remaining > 0 {
                try? await Task.sleep(for: .milliseconds(Int(remaining * 1000)))
            }
        }
        guard gen == modeGeneration, !Task.isCancelled else { return }
        let done = TideIOSDemoFixtures.synthesizedRoute(
            id: nextID, failover: failover, now: startedAt, phase: .done
        )
        if let current = routing {
            routing = Self.demoUpserting(base: current, route: done, now: Date())
        }
        isRoutingPulseActive = false
    }

    private static func demoUpserting(base: RemoteRoutingResponse, route: RoutingRecord, now: Date) -> RemoteRoutingResponse {
        var merged = base.routes.filter { $0.id != route.id }
        merged.append(route)
        merged.sort(by: RoutingRecord.liveOrder)
        let stats = RoutingStageStats(
            totalCount: merged.count,
            reroutedCount: merged.filter(\.isRerouted).count,
            errorCount: merged.filter(\.isError).count
        )
        return RemoteRoutingResponse(
            generatedAt: now,
            selectedDate: base.selectedDate,
            isToday: base.isToday,
            availableDates: base.availableDates,
            latestID: max(base.latestID, route.id),
            stats: stats,
            routes: Array(merged.prefix(160)),
            fxRateCNY: base.fxRateCNY,
            liveSource: base.liveSource,
            traceSeq: base.traceSeq,
            gatewayAddress: base.gatewayAddress
        )
    }

    func clearCache() {
        resetInMemoryState()
        UserDefaults.standard.removeObject(forKey: Keys.lastSyncedAt)
        if let dir = cacheDirectoryURL() {
            try? FileManager.default.removeItem(at: dir)
        }
    }

    // MARK: - Local Notifications Fallback

    private func requestLocalNotificationPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func evaluateFallbackLocalNotifications(snapshots: [AccountSnapshot]) {
        guard localNotificationsEnabled else {
            notifiedResetDates.removeAll()
            return
        }
        let recoveryThreshold = lowThresholdPercent + 5.0
        for snap in snapshots {
            let alias = snap.alias.isEmpty ? "默认" : snap.alias
            for window in snap.windows {
                let key = "\(snap.accountID.uuidString):\(window.id)"
                if window.remainingPercent <= lowThresholdPercent {
                    if let prevReset = notifiedResetDates[key], prevReset == window.resetsAt {
                        continue
                    }
                    notifiedResetDates[key] = window.resetsAt
                    let content = UNMutableNotificationContent()
                    content.title = "\(snap.provider.displayName)（\(alias)）额度紧张"
                    let pct = QuotaFormatter.percentString(
                        quotaDisplayMode.displayedPercent(fromRemaining: window.remainingPercent)
                    )
                    let metric = quotaDisplayMode == .used
                        ? "\(window.label) 已用 \(pct)"
                        : "\(window.label) 仅剩 \(pct)"
                    if let countdown = QuotaFormatter.resetCountdown(from: Date(), to: window.resetsAt) {
                        content.body = "\(metric)，预计 \(countdown) 后重置。"
                    } else {
                        content.body = metric
                    }
                    content.sound = .default
                    let req = UNNotificationRequest(identifier: "tide.ios.low.\(key)", content: content, trigger: nil)
                    UNUserNotificationCenter.current().add(req)
                } else if window.remainingPercent >= recoveryThreshold {
                    notifiedResetDates.removeValue(forKey: key)
                }
            }
        }
    }

    // MARK: - Disk Cache (Offline Tolerance)

    private func cacheDirectoryURL() -> URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("tide-ios-cache", isDirectory: true)
    }

    private func loadDiskCache() {
        guard let dir = cacheDirectoryURL() else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let overviewURL = dir.appendingPathComponent("overview.json")
        if let data = try? Data(contentsOf: overviewURL),
           let cached = try? decoder.decode(RemoteOverviewResponse.self, from: data) {
            self.overview = cached
        }

        for range in AnalyticsRange.allCases {
            let url = dir.appendingPathComponent("analytics-\(range.rawValue).json")
            if let data = try? Data(contentsOf: url),
               let cached = try? decoder.decode(RemoteAnalyticsResponse.self, from: data) {
                self.analyticsByRange[range] = cached
            }
        }

        let heatmapURL = dir.appendingPathComponent("heatmap.json")
        if let data = try? Data(contentsOf: heatmapURL),
           let cached = try? decoder.decode(RemoteHeatmapResponse.self, from: data) {
            self.heatmap = cached
        }
    }

    private func saveDiskCache(
        overview: RemoteOverviewResponse?,
        analytics: RemoteAnalyticsResponse?,
        heatmap: RemoteHeatmapResponse?,
        range: AnalyticsRange
    ) {
        guard let dir = cacheDirectoryURL() else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601

        if let overview, let data = try? encoder.encode(overview) {
            try? data.write(to: dir.appendingPathComponent("overview.json"), options: .atomic)
        }
        if let analytics, let data = try? encoder.encode(analytics) {
            try? data.write(to: dir.appendingPathComponent("analytics-\(range.rawValue).json"), options: .atomic)
        }
        if let heatmap, let data = try? encoder.encode(heatmap) {
            try? data.write(to: dir.appendingPathComponent("heatmap.json"), options: .atomic)
        }
    }
}

