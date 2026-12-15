import Foundation

/// Coordinates Tide's live quota snapshots, SQLite usage history, Magpie read-only ingestion,
/// analytics queries, and webhook alerting behind `RemoteAPIDataProvider`.
public actor TideRemoteService: RemoteAPIDataProvider {
    private let store: UsageHistoryStore
    private let ingestor: MagpieUsageIngestor
    private let balanceReader: MagpieBalanceReader
    private let queryEngine: AnalyticsQueryEngine
    private let alertEngine: AlertEngine
    private let webhookSender: WebhookAlertSender
    private let fileAccess: FileAccessing
    private let clock: ClockProviding
    private let serverVersion: String
    private let hostName: String
    private let modelsPath: String
    private let fxRatePath: String
    private let fetchCurrentSnapshots: @Sendable () async -> [AccountSnapshot]
    private let performManualRefresh: @Sendable () async -> [AccountSnapshot]

    private var cachedPricing: MagpiePricingCatalog?
    private var lastPricingLoadedAt: Date?
    private var lastIngestAt: Date?
    private var lastIngestResult: IngestResult?
    private var lastQuotaRefreshAt: Date?

    public init(
        store: UsageHistoryStore,
        ingestor: MagpieUsageIngestor = MagpieUsageIngestor(),
        balanceReader: MagpieBalanceReader = MagpieBalanceReader(),
        alertEngine: AlertEngine = AlertEngine(),
        webhookSender: WebhookAlertSender = WebhookAlertSender(),
        fileAccess: FileAccessing = LocalFileAccessor(),
        clock: ClockProviding = SystemClock(),
        serverVersion: String = "0.1.1",
        hostName: String = ProcessInfo.processInfo.hostName,
        modelsPath: String = MagpiePricingCatalog.defaultModelsPath,
        fxRatePath: String = MagpiePricingCatalog.defaultFXRatePath,
        fetchCurrentSnapshots: @escaping @Sendable () async -> [AccountSnapshot],
        performManualRefresh: @escaping @Sendable () async -> [AccountSnapshot]
    ) {
        self.store = store
        self.ingestor = ingestor
        self.balanceReader = balanceReader
        self.queryEngine = AnalyticsQueryEngine(store: store, balanceReader: balanceReader, clock: clock)
        self.alertEngine = alertEngine
        self.webhookSender = webhookSender
        self.fileAccess = fileAccess
        self.clock = clock
        self.serverVersion = serverVersion
        self.hostName = hostName
        self.modelsPath = modelsPath
        self.fxRatePath = fxRatePath
        self.fetchCurrentSnapshots = fetchCurrentSnapshots
        self.performManualRefresh = performManualRefresh
    }

    /// Records fresh Tide quota snapshots into SQLite history, runs throttled Magpie ingestion,
    /// and evaluates + delivers webhook alerts when enabled.
    @discardableResult
    public func recordSnapshotsAndEvaluateAlerts(
        snapshots: [AccountSnapshot],
        webhookConfig: WebhookAlertConfig
    ) async -> [AlertEvent] {
        let now = clock.now()
        try? await store.recordQuotaSnapshots(snapshots, at: now)

        if let latest = snapshots.compactMap({ snap -> Date? in
            if case .loaded(let payload) = snap.state { return payload.fetchedAt }
            return nil
        }).max() {
            lastQuotaRefreshAt = latest
        }

        let pricing = loadPricingIfNeeded(now: now)
        _ = await ingestIfNeeded(pricing: pricing, now: now, force: false)

        guard webhookConfig.isEnabled else {
            return []
        }

        let overview = await queryEngine.buildOverview(
            snapshots: snapshots,
            fxRateCNY: pricing.fxRateCNY,
            hostName: hostName,
            now: now
        )
        let todayAnalytics = await queryEngine.buildAnalytics(
            range: .day1,
            fxRateCNY: pricing.fxRateCNY,
            now: now,
            sessionLimit: 1
        )

        let events = await alertEngine.evaluate(
            config: webhookConfig,
            snapshots: snapshots,
            deltas: overview.windowDeltas,
            todayCostUSD: overview.hero.todayCostUSD,
            recentChannelHealth: todayAnalytics.health.channelHealth,
            now: now
        )

        for event in events {
            try? await webhookSender.send(event, config: webhookConfig)
        }
        return events
    }

    public func sendTestAlert(config: WebhookAlertConfig) async throws {
        let event = AlertEvent(
            kind: .lowQuota,
            title: "Tide 远程通知测试",
            body: "来自 \(hostName) 的测试通知已联通。",
            triggeredAt: clock.now(),
            dedupeKey: "test:\(UUID().uuidString)"
        )
        try await webhookSender.send(event, config: config)
    }

    // MARK: - RemoteAPIDataProvider

    public func healthResponse() async -> RemoteHealthResponse {
        let now = clock.now()
        let pricing = loadPricingIfNeeded(now: now)
        let ingest = await ingestIfNeeded(pricing: pricing, now: now, force: false)
        let snapshots = await fetchCurrentSnapshots()
        let latestQuota = lastQuotaRefreshAt ?? snapshots.compactMap { $0.state.activePayload?.fetchedAt }.max()

        return RemoteHealthResponse(
            status: "ok",
            serverVersion: serverVersion,
            hostName: hostName,
            generatedAt: now,
            lastQuotaRefreshAt: latestQuota,
            magpieAvailable: ingest?.sourceAvailable ?? false,
            magpieIngestedRecords: ingest?.totalIngestedRecords ?? 0,
            fxRateCNY: pricing.fxRateCNY
        )
    }

    public func overviewResponse() async -> RemoteOverviewResponse {
        let now = clock.now()
        let pricing = loadPricingIfNeeded(now: now)
        _ = await ingestIfNeeded(pricing: pricing, now: now, force: false)
        let snapshots = await fetchCurrentSnapshots()
        return await queryEngine.buildOverview(
            snapshots: snapshots,
            fxRateCNY: pricing.fxRateCNY,
            hostName: hostName,
            now: now
        )
    }

    public func analyticsResponse(range: AnalyticsRange, sessionLimit: Int) async -> RemoteAnalyticsResponse {
        let now = clock.now()
        let pricing = loadPricingIfNeeded(now: now)
        _ = await ingestIfNeeded(pricing: pricing, now: now, force: false)
        return await queryEngine.buildAnalytics(
            range: range,
            fxRateCNY: pricing.fxRateCNY,
            now: now,
            sessionLimit: sessionLimit
        )
    }

    public func heatmapResponse(days: Int) async -> RemoteHeatmapResponse {
        let now = clock.now()
        let pricing = loadPricingIfNeeded(now: now)
        _ = await ingestIfNeeded(pricing: pricing, now: now, force: false)
        return await queryEngine.buildHeatmap(
            days: days,
            fxRateCNY: pricing.fxRateCNY,
            now: now
        )
    }

    public func billResponse(dateKey: String?, periodKind: BillPeriodKind) async -> RemoteBillResponse {
        let now = clock.now()
        let pricing = loadPricingIfNeeded(now: now)
        _ = await ingestIfNeeded(pricing: pricing, now: now, force: false)
        return await queryEngine.buildBill(
            dateKey: dateKey,
            periodKind: periodKind,
            fxRateCNY: pricing.fxRateCNY,
            now: now
        )
    }

    public func triggerManualRefresh() async -> RemoteOverviewResponse {
        let snapshots = await performManualRefresh()
        let now = clock.now()
        try? await store.recordQuotaSnapshots(snapshots, at: now)
        if let latest = snapshots.compactMap({ $0.state.activePayload?.fetchedAt }).max() {
            lastQuotaRefreshAt = latest
        }
        let pricing = loadPricingIfNeeded(now: now)
        _ = await ingestIfNeeded(pricing: pricing, now: now, force: true)
        return await queryEngine.buildOverview(
            snapshots: snapshots,
            fxRateCNY: pricing.fxRateCNY,
            hostName: hostName,
            now: now
        )
    }

    // MARK: - Internal Helpers

    private func loadPricingIfNeeded(now: Date) -> MagpiePricingCatalog {
        if let cached = cachedPricing,
           let loadedAt = lastPricingLoadedAt,
           now.timeIntervalSince(loadedAt) < 5 * 60 {
            return cached
        }
        let fresh = MagpiePricingCatalog.load(
            fileAccess: fileAccess,
            modelsPath: modelsPath,
            fxRatePath: fxRatePath
        )
        cachedPricing = fresh
        lastPricingLoadedAt = now
        return fresh
    }

    private func ingestIfNeeded(pricing: MagpiePricingCatalog, now: Date, force: Bool) async -> IngestResult? {
        if !force,
           let last = lastIngestAt,
           now.timeIntervalSince(last) < 10.0,
           let prev = lastIngestResult {
            return prev
        }
        do {
            let result = try await ingestor.ingestIncremental(into: store, pricing: pricing)
            lastIngestAt = now
            lastIngestResult = result
            return result
        } catch {
            return lastIngestResult
        }
    }
}
