import Foundation
import Testing
@testable import TideCore

private final class MutableMockFileAccess: FileAccessing, @unchecked Sendable {
    private let lock = NSLock()
    private var files: [String: (inode: UInt64, data: Data)] = [:]

    func setFile(path: String, data: Data, inode: UInt64 = 100) {
        lock.lock()
        defer { lock.unlock() }
        files[expandPath(path)] = (inode, data)
    }

    func append(path: String, data: Data) {
        lock.lock()
        defer { lock.unlock() }
        let key = expandPath(path)
        if var existing = files[key] {
            existing.data.append(data)
            files[key] = existing
        } else {
            files[key] = (100, data)
        }
    }

    func expandPath(_ path: String) -> String {
        NSString(string: path).expandingTildeInPath
    }

    func fileExists(atPath path: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return files[expandPath(path)] != nil
    }

    func isExecutableFile(atPath path: String) -> Bool { false }

    func readData(atPath path: String) throws -> Data {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = files[expandPath(path)] else {
            throw NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoSuchFileError)
        }
        return entry.data
    }

    func writeDataAtomically(_ data: Data, toPath path: String) throws {
        setFile(path: path, data: data)
    }

    func fileMetadata(atPath path: String) -> FileMetadata? {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = files[expandPath(path)] else { return nil }
        return FileMetadata(inode: entry.inode, size: UInt64(entry.data.count), modifiedAt: Date())
    }

    func readChunk(atPath path: String, offset: UInt64, maxBytes: Int) throws -> Data {
        let data = try readData(atPath: path)
        let start = Int(min(offset, UInt64(data.count)))
        let end = min(data.count, start + max(0, maxBytes))
        return data.subdata(in: start..<end)
    }
}

private actor CapturingHTTPClient: HTTPClient {
    private(set) var requests: [HTTPRequest] = []
    var statusCode: Int = 200

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        requests.append(request)
        return HTTPResponse(statusCode: statusCode, headers: [:], body: Data("{\"ok\":true}".utf8))
    }
}

private struct FixedAnalyticsClock: ClockProviding {
    let date: Date
    func now() -> Date { date }
}

@Suite("TideCore Analytics, Pricing & Alerts Tests")
struct AnalyticsTests {

    @Test("ModelNormalizer canonicalizes prefixes and Claude dot versions and AccountLabelSanitizer strips PII")
    func normalizerAndSanitizer() {
        #expect(ModelNormalizer.normalize("models/gemini-4-neon") == "gemini-4-neon")
        #expect(ModelNormalizer.normalize("anthropic/claude-opus-5.5") == "claude-opus-5-5")
        #expect(ModelNormalizer.normalize("claude-opus-5-5") == "claude-opus-5-5")
        #expect(ModelNormalizer.normalize("MiniMax-M4") == "minimax-m4")
        #expect(ModelNormalizer.normalize("gpt-6.2-astra:high") == "gpt-6.2-astra")

        let a1 = AccountLabelSanitizer.sanitize(provider: "claude", rawAccount: "alice@example.com")
        let a2 = AccountLabelSanitizer.sanitize(provider: "claude", rawAccount: "alice@example.com")
        let b1 = AccountLabelSanitizer.sanitize(provider: "claude", rawAccount: "bob@example.com")
        #expect(a1 == a2)
        #expect(a1 != b1)
        #expect(!a1.contains("@"))
        #expect(!a1.contains("alice"))
        #expect(AccountLabelSanitizer.sanitize(provider: "claude", rawAccount: nil) == "默认")
    }

    @Test("MagpiePricingCatalog prefers official vendors, resolves aliases, and applies high-context tiers")
    func pricingCatalogResolution() {
        let files = MutableMockFileAccess()
        let modelsJSON = """
        {
          "reseller-x": {
            "models": {
              "claude-opus-5.5": {
                "cost": { "input": 9.0, "output": 45.0, "cache_read": 0.9, "cache_write": 11.0 }
              }
            }
          },
          "anthropic": {
            "models": {
              "claude-opus-5-5": {
                "cost": { "input": 4.0, "output": 20.0, "cache_read": 0.2, "cache_write": 5.0 }
              }
            }
          },
          "openai": {
            "models": {
              "gpt-6.2-astra": {
                "cost": {
                  "input": 8.0, "output": 40.0, "cache_read": 0.4, "cache_write": 10.0,
                  "context_over_200k": { "input": 16.0, "output": 60.0, "cache_read": 0.8, "cache_write": 20.0 }
                }
              }
            }
          }
        }
        """
        files.setFile(path: "/mock/models.json", data: Data(modelsJSON.utf8))
        files.setFile(path: "/mock/fxrate.json", data: Data("{\"rate\":6.70}".utf8))

        let catalog = MagpiePricingCatalog.load(
            fileAccess: files,
            modelsPath: "/mock/models.json",
            fxRatePath: "/mock/fxrate.json"
        )

        #expect(catalog.fxRateCNY == 6.70)

        // Alias `claude-opus-5.5` resolves to canonical official `anthropic` spec ($4/$20) rather than reseller ($9/$45).
        let claudeSpec = catalog.price(forModel: "claude-opus-5.5", provider: "speedbear")
        #expect(claudeSpec?.inputPerMillion == 4.0)
        #expect(claudeSpec?.outputPerMillion == 20.0)

        // Verify reasoning is not double-counted when output >= reasoning.
        let standardCost = claudeSpec!.costUSD(
            input: 1_000_000,
            output: 500_000,
            cacheRead: 1_000_000,
            cacheWrite: 0,
            reasoning: 200_000
        )
        #expect(abs(standardCost - (4.0 + 10.0 + 0.2)) < 0.0001)

        // Verify >200k context tier kicks in for gpt-6.2-astra.
        let gptSpec = catalog.price(forModel: "gpt-6.2-astra", provider: "codex")!
        let highContextCost = gptSpec.costUSD(
            input: 100_000,
            output: 100_000,
            cacheRead: 200_000,
            cacheWrite: 0
        )
        // Total prompt = 300k > 200k => in: $16/M, out: $60/M, cr: $0.8/M
        let expectedHigh = (100_000 * 16.0 + 100_000 * 60.0 + 200_000 * 0.8) / 1_000_000.0
        #expect(abs(highContextCost - expectedHigh) < 0.0001)
    }

    @Test("MagpieUsageIngestor incrementally tails JSONL, defers partial lines, and handles inode rotation")
    func incrementalIngestorAndAnalytics() async throws {
        let files = MutableMockFileAccess()
        let pricing = MagpiePricingCatalog(
            fxRateCNY: 6.7,
            byCanonicalModel: [
                "claude-opus-5-5": ModelPriceSpec(inputPerMillion: 4, outputPerMillion: 20, cacheReadPerMillion: 0.2, cacheWritePerMillion: 5),
                "gemini-4-neon": ModelPriceSpec(inputPerMillion: 3, outputPerMillion: 15, cacheReadPerMillion: 0.15, cacheWritePerMillion: 0)
            ]
        )

        var utcCalendar = Calendar(identifier: .gregorian)
        utcCalendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = ISO8601DateFormatter().date(from: "2026-12-14T15:30:00Z")!

        let line1 = "{\"t\":\"2026-12-14T10:15:00Z\",\"agent\":\"pi\",\"provider\":\"claude\",\"providerAccount\":\"user@example.com\",\"model\":\"claude-opus-5.5\",\"in\":100000,\"out\":50000,\"cache_read\":900000,\"cache_write\":0,\"reasoning\":20000,\"ms\":1200,\"ttft_ms\":300,\"status\":200,\"session\":\"sess-aaa\"}\n"
        let partialLine2 = "{\"t\":\"2026-12-14T11:00:00Z\",\"agent\":\"claude\",\"provider\":\"agy-tui\",\"model\":\"models/gemini-4-neon\"" // no newline yet

        files.setFile(path: "/mock/usage.jsonl", data: Data((line1 + partialLine2).utf8), inode: 500)

        let store = try UsageHistoryStore(databasePath: ":memory:")
        let ingestor = MagpieUsageIngestor(
            fileAccess: files,
            clock: FixedAnalyticsClock(date: now),
            usagePath: "/mock/usage.jsonl"
        )

        // First run: only line 1 is ingested; partialLine2 is deferred.
        let r1 = try await ingestor.ingestIncremental(into: store, pricing: pricing, calendar: utcCalendar)
        #expect(r1.sourceAvailable == true)
        #expect(r1.linesProcessed == 1)
        #expect(r1.totalIngestedRecords == 1)
        #expect(r1.didResetCursor == false)

        // Complete line 2 and add an error line 3 + an MCP tool line (which must be ignored).
        let restOfLine2 = ",\"in\":200000,\"out\":100000,\"cache_read\":0,\"cache_write\":0,\"ms\":2000,\"ttft_ms\":500,\"status\":200,\"session\":\"sess-bbb\"}\n"
        let line3 = "{\"t\":\"2026-12-14T11:20:00Z\",\"agent\":\"claude\",\"provider\":\"agy-tui\",\"model\":\"gemini-4-neon\",\"in\":1000,\"out\":0,\"status\":429,\"err\":\"rate_limited\",\"session\":\"sess-bbb\"}\n"
        let mcpLine = "{\"t\":\"2026-12-14T11:25:00Z\",\"agent\":\"pi\",\"provider\":\"\",\"operation\":\"execute_tool\",\"kind\":\"mcp\",\"ep\":\"/mcp/magpie/hub/pi\",\"status\":0}\n"
        files.append(path: "/mock/usage.jsonl", data: Data((restOfLine2 + line3 + mcpLine).utf8))

        let r2 = try await ingestor.ingestIncremental(into: store, pricing: pricing, calendar: utcCalendar)
        #expect(r2.linesProcessed == 2)
        #expect(r2.totalIngestedRecords == 3)

        // Third run with no changes: 0 lines processed.
        let r3 = try await ingestor.ingestIncremental(into: store, pricing: pricing, calendar: utcCalendar)
        #expect(r3.linesProcessed == 0)
        #expect(r3.totalIngestedRecords == 3)

        let engine = AnalyticsQueryEngine(store: store, clock: FixedAnalyticsClock(date: now))
        let analytics = await engine.buildAnalytics(range: .day1, fxRateCNY: 6.7, now: now, calendar: utcCalendar)

        #expect(analytics.totals.calls == 3)
        #expect(analytics.totals.errorCalls == 1)
        // line1: (100k*4 + 50k*20 + 900k*0.2)/1M = 0.4 + 1.0 + 0.18 = 1.58
        // line1 cache savings: 900k * (4.0 - 0.2) / 1M = 3.42
        // line2: (200k*3 + 100k*15)/1M = 0.6 + 1.5 = 2.10
        // line3: (1k*3)/1M = 0.003
        #expect(abs(analytics.totals.costUSD - 3.683) < 0.001)
        #expect(abs(analytics.totals.cacheSavingsUSD - 3.42) < 0.001)
        #expect(analytics.byModel.map(\.name) == ["gemini-4-neon", "claude-opus-5-5"])
        #expect(analytics.topSessions.count == 2)
        #expect(analytics.topSessions.first?.sessionID == "sess-bbb")
        #expect(analytics.series.count == 24)

        // Verify heatmap & daily bill generation
        let heatmap = await engine.buildHeatmap(days: 14, fxRateCNY: 6.7, now: now, calendar: utcCalendar)
        #expect(heatmap.days.count == 14)
        #expect(heatmap.activeDays == 1)
        #expect(heatmap.currentStreakDays == 1)
        #expect(abs(heatmap.totalCacheSavingsUSD - 3.42) < 0.001)

        let bill = await engine.buildBill(dateKey: "2026-12-14", periodKind: .daily, fxRateCNY: 6.7, now: now, calendar: utcCalendar)
        #expect(bill.dateKey == "2026-12-14")
        #expect(bill.receiptNumber == "TD-20261214")
        #expect(abs(bill.totals.costUSD - 3.683) < 0.001)
        #expect(abs(bill.totals.cacheSavingsUSD - 3.42) < 0.001)
        #expect(bill.currentStreakDays == 1)
        #expect(bill.unpricedCalls == 0)
        #expect(!bill.agentBreakdowns.isEmpty)
        #expect(!bill.agentBreakdowns[0].models.isEmpty)
        #expect(bill.peakBucketLabel == "11:00")
        #expect(bill.topSession?.sessionID == "sess-bbb")
        #expect(!bill.funFacts.isEmpty)

        // Simulate file rotation (new inode, smaller file): cursor resets and tables rebuild cleanly.
        files.setFile(path: "/mock/usage.jsonl", data: Data(line1.utf8), inode: 999)
        let r4 = try await ingestor.ingestIncremental(into: store, pricing: pricing, calendar: utcCalendar)
        #expect(r4.didResetCursor == true)
        #expect(r4.totalIngestedRecords == 1)

        let afterRotate = await engine.buildAnalytics(range: .day1, fxRateCNY: 6.7, now: now, calendar: utcCalendar)
        #expect(afterRotate.totals.calls == 1)
        #expect(abs(afterRotate.totals.costUSD - 1.58) < 0.001)
    }

    @Test("UsageHistoryStore computes reset-aware daily quota consumption and exhaustion ETA")
    func quotaResetAwareConsumptionAndBurnRate() async throws {
        let store = try UsageHistoryStore(databasePath: ":memory:")
        let accountID = UUID()
        var utcCalendar = Calendar(identifier: .gregorian)
        utcCalendar.timeZone = TimeZone(secondsFromGMT: 0)!

        let t0 = ISO8601DateFormatter().date(from: "2026-12-14T08:00:00Z")!
        let t1 = ISO8601DateFormatter().date(from: "2026-12-14T09:00:00Z")!
        let t2 = ISO8601DateFormatter().date(from: "2026-12-14T10:00:00Z")! // reset happened
        let t3 = ISO8601DateFormatter().date(from: "2026-12-14T11:00:00Z")! // fast burn in new cycle

        let reset1 = ISO8601DateFormatter().date(from: "2026-12-14T09:30:00Z")!
        let reset2 = ISO8601DateFormatter().date(from: "2026-12-14T14:30:00Z")!

        func snap(remaining: Double, resetsAt: Date, at: Date) -> AccountSnapshot {
            AccountSnapshot(
                accountID: accountID,
                provider: .claude,
                alias: "主力",
                source: .systemDefault,
                state: .loaded(QuotaPayload(
                    planBadge: "Pro",
                    windows: [QuotaWindow(id: "5h", label: "5h", remainingPercent: remaining, resetsAt: resetsAt)],
                    fetchedAt: at
                ))
            )
        }

        try await store.recordQuotaSnapshots([snap(remaining: 80, resetsAt: reset1, at: t0)], at: t0)
        try await store.recordQuotaSnapshots([snap(remaining: 50, resetsAt: reset1, at: t1)], at: t1) // -30%
        try await store.recordQuotaSnapshots([snap(remaining: 90, resetsAt: reset2, at: t2)], at: t2) // reset + -10%
        let latest = snap(remaining: 50, resetsAt: reset2, at: t3) // -40% in 1h => rate 40%/h, ETA 75m < 210m until reset2!
        try await store.recordQuotaSnapshots([latest], at: t3)

        let deltas = await store.computeWindowDeltas(for: [latest], now: t3, calendar: utcCalendar)
        #expect(deltas.count == 1)
        let delta = deltas[0]
        // Total today consumed: 30 + 10 + 40 = 80%
        #expect(abs(delta.todayConsumedPercent - 80.0) < 0.01)
        #expect(delta.burnRatePerHour != nil)
        #expect(abs((delta.burnRatePerHour ?? 0) - 40.0) < 0.1)
        #expect(delta.estimatedMinutesToExhaustion == 75)
        #expect(delta.willExhaustBeforeReset == true)
    }

    @Test("MagpieBalanceReader parses balance history, estimates runway, and strips PII")
    func balanceReaderAndRunway() {
        let files = MutableMockFileAccess()
        let historyJSON = """
        {
          "moonshot-cn|": [
            { "at": "2026-12-13T01:00:00Z", "amount": 100.0 },
            { "at": "2026-12-14T01:00:00Z", "amount": 70.0 }
          ]
        }
        """
        let holdsJSON = """
        {
          "claude\\\\alice@example.com\\u00007 days": {
            "holds": {
              "cost": 210.5,
              "used": 65,
              "routed": { "calls": 1200, "cost": 180.0 }
            }
          }
        }
        """
        files.setFile(path: "/mock/balance-history.json", data: Data(historyJSON.utf8))
        files.setFile(path: "/mock/window-holds.json", data: Data(holdsJSON.utf8))

        let reader = MagpieBalanceReader(
            fileAccess: files,
            balanceHistoryPath: "/mock/balance-history.json",
            quotasPath: "/mock/missing-quotas.json",
            windowHoldsPath: "/mock/window-holds.json"
        )

        // moonshot-cn is CNY; avg 7d spend = $2/day * 7.0 fx = 14 CNY/day => 70 / 14 = 5 days runway
        let balances = reader.readBalances(
            dailyProviderSpendUSD: ["moonshot-cn": 1.0],
            avg7dProviderSpendUSD: ["moonshot-cn": 2.0],
            fxRateCNY: 7.0
        )
        #expect(balances.count == 1)
        #expect(balances[0].currency == "CNY")
        #expect(balances[0].balance == 70.0)
        #expect(abs((balances[0].estimatedRunwayDays ?? 0) - 5.0) < 0.01)

        let subs = reader.readSubscriptionWindowValues()
        #expect(subs.count == 1)
        #expect(subs[0].provider == "claude")
        #expect(subs[0].windowLabel == "7d")
        #expect(!subs[0].accountLabel.contains("alice"))
        #expect(subs[0].equivalentCostUSD == 210.5)
    }

    @Test("AlertEngine deduplicates alerts with hysteresis and WebhookAlertSender sends Bark payloads")
    func alertEngineAndBarkWebhook() async throws {
        let engine = AlertEngine()
        let accountID = UUID()
        let now = ISO8601DateFormatter().date(from: "2026-12-14T12:00:00Z")!
        let resetsAt = now.addingTimeInterval(3600)

        let config = WebhookAlertConfig(
            isEnabled: true,
            provider: .bark,
            endpointURL: "https://api.day.app/demo-device-key",
            lowQuotaThresholdPercent: 15.0,
            dailyBudgetUSD: 50.0,
            errorRateThresholdPercent: 20.0,
            errorRateMinCalls: 20
        )

        let lowSnap = AccountSnapshot(
            accountID: accountID,
            provider: .claude,
            alias: "主力",
            source: .systemDefault,
            state: .loaded(QuotaPayload(
                planBadge: "Pro",
                windows: [QuotaWindow(id: "5h", label: "5h", remainingPercent: 12.0, resetsAt: resetsAt)],
                fetchedAt: now
            ))
        )
        let delta = QuotaWindowDelta(
            accountID: accountID,
            windowID: "5h",
            todayConsumedPercent: 60,
            burnRatePerHour: 30,
            estimatedMinutesToExhaustion: 24,
            willExhaustBeforeReset: true
        )
        let badChannel = ChannelHealthItem(provider: "speedbear", calls: 50, errorCalls: 15, errorRate: 0.30)

        let firstEvents = await engine.evaluate(
            config: config,
            snapshots: [lowSnap],
            deltas: [delta],
            todayCostUSD: 62.5,
            recentChannelHealth: [badChannel],
            now: now
        )
        #expect(firstEvents.count == 4) // lowQuota, predictedExhaustion, dailyBudgetExceeded, highErrorRate

        // Re-evaluating in the same window & hour produces 0 duplicates.
        let duplicateEvents = await engine.evaluate(
            config: config,
            snapshots: [lowSnap],
            deltas: [delta],
            todayCostUSD: 65.0,
            recentChannelHealth: [badChannel],
            now: now.addingTimeInterval(60)
        )
        #expect(duplicateEvents.isEmpty)

        // Send Bark webhook and verify JSON payload.
        let mockHTTP = CapturingHTTPClient()
        let sender = WebhookAlertSender(http: mockHTTP)
        try await sender.send(firstEvents[0], config: config)

        let captured = await mockHTTP.requests
        #expect(captured.count == 1)
        #expect(captured[0].url.absoluteString == "https://api.day.app/demo-device-key")
        let sentBody = try #require(captured[0].body)
        let decoded = try JSONSerialization.jsonObject(with: sentBody) as? [String: String]
        #expect(decoded?["group"] == "Tide")
        #expect(decoded?["title"] == firstEvents[0].title)
        #expect(decoded?["body"] == firstEvents[0].body)
    }

    @Test("Daily bill excludes zero-cost rejected models and only counts token-bearing unpriced calls")
    func billExcludesZeroCostAndRejectedCalls() async throws {
        let files = MutableMockFileAccess()
        let pricing = MagpiePricingCatalog(
            fxRateCNY: 6.7,
            byCanonicalModel: [
                "claude-opus-5-5": ModelPriceSpec(inputPerMillion: 4, outputPerMillion: 20, cacheReadPerMillion: 0.2, cacheWritePerMillion: 5)
            ]
        )

        var utcCalendar = Calendar(identifier: .gregorian)
        utcCalendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = ISO8601DateFormatter().date(from: "2026-12-15T12:00:00Z")!

        // 1. Valid priced call
        let pricedLine = "{\"t\":\"2026-12-15T10:00:00Z\",\"agent\":\"claude\",\"provider\":\"claude\",\"model\":\"claude-opus-5-5\",\"in\":100000,\"out\":50000,\"status\":200}\n"
        // 2. Rejected 404 unknown model with 0 tokens (must NOT appear in bill breakdown or unpricedCalls)
        let rejectedLine = "{\"t\":\"2026-12-15T10:05:00Z\",\"agent\":\"claude\",\"provider\":\"\",\"req\":\"group/auto-claude-haiku-5-5\",\"model\":\"group/auto-claude-haiku-5-5\",\"in\":0,\"out\":0,\"status\":404,\"err\":\"unknown model\",\"rejected\":true}\n"
        // 3. Agent with ONLY rejected 0-token calls (must NOT appear in bill agentBreakdowns)
        let rejectedOnlyAgentLine = "{\"t\":\"2026-12-15T10:06:00Z\",\"agent\":\"memory\",\"provider\":\"\",\"req\":\"group/auto-claude-haiku-5-5\",\"model\":\"group/auto-claude-haiku-5-5\",\"in\":0,\"out\":0,\"status\":404,\"err\":\"unknown model\",\"rejected\":true}\n"
        // 4. Genuine token-bearing call for an unpriced model (must increment unpricedCalls, still excluded from $0 cost lines)
        let realUnpricedLine = "{\"t\":\"2026-12-15T10:10:00Z\",\"agent\":\"claude\",\"provider\":\"custom\",\"model\":\"mystery-local-7b\",\"in\":5000,\"out\":1000,\"status\":200}\n"

        files.setFile(
            path: "/mock/usage.jsonl",
            data: Data((pricedLine + rejectedLine + rejectedOnlyAgentLine + realUnpricedLine).utf8),
            inode: 700
        )

        let store = try UsageHistoryStore(databasePath: ":memory:")
        let ingestor = MagpieUsageIngestor(
            fileAccess: files,
            clock: FixedAnalyticsClock(date: now),
            usagePath: "/mock/usage.jsonl"
        )
        _ = try await ingestor.ingestIncremental(into: store, pricing: pricing, calendar: utcCalendar)

        let engine = AnalyticsQueryEngine(store: store, clock: FixedAnalyticsClock(date: now))
        let bill = await engine.buildBill(dateKey: "2026-12-15", periodKind: .daily, fxRateCNY: 6.7, now: now, calendar: utcCalendar)

        // All 4 calls still count in totals/errors, but only the 1 real token-bearing unpriced call counts as unpriced.
        #expect(bill.totals.calls == 4)
        #expect(bill.totals.errorCalls == 2)
        #expect(bill.unpricedCalls == 1)

        // Zero-cost models and zero-cost agents are omitted from the bill breakdown.
        #expect(bill.agentBreakdowns.map(\.name) == ["claude"])
        #expect(bill.agentBreakdowns[0].models.map(\.name) == ["claude-opus-5-5"])
        #expect(bill.topModels.map(\.name) == ["claude-opus-5-5"])
    }
}
