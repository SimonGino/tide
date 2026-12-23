import Foundation

public struct MagpieLedgerReader: Sendable {
    private let fileAccess: FileAccessing
    private let usagePath: String
    private let archiveDirectory: String
    private let transcripts: AntigravityTranscriptIngestor

    public init(
        fileAccess: FileAccessing = LocalFileAccessor(),
        usagePath: String = MagpieUsageIngestor.defaultUsagePath,
        archiveDirectory: String = "~/.config/magpie/usage-archive",
        antigravityRoots: [AntigravityTranscriptRoot] = AntigravityTranscriptIngestor.defaultRoots
    ) {
        self.fileAccess = fileAccess
        self.usagePath = usagePath
        self.archiveDirectory = archiveDirectory
        self.transcripts = AntigravityTranscriptIngestor(fileAccess: fileAccess, roots: antigravityRoots)
    }

    public func buildLedger(
        period: LedgerPeriod = .today, agent: String? = nil, model: String? = nil, provider: String? = nil,
        statusFilter: LedgerStatusFilter = .all, query: String? = nil, limit: Int = 100,
        pricing: MagpiePricingCatalog = .init(), now: Date = Date(), calendar: Calendar = .current
    ) -> RemoteLedgerResponse {
        let today = calendar.startOfDay(for: now)
        let start: Date = switch period {
        case .today: today
        case .last24h: now.addingTimeInterval(-86_400)
        case .day7: calendar.date(byAdding: .day, value: -6, to: today) ?? today
        case .day30: calendar.date(byAdding: .day, value: -29, to: today) ?? today
        case .all: .distantPast
        }
        // Always include rotated archives whose modification date intersects the requested period
        // (or whose modifiedAt is unavailable), so rotations within the last 1d/7d never drop history.
        let archivePaths = fileAccess.listDirectory(atPath: archiveDirectory)
            .filter { $0.hasSuffix(".jsonl.gz") && !$0.contains("/") && !$0.hasPrefix(".") }
            .sorted()
            .map { archiveDirectory + "/" + $0 }
            .filter { path in
                if period == .all { return true }
                guard let modified = fileAccess.fileMetadata(atPath: path)?.modifiedAt else { return true }
                return modified >= start
            }
        let paths = archivePaths + [usagePath]
        let pageSize = min(max(limit, 1), 300)
        let needle = query?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        var agents = Set<String>(), models = Set<String>(), providers = Set<String>()
        var totals = UsageTotals()
        var mismatches = 0, fast = 0, retried = 0, ttftCount = 0, speedCount = 0
        var ttftSum = 0.0, speedSum = 0.0
        var rows: [UsageLedgerRow] = []
        func newestFirst(_ a: UsageLedgerRow, _ b: UsageLedgerRow) -> Bool {
            a.timestamp != b.timestamp ? a.timestamp > b.timestamp : a.id > b.id
        }
        func append(_ row: UsageLedgerRow, usage: UsageTotals) {
            totals.add(usage)
            rows.append(row)
            // Bound memory even when scanning years of logs; KPIs still cover every match.
            if rows.count >= max(pageSize * 2, 512) {
                rows.sort(by: newestFirst)
                rows.removeLast(rows.count - pageSize)
            }
        }
        func matches(_ client: String, _ channel: String, _ requested: String, served: String? = nil) -> Bool {
            agents.insert(client)
            models.insert(requested)
            providers.insert(channel)
            return (agent == nil || agent == client) && (provider == nil || provider == channel)
                && (model == nil || model == requested || model == served)
        }
        let minDatePrefix: String? = {
            guard period != .all else { return nil }
            var utc = Calendar(identifier: .gregorian)
            utc.timeZone = .gmt
            return MagpieLog.dayKey(start.addingTimeInterval(-86_400), calendar: utc)
        }()
        for (index, path) in paths.enumerated() {
            guard let data = MagpieLog.read(path, via: fileAccess) else { continue }
            MagpieLog.forEachLine(data, minUTCDatePrefix: minDatePrefix) { offset, line in
                guard let timestamp = FastRFC3339Parser.parse(line.string("t")), timestamp >= start, timestamp <= now,
                      !["mcp", "web_search", "model_list", "provider_test", "api_detect"].contains(line.string("kind")?.lowercased()),
                      line.string("operation")?.lowercased() != "execute_tool",
                      line.string("ep")?.lowercased().hasPrefix("/mcp/") != true else { return }
                let channel = line.label("provider") ?? "路由拦截"
                let client = line.label("agent") ?? "other"
                let served = line.label("served")
                let requested = line.label("model") ?? line.label("req") ?? served ?? "未匹配模型"
                guard matches(client, channel, requested, served: served) else { return }
                let tier = line.label("tier_served")
                let isFast = ["fast", "priority", "ultra"].contains { tier?.lowercased().contains($0) == true }
                let mismatch = MagpieLog.mismatch(requested, served)
                let status = line.number("status")
                let upstreamStatus = line.number("upstream_status")
                let error = (status ?? 200) >= 400 || line.string("err") != nil || line.flag("rejected")
                let wasRetried = (upstreamStatus ?? 0) >= 400 && !error
                switch statusFilter {
                case .errors where !error, .mismatch where !mismatch, .fast where !isFast: return
                default: break
                }
                let account = AccountPrivacyMasker.maskEmailOrAccount(line.string("providerAccount") ?? line.string("account")) ?? "默认"
                let session = line.label("session") ?? line.label("native_session")
                let route = line["route_id"] as? Int64
                if !needle.isEmpty {
                    let fields = [channel, client, requested, served, account, session, tier, line.label("effort"),
                                  route.map(String.init), status.map(String.init)]
                    guard fields.contains(where: { $0?.lowercased().contains(needle) == true }) else { return }
                }
                let usage = MagpieLog.totals(line, model: served ?? requested, provider: channel, pricing: pricing)
                let ms = line.number("ms"), ttft = line.number("ttft_ms"), flow = line.number("flow_ms")
                let speed = MagpieLog.speed(output: usage.outputTokens, flow: flow, duration: ms, ttft: ttft)
                if error { totals.errorCalls += 1 }
                if wasRetried { retried += 1 }
                if mismatch { mismatches += 1 }
                if isFast { fast += 1 }
                if let ttft { ttftSum += Double(ttft); ttftCount += 1 }
                if let speed { speedSum += speed; speedCount += 1 }
                append(UsageLedgerRow(
                    id: "\(index):\(offset)", timestamp: timestamp, agent: client, provider: channel, accountLabel: account,
                    model: requested, servedModel: served, isModelMismatch: mismatch, effort: line.label("effort"),
                    tierServed: tier, isFast: isFast, requestType: line.label("request_type"), status: status,
                    upstreamStatus: upstreamStatus, durationMs: ms, ttftMs: ttft, flowMs: flow,
                    firstReasoningMs: line.number("first_reasoning_ms"), inputTokens: usage.inputTokens,
                    outputTokens: usage.outputTokens, cacheReadTokens: usage.cacheReadTokens,
                    cacheWriteTokens: usage.cacheWriteTokens, reasoningTokens: usage.reasoningTokens,
                    costUSD: usage.costUSD, cacheSavingsUSD: usage.cacheSavingsUSD, sessionID: session,
                    routeID: route, stopReason: line.label("stop"), tokensPerSecond: speed, isError: error,
                    icon: line.label("icon")
                ), usage: usage)
            }
        }
        for file in transcripts.discoverTranscriptFiles() {
            guard let meta = fileAccess.fileMetadata(atPath: file.path) else { continue }
            if period != .all, let modified = meta.modifiedAt, modified < start { continue }
            let session = "agy:" + file.sessionID
            var lastModel: String?
            transcripts.scan(path: file.path, metadata: meta, from: 0, lastModel: &lastModel, pricing: pricing) { offset, turn in
                let client = TranscriptUsage.agent, channel = TranscriptUsage.provider, account = TranscriptUsage.account
                let usage = turn.totals, error = usage.errorCalls > 0
                guard turn.timestamp >= start, turn.timestamp <= now, matches(client, channel, turn.model),
                      statusFilter == .all || (statusFilter == .errors && error) else { return }
                let status = error ? 500 : 200
                if !needle.isEmpty {
                    let fields = [channel, client, turn.model, account, session, turn.effort ?? "", String(status)]
                    guard fields.contains(where: { $0.lowercased().contains(needle) }) else { return }
                }
                append(UsageLedgerRow(
                    id: "\(session):\(offset)", timestamp: turn.timestamp, agent: client, provider: channel,
                    accountLabel: account, model: turn.model, servedModel: nil, isModelMismatch: false,
                    effort: turn.effort, tierServed: nil, isFast: false, requestType: nil, status: status,
                    upstreamStatus: nil, durationMs: nil, ttftMs: nil, flowMs: nil, firstReasoningMs: nil,
                    inputTokens: usage.inputTokens, outputTokens: usage.outputTokens, cacheReadTokens: usage.cacheReadTokens,
                    cacheWriteTokens: usage.cacheWriteTokens, reasoningTokens: usage.reasoningTokens,
                    costUSD: usage.costUSD, cacheSavingsUSD: usage.cacheSavingsUSD, sessionID: session,
                    routeID: nil, stopReason: nil, tokensPerSecond: nil, isError: error
                ), usage: usage)
            }
        }
        let kpis = LedgerKPIs(
            totalCalls: totals.calls, errorCalls: totals.errorCalls, errorRate: totals.errorRate,
            avgTTFTMs: ttftCount > 0 ? ttftSum / Double(ttftCount) : nil,
            avgTokensPerSecond: speedCount > 0 ? speedSum / Double(speedCount) : nil,
            totalTokens: totals.totalTokens,
            inputTokens: totals.inputTokens,
            outputTokens: max(totals.outputTokens, totals.reasoningTokens),
            cacheReadTokens: totals.cacheReadTokens,
            cacheWriteTokens: totals.cacheWriteTokens,
            totalCostUSD: totals.costUSD, cacheHitRate: totals.cacheHitRate,
            cacheSavingsUSD: totals.cacheSavingsUSD, servedMismatchCount: mismatches, fastCalls: fast,
            retriedCalls: retried
        )
        let filters = LedgerFilterOptions(agents: agents.sorted(), models: models.sorted(), providers: providers.sorted())
        return RemoteLedgerResponse(
            generatedAt: now, period: period, kpis: kpis, filters: filters,
            rows: Array(rows.sorted(by: newestFirst).prefix(pageSize)), totalMatched: totals.calls, fxRateCNY: pricing.fxRateCNY
        )
    }
}
