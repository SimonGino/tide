import Foundation

public enum AnalyticsRange: String, Codable, CaseIterable, Identifiable, Sendable {
    case day1 = "1d"
    case day7 = "7d"
    case day30 = "30d"

    public var id: Self { self }

    public var displayName: String {
        switch self {
        case .day1: "今天"
        case .day7: "近 7 天"
        case .day30: "近 30 天"
        }
    }

    public var dayCount: Int {
        switch self {
        case .day1: 1
        case .day7: 7
        case .day30: 30
        }
    }
}

public enum CurrencyMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case usd
    case cny

    public var id: Self { self }

    public var symbol: String {
        switch self {
        case .usd: "$"
        case .cny: "¥"
        }
    }
}

public struct UsageTotals: Codable, Equatable, Sendable {
    public var calls: Int
    public var errorCalls: Int
    public var inputTokens: Int
    public var outputTokens: Int
    public var cacheReadTokens: Int
    public var cacheWriteTokens: Int
    public var reasoningTokens: Int
    public var costUSD: Double
    public var cacheSavingsUSD: Double
    public var pricedCalls: Int

    public init(
        calls: Int = 0,
        errorCalls: Int = 0,
        inputTokens: Int = 0,
        outputTokens: Int = 0,
        cacheReadTokens: Int = 0,
        cacheWriteTokens: Int = 0,
        reasoningTokens: Int = 0,
        costUSD: Double = 0,
        cacheSavingsUSD: Double = 0,
        pricedCalls: Int = 0
    ) {
        self.calls = calls
        self.errorCalls = errorCalls
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.cacheReadTokens = cacheReadTokens
        self.cacheWriteTokens = cacheWriteTokens
        self.reasoningTokens = reasoningTokens
        self.costUSD = costUSD
        self.cacheSavingsUSD = cacheSavingsUSD
        self.pricedCalls = pricedCalls
    }

    enum CodingKeys: String, CodingKey {
        case calls, errorCalls, inputTokens, outputTokens
        case cacheReadTokens, cacheWriteTokens, reasoningTokens
        case costUSD, cacheSavingsUSD, pricedCalls
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.calls = try c.decodeIfPresent(Int.self, forKey: .calls) ?? 0
        self.errorCalls = try c.decodeIfPresent(Int.self, forKey: .errorCalls) ?? 0
        self.inputTokens = try c.decodeIfPresent(Int.self, forKey: .inputTokens) ?? 0
        self.outputTokens = try c.decodeIfPresent(Int.self, forKey: .outputTokens) ?? 0
        self.cacheReadTokens = try c.decodeIfPresent(Int.self, forKey: .cacheReadTokens) ?? 0
        self.cacheWriteTokens = try c.decodeIfPresent(Int.self, forKey: .cacheWriteTokens) ?? 0
        self.reasoningTokens = try c.decodeIfPresent(Int.self, forKey: .reasoningTokens) ?? 0
        self.costUSD = try c.decodeIfPresent(Double.self, forKey: .costUSD) ?? 0
        self.cacheSavingsUSD = try c.decodeIfPresent(Double.self, forKey: .cacheSavingsUSD) ?? 0
        self.pricedCalls = try c.decodeIfPresent(Int.self, forKey: .pricedCalls) ?? 0
    }

    public static let zero = UsageTotals()

    /// Estimated API cost if prompt caching had not been applied (`costUSD + cacheSavingsUSD`).
    public var uncachedCostUSD: Double {
        costUSD + cacheSavingsUSD
    }

    /// Fraction of compute cost saved by prompt caching (`0...1`).
    public var cacheSavingsRate: Double? {
        let uncached = uncachedCostUSD
        guard uncached > 0.001, cacheSavingsUSD > 0 else { return nil }
        return min(1.0, cacheSavingsUSD / uncached)
    }

    /// Non-cached tokens that drive the bulk of real generation work (`in + max(out, reasoning)`).
    /// Note: Most providers include `reasoning` inside `outputTokens`.
    public var effectiveTokens: Int {
        inputTokens + max(outputTokens, reasoningTokens)
    }

    /// Raw token volume including cache reads and writes.
    public var totalTokens: Int {
        inputTokens + max(outputTokens, reasoningTokens) + cacheReadTokens + cacheWriteTokens
    }

    /// Fraction of prompt tokens served from cache (`0...1`).
    public var cacheHitRate: Double? {
        let denom = inputTokens + cacheReadTokens + cacheWriteTokens
        guard denom > 0 else { return nil }
        return Double(cacheReadTokens) / Double(denom)
    }

    /// Fraction of output volume spent on reasoning (`0...1`).
    public var reasoningRatio: Double? {
        let denom = max(outputTokens, reasoningTokens)
        guard denom > 0 else { return nil }
        return min(1.0, Double(reasoningTokens) / Double(denom))
    }

    public var errorRate: Double {
        guard calls > 0 else { return 0 }
        return Double(errorCalls) / Double(calls)
    }

    public mutating func add(_ other: UsageTotals) {
        calls += other.calls
        errorCalls += other.errorCalls
        inputTokens += other.inputTokens
        outputTokens += other.outputTokens
        cacheReadTokens += other.cacheReadTokens
        cacheWriteTokens += other.cacheWriteTokens
        reasoningTokens += other.reasoningTokens
        costUSD += other.costUSD
        cacheSavingsUSD += other.cacheSavingsUSD
        pricedCalls += other.pricedCalls
    }
}

public struct QuotaWindowDelta: Identifiable, Codable, Equatable, Sendable {
    public var id: String { "\(accountID.uuidString):\(windowID)" }
    public let accountID: UUID
    public let windowID: String
    /// Reset-aware cumulative percentage consumed since local midnight.
    public let todayConsumedPercent: Double
    /// Estimated consumption speed in percentage points per hour (recent 1-2h trend).
    public let burnRatePerHour: Double?
    /// Estimated minutes until remaining percent hits 0% at current burn rate.
    public let estimatedMinutesToExhaustion: Int?
    /// True when the window is projected to hit 0% before `resetsAt`.
    public let willExhaustBeforeReset: Bool

    public init(
        accountID: UUID,
        windowID: String,
        todayConsumedPercent: Double,
        burnRatePerHour: Double? = nil,
        estimatedMinutesToExhaustion: Int? = nil,
        willExhaustBeforeReset: Bool = false
    ) {
        self.accountID = accountID
        self.windowID = windowID
        self.todayConsumedPercent = todayConsumedPercent
        self.burnRatePerHour = burnRatePerHour
        self.estimatedMinutesToExhaustion = estimatedMinutesToExhaustion
        self.willExhaustBeforeReset = willExhaustBeforeReset
    }
}

public struct BalanceAccountSnapshot: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let provider: String
    public let currency: String
    public let balance: Double
    public let todaySpend: Double?
    public let avgDailySpend7d: Double?
    public let estimatedRunwayDays: Double?
    public let updatedAt: Date?

    public init(
        id: String,
        provider: String,
        currency: String,
        balance: Double,
        todaySpend: Double? = nil,
        avgDailySpend7d: Double? = nil,
        estimatedRunwayDays: Double? = nil,
        updatedAt: Date? = nil
    ) {
        self.id = id
        self.provider = provider
        self.currency = currency
        self.balance = balance
        self.todaySpend = todaySpend
        self.avgDailySpend7d = avgDailySpend7d
        self.estimatedRunwayDays = estimatedRunwayDays
        self.updatedAt = updatedAt
    }
}

public struct TimeBucketUsage: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let bucketStart: Date
    public let label: String
    public let totals: UsageTotals

    public init(id: String, bucketStart: Date, label: String, totals: UsageTotals) {
        self.id = id
        self.bucketStart = bucketStart
        self.label = label
        self.totals = totals
    }
}

public struct BreakdownItem: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let subtitle: String?
    public let totals: UsageTotals
    public let shareOfCost: Double
    public let shareOfCalls: Double

    public init(
        id: String,
        name: String,
        subtitle: String? = nil,
        totals: UsageTotals,
        shareOfCost: Double,
        shareOfCalls: Double
    ) {
        self.id = id
        self.name = name
        self.subtitle = subtitle
        self.totals = totals
        self.shareOfCost = shareOfCost
        self.shareOfCalls = shareOfCalls
    }
}

public struct SessionUsageRank: Identifiable, Codable, Equatable, Sendable {
    public var id: String { sessionID }
    public let sessionID: String
    public let agent: String
    public let provider: String
    public let primaryModel: String
    public let startedAt: Date
    public let lastActivityAt: Date
    public let durationSeconds: Int
    public let totals: UsageTotals

    public init(
        sessionID: String,
        agent: String,
        provider: String,
        primaryModel: String,
        startedAt: Date,
        lastActivityAt: Date,
        durationSeconds: Int,
        totals: UsageTotals
    ) {
        self.sessionID = sessionID
        self.agent = agent
        self.provider = provider
        self.primaryModel = primaryModel
        self.startedAt = startedAt
        self.lastActivityAt = lastActivityAt
        self.durationSeconds = durationSeconds
        self.totals = totals
    }
}

public struct ChannelHealthItem: Identifiable, Codable, Equatable, Sendable {
    public var id: String { provider }
    public let provider: String
    public let calls: Int
    public let errorCalls: Int
    public let errorRate: Double
    public let avgLatencyMs: Int?
    public let avgTTFTMs: Int?

    public init(
        provider: String,
        calls: Int,
        errorCalls: Int,
        errorRate: Double,
        avgLatencyMs: Int? = nil,
        avgTTFTMs: Int? = nil
    ) {
        self.provider = provider
        self.calls = calls
        self.errorCalls = errorCalls
        self.errorRate = errorRate
        self.avgLatencyMs = avgLatencyMs
        self.avgTTFTMs = avgTTFTMs
    }
}

public struct HealthMetrics: Codable, Equatable, Sendable {
    public let cacheHitRate: Double?
    public let reasoningRatio: Double?
    public let overallErrorRate: Double
    public let totalErrorCalls: Int
    public let channelHealth: [ChannelHealthItem]

    public init(
        cacheHitRate: Double? = nil,
        reasoningRatio: Double? = nil,
        overallErrorRate: Double = 0,
        totalErrorCalls: Int = 0,
        channelHealth: [ChannelHealthItem] = []
    ) {
        self.cacheHitRate = cacheHitRate
        self.reasoningRatio = reasoningRatio
        self.overallErrorRate = overallErrorRate
        self.totalErrorCalls = totalErrorCalls
        self.channelHealth = channelHealth
    }
}

public struct SubscriptionValueSummary: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let provider: String
    public let accountLabel: String
    public let windowLabel: String
    public let equivalentCostUSD: Double
    public let calls: Int
    public let usedPercent: Double?

    public init(
        id: String,
        provider: String,
        accountLabel: String,
        windowLabel: String,
        equivalentCostUSD: Double,
        calls: Int,
        usedPercent: Double? = nil
    ) {
        self.id = id
        self.provider = provider
        self.accountLabel = accountLabel
        self.windowLabel = windowLabel
        self.equivalentCostUSD = equivalentCostUSD
        self.calls = calls
        self.usedPercent = usedPercent
    }
}

public struct OverviewHeroSummary: Codable, Equatable, Sendable {
    public let tightestAccountAlias: String?
    public let tightestProvider: ProviderID?
    public let tightestWindowLabel: String?
    public let tightestRemainingPercent: Double?
    public let tightestResetsAt: Date?
    public let tightestWillExhaustBeforeReset: Bool
    public let tightestEstimatedMinutesToExhaustion: Int?
    public let todayCostUSD: Double
    public let todayCacheSavingsUSD: Double
    public let todayCalls: Int
    public let todayEffectiveTokens: Int
    public let todayTotalTokens: Int
    public let sevenDayAvgCostUSD: Double
    public let todayVsSevenDayRatio: Double?
    public let fxRateCNY: Double?

    public init(
        tightestAccountAlias: String? = nil,
        tightestProvider: ProviderID? = nil,
        tightestWindowLabel: String? = nil,
        tightestRemainingPercent: Double? = nil,
        tightestResetsAt: Date? = nil,
        tightestWillExhaustBeforeReset: Bool = false,
        tightestEstimatedMinutesToExhaustion: Int? = nil,
        todayCostUSD: Double = 0,
        todayCacheSavingsUSD: Double = 0,
        todayCalls: Int = 0,
        todayEffectiveTokens: Int = 0,
        todayTotalTokens: Int? = nil,
        sevenDayAvgCostUSD: Double = 0,
        todayVsSevenDayRatio: Double? = nil,
        fxRateCNY: Double? = nil
    ) {
        self.tightestAccountAlias = tightestAccountAlias
        self.tightestProvider = tightestProvider
        self.tightestWindowLabel = tightestWindowLabel
        self.tightestRemainingPercent = tightestRemainingPercent
        self.tightestResetsAt = tightestResetsAt
        self.tightestWillExhaustBeforeReset = tightestWillExhaustBeforeReset
        self.tightestEstimatedMinutesToExhaustion = tightestEstimatedMinutesToExhaustion
        self.todayCostUSD = todayCostUSD
        self.todayCacheSavingsUSD = todayCacheSavingsUSD
        self.todayCalls = todayCalls
        self.todayEffectiveTokens = todayEffectiveTokens
        self.todayTotalTokens = todayTotalTokens ?? todayEffectiveTokens
        self.sevenDayAvgCostUSD = sevenDayAvgCostUSD
        self.todayVsSevenDayRatio = todayVsSevenDayRatio
        self.fxRateCNY = fxRateCNY
    }

    enum CodingKeys: String, CodingKey {
        case tightestAccountAlias, tightestProvider, tightestWindowLabel
        case tightestRemainingPercent, tightestResetsAt
        case tightestWillExhaustBeforeReset, tightestEstimatedMinutesToExhaustion
        case todayCostUSD, todayCacheSavingsUSD, todayCalls, todayEffectiveTokens, todayTotalTokens
        case sevenDayAvgCostUSD, todayVsSevenDayRatio, fxRateCNY
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.tightestAccountAlias = try c.decodeIfPresent(String.self, forKey: .tightestAccountAlias)
        self.tightestProvider = try c.decodeIfPresent(ProviderID.self, forKey: .tightestProvider)
        self.tightestWindowLabel = try c.decodeIfPresent(String.self, forKey: .tightestWindowLabel)
        self.tightestRemainingPercent = try c.decodeIfPresent(Double.self, forKey: .tightestRemainingPercent)
        self.tightestResetsAt = try c.decodeIfPresent(Date.self, forKey: .tightestResetsAt)
        self.tightestWillExhaustBeforeReset = try c.decodeIfPresent(Bool.self, forKey: .tightestWillExhaustBeforeReset) ?? false
        self.tightestEstimatedMinutesToExhaustion = try c.decodeIfPresent(Int.self, forKey: .tightestEstimatedMinutesToExhaustion)
        self.todayCostUSD = try c.decodeIfPresent(Double.self, forKey: .todayCostUSD) ?? 0
        self.todayCacheSavingsUSD = try c.decodeIfPresent(Double.self, forKey: .todayCacheSavingsUSD) ?? 0
        self.todayCalls = try c.decodeIfPresent(Int.self, forKey: .todayCalls) ?? 0
        let effective = try c.decodeIfPresent(Int.self, forKey: .todayEffectiveTokens) ?? 0
        self.todayEffectiveTokens = effective
        self.todayTotalTokens = try c.decodeIfPresent(Int.self, forKey: .todayTotalTokens) ?? effective
        self.sevenDayAvgCostUSD = try c.decodeIfPresent(Double.self, forKey: .sevenDayAvgCostUSD) ?? 0
        self.todayVsSevenDayRatio = try c.decodeIfPresent(Double.self, forKey: .todayVsSevenDayRatio)
        self.fxRateCNY = try c.decodeIfPresent(Double.self, forKey: .fxRateCNY)
    }
}

public struct RemoteHealthResponse: Codable, Equatable, Sendable {
    public let status: String
    public let serverVersion: String
    public let hostName: String
    public let generatedAt: Date
    public let lastQuotaRefreshAt: Date?
    public let magpieAvailable: Bool
    public let magpieIngestedRecords: Int
    public let fxRateCNY: Double?

    public init(
        status: String = "ok",
        serverVersion: String,
        hostName: String,
        generatedAt: Date,
        lastQuotaRefreshAt: Date? = nil,
        magpieAvailable: Bool = false,
        magpieIngestedRecords: Int = 0,
        fxRateCNY: Double? = nil
    ) {
        self.status = status
        self.serverVersion = serverVersion
        self.hostName = hostName
        self.generatedAt = generatedAt
        self.lastQuotaRefreshAt = lastQuotaRefreshAt
        self.magpieAvailable = magpieAvailable
        self.magpieIngestedRecords = magpieIngestedRecords
        self.fxRateCNY = fxRateCNY
    }
}

public struct RemoteOverviewResponse: Codable, Equatable, Sendable {
    public let generatedAt: Date
    public let hostName: String
    public let hero: OverviewHeroSummary
    public let snapshots: [AccountSnapshot]
    public let windowDeltas: [QuotaWindowDelta]
    public let balances: [BalanceAccountSnapshot]
    public let hourlyToday: [TimeBucketUsage]
    public let dailyLast7Days: [TimeBucketUsage]
    public let fxRateCNY: Double?

    public init(
        generatedAt: Date,
        hostName: String,
        hero: OverviewHeroSummary,
        snapshots: [AccountSnapshot],
        windowDeltas: [QuotaWindowDelta],
        balances: [BalanceAccountSnapshot],
        hourlyToday: [TimeBucketUsage],
        dailyLast7Days: [TimeBucketUsage],
        fxRateCNY: Double? = nil
    ) {
        self.generatedAt = generatedAt
        self.hostName = hostName
        self.hero = hero
        self.snapshots = snapshots
        self.windowDeltas = windowDeltas
        self.balances = balances
        self.hourlyToday = hourlyToday
        self.dailyLast7Days = dailyLast7Days
        self.fxRateCNY = fxRateCNY
    }
}

public struct RemoteAnalyticsResponse: Codable, Equatable, Sendable {
    public let generatedAt: Date
    public let range: AnalyticsRange
    public let totals: UsageTotals
    public let series: [TimeBucketUsage]
    public let byAgent: [BreakdownItem]
    public let byModel: [BreakdownItem]
    public let byProvider: [BreakdownItem]
    public let topSessions: [SessionUsageRank]
    public let health: HealthMetrics
    public let subscriptionValues: [SubscriptionValueSummary]
    public let fxRateCNY: Double?

    public init(
        generatedAt: Date,
        range: AnalyticsRange,
        totals: UsageTotals,
        series: [TimeBucketUsage],
        byAgent: [BreakdownItem],
        byModel: [BreakdownItem],
        byProvider: [BreakdownItem],
        topSessions: [SessionUsageRank],
        health: HealthMetrics,
        subscriptionValues: [SubscriptionValueSummary],
        fxRateCNY: Double? = nil
    ) {
        self.generatedAt = generatedAt
        self.range = range
        self.totals = totals
        self.series = series
        self.byAgent = byAgent
        self.byModel = byModel
        self.byProvider = byProvider
        self.topSessions = topSessions
        self.health = health
        self.subscriptionValues = subscriptionValues
        self.fxRateCNY = fxRateCNY
    }
}

public enum AlertKind: String, Codable, Equatable, Sendable {
    case lowQuota
    case predictedExhaustion
    case dailyBudgetExceeded
    case highErrorRate
}

public struct AlertEvent: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let kind: AlertKind
    public let title: String
    public let body: String
    public let triggeredAt: Date
    public let dedupeKey: String

    public init(
        id: UUID = UUID(),
        kind: AlertKind,
        title: String,
        body: String,
        triggeredAt: Date,
        dedupeKey: String
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.body = body
        self.triggeredAt = triggeredAt
        self.dedupeKey = dedupeKey
    }
}

public enum WebhookAlertProvider: String, Codable, CaseIterable, Identifiable, Sendable {
    case bark
    case ntfy
    case genericJSON

    public var id: Self { self }
}

public struct WebhookAlertConfig: Codable, Equatable, Sendable {
    public var isEnabled: Bool
    public var provider: WebhookAlertProvider
    public var endpointURL: String
    public var lowQuotaThresholdPercent: Double
    public var dailyBudgetUSD: Double?
    public var errorRateThresholdPercent: Double
    public var errorRateMinCalls: Int

    public init(
        isEnabled: Bool = false,
        provider: WebhookAlertProvider = .bark,
        endpointURL: String = "",
        lowQuotaThresholdPercent: Double = 15.0,
        dailyBudgetUSD: Double? = nil,
        errorRateThresholdPercent: Double = 20.0,
        errorRateMinCalls: Int = 20
    ) {
        self.isEnabled = isEnabled
        self.provider = provider
        self.endpointURL = endpointURL
        self.lowQuotaThresholdPercent = lowQuotaThresholdPercent
        self.dailyBudgetUSD = dailyBudgetUSD
        self.errorRateThresholdPercent = errorRateThresholdPercent
        self.errorRateMinCalls = errorRateMinCalls
    }
}

/// Compact pairing payload shared between macOS Tide (QR code / copy) and iOS Tide App & Widgets.
/// Encodes as `tidepair:<base64url JSON>` so URL + Bearer token transfer in a single scan or paste.
public struct RemotePairingPayload: Codable, Equatable, Sendable {
    public let baseURL: String
    public let token: String

    public init(baseURL: String, token: String) {
        self.baseURL = Self.normalizeBaseURL(baseURL)
        self.token = token.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var isValid: Bool {
        !baseURL.isEmpty && !token.isEmpty && URL(string: baseURL)?.host != nil
    }

    public func encodedString() -> String {
        guard let data = try? JSONEncoder().encode(self) else { return "" }
        let b64 = data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return "tidepair:\(b64)"
    }

    public static func decode(from raw: String) -> RemotePairingPayload? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if trimmed.hasPrefix("tidepair:") {
            var b64 = String(trimmed.dropFirst("tidepair:".count))
                .replacingOccurrences(of: "-", with: "+")
                .replacingOccurrences(of: "_", with: "/")
            let rem = b64.count % 4
            if rem > 0 {
                b64 += String(repeating: "=", count: 4 - rem)
            }
            guard let data = Data(base64Encoded: b64),
                  let parsed = try? JSONDecoder().decode(RemotePairingPayload.self, from: data),
                  parsed.isValid else {
                return nil
            }
            return RemotePairingPayload(baseURL: parsed.baseURL, token: parsed.token)
        }

        if trimmed.hasPrefix("{"),
           let data = trimmed.data(using: .utf8),
           let parsed = try? JSONDecoder().decode(RemotePairingPayload.self, from: data),
           parsed.isValid {
            return RemotePairingPayload(baseURL: parsed.baseURL, token: parsed.token)
        }

        return nil
    }

    public static func normalizeBaseURL(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "" }
        if !text.contains("://") {
            let host = extractHost(fromAuthorityAndPath: text)
            if isLocalOrPrivateHost(host) {
                text = "http://\(text)"
            } else {
                text = "https://\(text)"
            }
        }
        while text.hasSuffix("/") {
            text.removeLast()
        }
        return text
    }

    private static func extractHost(fromAuthorityAndPath raw: String) -> String {
        let authority = raw.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? raw
        let trimmed = authority.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if trimmed.hasPrefix("[") {
            if let closing = trimmed.firstIndex(of: "]") {
                return String(trimmed[trimmed.index(after: trimmed.startIndex)..<closing])
            }
            return trimmed
        }
        if let colon = trimmed.lastIndex(of: ":"), trimmed.firstIndex(of: ":") == colon {
            return String(trimmed[..<colon])
        }
        return trimmed
    }

    private static func isLocalOrPrivateHost(_ host: String) -> Bool {
        guard !host.isEmpty else { return false }
        if host == "localhost" || host == "::1" || host.hasSuffix(".local") {
            return true
        }
        let parts = host.split(separator: ".")
        guard parts.count == 4 else { return false }
        let octets = parts.compactMap { UInt8($0) }
        guard octets.count == 4 else { return false }
        let a = octets[0]
        let b = octets[1]
        if a == 127 { return true }                       // 127.0.0.0/8 loopback
        if a == 10 { return true }                        // 10.0.0.0/8 RFC1918
        if a == 172 && (16...31).contains(b) { return true } // 172.16.0.0/12 RFC1918
        if a == 192 && b == 168 { return true }           // 192.168.0.0/16 RFC1918
        if a == 100 && (64...127).contains(b) { return true } // 100.64.0.0/10 CGNAT / Tailscale
        if a == 169 && b == 254 { return true }           // 169.254.0.0/16 link-local
        return false
    }
}

// MARK: - Heatmap & Shareable AI Bill Models

public struct HeatmapDayItem: Identifiable, Codable, Equatable, Sendable {
    public var id: String { dateKey }
    public let dateKey: String
    public let dayStart: Date
    public let costUSD: Double
    public let cacheSavingsUSD: Double
    public let totalTokens: Int
    public let calls: Int
    public let topModel: String?
    public let topAgent: String?

    public init(
        dateKey: String,
        dayStart: Date,
        costUSD: Double,
        cacheSavingsUSD: Double = 0,
        totalTokens: Int,
        calls: Int,
        topModel: String? = nil,
        topAgent: String? = nil
    ) {
        self.dateKey = dateKey
        self.dayStart = dayStart
        self.costUSD = costUSD
        self.cacheSavingsUSD = cacheSavingsUSD
        self.totalTokens = totalTokens
        self.calls = calls
        self.topModel = topModel
        self.topAgent = topAgent
    }
}

public struct RemoteHeatmapResponse: Codable, Equatable, Sendable {
    public let generatedAt: Date
    public let days: [HeatmapDayItem]
    public let activeDays: Int
    public let currentStreakDays: Int
    public let longestStreakDays: Int
    public let totalCostUSD: Double
    public let totalCacheSavingsUSD: Double
    public let totalTokens: Int
    public let maxDayCostUSD: Double
    public let fxRateCNY: Double?

    public init(
        generatedAt: Date,
        days: [HeatmapDayItem],
        activeDays: Int,
        currentStreakDays: Int,
        longestStreakDays: Int,
        totalCostUSD: Double,
        totalCacheSavingsUSD: Double,
        totalTokens: Int,
        maxDayCostUSD: Double,
        fxRateCNY: Double? = nil
    ) {
        self.generatedAt = generatedAt
        self.days = days
        self.activeDays = activeDays
        self.currentStreakDays = currentStreakDays
        self.longestStreakDays = longestStreakDays
        self.totalCostUSD = totalCostUSD
        self.totalCacheSavingsUSD = totalCacheSavingsUSD
        self.totalTokens = totalTokens
        self.maxDayCostUSD = maxDayCostUSD
        self.fxRateCNY = fxRateCNY
    }
}

public enum BillPeriodKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case daily
    case weekly

    public var id: Self { self }

    public var displayName: String {
        switch self {
        case .daily: "日账单"
        case .weekly: "周战报"
        }
    }
}

public struct BillFunFact: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let icon: String
    public let label: String
    public let value: String

    public init(id: String, icon: String, label: String, value: String) {
        self.id = id
        self.icon = icon
        self.label = label
        self.value = value
    }
}

public struct BillAgentBreakdown: Identifiable, Codable, Equatable, Sendable {
    public var id: String { name }
    public let name: String
    public let totals: UsageTotals
    public let shareOfCost: Double
    public let models: [BreakdownItem]

    public init(
        name: String,
        totals: UsageTotals,
        shareOfCost: Double,
        models: [BreakdownItem]
    ) {
        self.name = name
        self.totals = totals
        self.shareOfCost = shareOfCost
        self.models = models
    }
}

public struct RemoteBillResponse: Codable, Equatable, Sendable {
    public let generatedAt: Date
    public let periodKind: BillPeriodKind
    public let dateKey: String
    public let title: String
    public let subtitle: String
    public let receiptNumber: String
    public let totals: UsageTotals
    public let currentStreakDays: Int
    public let unpricedCalls: Int
    public let vsSevenDayRatio: Double?
    public let peakBucketLabel: String?
    public let peakBucketCostUSD: Double?
    public let series: [TimeBucketUsage]
    public let topModels: [BreakdownItem]
    public let topAgents: [BreakdownItem]
    public let topProviders: [BreakdownItem]
    public let agentBreakdowns: [BillAgentBreakdown]
    public let topSession: SessionUsageRank?
    public let personaTitle: String
    public let personaEmoji: String
    public let personaTagline: String
    public let funFacts: [BillFunFact]
    public let fxRateCNY: Double?

    public init(
        generatedAt: Date,
        periodKind: BillPeriodKind,
        dateKey: String,
        title: String,
        subtitle: String,
        receiptNumber: String,
        totals: UsageTotals,
        currentStreakDays: Int = 0,
        unpricedCalls: Int = 0,
        vsSevenDayRatio: Double? = nil,
        peakBucketLabel: String? = nil,
        peakBucketCostUSD: Double? = nil,
        series: [TimeBucketUsage] = [],
        topModels: [BreakdownItem] = [],
        topAgents: [BreakdownItem] = [],
        topProviders: [BreakdownItem] = [],
        agentBreakdowns: [BillAgentBreakdown] = [],
        topSession: SessionUsageRank? = nil,
        personaTitle: String,
        personaEmoji: String,
        personaTagline: String,
        funFacts: [BillFunFact] = [],
        fxRateCNY: Double? = nil
    ) {
        self.generatedAt = generatedAt
        self.periodKind = periodKind
        self.dateKey = dateKey
        self.title = title
        self.subtitle = subtitle
        self.receiptNumber = receiptNumber
        self.totals = totals
        self.currentStreakDays = currentStreakDays
        self.unpricedCalls = unpricedCalls
        self.vsSevenDayRatio = vsSevenDayRatio
        self.peakBucketLabel = peakBucketLabel
        self.peakBucketCostUSD = peakBucketCostUSD
        self.series = series
        self.topModels = topModels
        self.topAgents = topAgents
        self.topProviders = topProviders
        self.agentBreakdowns = agentBreakdowns
        self.topSession = topSession
        self.personaTitle = personaTitle
        self.personaEmoji = personaEmoji
        self.personaTagline = personaTagline
        self.funFacts = funFacts
        self.fxRateCNY = fxRateCNY
    }

    enum CodingKeys: String, CodingKey {
        case generatedAt, periodKind, dateKey, title, subtitle, receiptNumber, totals
        case currentStreakDays, unpricedCalls, vsSevenDayRatio
        case peakBucketLabel, peakBucketCostUSD, series
        case topModels, topAgents, topProviders, agentBreakdowns, topSession
        case personaTitle, personaEmoji, personaTagline, funFacts, fxRateCNY
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.generatedAt = try c.decode(Date.self, forKey: .generatedAt)
        self.periodKind = try c.decode(BillPeriodKind.self, forKey: .periodKind)
        self.dateKey = try c.decode(String.self, forKey: .dateKey)
        self.title = try c.decode(String.self, forKey: .title)
        self.subtitle = try c.decode(String.self, forKey: .subtitle)
        self.receiptNumber = try c.decode(String.self, forKey: .receiptNumber)
        let decodedTotals = try c.decode(UsageTotals.self, forKey: .totals)
        self.totals = decodedTotals
        self.currentStreakDays = try c.decodeIfPresent(Int.self, forKey: .currentStreakDays) ?? 0
        self.unpricedCalls = try c.decodeIfPresent(Int.self, forKey: .unpricedCalls)
            ?? max(0, decodedTotals.calls - decodedTotals.pricedCalls)
        self.vsSevenDayRatio = try c.decodeIfPresent(Double.self, forKey: .vsSevenDayRatio)
        self.peakBucketLabel = try c.decodeIfPresent(String.self, forKey: .peakBucketLabel)
        self.peakBucketCostUSD = try c.decodeIfPresent(Double.self, forKey: .peakBucketCostUSD)
        self.series = try c.decodeIfPresent([TimeBucketUsage].self, forKey: .series) ?? []
        self.topModels = try c.decodeIfPresent([BreakdownItem].self, forKey: .topModels) ?? []
        self.topAgents = try c.decodeIfPresent([BreakdownItem].self, forKey: .topAgents) ?? []
        self.topProviders = try c.decodeIfPresent([BreakdownItem].self, forKey: .topProviders) ?? []
        self.agentBreakdowns = try c.decodeIfPresent([BillAgentBreakdown].self, forKey: .agentBreakdowns) ?? []
        self.topSession = try c.decodeIfPresent(SessionUsageRank.self, forKey: .topSession)
        self.personaTitle = try c.decode(String.self, forKey: .personaTitle)
        self.personaEmoji = try c.decode(String.self, forKey: .personaEmoji)
        self.personaTagline = try c.decode(String.self, forKey: .personaTagline)
        self.funFacts = try c.decodeIfPresent([BillFunFact].self, forKey: .funFacts) ?? []
        self.fxRateCNY = try c.decodeIfPresent(Double.self, forKey: .fxRateCNY)
    }
}
