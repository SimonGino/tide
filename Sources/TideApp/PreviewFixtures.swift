import Foundation
import TideCore

enum PreviewFixtures {
    static func multiAccountSnapshots(now: Date = Date()) -> [AccountSnapshot] {
        [
            AccountSnapshot(
                accountID: UUID(uuidString: "11111111-1111-1111-1111-111111111111")!,
                provider: .claude,
                alias: "主力",
                source: .systemDefault,
                isActive: true,
                state: .loaded(QuotaPayload(
                    planBadge: "Max",
                    windows: [
                        QuotaWindow(id: "5h", label: "5h", remainingPercent: 9, resetsAt: now.addingTimeInterval(68 * 60)),
                        QuotaWindow(id: "7d", label: "7d", remainingPercent: 7, resetsAt: now.addingTimeInterval((2 * 24 + 14) * 3600)),
                        QuotaWindow(id: "7d-fable", label: "7d · Fable", remainingPercent: 61, resetsAt: now.addingTimeInterval((2 * 24 + 14) * 3600))
                    ],
                    fetchedAt: now
                ))
            ),
            AccountSnapshot(
                accountID: UUID(uuidString: "11111111-1111-1111-1111-111111111112")!,
                provider: .claude,
                alias: "备用",
                source: .isolatedProfile(path: "~/.config/tide/profiles/claude-alt"),
                isActive: false,
                state: .loaded(QuotaPayload(
                    planBadge: "Max",
                    windows: [
                        QuotaWindow(id: "5h", label: "5h", remainingPercent: 92, resetsAt: now.addingTimeInterval((4 * 60 + 50) * 60)),
                        QuotaWindow(id: "7d", label: "7d", remainingPercent: 78, resetsAt: now.addingTimeInterval((5 * 24 + 3) * 3600)),
                        QuotaWindow(id: "7d-fable", label: "7d · Fable", remainingPercent: 100, resetsAt: now.addingTimeInterval((5 * 24 + 3) * 3600))
                    ],
                    fetchedAt: now
                ))
            ),
            AccountSnapshot(
                accountID: UUID(uuidString: "22222222-2222-2222-2222-222222222221")!,
                provider: .antigravity,
                alias: "默认",
                source: .systemDefault,
                isActive: true,
                state: .loaded(QuotaPayload(
                    planBadge: "AI Ultra",
                    windows: [
                        QuotaWindow(id: "g-5h", label: "Gemini · 5h", remainingPercent: 99, resetsAt: now.addingTimeInterval(57 * 60)),
                        QuotaWindow(id: "g-7d", label: "Gemini · 7d", remainingPercent: 2, resetsAt: now.addingTimeInterval((9 * 60 + 8) * 60)),
                        QuotaWindow(id: "c-5h", label: "Claude · 5h", remainingPercent: 100, resetsAt: nil),
                        QuotaWindow(id: "c-7d", label: "Claude · 7d", remainingPercent: 100, resetsAt: nil)
                    ],
                    fetchedAt: now
                ))
            ),
            AccountSnapshot(
                accountID: UUID(uuidString: "33333333-3333-3333-3333-333333333331")!,
                provider: .codex,
                alias: "主力",
                source: .systemDefault,
                isActive: true,
                state: .loaded(QuotaPayload(
                    planBadge: "Pro",
                    windows: [
                        QuotaWindow(id: "5h", label: "5h", remainingPercent: 93, resetsAt: now.addingTimeInterval((2 * 60 + 11) * 60)),
                        QuotaWindow(id: "7d", label: "7d", remainingPercent: 83, resetsAt: now.addingTimeInterval((6 * 24 + 13) * 3600))
                    ],
                    fetchedAt: now
                ))
            ),
            AccountSnapshot(
                accountID: UUID(uuidString: "33333333-3333-3333-3333-333333333332")!,
                provider: .codex,
                alias: "公司",
                source: .appKeychain(slotID: "codex-work"),
                isActive: false,
                state: .loaded(QuotaPayload(
                    planBadge: "Plus",
                    windows: [
                        QuotaWindow(id: "5h", label: "5h", remainingPercent: 14, resetsAt: now.addingTimeInterval(42 * 60)),
                        QuotaWindow(id: "7d", label: "7d", remainingPercent: 46, resetsAt: now.addingTimeInterval((3 * 24 + 2) * 3600))
                    ],
                    fetchedAt: now
                ))
            )
        ]
    }

    static func overflowSnapshots(now: Date) -> [AccountSnapshot] {
        let extras = ["团队", "测试", "个人", "项目", "工作"].enumerated().map { index, alias in
            AccountSnapshot(
                accountID: UUID(), provider: .claude, alias: alias,
                source: .isolatedProfile(path: "~/tide-demo/\(index)"),
                state: .loaded(QuotaPayload(
                    planBadge: "Pro",
                    windows: [
                        QuotaWindow(id: "5h", label: "5h", remainingPercent: Double(80 - 9 * index)),
                        QuotaWindow(id: "7d", label: "7d", remainingPercent: Double(67 - 12 * index))
                    ],
                    fetchedAt: now
                ))
            )
        }
        return multiAccountSnapshots(now: now) + extras
    }

    // MARK: - Read-Only Observability Demo Data (2A-masked)

    private static func maskedDemoAccounts() -> [String] {
        ["sim***@***.me", "work***@***.me", "默认", "studio***@***.me"]
    }

    static func demoRoutingResponse(now: Date = Date()) -> RemoteRoutingResponse {
        let accounts = maskedDemoAccounts()
        let todayKey: String = {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyy-MM-dd"
            return f.string(from: now)
        }()
        let candidates = [
            RoutingCandidate(
                id: "c-claude-main", provider: "Claude", name: "Claude", accountLabel: accounts[0],
                kind: "subscription", plan: "Max", model: "claude-opus-5-5", routing: "primary",
                usedPercent: 91, usedWindow: "5h", weekLow: true, isFallback: false, renewsAt: now.addingTimeInterval(3 * 86400)
            ),
            RoutingCandidate(
                id: "c-claude-alt", provider: "Claude", name: "Claude", accountLabel: accounts[1],
                kind: "subscription", plan: "Max", model: "claude-opus-5-5", routing: "fallback",
                usedPercent: 8, usedWindow: "5h", weekLow: false, isFallback: true, renewsAt: now.addingTimeInterval(3 * 86400)
            )
        ]
        let group = RoutingGroupInfo(
            id: "claude-cli", ref: "claude", name: "Claude CLI", routing: "smart",
            affinity: "session", isAuto: true, members: [accounts[0], accounts[1]]
        )
        func prompt(_ total: Int, turns: Int, window: Int = 200_000) -> RoutingPromptSummary {
            func part(_ kind: String, _ percent: Int, _ name: String, tag: String? = nil, count: Int? = nil) -> ContextPartShare {
                let tokens = total * percent / 100
                let item = ContextPromptItem(id: "\(kind)-0", name: name, tag: tag, tokens: tokens, count: count)
                return ContextPartShare(id: kind, kind: kind, tokens: tokens, share: Double(percent) / 100, items: [item])
            }
            let parts = [
                part("system", 8, "系统指令"),
                part("tools", 17, "Xcode", tag: "mcp", count: 21),
                part("skills", 5, "code-review", tag: "skills"),
                part("memory", 4, "AGENTS.md", tag: "project"),
                part("files", 22, "Views/PopoverContentView.swift", tag: "read"),
                part("results", 14, "swift test", tag: "shell", count: 3),
                part("chat", 30, "对话轮次", tag: "turns", count: turns)
            ]
            return RoutingPromptSummary(window: window, tokens: total, turns: turns, parts: parts, counted: true, held: false)
        }
        let routes: [RoutingRecord] = [
            RoutingRecord(
                id: 1006, timestamp: now.addingTimeInterval(-480), agent: "Claude Code", provider: "Claude",
                sessionID: "sess-demo-7f3a9c21", folder: "tide", model: "claude-opus-5-5", servedModel: "claude-opus-5-5",
                isModelMismatch: false, effort: "high", group: group,
                affinity: RoutingAffinityInfo(mode: "session", turn: 6, within: true, last: accounts[0], kept: true, why: "同会话缓存命中", cacheRead: 86_400, cacheWrite: 1_200),
                candidates: candidates,
                attempts: [RoutingAttempt(id: "a-1006-1", candidateID: "c-claude-main", model: "claude-opus-5-5", servedModel: "claude-opus-5-5", effort: "high", startedAt: now.addingTimeInterval(-480), done: true, status: 200, durationMs: 2480, ttftMs: 760, firstTextMs: 820, firstReasoningMs: 520, flowMs: 1720, error: nil)],
                prompt: prompt(118_000, turns: 6),
                masked: RoutingMaskedSummary(count: 4, distinctCount: 3, kinds: ["email": 2, "phone": 1, "token": 1]),
                done: true, status: 200, durationMs: 2480, ttftMs: 760, flowMs: 1720,
                inputTokens: 10_400, outputTokens: 2_180, cacheReadTokens: 86_400, cacheWriteTokens: 1_200, reasoningTokens: 640,
                costUSD: 0.86, cacheSavingsUSD: 0.22, isRerouted: false, isError: false, tokensPerSecond: 44.2,
                sessionTitle: "迁移路由舞台到 1:1 视觉", fastBolts: 1, icon: "claude-color"
            ),
            RoutingRecord(
                id: 1005, timestamp: now.addingTimeInterval(-1320), agent: "Claude Code", provider: "Claude",
                sessionID: "sess-demo-7f3a9c21", folder: "tide", model: "claude-opus-5-5", servedModel: "claude-sonnet-5-5",
                isModelMismatch: true, effort: "high", group: group,
                affinity: RoutingAffinityInfo(mode: "session", turn: 5, within: true, last: accounts[0], kept: true, why: "5h 额度紧张，降级轻量模型", cacheRead: 64_200, cacheWrite: 1_600),
                candidates: candidates,
                attempts: [RoutingAttempt(id: "a-1005-1", candidateID: "c-claude-main", model: "claude-opus-5-5", servedModel: "claude-sonnet-5-5", effort: "high", startedAt: now.addingTimeInterval(-1320), done: true, status: 200, durationMs: 1860, ttftMs: 540, firstTextMs: 610, firstReasoningMs: nil, flowMs: 1320, error: nil)],
                prompt: prompt(92_000, turns: 5),
                masked: RoutingMaskedSummary(count: 2, distinctCount: 2, kinds: ["email": 2]),
                done: true, status: 200, durationMs: 1860, ttftMs: 540, flowMs: 1320,
                inputTokens: 8_200, outputTokens: 1_640, cacheReadTokens: 64_200, cacheWriteTokens: 1_600, reasoningTokens: 320,
                costUSD: 0.42, cacheSavingsUSD: 0.14, isRerouted: false, isError: false, tokensPerSecond: 58.6
            ),
            RoutingRecord(
                id: 1004, timestamp: now.addingTimeInterval(-3300), agent: "Codex", provider: "Codex",
                sessionID: "sess-demo-1b2c3d4e", folder: "superbear", model: "gpt-6.3-astra", servedModel: "gpt-6.3-astra",
                isModelMismatch: false, effort: "medium",
                group: RoutingGroupInfo(id: "codex-cli", ref: "codex", name: "Codex CLI", routing: "auto", affinity: "session", isAuto: true, members: [accounts[2], accounts[3]]),
                affinity: RoutingAffinityInfo(mode: "session", turn: 3, within: true, last: accounts[3], kept: true, why: "同会话缓存命中", cacheRead: 48_900, cacheWrite: 900),
                candidates: [
                    RoutingCandidate(id: "c-codex", provider: "Codex", name: "Codex", accountLabel: accounts[3], kind: "subscription", plan: "Pro", model: "gpt-6.3-astra", routing: "primary", usedPercent: 17, usedWindow: "7d", weekLow: false, isFallback: false, renewsAt: now.addingTimeInterval(6 * 86400))
                ],
                attempts: [RoutingAttempt(id: "a-1004-1", candidateID: "c-codex", model: "gpt-6.3-astra", servedModel: "gpt-6.3-astra", effort: "medium", startedAt: now.addingTimeInterval(-3300), done: true, status: 200, durationMs: 1620, ttftMs: 430, firstTextMs: 470, firstReasoningMs: 310, flowMs: 1190, error: nil)],
                prompt: prompt(96_800, turns: 3, window: 272_000),
                masked: RoutingMaskedSummary(count: 1, distinctCount: 1, kinds: ["email": 1]),
                done: true, status: 200, durationMs: 1620, ttftMs: 430, flowMs: 1190,
                inputTokens: 6_900, outputTokens: 1_920, cacheReadTokens: 48_900, cacheWriteTokens: 900, reasoningTokens: 480,
                costUSD: 0.64, cacheSavingsUSD: 0.18, isRerouted: false, isError: false, tokensPerSecond: 62.4
            ),
            RoutingRecord(
                id: 1002, timestamp: now.addingTimeInterval(-14400), agent: "Claude Code", provider: "Claude",
                sessionID: "sess-demo-7f3a9c21", folder: "tide", model: "claude-opus-5-5", servedModel: nil,
                isModelMismatch: false, effort: "high", group: group,
                affinity: RoutingAffinityInfo(mode: "session", turn: 4, within: true, last: accounts[0], kept: true, why: "同会话缓存命中", cacheRead: 38_000, cacheWrite: 0),
                candidates: candidates,
                attempts: [
                    RoutingAttempt(id: "a-1002-1", candidateID: "c-claude-main", model: "claude-opus-5-5", servedModel: nil, effort: "high", startedAt: now.addingTimeInterval(-14400), done: true, status: 429, durationMs: 240, ttftMs: nil, firstTextMs: nil, firstReasoningMs: nil, flowMs: nil, error: "rate_limit_error"),
                    RoutingAttempt(id: "a-1002-2", candidateID: "c-claude-alt", model: "claude-opus-5-5", servedModel: nil, effort: "high", startedAt: now.addingTimeInterval(-14390), done: true, status: 500, durationMs: 610, ttftMs: nil, firstTextMs: nil, firstReasoningMs: nil, flowMs: nil, error: "upstream_unavailable")
                ],
                prompt: prompt(88_000, turns: 4),
                masked: RoutingMaskedSummary(count: 3, distinctCount: 2, kinds: ["email": 2, "phone": 1]),
                done: true, status: 500, durationMs: 850, ttftMs: nil, flowMs: nil,
                inputTokens: 8_800, outputTokens: 0, cacheReadTokens: 38_000, cacheWriteTokens: 0, reasoningTokens: 0,
                costUSD: 0.0, cacheSavingsUSD: 0.0, isRerouted: true, isError: true, tokensPerSecond: nil,
                sessionTitle: "重放 429 故障转移", movedTo: "speedbear", movedWhy: "主账号 429 限流", icon: "claude-color"
            ),
            RoutingRecord(
                id: 1001, timestamp: now.addingTimeInterval(-21600), agent: "T3 Code", provider: "Claude",
                sessionID: "sess-demo-5e4f3a2b", folder: "tide", model: "claude-sonnet-5-5", servedModel: "claude-sonnet-5-5",
                isModelMismatch: false, effort: "medium", group: group,
                affinity: nil, candidates: candidates,
                attempts: [RoutingAttempt(id: "a-1001-1", candidateID: "c-claude-main", model: "claude-sonnet-5-5", servedModel: "claude-sonnet-5-5", effort: "medium", startedAt: now.addingTimeInterval(-21600), done: true, status: 200, durationMs: 1520, ttftMs: 460, firstTextMs: 500, firstReasoningMs: nil, flowMs: 1060, error: nil)],
                prompt: prompt(64_000, turns: 2),
                masked: RoutingMaskedSummary(count: 1, distinctCount: 1, kinds: ["email": 1]),
                done: true, status: 200, durationMs: 1520, ttftMs: 460, flowMs: 1060,
                inputTokens: 5_200, outputTokens: 1_280, cacheReadTokens: 32_400, cacheWriteTokens: 700, reasoningTokens: 140,
                costUSD: 0.28, cacheSavingsUSD: 0.08, isRerouted: false, isError: false, tokensPerSecond: 54.0
            )
        ]
        let stats = RoutingStageStats(
            totalCount: routes.count,
            reroutedCount: routes.filter(\.isRerouted).count,
            errorCount: routes.filter(\.isError).count
        )
        return RemoteRoutingResponse(
            generatedAt: now,
            selectedDate: todayKey,
            isToday: true,
            availableDates: [todayKey],
            latestID: routes.map(\.id).max() ?? 0,
            stats: stats,
            routes: routes,
            fxRateCNY: 7.18,
            liveSource: "trace",
            traceSeq: 42,
            gatewayAddress: "127.0.0.1:3426"
        )
    }

    static func demoTodayOverview(now: Date = Date()) -> RemoteOverviewResponse {
        let snapshots = multiAccountSnapshots(now: now)
        let hero = OverviewHeroSummary(
            tightestAccountAlias: "主力",
            tightestProvider: .claude,
            tightestWindowLabel: "5h",
            tightestRemainingPercent: 9,
            tightestResetsAt: now.addingTimeInterval(68 * 60),
            tightestWillExhaustBeforeReset: true,
            todayCostUSD: 27.84,
            todayCacheSavingsUSD: 6.42,
            todayCalls: 52,
            todayEffectiveTokens: 1_680_000,
            todayTotalTokens: 3_240_000,
            sevenDayAvgCostUSD: 23.42,
            todayVsSevenDayRatio: 1.19,
            fxRateCNY: 7.18
        )
        return RemoteOverviewResponse(
            generatedAt: now,
            hostName: "Tide-Mac-Demo",
            hero: hero,
            snapshots: snapshots,
            windowDeltas: [],
            balances: [
                BalanceAccountSnapshot(id: "openrouter", provider: "OpenRouter", currency: "USD", balance: 42.86, todaySpend: 1.92, avgDailySpend7d: 2.14, estimatedRunwayDays: 20.0, updatedAt: now)
            ],
            hourlyToday: [],
            dailyLast7Days: [],
            fxRateCNY: 7.18
        )
    }

    static func demoTodayTopModels() -> [BreakdownItem] {
        let cost = 27.84
        return [
            BreakdownItem(id: "m-opus", name: "claude-opus-5-5", subtitle: "Anthropic", totals: UsageTotals(calls: 22, costUSD: cost * 0.47, cacheSavingsUSD: 3.0, pricedCalls: 22), shareOfCost: 0.47, shareOfCalls: 0.42),
            BreakdownItem(id: "m-gpt", name: "gpt-6.3-astra", subtitle: "OpenAI", totals: UsageTotals(calls: 13, costUSD: cost * 0.28, cacheSavingsUSD: 1.6, pricedCalls: 13), shareOfCost: 0.28, shareOfCalls: 0.25),
            BreakdownItem(id: "m-sonnet", name: "claude-sonnet-5-5", subtitle: "Anthropic", totals: UsageTotals(calls: 11, costUSD: cost * 0.16, cacheSavingsUSD: 1.1, pricedCalls: 11), shareOfCost: 0.16, shareOfCalls: 0.21)
        ]
    }
}
