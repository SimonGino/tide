import Foundation

/// Mask at the reader boundary, before account data can enter a response or search index.
public enum AccountPrivacyMasker: Sendable {
    private static let publicLabels: Set<String> = [
        "speedbear", "claude", "codex", "openai", "anthropic", "google", "agy-tui",
        "antigravity", "gemini", "deepseek", "openrouter", "默认"
    ]

    public static func maskEmailOrAccount(_ raw: String?) -> String? {
        guard let label = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty else { return nil }
        if publicLabels.contains(label.lowercased()) { return label }
        if let at = label.firstIndex(of: "@") {
            let local = label[..<at].prefix(3).prefix { $0.isLetter || $0.isNumber }
            let domain = label[label.index(after: at)...]
            let suffix = domain.split(separator: ".").last ?? ""
            let valid = domain.contains(".") && (2...12).contains(suffix.count) && suffix.allSatisfy(\.isLetter)
            return String(local) + "***@***" + (valid ? "." + suffix : "")
        }
        if label.hasPrefix("sk-") {
            return "sk-***" + (label.count >= 14 ? String(label.suffix(4)) : "")
        }
        if label.hasPrefix("acct_") { return "acct_***" }
        if label.count == 1 { return "*" }
        return String(label.prefix(1)) + (label.count == 2 ? "*" : "***")
    }

    public static func strictHide(_ label: String?) -> String { "已隐藏账号" }
}

public enum LedgerPeriod: String, Codable, CaseIterable, Identifiable, Sendable {
    case today, last24h, day7, day30, all

    public var id: Self { self }
    public var displayName: String {
        switch self {
        case .today: "今天"
        case .last24h: "24h"
        case .day7: "7天"
        case .day30: "30天"
        case .all: "全部"
        }
    }
}

public enum LedgerStatusFilter: String, Codable, CaseIterable, Identifiable, Sendable {
    case all, errors, mismatch, fast

    public var id: Self { self }
}

public struct UsageLedgerRow: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let timestamp: Date
    public let agent: String
    public let provider: String
    public let accountLabel: String
    public let model: String
    public let servedModel: String?
    public let isModelMismatch: Bool
    public let effort: String?
    public let tierServed: String?
    public let isFast: Bool
    public let requestType: String?
    public let status: Int?
    public let upstreamStatus: Int?
    public let durationMs: Int?
    public let ttftMs: Int?
    public let flowMs: Int?
    public let firstReasoningMs: Int?
    public let inputTokens: Int
    public let outputTokens: Int
    public let cacheReadTokens: Int
    public let cacheWriteTokens: Int
    public let reasoningTokens: Int
    public let costUSD: Double
    public let cacheSavingsUSD: Double
    public let sessionID: String?
    public let routeID: Int64?
    public let stopReason: String?
    public let tokensPerSecond: Double?
    public let isError: Bool
    public let fastBolts: Int
    public let icon: String?

    public init(
        id: String,
        timestamp: Date,
        agent: String,
        provider: String,
        accountLabel: String,
        model: String,
        servedModel: String?,
        isModelMismatch: Bool,
        effort: String?,
        tierServed: String?,
        isFast: Bool,
        requestType: String?,
        status: Int?,
        upstreamStatus: Int?,
        durationMs: Int?,
        ttftMs: Int?,
        flowMs: Int?,
        firstReasoningMs: Int?,
        inputTokens: Int,
        outputTokens: Int,
        cacheReadTokens: Int,
        cacheWriteTokens: Int,
        reasoningTokens: Int,
        costUSD: Double,
        cacheSavingsUSD: Double,
        sessionID: String?,
        routeID: Int64?,
        stopReason: String?,
        tokensPerSecond: Double?,
        isError: Bool,
        fastBolts: Int = 0,
        icon: String? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.agent = agent
        self.provider = provider
        self.accountLabel = accountLabel
        self.model = model
        self.servedModel = servedModel
        self.isModelMismatch = isModelMismatch
        self.effort = effort
        self.tierServed = tierServed
        self.isFast = isFast
        self.requestType = requestType
        self.status = status
        self.upstreamStatus = upstreamStatus
        self.durationMs = durationMs
        self.ttftMs = ttftMs
        self.flowMs = flowMs
        self.firstReasoningMs = firstReasoningMs
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.cacheReadTokens = cacheReadTokens
        self.cacheWriteTokens = cacheWriteTokens
        self.reasoningTokens = reasoningTokens
        self.costUSD = costUSD
        self.cacheSavingsUSD = cacheSavingsUSD
        self.sessionID = sessionID
        self.routeID = routeID
        self.stopReason = stopReason
        self.tokensPerSecond = tokensPerSecond
        self.isError = isError
        self.fastBolts = tierServed?.lowercased().contains("ultra") == true ? 2 : (isFast ? 1 : fastBolts)
        self.icon = icon
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try c.decode(String.self, forKey: .id),
            timestamp: try c.decode(Date.self, forKey: .timestamp),
            agent: try c.decode(String.self, forKey: .agent),
            provider: try c.decode(String.self, forKey: .provider),
            accountLabel: try c.decode(String.self, forKey: .accountLabel),
            model: try c.decode(String.self, forKey: .model),
            servedModel: try c.decodeIfPresent(String.self, forKey: .servedModel),
            isModelMismatch: try c.decode(Bool.self, forKey: .isModelMismatch),
            effort: try c.decodeIfPresent(String.self, forKey: .effort),
            tierServed: try c.decodeIfPresent(String.self, forKey: .tierServed),
            isFast: try c.decode(Bool.self, forKey: .isFast),
            requestType: try c.decodeIfPresent(String.self, forKey: .requestType),
            status: try c.decodeIfPresent(Int.self, forKey: .status),
            upstreamStatus: try c.decodeIfPresent(Int.self, forKey: .upstreamStatus),
            durationMs: try c.decodeIfPresent(Int.self, forKey: .durationMs),
            ttftMs: try c.decodeIfPresent(Int.self, forKey: .ttftMs),
            flowMs: try c.decodeIfPresent(Int.self, forKey: .flowMs),
            firstReasoningMs: try c.decodeIfPresent(Int.self, forKey: .firstReasoningMs),
            inputTokens: try c.decode(Int.self, forKey: .inputTokens),
            outputTokens: try c.decode(Int.self, forKey: .outputTokens),
            cacheReadTokens: try c.decode(Int.self, forKey: .cacheReadTokens),
            cacheWriteTokens: try c.decode(Int.self, forKey: .cacheWriteTokens),
            reasoningTokens: try c.decode(Int.self, forKey: .reasoningTokens),
            costUSD: try c.decode(Double.self, forKey: .costUSD),
            cacheSavingsUSD: try c.decode(Double.self, forKey: .cacheSavingsUSD),
            sessionID: try c.decodeIfPresent(String.self, forKey: .sessionID),
            routeID: try c.decodeIfPresent(Int64.self, forKey: .routeID),
            stopReason: try c.decodeIfPresent(String.self, forKey: .stopReason),
            tokensPerSecond: try c.decodeIfPresent(Double.self, forKey: .tokensPerSecond),
            isError: try c.decode(Bool.self, forKey: .isError),
            fastBolts: try c.decodeIfPresent(Int.self, forKey: .fastBolts) ?? 0,
            icon: try c.decodeIfPresent(String.self, forKey: .icon)
        )
    }
}

public struct LedgerKPIs: Codable, Equatable, Sendable {
    public let totalCalls: Int
    public let errorCalls: Int
    public let errorRate: Double
    public let avgTTFTMs: Double?
    public let avgTokensPerSecond: Double?
    public let totalTokens: Int
    public let inputTokens: Int
    public let outputTokens: Int
    public let cacheReadTokens: Int
    public let cacheWriteTokens: Int
    public let totalCostUSD: Double
    public let cacheHitRate: Double?
    public let cacheSavingsUSD: Double
    public let servedMismatchCount: Int
    public let fastCalls: Int
    public let retriedCalls: Int

    public init(
        totalCalls: Int,
        errorCalls: Int,
        errorRate: Double,
        avgTTFTMs: Double?,
        avgTokensPerSecond: Double?,
        totalTokens: Int,
        inputTokens: Int = 0,
        outputTokens: Int = 0,
        cacheReadTokens: Int = 0,
        cacheWriteTokens: Int = 0,
        totalCostUSD: Double,
        cacheHitRate: Double?,
        cacheSavingsUSD: Double,
        servedMismatchCount: Int,
        fastCalls: Int,
        retriedCalls: Int = 0
    ) {
        self.totalCalls = totalCalls
        self.errorCalls = errorCalls
        self.errorRate = errorRate
        self.avgTTFTMs = avgTTFTMs
        self.avgTokensPerSecond = avgTokensPerSecond
        self.totalTokens = totalTokens
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.cacheReadTokens = cacheReadTokens
        self.cacheWriteTokens = cacheWriteTokens
        self.totalCostUSD = totalCostUSD
        self.cacheHitRate = cacheHitRate
        self.cacheSavingsUSD = cacheSavingsUSD
        self.servedMismatchCount = servedMismatchCount
        self.fastCalls = fastCalls
        self.retriedCalls = retriedCalls
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            totalCalls: try c.decode(Int.self, forKey: .totalCalls),
            errorCalls: try c.decode(Int.self, forKey: .errorCalls),
            errorRate: try c.decode(Double.self, forKey: .errorRate),
            avgTTFTMs: try c.decodeIfPresent(Double.self, forKey: .avgTTFTMs),
            avgTokensPerSecond: try c.decodeIfPresent(Double.self, forKey: .avgTokensPerSecond),
            totalTokens: try c.decode(Int.self, forKey: .totalTokens),
            inputTokens: try c.decodeIfPresent(Int.self, forKey: .inputTokens) ?? 0,
            outputTokens: try c.decodeIfPresent(Int.self, forKey: .outputTokens) ?? 0,
            cacheReadTokens: try c.decodeIfPresent(Int.self, forKey: .cacheReadTokens) ?? 0,
            cacheWriteTokens: try c.decodeIfPresent(Int.self, forKey: .cacheWriteTokens) ?? 0,
            totalCostUSD: try c.decode(Double.self, forKey: .totalCostUSD),
            cacheHitRate: try c.decodeIfPresent(Double.self, forKey: .cacheHitRate),
            cacheSavingsUSD: try c.decode(Double.self, forKey: .cacheSavingsUSD),
            servedMismatchCount: try c.decode(Int.self, forKey: .servedMismatchCount),
            fastCalls: try c.decode(Int.self, forKey: .fastCalls),
            retriedCalls: try c.decodeIfPresent(Int.self, forKey: .retriedCalls) ?? 0
        )
    }
}

public struct LedgerFilterOptions: Codable, Equatable, Sendable {
    public let agents: [String]
    public let models: [String]
    public let providers: [String]

    public init(agents: [String], models: [String], providers: [String]) {
        self.agents = agents
        self.models = models
        self.providers = providers
    }
}

public struct RemoteLedgerResponse: Codable, Equatable, Sendable {
    public let generatedAt: Date
    public let period: LedgerPeriod
    public let kpis: LedgerKPIs
    public let filters: LedgerFilterOptions
    public let rows: [UsageLedgerRow]
    public let totalMatched: Int
    public let fxRateCNY: Double?

    public init(
        generatedAt: Date,
        period: LedgerPeriod,
        kpis: LedgerKPIs,
        filters: LedgerFilterOptions,
        rows: [UsageLedgerRow],
        totalMatched: Int,
        fxRateCNY: Double?
    ) {
        self.generatedAt = generatedAt
        self.period = period
        self.kpis = kpis
        self.filters = filters
        self.rows = rows
        self.totalMatched = totalMatched
        self.fxRateCNY = fxRateCNY
    }
}

public struct QuotaHistoryPoint: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let recordedAt: Date
    public let remainingPercent: Double
    public let resetsAt: Date?

    public init(id: String, recordedAt: Date, remainingPercent: Double, resetsAt: Date?) {
        self.id = id
        self.recordedAt = recordedAt
        self.remainingPercent = remainingPercent
        self.resetsAt = resetsAt
    }
}

public struct QuotaHistorySeries: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let provider: String
    public let accountLabel: String
    public let windowLabel: String
    public let source: String
    public let points: [QuotaHistoryPoint]

    public init(
        id: String,
        provider: String,
        accountLabel: String,
        windowLabel: String,
        source: String,
        points: [QuotaHistoryPoint]
    ) {
        self.id = id
        self.provider = provider
        self.accountLabel = accountLabel
        self.windowLabel = windowLabel
        self.source = source
        self.points = points
    }
}

public struct RemoteQuotaHistoryResponse: Codable, Equatable, Sendable {
    public let generatedAt: Date
    public let days: Int
    public let series: [QuotaHistorySeries]

    public init(generatedAt: Date, days: Int, series: [QuotaHistorySeries]) {
        self.generatedAt = generatedAt
        self.days = days
        self.series = series
    }
}

public struct RecapBusiestDay: Codable, Equatable, Sendable {
    public let dateKey: String
    public let calls: Int
    public let totalTokens: Int
    public let costUSD: Double

    public init(dateKey: String, calls: Int, totalTokens: Int, costUSD: Double) {
        self.dateKey = dateKey
        self.calls = calls
        self.totalTokens = totalTokens
        self.costUSD = costUSD
    }
}

public struct RecapRankItem: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let calls: Int
    public let totalTokens: Int
    public let costUSD: Double
    public let shareOfTokens: Double

    public init(
        id: String,
        name: String,
        calls: Int,
        totalTokens: Int,
        costUSD: Double,
        shareOfTokens: Double
    ) {
        self.id = id
        self.name = name
        self.calls = calls
        self.totalTokens = totalTokens
        self.costUSD = costUSD
        self.shareOfTokens = shareOfTokens
    }
}

public struct RemoteRecapResponse: Codable, Equatable, Sendable {
    public let generatedAt: Date
    public let year: Int
    public let availableYears: [Int]
    public let fromDate: String?
    public let toDate: String?
    public let totalCalls: Int
    public let totalTokens: Int
    public let inputTokens: Int
    public let outputTokens: Int
    public let cacheReadTokens: Int
    public let cacheWriteTokens: Int
    public let reasoningTokens: Int
    public let costUSD: Double
    public let cacheSavingsUSD: Double
    public let activeDays: Int
    public let busiestDay: RecapBusiestDay?
    public let topModels: [RecapRankItem]
    public let topAgents: [RecapRankItem]
    public let topProviders: [RecapRankItem]
    public let fxRateCNY: Double?

    public init(
        generatedAt: Date,
        year: Int,
        availableYears: [Int],
        fromDate: String?,
        toDate: String?,
        totalCalls: Int,
        totalTokens: Int,
        inputTokens: Int,
        outputTokens: Int,
        cacheReadTokens: Int,
        cacheWriteTokens: Int,
        reasoningTokens: Int,
        costUSD: Double,
        cacheSavingsUSD: Double,
        activeDays: Int,
        busiestDay: RecapBusiestDay?,
        topModels: [RecapRankItem],
        topAgents: [RecapRankItem],
        topProviders: [RecapRankItem],
        fxRateCNY: Double?
    ) {
        self.generatedAt = generatedAt
        self.year = year
        self.availableYears = availableYears
        self.fromDate = fromDate
        self.toDate = toDate
        self.totalCalls = totalCalls
        self.totalTokens = totalTokens
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.cacheReadTokens = cacheReadTokens
        self.cacheWriteTokens = cacheWriteTokens
        self.reasoningTokens = reasoningTokens
        self.costUSD = costUSD
        self.cacheSavingsUSD = cacheSavingsUSD
        self.activeDays = activeDays
        self.busiestDay = busiestDay
        self.topModels = topModels
        self.topAgents = topAgents
        self.topProviders = topProviders
        self.fxRateCNY = fxRateCNY
    }
}

public struct ContextPromptItem: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let tag: String?
    public let tokens: Int
    public let count: Int?

    public init(id: String, name: String, tag: String? = nil, tokens: Int, count: Int? = nil) {
        self.id = id
        self.name = name
        self.tag = tag
        self.tokens = tokens
        self.count = count
    }
}

public struct ContextPartShare: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let kind: String
    public let tokens: Int
    public let share: Double
    public let items: [ContextPromptItem]

    public init(id: String, kind: String, tokens: Int, share: Double, items: [ContextPromptItem] = []) {
        self.id = id
        self.kind = kind
        self.tokens = tokens
        self.share = share
        self.items = items
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try c.decode(String.self, forKey: .id), kind: try c.decode(String.self, forKey: .kind),
            tokens: try c.decode(Int.self, forKey: .tokens), share: try c.decode(Double.self, forKey: .share),
            items: try c.decodeIfPresent([ContextPromptItem].self, forKey: .items) ?? []
        )
    }
}

public struct ContextAgentSummary: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let agent: String
    public let sampleCount: Int
    public let avgPromptTokens: Int
    public let maxPromptTokens: Int
    public let windowSize: Int
    public let avgFillRatio: Double
    public let avgTurns: Double
    public let parts: [ContextPartShare]

    public init(
        id: String,
        agent: String,
        sampleCount: Int,
        avgPromptTokens: Int,
        maxPromptTokens: Int,
        windowSize: Int,
        avgFillRatio: Double,
        avgTurns: Double,
        parts: [ContextPartShare]
    ) {
        self.id = id
        self.agent = agent
        self.sampleCount = sampleCount
        self.avgPromptTokens = avgPromptTokens
        self.maxPromptTokens = maxPromptTokens
        self.windowSize = windowSize
        self.avgFillRatio = avgFillRatio
        self.avgTurns = avgTurns
        self.parts = parts
    }
}

public struct RemoteContextOverviewResponse: Codable, Equatable, Sendable {
    public let generatedAt: Date
    public let date: String
    public let totalSamples: Int
    public let agents: [ContextAgentSummary]

    public init(generatedAt: Date, date: String, totalSamples: Int, agents: [ContextAgentSummary]) {
        self.generatedAt = generatedAt
        self.date = date
        self.totalSamples = totalSamples
        self.agents = agents
    }
}

public struct RoutingGroupInfo: Codable, Equatable, Sendable {
    public let id: String
    public let ref: String?
    public let name: String
    public let routing: String?
    public let affinity: String?
    public let isAuto: Bool
    public let members: [String]

    public init(
        id: String,
        ref: String?,
        name: String,
        routing: String?,
        affinity: String?,
        isAuto: Bool,
        members: [String]
    ) {
        self.id = id
        self.ref = ref
        self.name = name
        self.routing = routing
        self.affinity = affinity
        self.isAuto = isAuto
        self.members = members
    }
}

public struct RoutingAffinityInfo: Codable, Equatable, Sendable {
    public let mode: String?
    public let turn: Int?
    public let within: Bool?
    public let last: String?
    public let kept: Bool?
    public let why: String?
    public let cacheRead: Int?
    public let cacheWrite: Int?

    public init(
        mode: String?,
        turn: Int?,
        within: Bool?,
        last: String?,
        kept: Bool?,
        why: String?,
        cacheRead: Int?,
        cacheWrite: Int?
    ) {
        self.mode = mode
        self.turn = turn
        self.within = within
        self.last = last
        self.kept = kept
        self.why = why
        self.cacheRead = cacheRead
        self.cacheWrite = cacheWrite
    }
}

public struct RoutingCandidate: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let provider: String
    public let name: String
    public let accountLabel: String?
    public let kind: String?
    public let plan: String?
    public let model: String?
    public let routing: String?
    public let usedPercent: Double?
    public let usedWindow: String?
    public let weekLow: Bool
    public let isFallback: Bool
    public let renewsAt: Date?
    public let icon: String?
    public let isFast: Bool
    public let isUltra: Bool
    public let isResting: Bool
    public let restReason: String?
    public let isAside: Bool
    public let why: String?
    public let balanceText: String?
    public let contextWindow: Int?
    public let lateTps: Double?
    public let amount: Double?
    public let limit: Double?
    public let unit: String?
    public let dueAt: Date?

    public init(
        id: String,
        provider: String,
        name: String,
        accountLabel: String?,
        kind: String?,
        plan: String?,
        model: String?,
        routing: String?,
        usedPercent: Double?,
        usedWindow: String?,
        weekLow: Bool,
        isFallback: Bool,
        renewsAt: Date?,
        icon: String? = nil,
        isFast: Bool = false,
        isUltra: Bool = false,
        isResting: Bool = false,
        restReason: String? = nil,
        isAside: Bool = false,
        why: String? = nil,
        balanceText: String? = nil,
        contextWindow: Int? = nil,
        lateTps: Double? = nil,
        amount: Double? = nil,
        limit: Double? = nil,
        unit: String? = nil,
        dueAt: Date? = nil
    ) {
        self.id = id
        self.provider = provider
        self.name = name
        self.accountLabel = accountLabel
        self.kind = kind
        self.plan = plan
        self.model = model
        self.routing = routing
        self.usedPercent = usedPercent
        self.usedWindow = usedWindow
        self.weekLow = weekLow
        self.isFallback = isFallback
        self.renewsAt = renewsAt
        self.icon = icon
        self.isFast = isFast
        self.isUltra = isUltra
        self.isResting = isResting
        self.restReason = restReason
        self.isAside = isAside
        self.why = why
        self.balanceText = balanceText
        self.contextWindow = contextWindow
        self.lateTps = lateTps
        self.amount = amount
        self.limit = limit
        self.unit = unit
        self.dueAt = dueAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try c.decode(String.self, forKey: .id),
            provider: try c.decode(String.self, forKey: .provider),
            name: try c.decode(String.self, forKey: .name),
            accountLabel: try c.decodeIfPresent(String.self, forKey: .accountLabel),
            kind: try c.decodeIfPresent(String.self, forKey: .kind),
            plan: try c.decodeIfPresent(String.self, forKey: .plan),
            model: try c.decodeIfPresent(String.self, forKey: .model),
            routing: try c.decodeIfPresent(String.self, forKey: .routing),
            usedPercent: try c.decodeIfPresent(Double.self, forKey: .usedPercent),
            usedWindow: try c.decodeIfPresent(String.self, forKey: .usedWindow),
            weekLow: try c.decode(Bool.self, forKey: .weekLow),
            isFallback: try c.decode(Bool.self, forKey: .isFallback),
            renewsAt: try c.decodeIfPresent(Date.self, forKey: .renewsAt),
            icon: try c.decodeIfPresent(String.self, forKey: .icon),
            isFast: try c.decodeIfPresent(Bool.self, forKey: .isFast) ?? false,
            isUltra: try c.decodeIfPresent(Bool.self, forKey: .isUltra) ?? false,
            isResting: try c.decodeIfPresent(Bool.self, forKey: .isResting) ?? false,
            restReason: try c.decodeIfPresent(String.self, forKey: .restReason),
            isAside: try c.decodeIfPresent(Bool.self, forKey: .isAside) ?? false,
            why: try c.decodeIfPresent(String.self, forKey: .why),
            balanceText: try c.decodeIfPresent(String.self, forKey: .balanceText),
            contextWindow: try c.decodeIfPresent(Int.self, forKey: .contextWindow),
            lateTps: try c.decodeIfPresent(Double.self, forKey: .lateTps),
            amount: try c.decodeIfPresent(Double.self, forKey: .amount),
            limit: try c.decodeIfPresent(Double.self, forKey: .limit),
            unit: try c.decodeIfPresent(String.self, forKey: .unit),
            dueAt: try c.decodeIfPresent(Date.self, forKey: .dueAt)
        )
    }
}

public struct RoutingAttempt: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let candidateID: String
    public let model: String?
    public let servedModel: String?
    public let effort: String?
    public let startedAt: Date?
    public let done: Bool
    public let status: Int?
    public let durationMs: Int?
    public let ttftMs: Int?
    public let firstTextMs: Int?
    public let firstReasoningMs: Int?
    public let flowMs: Int?
    public let error: String?

    public init(
        id: String,
        candidateID: String,
        model: String?,
        servedModel: String?,
        effort: String?,
        startedAt: Date?,
        done: Bool,
        status: Int?,
        durationMs: Int?,
        ttftMs: Int?,
        firstTextMs: Int?,
        firstReasoningMs: Int?,
        flowMs: Int?,
        error: String?
    ) {
        self.id = id
        self.candidateID = candidateID
        self.model = model
        self.servedModel = servedModel
        self.effort = effort
        self.startedAt = startedAt
        self.done = done
        self.status = status
        self.durationMs = durationMs
        self.ttftMs = ttftMs
        self.firstTextMs = firstTextMs
        self.firstReasoningMs = firstReasoningMs
        self.flowMs = flowMs
        self.error = error
    }
}

public struct RoutingPromptSummary: Codable, Equatable, Sendable {
    public let window: Int?
    public let tokens: Int?
    public let turns: Int?
    public let parts: [ContextPartShare]
    public let counted: Bool?
    public let held: Bool?

    public init(
        window: Int?, tokens: Int?, turns: Int?, parts: [ContextPartShare],
        counted: Bool? = nil, held: Bool? = nil
    ) {
        self.window = window
        self.tokens = tokens
        self.turns = turns
        self.parts = parts
        self.counted = counted
        self.held = held
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            window: try c.decodeIfPresent(Int.self, forKey: .window),
            tokens: try c.decodeIfPresent(Int.self, forKey: .tokens),
            turns: try c.decodeIfPresent(Int.self, forKey: .turns),
            parts: try c.decode([ContextPartShare].self, forKey: .parts),
            counted: try c.decodeIfPresent(Bool.self, forKey: .counted),
            held: try c.decodeIfPresent(Bool.self, forKey: .held)
        )
    }
}

public struct RoutingMaskedSummary: Codable, Equatable, Sendable {
    public let count: Int
    public let distinctCount: Int
    public let kinds: [String: Int]

    public init(count: Int, distinctCount: Int, kinds: [String: Int]) {
        self.count = count
        self.distinctCount = distinctCount
        self.kinds = kinds
    }
}

public struct RoutingRecord: Identifiable, Codable, Equatable, Sendable {
    public let id: Int64
    public let timestamp: Date
    public let agent: String
    public let provider: String?
    public let sessionID: String?
    public let folder: String?
    public let model: String?
    public let servedModel: String?
    public let isModelMismatch: Bool
    public let effort: String?
    public let group: RoutingGroupInfo?
    public let affinity: RoutingAffinityInfo?
    public let candidates: [RoutingCandidate]
    public let attempts: [RoutingAttempt]
    public let prompt: RoutingPromptSummary?
    public let masked: RoutingMaskedSummary?
    public let done: Bool
    public let status: Int?
    public let durationMs: Int?
    public let ttftMs: Int?
    public let flowMs: Int?
    public let inputTokens: Int
    public let outputTokens: Int
    public let cacheReadTokens: Int
    public let cacheWriteTokens: Int
    public let reasoningTokens: Int
    public let costUSD: Double
    public let cacheSavingsUSD: Double
    public let isRerouted: Bool
    public let isError: Bool
    public let tokensPerSecond: Double?
    public let sessionTitle: String?
    public let movedTo: String?
    public let movedWhy: String?
    public let isPending: Bool
    public let fastBolts: Int
    public let icon: String?

    public init(
        id: Int64,
        timestamp: Date,
        agent: String,
        provider: String?,
        sessionID: String?,
        folder: String?,
        model: String?,
        servedModel: String?,
        isModelMismatch: Bool,
        effort: String?,
        group: RoutingGroupInfo?,
        affinity: RoutingAffinityInfo?,
        candidates: [RoutingCandidate],
        attempts: [RoutingAttempt],
        prompt: RoutingPromptSummary?,
        masked: RoutingMaskedSummary?,
        done: Bool,
        status: Int?,
        durationMs: Int?,
        ttftMs: Int?,
        flowMs: Int?,
        inputTokens: Int,
        outputTokens: Int,
        cacheReadTokens: Int,
        cacheWriteTokens: Int,
        reasoningTokens: Int,
        costUSD: Double,
        cacheSavingsUSD: Double,
        isRerouted: Bool,
        isError: Bool,
        tokensPerSecond: Double?,
        sessionTitle: String? = nil,
        movedTo: String? = nil,
        movedWhy: String? = nil,
        isPending: Bool = false,
        fastBolts: Int = 0,
        icon: String? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.agent = agent
        self.provider = provider
        self.sessionID = sessionID
        self.folder = folder
        self.model = model
        self.servedModel = servedModel
        self.isModelMismatch = isModelMismatch
        self.effort = effort
        self.group = group
        self.affinity = affinity
        self.candidates = candidates
        self.attempts = attempts
        self.prompt = prompt
        self.masked = masked
        self.done = done
        self.status = status
        self.durationMs = durationMs
        self.ttftMs = ttftMs
        self.flowMs = flowMs
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.cacheReadTokens = cacheReadTokens
        self.cacheWriteTokens = cacheWriteTokens
        self.reasoningTokens = reasoningTokens
        self.costUSD = costUSD
        self.cacheSavingsUSD = cacheSavingsUSD
        self.isRerouted = isRerouted
        self.isError = isError
        self.tokensPerSecond = tokensPerSecond
        self.sessionTitle = sessionTitle
        self.movedTo = movedTo
        self.movedWhy = movedWhy
        self.isPending = !done || isPending
        self.fastBolts = fastBolts
        self.icon = icon
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try c.decode(Int64.self, forKey: .id),
            timestamp: try c.decode(Date.self, forKey: .timestamp),
            agent: try c.decode(String.self, forKey: .agent),
            provider: try c.decodeIfPresent(String.self, forKey: .provider),
            sessionID: try c.decodeIfPresent(String.self, forKey: .sessionID),
            folder: try c.decodeIfPresent(String.self, forKey: .folder),
            model: try c.decodeIfPresent(String.self, forKey: .model),
            servedModel: try c.decodeIfPresent(String.self, forKey: .servedModel),
            isModelMismatch: try c.decode(Bool.self, forKey: .isModelMismatch),
            effort: try c.decodeIfPresent(String.self, forKey: .effort),
            group: try c.decodeIfPresent(RoutingGroupInfo.self, forKey: .group),
            affinity: try c.decodeIfPresent(RoutingAffinityInfo.self, forKey: .affinity),
            candidates: try c.decode([RoutingCandidate].self, forKey: .candidates),
            attempts: try c.decode([RoutingAttempt].self, forKey: .attempts),
            prompt: try c.decodeIfPresent(RoutingPromptSummary.self, forKey: .prompt),
            masked: try c.decodeIfPresent(RoutingMaskedSummary.self, forKey: .masked),
            done: try c.decode(Bool.self, forKey: .done),
            status: try c.decodeIfPresent(Int.self, forKey: .status),
            durationMs: try c.decodeIfPresent(Int.self, forKey: .durationMs),
            ttftMs: try c.decodeIfPresent(Int.self, forKey: .ttftMs),
            flowMs: try c.decodeIfPresent(Int.self, forKey: .flowMs),
            inputTokens: try c.decode(Int.self, forKey: .inputTokens),
            outputTokens: try c.decode(Int.self, forKey: .outputTokens),
            cacheReadTokens: try c.decode(Int.self, forKey: .cacheReadTokens),
            cacheWriteTokens: try c.decode(Int.self, forKey: .cacheWriteTokens),
            reasoningTokens: try c.decode(Int.self, forKey: .reasoningTokens),
            costUSD: try c.decode(Double.self, forKey: .costUSD),
            cacheSavingsUSD: try c.decode(Double.self, forKey: .cacheSavingsUSD),
            isRerouted: try c.decode(Bool.self, forKey: .isRerouted),
            isError: try c.decode(Bool.self, forKey: .isError),
            tokensPerSecond: try c.decodeIfPresent(Double.self, forKey: .tokensPerSecond),
            sessionTitle: try c.decodeIfPresent(String.self, forKey: .sessionTitle),
            movedTo: try c.decodeIfPresent(String.self, forKey: .movedTo),
            movedWhy: try c.decodeIfPresent(String.self, forKey: .movedWhy),
            isPending: try c.decodeIfPresent(Bool.self, forKey: .isPending) ?? false,
            fastBolts: try c.decodeIfPresent(Int.self, forKey: .fastBolts) ?? 0,
            icon: try c.decodeIfPresent(String.self, forKey: .icon)
        )
    }
}

public extension RoutingRecord {
    static func liveOrder(_ lhs: Self, _ rhs: Self) -> Bool {
        lhs.isPending != rhs.isPending ? lhs.isPending : lhs.id > rhs.id
    }
}

public struct RoutingStageStats: Codable, Equatable, Sendable {
    public let totalCount: Int
    public let reroutedCount: Int
    public let errorCount: Int

    public init(totalCount: Int, reroutedCount: Int, errorCount: Int) {
        self.totalCount = totalCount
        self.reroutedCount = reroutedCount
        self.errorCount = errorCount
    }
}

public struct RemoteRoutingResponse: Codable, Equatable, Sendable {
    public let generatedAt: Date
    public let selectedDate: String
    public let isToday: Bool
    public let availableDates: [String]
    public let latestID: Int64
    public let stats: RoutingStageStats
    public let routes: [RoutingRecord]
    public let fxRateCNY: Double?
    public let liveSource: String
    public let traceSeq: Int64?
    public let gatewayAddress: String?

    /// Only the visible rows are incremental. All day-level metadata belongs to the server.
    public func mergingIncrement(from previous: Self, limit: Int) -> Self {
        guard selectedDate == previous.selectedDate, isToday == previous.isToday,
              latestID >= previous.latestID, liveSource == previous.liveSource,
              (traceSeq ?? 0) >= (previous.traceSeq ?? 0) else { return self }
        var rows: [Int64: RoutingRecord] = [:]
        for route in previous.routes { rows[route.id] = route }
        for route in routes { rows[route.id] = route }
        return Self(
            generatedAt: generatedAt, selectedDate: selectedDate, isToday: isToday, availableDates: availableDates,
            latestID: latestID, stats: stats,
            routes: Array(rows.values.sorted(by: RoutingRecord.liveOrder).prefix(max(0, limit))),
            fxRateCNY: fxRateCNY, liveSource: liveSource, traceSeq: traceSeq, gatewayAddress: gatewayAddress
        )
    }

    public init(
        generatedAt: Date,
        selectedDate: String,
        isToday: Bool,
        availableDates: [String],
        latestID: Int64,
        stats: RoutingStageStats,
        routes: [RoutingRecord],
        fxRateCNY: Double?,
        liveSource: String = "jsonl",
        traceSeq: Int64? = nil,
        gatewayAddress: String? = nil
    ) {
        self.generatedAt = generatedAt
        self.selectedDate = selectedDate
        self.isToday = isToday
        self.availableDates = availableDates
        self.latestID = latestID
        self.stats = stats
        self.routes = routes
        self.fxRateCNY = fxRateCNY
        self.liveSource = liveSource
        self.traceSeq = traceSeq
        self.gatewayAddress = gatewayAddress
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            generatedAt: try c.decode(Date.self, forKey: .generatedAt),
            selectedDate: try c.decode(String.self, forKey: .selectedDate),
            isToday: try c.decode(Bool.self, forKey: .isToday),
            availableDates: try c.decode([String].self, forKey: .availableDates),
            latestID: try c.decode(Int64.self, forKey: .latestID),
            stats: try c.decode(RoutingStageStats.self, forKey: .stats),
            routes: try c.decode([RoutingRecord].self, forKey: .routes),
            fxRateCNY: try c.decodeIfPresent(Double.self, forKey: .fxRateCNY),
            liveSource: try c.decodeIfPresent(String.self, forKey: .liveSource) ?? "jsonl",
            traceSeq: try c.decodeIfPresent(Int64.self, forKey: .traceSeq),
            gatewayAddress: try c.decodeIfPresent(String.self, forKey: .gatewayAddress)
        )
    }
}
