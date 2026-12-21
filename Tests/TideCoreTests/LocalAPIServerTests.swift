import Foundation
import Testing
@testable import TideCore

private final class MutableServerClock: ClockProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date

    init(_ date: Date) {
        self.current = date
    }

    func now() -> Date {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    func advance(by seconds: TimeInterval) {
        lock.lock()
        defer { lock.unlock() }
        current = current.addingTimeInterval(seconds)
    }
}

actor StubRemoteDataProvider: RemoteAPIDataProvider {
    var ledgerLimit: Int?
    var ledgerPeriod: LedgerPeriod?
    var ledgerFilter: LedgerStatusFilter?
    var ledgerQuery: String?
    var quotaDays: Int?
    var recapYear: Int?
    var contextDate: String?
    var routingLimit: Int?
    var routingAfterID: Int64?
    var routingAfterSeq: Int64?
    var routingWait = false
    var routingDate: String?
    var refreshCallCount = 0
    let now: Date

    init(now: Date) {
        self.now = now
    }

    func healthResponse() async -> RemoteHealthResponse {
        RemoteHealthResponse(
            status: "ok",
            serverVersion: "0.1.1-test",
            hostName: "test-mac.local",
            generatedAt: now,
            lastQuotaRefreshAt: now,
            magpieAvailable: true,
            magpieIngestedRecords: 42,
            fxRateCNY: 6.7
        )
    }

    func overviewResponse() async -> RemoteOverviewResponse {
        RemoteOverviewResponse(
            generatedAt: now,
            hostName: "test-mac.local",
            hero: OverviewHeroSummary(
                tightestAccountAlias: "主力",
                tightestProvider: .claude,
                tightestWindowLabel: "5h",
                tightestRemainingPercent: 42.0,
                tightestResetsAt: now.addingTimeInterval(3600),
                todayCostUSD: 12.5,
                todayCalls: 120,
                todayEffectiveTokens: 500_000,
                sevenDayAvgCostUSD: 10.0,
                todayVsSevenDayRatio: 1.25,
                fxRateCNY: 6.7
            ),
            snapshots: [],
            windowDeltas: [],
            balances: [],
            hourlyToday: [],
            dailyLast7Days: [],
            fxRateCNY: 6.7
        )
    }

    func analyticsResponse(range: AnalyticsRange, sessionLimit: Int) async -> RemoteAnalyticsResponse {
        RemoteAnalyticsResponse(
            generatedAt: now,
            range: range,
            totals: UsageTotals(calls: sessionLimit, costUSD: 9.99, pricedCalls: sessionLimit),
            series: [],
            byAgent: [],
            byModel: [],
            byProvider: [],
            topSessions: [],
            health: HealthMetrics(),
            subscriptionValues: [],
            fxRateCNY: 6.7
        )
    }

    func heatmapResponse(days: Int) async -> RemoteHeatmapResponse {
        RemoteHeatmapResponse(
            generatedAt: now,
            days: [],
            activeDays: days,
            currentStreakDays: 3,
            longestStreakDays: 5,
            totalCostUSD: 42.0,
            totalCacheSavingsUSD: 120.0,
            totalTokens: 1_000_000,
            maxDayCostUSD: 20.0,
            fxRateCNY: 6.7
        )
    }

    func billResponse(dateKey: String?, periodKind: BillPeriodKind) async -> RemoteBillResponse {
        RemoteBillResponse(
            generatedAt: now,
            periodKind: periodKind,
            dateKey: dateKey ?? "2026-12-14",
            title: "2026年12月14日",
            subtitle: "周一 · AI 算力日账单",
            receiptNumber: "TD-20261214",
            totals: UsageTotals(calls: 10, costUSD: 12.5, cacheSavingsUSD: 80.0, pricedCalls: 10),
            personaTitle: "缓存魔术师",
            personaEmoji: "⚡️",
            personaTagline: "超高缓存命中",
            fxRateCNY: 6.7
        )
    }

    func ledgerResponse(period: LedgerPeriod, agent: String?, model: String?, provider: String?,
                        statusFilter: LedgerStatusFilter, query: String?, limit: Int) async -> RemoteLedgerResponse {
        ledgerPeriod = period; ledgerFilter = statusFilter; ledgerQuery = query; ledgerLimit = limit
        return RemoteLedgerResponse(generatedAt: now, period: period, kpis: LedgerKPIs(totalCalls: 0, errorCalls: 0, errorRate: 0,
            avgTTFTMs: nil, avgTokensPerSecond: nil, totalTokens: 0, totalCostUSD: 0, cacheHitRate: nil, cacheSavingsUSD: 0,
            servedMismatchCount: 0, fastCalls: 0), filters: LedgerFilterOptions(agents: [], models: [], providers: []),
            rows: [], totalMatched: 0, fxRateCNY: nil)
    }
    func quotaHistoryResponse(days: Int) async -> RemoteQuotaHistoryResponse {
        quotaDays = days
        return RemoteQuotaHistoryResponse(generatedAt: now, days: days, series: [])
    }
    func recapResponse(year: Int?) async -> RemoteRecapResponse {
        recapYear = year
        return RemoteRecapResponse(generatedAt: now, year: year ?? 2026, availableYears: [], fromDate: nil, toDate: nil,
            totalCalls: 0, totalTokens: 0, inputTokens: 0, outputTokens: 0, cacheReadTokens: 0, cacheWriteTokens: 0,
            reasoningTokens: 0, costUSD: 0, cacheSavingsUSD: 0, activeDays: 0, busiestDay: nil, topModels: [],
            topAgents: [], topProviders: [], fxRateCNY: nil)
    }
    func contextOverviewResponse(date: String?) async -> RemoteContextOverviewResponse {
        contextDate = date
        return RemoteContextOverviewResponse(generatedAt: now, date: date ?? "2026-12-19", totalSamples: 0, agents: [])
    }
    func iconResponse(name: String) async -> (data: Data, contentType: String)? {
        name == "custom.ico" ? (Data([0, 0, 1, 0]), "image/x-icon") : nil
    }
    func routingResponse(date: String?, limit: Int, afterID: Int64?, afterSeq: Int64?, wait: Bool) async -> RemoteRoutingResponse {
        routingAfterSeq = afterSeq; routingWait = wait
        routingDate = date; routingLimit = limit; routingAfterID = afterID
        return RemoteRoutingResponse(generatedAt: now, selectedDate: date ?? "2026-12-19", isToday: true, availableDates: [],
            latestID: 0, stats: RoutingStageStats(totalCount: 0, reroutedCount: 0, errorCount: 0), routes: [], fxRateCNY: nil)
    }

    func triggerManualRefresh() async -> RemoteOverviewResponse {
        refreshCallCount += 1
        return await overviewResponse()
    }
}

private final class InMemoryTokenFileAccess: FileAccessing, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String: Data] = [:]

    func expandPath(_ path: String) -> String { path }

    func fileExists(atPath path: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return storage[path] != nil
    }

    func isExecutableFile(atPath path: String) -> Bool { false }

    func readData(atPath path: String) throws -> Data {
        lock.lock()
        defer { lock.unlock() }
        guard let data = storage[path] else {
            throw NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoSuchFileError)
        }
        return data
    }

    func writeDataAtomically(_ data: Data, toPath path: String) throws {
        lock.lock()
        defer { lock.unlock() }
        storage[path] = data
    }
}

@Suite("TideCore Local API Server & Token Tests")
struct LocalAPIServerTests {

    @Test("RemoteAccessTokenStore generates, persists, masks, rotates, and constant-time compares tokens")
    func tokenStoreLifecycle() throws {
        let files = InMemoryTokenFileAccess()
        let store = RemoteAccessTokenStore(fileAccess: files, tokenPath: "/mock/remote-token")

        #expect(store.loadToken() == nil)
        let first = try store.loadOrCreateToken()
        #expect(first.hasPrefix("tide_"))
        #expect(first.count >= 40)
        #expect(try store.loadOrCreateToken() == first)

        let preview = RemoteAccessTokenStore.maskedPreview(first)
        #expect(preview.hasPrefix("tide_••••"))
        #expect(!preview.contains(first))

        let rotated = try store.rotateToken()
        #expect(rotated != first)
        #expect(store.loadToken() == rotated)

        #expect(RemoteAccessTokenStore.constantTimeEquals(rotated, rotated))
        #expect(!RemoteAccessTokenStore.constantTimeEquals(rotated, first))
        #expect(!RemoteAccessTokenStore.constantTimeEquals("", ""))
    }

    @Test("RemotePairingPayload encodes and decodes QR pairing strings cleanly")
    func pairingPayloadRoundTrip() {
        let payload = RemotePairingPayload(baseURL: "macmini.example.ts.net:18421/", token: "tide_test_token_abc")
        #expect(payload.isValid)
        #expect(payload.baseURL == "https://macmini.example.ts.net:18421")

        let encoded = payload.encodedString()
        #expect(encoded.hasPrefix("tidepair:"))
        let decoded = RemotePairingPayload.decode(from: encoded)
        #expect(decoded == payload)
        #expect(RemotePairingPayload.decode(from: "https://example.com") == nil)

        // Private LAN, CGNAT/Tailscale, and .local hosts default to http://
        #expect(RemotePairingPayload.normalizeBaseURL("192.168.110.178:18421/") == "http://192.168.110.178:18421")
        #expect(RemotePairingPayload.normalizeBaseURL("100.85.173.120:18421") == "http://100.85.173.120:18421")
        #expect(RemotePairingPayload.normalizeBaseURL("10.147.20.5:18421") == "http://10.147.20.5:18421")
        #expect(RemotePairingPayload.normalizeBaseURL("172.16.1.2:18421") == "http://172.16.1.2:18421")
        #expect(RemotePairingPayload.normalizeBaseURL("macmini.local:18421") == "http://macmini.local:18421")
        #expect(RemotePairingPayload.normalizeBaseURL("http://macmini.example.ts.net:18421/") == "http://macmini.example.ts.net:18421")
    }

    @Test("NetworkAddressDiscovery filters VM bridges and Clash TUN while prioritizing Tailscale/mesh and LAN")
    func networkAddressDiscoveryFilteringAndPriority() {
        let synthetic: [RawNetworkInterface] = [
            RawNetworkInterface(name: "lo0", ipv4: "127.0.0.1", isLoopback: true),
            RawNetworkInterface(name: "en1", ipv4: "192.168.110.178"),
            RawNetworkInterface(name: "utun4", ipv4: "100.85.173.120", isPointToPoint: true),
            RawNetworkInterface(name: "utun5", ipv4: "198.18.0.1", isPointToPoint: true), // Clash fake-IP TUN
            RawNetworkInterface(name: "zt0", ipv4: "10.147.20.5"),                        // ZeroTier
            RawNetworkInterface(name: "bridge100", ipv4: "192.168.139.3"),                // VM bridge
            RawNetworkInterface(name: "bridge101", ipv4: "192.168.215.0"),                // VM bridge .0
            RawNetworkInterface(name: "en0", ipv4: "169.254.10.20")                       // Link-local
        ]

        let lanAndMesh = NetworkAddressDiscovery.discoverAddresses(
            port: 18421,
            bindScope: .lanAndMesh,
            interfaces: synthetic,
            tailscaleHost: "macmini.tailb182d0.ts.net",
            tailscaleHTTPSPort: 18422
        )

        #expect(lanAndMesh.map(\.url) == [
            "http://100.85.173.120:18421",
            "http://10.147.20.5:18421",
            "http://192.168.110.178:18421",
            "https://macmini.tailb182d0.ts.net:18422",
            "http://127.0.0.1:18421"
        ])
        #expect(NetworkAddressDiscovery.recommendedPairingURL(from: lanAndMesh, bindScope: .lanAndMesh) == "http://100.85.173.120:18421")

        // When no mesh VPN exists, falls back to LAN
        let lanOnly = NetworkAddressDiscovery.discoverAddresses(
            port: 18421,
            bindScope: .lanAndMesh,
            interfaces: [RawNetworkInterface(name: "en1", ipv4: "192.168.110.178")]
        )
        #expect(lanOnly.map(\.url) == ["http://192.168.110.178:18421", "http://127.0.0.1:18421"])
        #expect(NetworkAddressDiscovery.recommendedPairingURL(from: lanOnly, bindScope: .lanAndMesh) == "http://192.168.110.178:18421")

        // Loopback-only mode hides direct LAN/mesh HTTP URLs
        let loopback = NetworkAddressDiscovery.discoverAddresses(
            port: 18421,
            bindScope: .loopbackOnly,
            interfaces: synthetic,
            tailscaleHost: "macmini.tailb182d0.ts.net",
            tailscaleHTTPSPort: 18422
        )
        #expect(loopback.map(\.url) == [
            "https://macmini.tailb182d0.ts.net:18422",
            "http://127.0.0.1:18421"
        ])
        #expect(NetworkAddressDiscovery.recommendedPairingURL(from: loopback, bindScope: .loopbackOnly) == "https://macmini.tailb182d0.ts.net:18422")
    }

    @Test("LocalHTTPParser handles query strings, incomplete chunks, and oversized requests")
    func httpParserBehavior() {
        let partial = Data("GET /api/v1/health HTTP/1.1\r\nHost: 127.0.0.1".utf8)
        #expect(LocalHTTPParser.parse(partial) == .incomplete)

        let full = Data("GET /api/v1/analytics?range=30d&sessionLimit=15 HTTP/1.1\r\nHost: 127.0.0.1\r\nAuthorization: Bearer abc123\r\n\r\n".utf8)
        if case .parsed(let req) = LocalHTTPParser.parse(full) {
            #expect(req.method == "GET")
            #expect(req.path == "/api/v1/analytics")
            #expect(req.queryItems["range"] == "30d")
            #expect(req.queryItems["sessionLimit"] == "15")
            #expect(req.bearerToken == "abc123")
        } else {
            Issue.record("Expected parsed request")
        }

        let oversized = Data(repeating: 0x41, count: LocalHTTPParser.maxRequestBytes + 1)
        if case .invalid(let status, _) = LocalHTTPParser.parse(oversized) {
            #expect(status == 413)
        } else {
            Issue.record("Expected 413 invalid status")
        }
    }

    @Test("LocalAPIRouter enforces Bearer auth, query validation, and POST /refresh cooldown")
    func routerAuthAndThrottling() async throws {
        let now = ISO8601DateFormatter().date(from: "2026-12-14T12:00:00Z")!
        let clock = MutableServerClock(now)
        let provider = StubRemoteDataProvider(now: now)
        let router = LocalAPIRouter(
            provider: provider,
            bearerToken: "tide_secret_1",
            clock: clock,
            refreshCooldownSeconds: 30
        )

        // Missing token -> 401
        let unauth = await router.handle(LocalHTTPRequest(method: "GET", path: "/api/v1/health"))
        #expect(unauth.statusCode == 401)

        // Wrong token -> 401
        let badAuth = await router.handle(LocalHTTPRequest(
            method: "GET",
            path: "/api/v1/health",
            headers: ["Authorization": "Bearer wrong"]
        ))
        #expect(badAuth.statusCode == 401)

        // Valid token -> 200
        let authHeaders = ["Authorization": "Bearer tide_secret_1"]
        let health = await router.handle(LocalHTTPRequest(method: "GET", path: "/api/v1/health", headers: authHeaders))
        #expect(health.statusCode == 200)

        // Invalid range -> 400
        let badRange = await router.handle(LocalHTTPRequest(
            method: "GET",
            path: "/api/v1/analytics",
            queryItems: ["range": "999d"],
            headers: authHeaders
        ))
        #expect(badRange.statusCode == 400)

        // Valid analytics with clamped sessionLimit
        let analytics = await router.handle(LocalHTTPRequest(
            method: "GET",
            path: "/api/v1/analytics",
            queryItems: ["range": "1d", "sessionLimit": "999"],
            headers: authHeaders
        ))
        #expect(analytics.statusCode == 200)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decodedAnalytics = try decoder.decode(RemoteAnalyticsResponse.self, from: analytics.body)
        #expect(decodedAnalytics.range == .day1)
        #expect(decodedAnalytics.totals.calls == 50) // clamped to 50

        // Heatmap route & days clamping
        let heatmap = await router.handle(LocalHTTPRequest(
            method: "GET",
            path: "/api/v1/heatmap",
            queryItems: ["days": "90"],
            headers: authHeaders
        ))
        #expect(heatmap.statusCode == 200)
        let decodedHeatmap = try decoder.decode(RemoteHeatmapResponse.self, from: heatmap.body)
        #expect(decodedHeatmap.activeDays == 90)
        #expect(decodedHeatmap.totalCacheSavingsUSD == 120.0)

        // Bill route validation & success
        let badBill = await router.handle(LocalHTTPRequest(
            method: "GET",
            path: "/api/v1/bill",
            queryItems: ["period": "monthly"],
            headers: authHeaders
        ))
        #expect(badBill.statusCode == 400)

        let billResp = await router.handle(LocalHTTPRequest(
            method: "GET",
            path: "/api/v1/bill",
            queryItems: ["date": "2026-12-12", "period": "weekly"],
            headers: authHeaders
        ))
        #expect(billResp.statusCode == 200)
        let decodedBill = try decoder.decode(RemoteBillResponse.self, from: billResp.body)
        #expect(decodedBill.dateKey == "2026-12-12")
        #expect(decodedBill.periodKind == .weekly)
        #expect(decodedBill.totals.cacheSavingsUSD == 80.0)

        // First POST /refresh -> 200
        let refresh1 = await router.handle(LocalHTTPRequest(method: "POST", path: "/api/v1/refresh", headers: authHeaders))
        #expect(refresh1.statusCode == 200)
        #expect(await provider.refreshCallCount == 1)

        // Immediate second POST /refresh -> 429 with Retry-After
        let refresh2 = await router.handle(LocalHTTPRequest(method: "POST", path: "/api/v1/refresh", headers: authHeaders))
        #expect(refresh2.statusCode == 429)
        #expect(refresh2.headers["Retry-After"] != nil)
        #expect(await provider.refreshCallCount == 1)

        // Advance clock past cooldown -> 200
        clock.advance(by: 31)
        let refresh3 = await router.handle(LocalHTTPRequest(method: "POST", path: "/api/v1/refresh", headers: authHeaders))
        #expect(refresh3.statusCode == 200)
        #expect(await provider.refreshCallCount == 2)

        // Rotate token in-place
        await router.updateBearerToken("tide_secret_2")
        let oldTokenResp = await router.handle(LocalHTTPRequest(method: "GET", path: "/api/v1/health", headers: authHeaders))
        #expect(oldTokenResp.statusCode == 401)
        let newTokenResp = await router.handle(LocalHTTPRequest(
            method: "GET",
            path: "/api/v1/health",
            headers: ["Authorization": "Bearer tide_secret_2"]
        ))
        #expect(newTokenResp.statusCode == 200)
    }

    @Test("LocalAPIServer binds 127.0.0.1 and 0.0.0.0 ephemeral ports and serves authenticated JSON over real HTTP")
    func liveLoopbackServerIntegration() async throws {
        let now = ISO8601DateFormatter().date(from: "2026-12-14T12:00:00Z")!
        let provider = StubRemoteDataProvider(now: now)
        let token = "tide_integration_test_token_12345"
        let router = LocalAPIRouter(provider: provider, bearerToken: token)
        let server = LocalAPIServer(router: router)

        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = [:] // bypass any local proxy for 127.0.0.1
        let session = URLSession(configuration: config)

        for scope in [RemoteServerBindScope.loopbackOnly, RemoteServerBindScope.lanAndMesh] {
            let port = try await server.start(port: 0, bindScope: scope)
            #expect(port > 0)
            #expect(await server.boundScope == scope)

            // 1. Unauthenticated request gets 401
            let unauthURL = URL(string: "http://127.0.0.1:\(port)/api/v1/health")!
            let (_, unauthResp) = try await session.data(from: unauthURL)
            #expect((unauthResp as? HTTPURLResponse)?.statusCode == 401)

            // 2. Authenticated /overview succeeds and decodes RemoteOverviewResponse
            var overviewReq = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/api/v1/overview")!)
            overviewReq.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            let (overviewData, overviewResp) = try await session.data(for: overviewReq)
            #expect((overviewResp as? HTTPURLResponse)?.statusCode == 200)

            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let overview = try decoder.decode(RemoteOverviewResponse.self, from: overviewData)
            #expect(overview.hostName == "test-mac.local")
            #expect(overview.hero.todayCostUSD == 12.5)
            #expect(overview.hero.tightestRemainingPercent == 42.0)

            await server.stop()
            #expect(await server.isRunning == false)
            #expect(await server.boundScope == nil)
        }
    }
}
