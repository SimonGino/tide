import Foundation

/// Coordinates Tide's live quota snapshots, SQLite usage history, Magpie read-only ingestion,
/// analytics queries, and webhook alerting behind `RemoteAPIDataProvider`.
public actor TideRemoteService: RemoteAPIDataProvider {
    private let store: UsageHistoryStore
    private let ingestor: MagpieUsageIngestor
    private let antigravityIngestor: AntigravityTranscriptIngestor
    private let balanceReader: MagpieBalanceReader
    private let liveTraceClient: MagpieLiveTraceClient
    private let routingReader: MagpieRoutingReader
    private var cachedRoutingDay: MagpieRoutingReader.Day?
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
    private var lastMagpieResult: IngestResult?
    private var inFlightIngestTask: Task<IngestResult?, Never>?
    private var lastQuotaRefreshAt: Date?

    public init(
        store: UsageHistoryStore,
        ingestor: MagpieUsageIngestor = MagpieUsageIngestor(),
        antigravityIngestor: AntigravityTranscriptIngestor = AntigravityTranscriptIngestor(),
        balanceReader: MagpieBalanceReader = MagpieBalanceReader(),
        alertEngine: AlertEngine = AlertEngine(),
        webhookSender: WebhookAlertSender = WebhookAlertSender(),
        fileAccess: FileAccessing = LocalFileAccessor(),
        clock: ClockProviding = SystemClock(),
        liveTraceClient: MagpieLiveTraceClient? = nil,
        serverVersion: String = "0.3.0",
        hostName: String = ProcessInfo.processInfo.hostName,
        modelsPath: String = MagpiePricingCatalog.defaultModelsPath,
        fxRatePath: String = MagpiePricingCatalog.defaultFXRatePath,
        fetchCurrentSnapshots: @escaping @Sendable () async -> [AccountSnapshot],
        performManualRefresh: @escaping @Sendable () async -> [AccountSnapshot]
    ) {
        self.store = store
        self.ingestor = ingestor
        self.antigravityIngestor = antigravityIngestor
        self.balanceReader = balanceReader
        self.queryEngine = AnalyticsQueryEngine(store: store, balanceReader: balanceReader, clock: clock)
        self.alertEngine = alertEngine
        self.webhookSender = webhookSender
        self.fileAccess = fileAccess
        self.clock = clock
        self.liveTraceClient = liveTraceClient ?? MagpieLiveTraceClient(clock: clock)
        self.routingReader = MagpieRoutingReader(fileAccess: fileAccess)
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
        let magpie = await ingestIfNeeded(pricing: pricing, now: now, force: false)
        let snapshots = await fetchCurrentSnapshots()
        let latestQuota = lastQuotaRefreshAt ?? snapshots.compactMap { $0.state.activePayload?.fetchedAt }.max()

        return RemoteHealthResponse(
            status: "ok",
            serverVersion: serverVersion,
            hostName: hostName,
            generatedAt: now,
            lastQuotaRefreshAt: latestQuota,
            magpieAvailable: magpie?.sourceAvailable ?? false,
            magpieIngestedRecords: magpie?.totalIngestedRecords ?? 0,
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

    public func ledgerResponse(
        period: LedgerPeriod = .today, agent: String? = nil, model: String? = nil, provider: String? = nil,
        statusFilter: LedgerStatusFilter = .all, query: String? = nil, limit: Int = 100
    ) async -> RemoteLedgerResponse {
        let now = clock.now()
        return MagpieLedgerReader(fileAccess: fileAccess, antigravityRoots: antigravityIngestor.roots).buildLedger(
            period: period, agent: agent, model: model, provider: provider, statusFilter: statusFilter,
            query: query, limit: limit, pricing: loadPricingIfNeeded(now: now), now: now
        )
    }

    public func quotaHistoryResponse(days: Int = 7) async -> RemoteQuotaHistoryResponse {
        await MagpieQuotaHistoryReader(fileAccess: fileAccess).buildQuotaHistory(days: days, store: store, now: clock.now())
    }

    public func recapResponse(year: Int? = nil) async -> RemoteRecapResponse {
        let now = clock.now()
        let pricing = loadPricingIfNeeded(now: now)
        _ = await ingestIfNeeded(pricing: pricing, now: now, force: false)
        return await queryEngine.buildRecap(year: year, fxRateCNY: pricing.fxRateCNY, now: now)
    }

    public func contextOverviewResponse(date: String? = nil) async -> RemoteContextOverviewResponse {
        routingReader.buildContextOverview(date: date, now: clock.now())
    }

    public func iconResponse(name: String) async -> (data: Data, contentType: String)? {
        MagpieIconReader(fileAccess: fileAccess).readIcon(name: name)
    }

    public func routingResponse(
        date: String? = nil, limit: Int = 80, afterID: Int64? = nil, afterSeq: Int64? = nil, wait: Bool = false
    ) async -> RemoteRoutingResponse {
        let pricing = loadPricingIfNeeded(now: clock.now())
        if let date {
            return routingReader.buildRouting(date: date, limit: limit, afterID: afterID, pricing: pricing, now: clock.now())
        }
        let trace = await liveTraceClient.fetchTrace(afterSeq: afterSeq, wait: wait, pricing: pricing)
        // A long poll may span midnight. Do not combine yesterday's archive with a new live day.
        let now = clock.now()
        let today = MagpieLog.dayKey(now, calendar: .current)
        let dates = routingReader.availableDates()
        let selected = trace == nil ? (dates.first ?? today) : today
        let day = routingReader.readDay(selected, limit: 250, pricing: pricing, cached: cachedRoutingDay)
        cachedRoutingDay = day
        return day.response(now: now, today: today, dates: dates, limit: limit, afterID: afterID, pricing: pricing, trace: trace)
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
        cachedRoutingDay = nil
        cachedPricing = fresh
        lastPricingLoadedAt = now
        return fresh
    }

    /// Refresh both sources. Only Magpie contributes to the remote health fields.
    private func ingestIfNeeded(pricing: MagpiePricingCatalog, now: Date, force: Bool) async -> IngestResult? {
        if let inFlightIngestTask { return await inFlightIngestTask.value }
        if !force,
           let last = lastIngestAt,
           now.timeIntervalSince(last) < 10.0 {
            return lastMagpieResult
        }
        // Publish before suspending: all reentrant callers must share the same cursor read + commit.
        let task = Task<IngestResult?, Never> {
            defer { inFlightIngestTask = nil }
            let magpie = try? await ingestor.ingestIncremental(into: store, pricing: pricing)
            _ = try? await antigravityIngestor.ingestIncremental(into: store, pricing: pricing)
            lastIngestAt = now
            lastMagpieResult = magpie
            return magpie
        }
        inFlightIngestTask = task
        return await task.value
    }
}
