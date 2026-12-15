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

    private var notifiedResetDates: [String: Date?] = [:]

    private enum Keys {
        static let serverURL = "tide.ios.serverURL"
        static let currency = "tide.ios.currency"
        static let quotaDisplayMode = "tide.ios.quotaDisplayMode"
        static let lowThreshold = "tide.ios.lowThreshold"
        static let localNotifications = "tide.ios.localNotifications"
        static let lastSyncedAt = "tide.ios.lastSyncedAt"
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
        if let ts = defaults.object(forKey: Keys.lastSyncedAt) as? Double {
            self.lastSyncedAt = Date(timeIntervalSince1970: ts)
        }

        loadDiskCache()
        // Migrate any existing pairing into the shared App+Widget Keychain group on launch.
        syncSharedPairingToWidget()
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
        guard isConfigured else {
            errorMessage = TideAPIError.missingConfiguration.localizedDescription
            return
        }
        isLoading = true
        defer { isLoading = false }

        let client = TideAPIClient(config: pairingConfig)
        let range = selectedRange

        do {
            async let overviewTask = client.fetchOverview()
            async let analyticsTask = client.fetchAnalytics(range: range, sessionLimit: 10)
            async let heatmapTask = try? client.fetchHeatmap(days: 90)
            let (freshOverview, freshAnalytics) = try await (overviewTask, analyticsTask)
            let freshHeatmap = await heatmapTask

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
        } catch let apiError as TideAPIError {
            isOffline = apiError.isConnectionFailure
            errorMessage = apiError.localizedDescription
        } catch {
            isOffline = true
            errorMessage = error.localizedDescription
        }
    }

    func refreshAnalytics(for range: AnalyticsRange) async {
        selectedRange = range
        guard isConfigured else { return }

        let client = TideAPIClient(config: pairingConfig)
        do {
            let fresh = try await client.fetchAnalytics(range: range, sessionLimit: 10)
            analyticsByRange[range] = fresh
            isOffline = false
            errorMessage = nil
            let freshHeatmap = try? await client.fetchHeatmap(days: 90)
            if let freshHeatmap {
                heatmap = freshHeatmap
            }
            saveDiskCache(overview: overview, analytics: fresh, heatmap: freshHeatmap ?? heatmap, range: range)
        } catch let apiError as TideAPIError {
            isOffline = apiError.isConnectionFailure
            errorMessage = apiError.localizedDescription
        } catch {
            isOffline = true
            errorMessage = error.localizedDescription
        }
    }

    func triggerRemoteMacRefresh() async {
        guard isConfigured else { return }
        isTriggeringRemoteRefresh = true
        defer { isTriggeringRemoteRefresh = false }

        let client = TideAPIClient(config: pairingConfig)
        do {
            let freshOverview = try await client.triggerRefresh()
            overview = freshOverview
            lastSyncedAt = Date()
            UserDefaults.standard.set(lastSyncedAt?.timeIntervalSince1970, forKey: Keys.lastSyncedAt)
            isOffline = false
            errorMessage = nil
            billCache.removeAll()
            saveDiskCache(overview: freshOverview, analytics: analyticsByRange[selectedRange], heatmap: heatmap, range: selectedRange)
            evaluateFallbackLocalNotifications(snapshots: freshOverview.snapshots)
            // Also refresh active analytics & heatmap silently
            if let freshAnalytics = try? await client.fetchAnalytics(range: selectedRange, sessionLimit: 10) {
                analyticsByRange[selectedRange] = freshAnalytics
                let freshHeatmap = try? await client.fetchHeatmap(days: 90)
                if let freshHeatmap {
                    heatmap = freshHeatmap
                }
                saveDiskCache(overview: freshOverview, analytics: freshAnalytics, heatmap: freshHeatmap ?? heatmap, range: selectedRange)
            }
        } catch let apiError as TideAPIError {
            isOffline = apiError.isConnectionFailure
            errorMessage = apiError.localizedDescription
        } catch {
            isOffline = true
            errorMessage = error.localizedDescription
        }
    }

    func testConnection() async {
        guard isConfigured else {
            connectionTestMessage = "请先填写 Mac 地址与配对 Token。"
            return
        }
        connectionTestMessage = "连接测试中…"
        let client = TideAPIClient(config: pairingConfig)
        do {
            let health = try await client.fetchHealth()
            let magpieNote = health.magpieAvailable
                ? "Magpie 已接入（\(health.magpieIngestedRecords) 条）"
                : "未检测到 Magpie"
            connectionTestMessage = "已连上 \(health.hostName)（v\(health.serverVersion)）· \(magpieNote)"
            isOffline = false
            errorMessage = nil
        } catch let apiError as TideAPIError {
            connectionTestMessage = apiError.localizedDescription
        } catch {
            connectionTestMessage = error.localizedDescription
        }
    }

    func fetchBill(dateKey: String?, period: BillPeriodKind) async -> RemoteBillResponse? {
        let cacheKey = "\(period.rawValue)|\(dateKey ?? "today")"
        guard isConfigured else {
            return billCache[cacheKey]
        }
        let client = TideAPIClient(config: pairingConfig)
        do {
            let fresh = try await client.fetchBill(dateKey: dateKey, period: period)
            billCache[cacheKey] = fresh
            isOffline = false
            errorMessage = nil
            return fresh
        } catch let apiError as TideAPIError {
            isOffline = apiError.isConnectionFailure
            errorMessage = apiError.localizedDescription
            return billCache[cacheKey]
        } catch {
            isOffline = true
            errorMessage = error.localizedDescription
            return billCache[cacheKey]
        }
    }

    func clearCache() {
        overview = nil
        analyticsByRange.removeAll()
        heatmap = nil
        billCache.removeAll()
        lastSyncedAt = nil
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

