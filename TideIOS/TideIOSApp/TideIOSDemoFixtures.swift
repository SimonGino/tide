import Foundation
import TideModels

/// Rich, realistic, 2A-masked demo datasets used by TideIOS Demo Mode (read-only).
enum TideIOSDemoFixtures {
    // MARK: - Date Helpers

    static func dateKey(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar.current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    private static func dayLabel(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar.current
        formatter.dateFormat = "MM-dd"
        return formatter.string(from: date)
    }

    private static func startOfDay(_ date: Date) -> Date {
        Calendar.current.startOfDay(for: date)
    }

    private static func makeUUID(_ suffix: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", suffix)) ?? UUID()
    }

    private static let maskedAccounts = [
        "sim***@***.me",
        "work***@***.me",
        "默认",
        "studio***@***.me",
        "个人"
    ]

    private static let models = [
        "claude-opus-5-5",
        "claude-sonnet-5-5",
        "gpt-6.3-astra",
        "gemini-4-neon",
        "deepseek-v4.1"
    ]

    private static let agents = ["Claude Code", "Codex", "pi", "T3 Code"]

    // MARK: - Overview

    static func overview(now: Date) -> RemoteOverviewResponse {
        let snapshots: [AccountSnapshot] = [
            AccountSnapshot(
                accountID: makeUUID(1),
                provider: .claude,
                alias: maskedAccounts[0],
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
                accountID: makeUUID(2),
                provider: .claude,
                alias: maskedAccounts[1],
                source: .isolatedProfile(path: "~/.config/tide/profiles/claude-alt"),
                isActive: false,
                state: .loaded(QuotaPayload(
                    planBadge: "Max",
                    windows: [
                        QuotaWindow(id: "5h", label: "5h", remainingPercent: 92, resetsAt: now.addingTimeInterval((4 * 60 + 50) * 60)),
                        QuotaWindow(id: "7d", label: "7d", remainingPercent: 78, resetsAt: now.addingTimeInterval((5 * 24 + 3) * 3600))
                    ],
                    fetchedAt: now
                ))
            ),
            AccountSnapshot(
                accountID: makeUUID(3),
                provider: .antigravity,
                alias: maskedAccounts[2],
                source: .systemDefault,
                isActive: true,
                state: .loaded(QuotaPayload(
                    planBadge: "AI Ultra",
                    windows: [
                        QuotaWindow(id: "g-5h", label: "Gemini · 5h", remainingPercent: 99, resetsAt: now.addingTimeInterval(57 * 60)),
                        QuotaWindow(id: "g-7d", label: "Gemini · 7d", remainingPercent: 22, resetsAt: now.addingTimeInterval((9 * 60 + 8) * 60)),
                        QuotaWindow(id: "c-7d", label: "Claude · 7d", remainingPercent: 100, resetsAt: nil)
                    ],
                    fetchedAt: now
                ))
            ),
            AccountSnapshot(
                accountID: makeUUID(4),
                provider: .codex,
                alias: maskedAccounts[3],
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
                accountID: makeUUID(5),
                provider: .codex,
                alias: maskedAccounts[4],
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

        let deltas: [QuotaWindowDelta] = [
            QuotaWindowDelta(accountID: makeUUID(1), windowID: "5h", todayConsumedPercent: 12.5, burnRatePerHour: 2.8, estimatedMinutesToExhaustion: 193, willExhaustBeforeReset: true),
            QuotaWindowDelta(accountID: makeUUID(1), windowID: "7d", todayConsumedPercent: 4.2, burnRatePerHour: 0.6),
            QuotaWindowDelta(accountID: makeUUID(3), windowID: "g-5h", todayConsumedPercent: 1.0),
            QuotaWindowDelta(accountID: makeUUID(4), windowID: "5h", todayConsumedPercent: 3.4)
        ]

        let balances: [BalanceAccountSnapshot] = [
            BalanceAccountSnapshot(
                id: "openrouter",
                provider: "OpenRouter",
                currency: "USD",
                balance: 42.86,
                todaySpend: 1.92,
                avgDailySpend7d: 2.14,
                estimatedRunwayDays: 20.0,
                updatedAt: now
            ),
            BalanceAccountSnapshot(
                id: "deepseek",
                provider: "DeepSeek",
                currency: "CNY",
                balance: 128.40,
                todaySpend: 4.6,
                avgDailySpend7d: 5.1,
                estimatedRunwayDays: 25.2,
                updatedAt: now
            )
        ]

        let hourly = hourlyBuckets(now: now, totalCost: 27.84)
        let daily = [
            dailyBucket(now: now, daysAgo: 6, cost: 18.4, calls: 41),
            dailyBucket(now: now, daysAgo: 5, cost: 24.9, calls: 56),
            dailyBucket(now: now, daysAgo: 4, cost: 15.2, calls: 34),
            dailyBucket(now: now, daysAgo: 3, cost: 29.7, calls: 68),
            dailyBucket(now: now, daysAgo: 2, cost: 21.6, calls: 47),
            dailyBucket(now: now, daysAgo: 1, cost: 26.3, calls: 59),
            dailyBucket(now: now, daysAgo: 0, cost: 27.84, calls: 52)
        ]

        let hero = OverviewHeroSummary(
            tightestAccountAlias: maskedAccounts[0],
            tightestProvider: .claude,
            tightestWindowLabel: "5h",
            tightestRemainingPercent: 9,
            tightestResetsAt: now.addingTimeInterval(68 * 60),
            tightestWillExhaustBeforeReset: true,
            tightestEstimatedMinutesToExhaustion: 193,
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
            windowDeltas: deltas,
            balances: balances,
            hourlyToday: hourly,
            dailyLast7Days: daily,
            fxRateCNY: 7.18
        )
    }

    private static func hourlyBuckets(now: Date, totalCost: Double) -> [TimeBucketUsage] {
        let start = startOfDay(now)
        let weights: [Double] = [
            0.2, 0.1, 0.05, 0.05, 0.1, 0.2, 0.5, 0.7, 1.2, 1.6, 1.8, 1.5,
            1.1, 1.7, 2.0, 2.2, 1.9, 1.4, 1.0, 0.8, 0.7, 0.6, 0.5, 0.4
        ]
        let weightSum = weights.reduce(0, +)
        return weights.enumerated().map { idx, weight in
            let cost = totalCost * weight / weightSum
            let tokens = Int(cost * 96_000)
            return TimeBucketUsage(
                id: "h-\(idx)",
                bucketStart: start.addingTimeInterval(Double(idx) * 3600),
                label: String(format: "%02d:00", idx),
                totals: UsageTotals(
                    calls: max(1, Int(cost * 1.9)),
                    inputTokens: Int(Double(tokens) * 0.42),
                    outputTokens: Int(Double(tokens) * 0.18),
                    cacheReadTokens: Int(Double(tokens) * 0.32),
                    cacheWriteTokens: Int(Double(tokens) * 0.08),
                    reasoningTokens: Int(Double(tokens) * 0.05),
                    costUSD: cost,
                    cacheSavingsUSD: cost * 0.24,
                    pricedCalls: max(1, Int(cost * 1.9))
                )
            )
        }
    }

    private static func dailyBucket(now: Date, daysAgo: Int, cost: Double, calls: Int) -> TimeBucketUsage {
        let day = Calendar.current.date(byAdding: .day, value: -daysAgo, to: startOfDay(now)) ?? now
        let tokens = Int(cost * 92_000)
        return TimeBucketUsage(
            id: "d-\(daysAgo)",
            bucketStart: day,
            label: dayLabel(for: day),
            totals: UsageTotals(
                calls: calls,
                errorCalls: daysAgo == 3 ? 2 : 0,
                inputTokens: Int(Double(tokens) * 0.42),
                outputTokens: Int(Double(tokens) * 0.18),
                cacheReadTokens: Int(Double(tokens) * 0.32),
                cacheWriteTokens: Int(Double(tokens) * 0.08),
                reasoningTokens: Int(Double(tokens) * 0.05),
                costUSD: cost,
                cacheSavingsUSD: cost * 0.23,
                pricedCalls: calls
            )
        )
    }

    // MARK: - Analytics

    static func analyticsByRange(now: Date) -> [AnalyticsRange: RemoteAnalyticsResponse] {
        [
            .day1: analytics(range: .day1, now: now),
            .day7: analytics(range: .day7, now: now),
            .day30: analytics(range: .day30, now: now)
        ]
    }

    static func analytics(range: AnalyticsRange, now: Date) -> RemoteAnalyticsResponse {
        let series: [TimeBucketUsage]
        let totals: UsageTotals
        switch range {
        case .day1:
            series = hourlyBuckets(now: now, totalCost: 27.84)
            totals = UsageTotals(
                calls: 52, errorCalls: 1, inputTokens: 286_000, outputTokens: 96_000,
                cacheReadTokens: 1_240_000, cacheWriteTokens: 320_000, reasoningTokens: 28_000,
                costUSD: 27.84, cacheSavingsUSD: 6.42, pricedCalls: 52
            )
        case .day7:
            let costs = [18.4, 24.9, 15.2, 29.7, 21.6, 26.3, 27.84]
            let calls = [41, 56, 34, 68, 47, 59, 52]
            series = costs.enumerated().map { idx, cost in
                dailyBucket(now: now, daysAgo: 6 - idx, cost: cost, calls: calls[idx])
            }
            totals = UsageTotals(
                calls: 357, errorCalls: 4, inputTokens: 1_920_000, outputTokens: 642_000,
                cacheReadTokens: 8_460_000, cacheWriteTokens: 2_180_000, reasoningTokens: 186_000,
                costUSD: 163.94, cacheSavingsUSD: 38.22, pricedCalls: 357
            )
        case .day30:
            let cal = Calendar.current
            let days: [TimeBucketUsage] = (0..<30).map { idx in
                let daysAgo = 29 - idx
                let wave = (sin(Double(idx) * 0.55) + 1.0) / 2.0
                let weekendDip = (idx % 7 == 5 || idx % 7 == 6) ? 0.72 : 1.0
                let cost = max(4.0, (14.0 + wave * 17.0) * weekendDip)
                let day = cal.date(byAdding: .day, value: -daysAgo, to: startOfDay(now)) ?? now
                let tokens = Int(cost * 90_000)
                return TimeBucketUsage(
                    id: "d30-\(idx)",
                    bucketStart: day,
                    label: dayLabel(for: day),
                    totals: UsageTotals(
                        calls: max(8, Int(cost * 2.0)),
                        errorCalls: idx % 9 == 0 ? 1 : 0,
                        inputTokens: Int(Double(tokens) * 0.42),
                        outputTokens: Int(Double(tokens) * 0.18),
                        cacheReadTokens: Int(Double(tokens) * 0.32),
                        cacheWriteTokens: Int(Double(tokens) * 0.08),
                        reasoningTokens: Int(Double(tokens) * 0.05),
                        costUSD: cost,
                        cacheSavingsUSD: cost * 0.23,
                        pricedCalls: max(8, Int(cost * 2.0))
                    )
                )
            }
            series = days
            let costSum = days.reduce(0.0) { $0 + $1.totals.costUSD }
            let callSum = days.reduce(0) { $0 + $1.totals.calls }
            totals = UsageTotals(
                calls: callSum, errorCalls: 3, inputTokens: 7_650_000, outputTokens: 2_480_000,
                cacheReadTokens: 34_200_000, cacheWriteTokens: 8_900_000, reasoningTokens: 740_000,
                costUSD: costSum, cacheSavingsUSD: costSum * 0.23, pricedCalls: callSum
            )
        }

        let totalCost = max(totals.costUSD, 0.01)
        let totalCalls = max(totals.calls, 1)

        let byAgent: [BreakdownItem] = [
            BreakdownItem(
                id: "agent-claude", name: "Claude Code", subtitle: "CLI",
                totals: UsageTotals(calls: Int(Double(totalCalls) * 0.46), inputTokens: 0, outputTokens: 0, cacheReadTokens: 0, cacheWriteTokens: 0, reasoningTokens: 0, costUSD: totalCost * 0.46, cacheSavingsUSD: totals.cacheSavingsUSD * 0.48, pricedCalls: Int(Double(totalCalls) * 0.46)),
                shareOfCost: 0.46, shareOfCalls: 0.46
            ),
            BreakdownItem(
                id: "agent-codex", name: "Codex", subtitle: "GPT-6.3",
                totals: UsageTotals(calls: Int(Double(totalCalls) * 0.28), costUSD: totalCost * 0.28, cacheSavingsUSD: totals.cacheSavingsUSD * 0.27, pricedCalls: Int(Double(totalCalls) * 0.28)),
                shareOfCost: 0.28, shareOfCalls: 0.28
            ),
            BreakdownItem(
                id: "agent-pi", name: "pi", subtitle: "Astra",
                totals: UsageTotals(calls: Int(Double(totalCalls) * 0.18), costUSD: totalCost * 0.18, cacheSavingsUSD: totals.cacheSavingsUSD * 0.17, pricedCalls: Int(Double(totalCalls) * 0.18)),
                shareOfCost: 0.18, shareOfCalls: 0.18
            ),
            BreakdownItem(
                id: "agent-t3", name: "T3 Code", subtitle: "Multi-model",
                totals: UsageTotals(calls: Int(Double(totalCalls) * 0.08), costUSD: totalCost * 0.08, cacheSavingsUSD: totals.cacheSavingsUSD * 0.08, pricedCalls: Int(Double(totalCalls) * 0.08)),
                shareOfCost: 0.08, shareOfCalls: 0.08
            )
        ]

        let byModel: [BreakdownItem] = [
            BreakdownItem(id: "m-opus", name: "claude-opus-5-5", subtitle: "Anthropic", totals: UsageTotals(calls: Int(Double(totalCalls) * 0.42), costUSD: totalCost * 0.47, cacheSavingsUSD: totals.cacheSavingsUSD * 0.5, pricedCalls: Int(Double(totalCalls) * 0.42)), shareOfCost: 0.47, shareOfCalls: 0.42),
            BreakdownItem(id: "m-sonnet", name: "claude-sonnet-5-5", subtitle: "Anthropic", totals: UsageTotals(calls: Int(Double(totalCalls) * 0.22), costUSD: totalCost * 0.16, cacheSavingsUSD: totals.cacheSavingsUSD * 0.2, pricedCalls: Int(Double(totalCalls) * 0.22)), shareOfCost: 0.16, shareOfCalls: 0.22),
            BreakdownItem(id: "m-gpt", name: "gpt-6.3-astra", subtitle: "OpenAI", totals: UsageTotals(calls: Int(Double(totalCalls) * 0.24), costUSD: totalCost * 0.24, cacheSavingsUSD: totals.cacheSavingsUSD * 0.2, pricedCalls: Int(Double(totalCalls) * 0.24)), shareOfCost: 0.24, shareOfCalls: 0.24),
            BreakdownItem(id: "m-gemini", name: "gemini-4-neon", subtitle: "Google", totals: UsageTotals(calls: Int(Double(totalCalls) * 0.12), costUSD: totalCost * 0.13, cacheSavingsUSD: totals.cacheSavingsUSD * 0.1, pricedCalls: Int(Double(totalCalls) * 0.12)), shareOfCost: 0.13, shareOfCalls: 0.12)
        ]

        let byProvider: [BreakdownItem] = [
            BreakdownItem(id: "p-claude", name: "Claude", totals: UsageTotals(calls: Int(Double(totalCalls) * 0.64), costUSD: totalCost * 0.63, cacheSavingsUSD: totals.cacheSavingsUSD * 0.7, pricedCalls: Int(Double(totalCalls) * 0.64)), shareOfCost: 0.63, shareOfCalls: 0.64),
            BreakdownItem(id: "p-codex", name: "Codex", totals: UsageTotals(calls: Int(Double(totalCalls) * 0.24), costUSD: totalCost * 0.24, cacheSavingsUSD: totals.cacheSavingsUSD * 0.2, pricedCalls: Int(Double(totalCalls) * 0.24)), shareOfCost: 0.24, shareOfCalls: 0.24),
            BreakdownItem(id: "p-agy", name: "Antigravity", totals: UsageTotals(calls: Int(Double(totalCalls) * 0.12), costUSD: totalCost * 0.13, cacheSavingsUSD: totals.cacheSavingsUSD * 0.1, pricedCalls: Int(Double(totalCalls) * 0.12)), shareOfCost: 0.13, shareOfCalls: 0.12)
        ]

        let sessions: [SessionUsageRank] = [
            SessionUsageRank(
                sessionID: "sess-demo-7f3a9c21", agent: "Claude Code", provider: "Claude", primaryModel: "claude-opus-5-5",
                startedAt: now.addingTimeInterval(-3 * 3600), lastActivityAt: now.addingTimeInterval(-2.2 * 3600),
                durationSeconds: 2880,
                totals: UsageTotals(calls: 14, inputTokens: 42_000, outputTokens: 18_000, cacheReadTokens: 380_000, cacheWriteTokens: 62_000, reasoningTokens: 6_400, costUSD: 9.64, cacheSavingsUSD: 2.84, pricedCalls: 14)
            ),
            SessionUsageRank(
                sessionID: "sess-demo-1b2c3d4e", agent: "Codex", provider: "Codex", primaryModel: "gpt-6.3-astra",
                startedAt: now.addingTimeInterval(-7 * 3600), lastActivityAt: now.addingTimeInterval(-5.5 * 3600),
                durationSeconds: 5400,
                totals: UsageTotals(calls: 11, inputTokens: 36_000, outputTokens: 14_000, cacheReadTokens: 210_000, cacheWriteTokens: 38_000, reasoningTokens: 4_200, costUSD: 7.18, cacheSavingsUSD: 1.62, pricedCalls: 11)
            ),
            SessionUsageRank(
                sessionID: "sess-demo-9a8b7c6d", agent: "pi", provider: "Antigravity", primaryModel: "gemini-4-neon",
                startedAt: now.addingTimeInterval(-1.5 * 86400), lastActivityAt: now.addingTimeInterval(-1.4 * 86400),
                durationSeconds: 3120,
                totals: UsageTotals(calls: 9, inputTokens: 28_000, outputTokens: 11_000, cacheReadTokens: 160_000, cacheWriteTokens: 24_000, reasoningTokens: 3_100, costUSD: 5.22, cacheSavingsUSD: 1.18, pricedCalls: 9)
            ),
            SessionUsageRank(
                sessionID: "sess-demo-5e4f3a2b", agent: "T3 Code", provider: "Claude", primaryModel: "claude-sonnet-5-5",
                startedAt: now.addingTimeInterval(-2.4 * 86400), lastActivityAt: now.addingTimeInterval(-2.3 * 86400),
                durationSeconds: 1980,
                totals: UsageTotals(calls: 7, inputTokens: 19_000, outputTokens: 8_200, cacheReadTokens: 112_000, cacheWriteTokens: 18_000, reasoningTokens: 2_200, costUSD: 3.86, cacheSavingsUSD: 0.94, pricedCalls: 7)
            )
        ]

        let health = HealthMetrics(
            cacheHitRate: range == .day1 ? 0.81 : 0.86,
            reasoningRatio: 0.21,
            overallErrorRate: range == .day30 ? 0.011 : 0.028,
            totalErrorCalls: range == .day30 ? 3 : 1,
            channelHealth: [
                ChannelHealthItem(provider: "Claude", calls: Int(Double(totalCalls) * 0.62), errorCalls: 1, errorRate: 0.021, avgLatencyMs: 4200, avgTTFTMs: 1120),
                ChannelHealthItem(provider: "Codex", calls: Int(Double(totalCalls) * 0.26), errorCalls: 0, errorRate: 0.0, avgLatencyMs: 3600, avgTTFTMs: 860),
                ChannelHealthItem(provider: "Antigravity", calls: Int(Double(totalCalls) * 0.12), errorCalls: 0, errorRate: 0.0, avgLatencyMs: 3100, avgTTFTMs: 740)
            ]
        )

        let subValues: [SubscriptionValueSummary] = [
            SubscriptionValueSummary(id: "sv-claude", provider: "Claude", accountLabel: maskedAccounts[0], windowLabel: "7d", equivalentCostUSD: totalCost * 0.52, calls: Int(Double(totalCalls) * 0.55), usedPercent: 93),
            SubscriptionValueSummary(id: "sv-codex", provider: "Codex", accountLabel: maskedAccounts[3], windowLabel: "7d", equivalentCostUSD: totalCost * 0.27, calls: Int(Double(totalCalls) * 0.28), usedPercent: 17)
        ]

        return RemoteAnalyticsResponse(
            generatedAt: now,
            range: range,
            totals: totals,
            series: series,
            byAgent: byAgent,
            byModel: byModel,
            byProvider: byProvider,
            topSessions: sessions,
            health: health,
            subscriptionValues: subValues,
            fxRateCNY: 7.18
        )
    }

    static func demoBill(dateKey: String?, period: BillPeriodKind, now: Date = Date()) -> RemoteBillResponse {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar.current
        formatter.dateFormat = "yyyy-MM-dd"
        let anchor = dateKey.flatMap { formatter.date(from: $0) } ?? now
        let key = Self.dateKey(for: anchor)
        let data = analytics(range: period == .daily ? .day1 : .day7, now: anchor)
        let peak = data.series.max { $0.totals.costUSD < $1.totals.costUSD }
        return RemoteBillResponse(
            generatedAt: now, periodKind: period, dateKey: key, title: period.displayName,
            subtitle: "演示数据 · \(key)", receiptNumber: "DEMO-\(period.rawValue)-\(key)",
            totals: data.totals, currentStreakDays: 12, peakBucketLabel: peak?.label,
            peakBucketCostUSD: peak?.totals.costUSD, series: data.series,
            topModels: data.byModel, topAgents: data.byAgent, topProviders: data.byProvider,
            agentBreakdowns: data.byAgent.map {
                BillAgentBreakdown(name: $0.name, totals: $0.totals, shareOfCost: $0.shareOfCost, models: [])
            },
            topSession: data.topSessions.first, personaTitle: "多模型协作者", personaEmoji: "🛠️",
            personaTagline: "不同的任务，交给不同的模型。", fxRateCNY: data.fxRateCNY
        )
    }

    // MARK: - Heatmap (53 Weeks)

    static func heatmap(now: Date) -> RemoteHeatmapResponse {
        let cal = Calendar.current
        let today = startOfDay(now)
        let dayCount = 371
        var items: [HeatmapDayItem] = []
        items.reserveCapacity(dayCount)

        for idx in 0..<dayCount {
            let daysAgo = dayCount - 1 - idx
            let day = cal.date(byAdding: .day, value: -daysAgo, to: today) ?? today
            let wave = (sin(Double(idx) * 0.31) + 1.0) / 2.0
            let weekly = (Double(idx % 7) / 7.0)
            let restDay = idx % 13 == 0 || (idx % 29 == 0)
            let cost = restDay ? 0.0 : (6.0 + wave * 16.0 + weekly * 6.0)
            let tokens = Int(cost * 88_000)
            let calls = restDay ? 0 : max(2, Int(cost * 2.1))
            items.append(HeatmapDayItem(
                dateKey: dateKey(for: day),
                dayStart: day,
                costUSD: cost,
                cacheSavingsUSD: cost * 0.24,
                totalTokens: tokens,
                calls: calls,
                topModel: restDay ? nil : models[idx % models.count],
                topAgent: restDay ? nil : agents[idx % agents.count]
            ))
        }

        let activeDays = items.filter { $0.calls > 0 }.count
        var currentStreak = 0
        for item in items.reversed() {
            if item.calls > 0 { currentStreak += 1 } else { break }
        }
        var longestStreak = 0
        var running = 0
        for item in items {
            if item.calls > 0 {
                running += 1
                longestStreak = max(longestStreak, running)
            } else {
                running = 0
            }
        }
        let totalCost = items.reduce(0) { $0 + $1.costUSD }
        let totalSavings = items.reduce(0) { $0 + $1.cacheSavingsUSD }
        let totalTokens = items.reduce(0) { $0 + $1.totalTokens }
        let maxCost = items.map(\.costUSD).max() ?? 1.0

        return RemoteHeatmapResponse(
            generatedAt: now,
            days: items,
            activeDays: activeDays,
            currentStreakDays: currentStreak,
            longestStreakDays: longestStreak,
            totalCostUSD: totalCost,
            totalCacheSavingsUSD: totalSavings,
            totalTokens: totalTokens,
            maxDayCostUSD: maxCost,
            fxRateCNY: 7.18
        )
    }

    // MARK: - Ledger

    static func ledger(period: LedgerPeriod, filter: LedgerStatusFilter, now: Date) -> RemoteLedgerResponse {
        let all = ledgerRows(now: now)
        let periodFiltered = all.filter { row in
            let age = now.timeIntervalSince(row.timestamp)
            switch period {
            case .today: return Calendar.current.isDate(row.timestamp, inSameDayAs: now)
            case .last24h: return age <= 24 * 3600
            case .day7: return age <= 7 * 86400
            case .day30: return age <= 30 * 86400
            case .all: return true
            }
        }
        let filtered: [UsageLedgerRow] = switch filter {
        case .all: periodFiltered
        case .errors: periodFiltered.filter(\.isError)
        case .mismatch: periodFiltered.filter(\.isModelMismatch)
        case .fast: periodFiltered.filter(\.isFast)
        }

        let errorCalls = filtered.filter(\.isError).count
        let totalCalls = filtered.count
        let ttfts = filtered.compactMap(\.ttftMs)
        let speeds = filtered.compactMap(\.tokensPerSecond)
        let totalTokens = filtered.reduce(0) { $0 + $1.inputTokens + $1.outputTokens + $1.cacheReadTokens + $1.cacheWriteTokens }
        let cacheRead = filtered.reduce(0) { $0 + $1.cacheReadTokens }
        let cost = filtered.reduce(0) { $0 + $1.costUSD }
        let savings = filtered.reduce(0) { $0 + $1.cacheSavingsUSD }
        let cacheDenom = filtered.reduce(0) { $0 + $1.inputTokens + $1.cacheReadTokens + $1.cacheWriteTokens }
        let cacheHitRate: Double? = cacheDenom > 0 ? Double(cacheRead) / Double(cacheDenom) : nil

        let kpis = LedgerKPIs(
            totalCalls: totalCalls,
            errorCalls: errorCalls,
            errorRate: totalCalls > 0 ? Double(errorCalls) / Double(totalCalls) : 0,
            avgTTFTMs: ttfts.isEmpty ? nil : Double(ttfts.reduce(0, +)) / Double(ttfts.count),
            avgTokensPerSecond: speeds.isEmpty ? nil : speeds.reduce(0, +) / Double(speeds.count),
            totalTokens: totalTokens,
            totalCostUSD: cost,
            cacheHitRate: cacheHitRate,
            cacheSavingsUSD: savings,
            servedMismatchCount: filtered.filter(\.isModelMismatch).count,
            fastCalls: filtered.filter(\.isFast).count
        )
        let filters = LedgerFilterOptions(agents: agents, models: models, providers: ["Claude", "Codex", "Antigravity"])

        return RemoteLedgerResponse(
            generatedAt: now,
            period: period,
            kpis: kpis,
            filters: filters,
            rows: Array(filtered.prefix(120)),
            totalMatched: filtered.count,
            fxRateCNY: 7.18
        )
    }

    private static func ledgerRows(now: Date) -> [UsageLedgerRow] {
        struct Spec {
            let ageSeconds: Double
            let agent: String
            let provider: String
            let model: String
            let served: String?
            let isFast: Bool
            let isError: Bool
            let isMismatch: Bool
            let status: Int
            let upstream: Int?
            let cost: Double
            let routeID: Int64?
            let session: String
            let folder: String
            let stop: String
        }

        let specs: [Spec] = [
            Spec(ageSeconds: 8 * 60, agent: "Claude Code", provider: "Claude", model: "claude-opus-5-5", served: nil, isFast: false, isError: false, isMismatch: false, status: 200, upstream: 200, cost: 0.86, routeID: 1006, session: "sess-demo-7f3a9c21", folder: "tide", stop: "end_turn"),
            Spec(ageSeconds: 22 * 60, agent: "Claude Code", provider: "Claude", model: "claude-opus-5-5", served: "claude-sonnet-5-5", isFast: true, isError: false, isMismatch: true, status: 200, upstream: 200, cost: 0.42, routeID: 1005, session: "sess-demo-7f3a9c21", folder: "tide", stop: "end_turn"),
            Spec(ageSeconds: 55 * 60, agent: "Codex", provider: "Codex", model: "gpt-6.3-astra", served: nil, isFast: false, isError: false, isMismatch: false, status: 200, upstream: 200, cost: 0.64, routeID: 1004, session: "sess-demo-1b2c3d4e", folder: "superbear", stop: "stop"),
            Spec(ageSeconds: 2 * 3600, agent: "pi", provider: "Antigravity", model: "gemini-4-neon", served: nil, isFast: false, isError: false, isMismatch: false, status: 200, upstream: 200, cost: 0.31, routeID: 1003, session: "sess-demo-9a8b7c6d", folder: "network-hub", stop: "end_turn"),
            Spec(ageSeconds: 4 * 3600, agent: "Claude Code", provider: "Claude", model: "claude-opus-5-5", served: nil, isFast: false, isError: true, isMismatch: false, status: 500, upstream: 429, cost: 0.0, routeID: 1002, session: "sess-demo-7f3a9c21", folder: "tide", stop: "error"),
            Spec(ageSeconds: 6 * 3600, agent: "T3 Code", provider: "Claude", model: "claude-sonnet-5-5", served: nil, isFast: true, isError: false, isMismatch: false, status: 200, upstream: 200, cost: 0.28, routeID: 1001, session: "sess-demo-5e4f3a2b", folder: "tide", stop: "end_turn"),
            Spec(ageSeconds: 9 * 3600, agent: "Codex", provider: "Codex", model: "gpt-6.3-astra", served: nil, isFast: false, isError: false, isMismatch: false, status: 200, upstream: 200, cost: 0.74, routeID: nil, session: "sess-demo-1b2c3d4e", folder: "superbear", stop: "stop"),
            Spec(ageSeconds: 14 * 3600, agent: "Claude Code", provider: "Claude", model: "claude-opus-5-5", served: nil, isFast: false, isError: false, isMismatch: false, status: 200, upstream: 200, cost: 1.12, routeID: nil, session: "sess-demo-7f3a9c21", folder: "tide", stop: "end_turn"),
            Spec(ageSeconds: 20 * 3600, agent: "pi", provider: "Antigravity", model: "gemini-4-neon", served: nil, isFast: false, isError: false, isMismatch: false, status: 200, upstream: 200, cost: 0.36, routeID: nil, session: "sess-demo-9a8b7c6d", folder: "network-hub", stop: "end_turn"),
            Spec(ageSeconds: 28 * 3600, agent: "Claude Code", provider: "Claude", model: "claude-opus-5-5", served: nil, isFast: false, isError: false, isMismatch: false, status: 200, upstream: 200, cost: 0.92, routeID: nil, session: "sess-demo-7f3a9c21", folder: "tide", stop: "end_turn"),
            Spec(ageSeconds: 34 * 3600, agent: "Codex", provider: "Codex", model: "gpt-6.3-astra", served: nil, isFast: false, isError: false, isMismatch: false, status: 200, upstream: 200, cost: 0.58, routeID: nil, session: "sess-demo-1b2c3d4e", folder: "superbear", stop: "stop"),
            Spec(ageSeconds: 2 * 86400 + 3600, agent: "T3 Code", provider: "Claude", model: "claude-sonnet-5-5", served: nil, isFast: false, isError: false, isMismatch: false, status: 200, upstream: 200, cost: 0.33, routeID: nil, session: "sess-demo-5e4f3a2b", folder: "tide", stop: "end_turn"),
            Spec(ageSeconds: 3 * 86400 + 7200, agent: "Claude Code", provider: "Claude", model: "claude-opus-5-5", served: nil, isFast: false, isError: false, isMismatch: false, status: 200, upstream: 200, cost: 1.28, routeID: nil, session: "sess-demo-7f3a9c21", folder: "tide", stop: "end_turn"),
            Spec(ageSeconds: 4 * 86400 + 1800, agent: "pi", provider: "Antigravity", model: "gemini-4-neon", served: nil, isFast: false, isError: false, isMismatch: false, status: 200, upstream: 200, cost: 0.41, routeID: nil, session: "sess-demo-9a8b7c6d", folder: "network-hub", stop: "end_turn"),
            Spec(ageSeconds: 5 * 86400 + 5400, agent: "Codex", provider: "Codex", model: "gpt-6.3-astra", served: nil, isFast: false, isError: false, isMismatch: false, status: 200, upstream: 200, cost: 0.66, routeID: nil, session: "sess-demo-1b2c3d4e", folder: "superbear", stop: "stop"),
            Spec(ageSeconds: 6 * 86400 + 900, agent: "Claude Code", provider: "Claude", model: "claude-opus-5-5", served: nil, isFast: false, isError: false, isMismatch: false, status: 200, upstream: 200, cost: 0.79, routeID: nil, session: "sess-demo-7f3a9c21", folder: "tide", stop: "end_turn"),
            Spec(ageSeconds: 9 * 86400, agent: "T3 Code", provider: "Claude", model: "claude-sonnet-5-5", served: nil, isFast: false, isError: false, isMismatch: false, status: 200, upstream: 200, cost: 0.22, routeID: nil, session: "sess-demo-5e4f3a2b", folder: "tide", stop: "end_turn"),
            Spec(ageSeconds: 15 * 86400, agent: "pi", provider: "Antigravity", model: "gemini-4-neon", served: nil, isFast: false, isError: false, isMismatch: false, status: 200, upstream: 200, cost: 0.38, routeID: nil, session: "sess-demo-9a8b7c6d", folder: "network-hub", stop: "end_turn"),
            Spec(ageSeconds: 22 * 86400, agent: "Codex", provider: "Codex", model: "gpt-6.3-astra", served: nil, isFast: false, isError: false, isMismatch: false, status: 200, upstream: 200, cost: 0.52, routeID: nil, session: "sess-demo-1b2c3d4e", folder: "superbear", stop: "stop")
        ]

        return specs.enumerated().map { idx, spec in
            let input = 8_000 + (idx * 2_130) % 14_000
            let output = 1_200 + (idx * 610) % 3_800
            let cacheRead = 24_000 + (idx * 9_700) % 80_000
            let cacheWrite = 2_400 + (idx * 1_100) % 8_000
            let ttft = spec.isError ? 190 : 520 + (idx * 173) % 900
            let flow = spec.isError ? 420 : 1_400 + (idx * 431) % 2_600
            let duration = ttft + flow + 260
            let tps = spec.isError ? nil : 32.0 + Double((idx * 7) % 24)
            return UsageLedgerRow(
                id: "demo-row-\(idx)",
                timestamp: now.addingTimeInterval(-spec.ageSeconds),
                agent: spec.agent,
                provider: spec.provider,
                accountLabel: maskedAccounts[idx % maskedAccounts.count],
                model: spec.model,
                servedModel: spec.isMismatch ? spec.served : nil,
                isModelMismatch: spec.isMismatch,
                effort: spec.model.contains("opus") ? "high" : "medium",
                tierServed: spec.model.contains("opus") ? "pro" : "standard",
                isFast: spec.isFast,
                requestType: "chat.completions",
                status: spec.status,
                upstreamStatus: spec.upstream,
                durationMs: duration,
                ttftMs: ttft,
                flowMs: flow,
                firstReasoningMs: spec.model.contains("opus") ? 240 + (idx * 31) % 220 : nil,
                inputTokens: input,
                outputTokens: output,
                cacheReadTokens: cacheRead,
                cacheWriteTokens: cacheWrite,
                reasoningTokens: Int(Double(output) * 0.22),
                costUSD: spec.cost,
                cacheSavingsUSD: spec.cost * 0.26,
                sessionID: spec.session,
                routeID: spec.routeID,
                stopReason: spec.stop,
                tokensPerSecond: tps,
                isError: spec.isError
            )
        }
    }

    // MARK: - Quota History

    static func quotaHistory(days: Int, now: Date) -> RemoteQuotaHistoryResponse {
        let interval: TimeInterval = (days <= 7 ? 6 : 12) * 3600
        let pointCount = max(2, Int((Double(days) * 86400) / interval))

        struct Spec {
            let id: String
            let provider: String
            let account: String
            let window: String
            let source: String
            let startRemaining: Double
            let drainPerDay: Double
            let resetEveryDays: Double
        }

        let specs: [Spec] = [
            Spec(id: "claude-5h", provider: "Claude", account: maskedAccounts[0], window: "5h", source: "tide", startRemaining: 96, drainPerDay: 620, resetEveryDays: 0.21),
            Spec(id: "claude-7d", provider: "Claude", account: maskedAccounts[0], window: "7d", source: "tide", startRemaining: 88, drainPerDay: 13.5, resetEveryDays: 7),
            Spec(id: "claude-alt-7d", provider: "Claude", account: maskedAccounts[1], window: "7d", source: "tide", startRemaining: 100, drainPerDay: 4.2, resetEveryDays: 7),
            Spec(id: "codex-7d", provider: "Codex", account: maskedAccounts[3], window: "7d", source: "magpie", startRemaining: 100, drainPerDay: 2.4, resetEveryDays: 7),
            Spec(id: "agy-gem-7d", provider: "Antigravity", account: maskedAccounts[2], window: "Gemini · 7d", source: "tide", startRemaining: 95, drainPerDay: 10.8, resetEveryDays: 9)
        ]

        let series: [QuotaHistorySeries] = specs.map { spec in
            let points: [QuotaHistoryPoint] = (0..<pointCount).map { i in
                let elapsedDays = Double(i) * interval / 86400.0
                let resetsElapsed = spec.resetEveryDays > 0 ? elapsedDays.truncatingRemainder(dividingBy: spec.resetEveryDays) : elapsedDays
                let raw = spec.startRemaining - resetsElapsed * (spec.drainPerDay * spec.resetEveryDays / max(0.21, spec.resetEveryDays))
                let clamped = min(100.0, max(3.0, raw - Double((i * 7) % 5) * 1.4))
                let recorded = now.addingTimeInterval(-Double(pointCount - 1 - i) * interval)
                let remainingWindow = spec.resetEveryDays * 86400 - resetsElapsed * 86400
                return QuotaHistoryPoint(
                    id: "\(spec.id)-\(i)",
                    recordedAt: recorded,
                    remainingPercent: clamped,
                    resetsAt: now.addingTimeInterval(max(300, remainingWindow))
                )
            }
            return QuotaHistorySeries(
                id: spec.id,
                provider: spec.provider,
                accountLabel: spec.account,
                windowLabel: spec.window,
                source: spec.source,
                points: points
            )
        }

        return RemoteQuotaHistoryResponse(generatedAt: now, days: days, series: series)
    }

    // MARK: - Recap

    static func recap(year: Int, now: Date) -> RemoteRecapResponse {
        let availableYears = [2026, 2025, 2024]
        let factor: Double = switch year {
        case 2026: 1.0
        case 2025: 0.62
        case 2024: 0.28
        default: 0.4
        }
        let totalCalls = Int(7_840 * factor)
        let totalTokens = Int(92_600_000 * factor)
        let cost = 2_418.60 * factor
        let savings = 542.30 * factor

        let topModels: [RecapRankItem] = [
            RecapRankItem(id: "claude-opus-5-5", name: "claude-opus-5-5", calls: Int(3_120 * factor), totalTokens: Int(38_400_000 * factor), costUSD: 1_040.20 * factor, shareOfTokens: 0.41),
            RecapRankItem(id: "claude-sonnet-5-5", name: "claude-sonnet-5-5", calls: Int(1_840 * factor), totalTokens: Int(19_200_000 * factor), costUSD: 412.50 * factor, shareOfTokens: 0.21),
            RecapRankItem(id: "gpt-6.3-astra", name: "gpt-6.3-astra", calls: Int(1_760 * factor), totalTokens: Int(22_100_000 * factor), costUSD: 644.80 * factor, shareOfTokens: 0.24),
            RecapRankItem(id: "gemini-4-neon", name: "gemini-4-neon", calls: Int(1_120 * factor), totalTokens: Int(12_900_000 * factor), costUSD: 321.10 * factor, shareOfTokens: 0.14)
        ]
        let topAgents: [RecapRankItem] = [
            RecapRankItem(id: "Claude Code", name: "Claude Code", calls: Int(3_620 * factor), totalTokens: Int(41_200_000 * factor), costUSD: 1_140.30 * factor, shareOfTokens: 0.445),
            RecapRankItem(id: "Codex", name: "Codex", calls: Int(2_080 * factor), totalTokens: Int(26_400_000 * factor), costUSD: 706.90 * factor, shareOfTokens: 0.285),
            RecapRankItem(id: "pi", name: "pi", calls: Int(1_380 * factor), totalTokens: Int(16_100_000 * factor), costUSD: 372.60 * factor, shareOfTokens: 0.174),
            RecapRankItem(id: "T3 Code", name: "T3 Code", calls: Int(760 * factor), totalTokens: Int(8_900_000 * factor), costUSD: 198.80 * factor, shareOfTokens: 0.096)
        ]
        let topProviders: [RecapRankItem] = [
            RecapRankItem(id: "Claude", name: "Claude", calls: Int(4_960 * factor), totalTokens: Int(57_600_000 * factor), costUSD: 1_452.70 * factor, shareOfTokens: 0.622),
            RecapRankItem(id: "Codex", name: "Codex", calls: Int(1_760 * factor), totalTokens: Int(22_100_000 * factor), costUSD: 644.80 * factor, shareOfTokens: 0.239),
            RecapRankItem(id: "Antigravity", name: "Antigravity", calls: Int(1_120 * factor), totalTokens: Int(12_900_000 * factor), costUSD: 321.10 * factor, shareOfTokens: 0.139)
        ]

        let busiestDate = "\(year)-11-18"
        return RemoteRecapResponse(
            generatedAt: now,
            year: year,
            availableYears: availableYears,
            fromDate: "\(year)-01-01",
            toDate: dateKey(for: now),
            totalCalls: totalCalls,
            totalTokens: totalTokens,
            inputTokens: Int(Double(totalTokens) * 0.18),
            outputTokens: Int(Double(totalTokens) * 0.07),
            cacheReadTokens: Int(Double(totalTokens) * 0.64),
            cacheWriteTokens: Int(Double(totalTokens) * 0.11),
            reasoningTokens: Int(Double(totalTokens) * 0.025),
            costUSD: cost,
            cacheSavingsUSD: savings,
            activeDays: Int(212 * factor),
            busiestDay: RecapBusiestDay(dateKey: busiestDate, calls: Int(96 * factor), totalTokens: Int(1_680_000 * factor), costUSD: 41.30 * factor),
            topModels: topModels,
            topAgents: topAgents,
            topProviders: topProviders,
            fxRateCNY: 7.18
        )
    }

    // MARK: - Context Overview

    static func contextOverview(date: String? = nil, now: Date) -> RemoteContextOverviewResponse {
        let agents: [ContextAgentSummary] = [
            ContextAgentSummary(
                id: "claude-code",
                agent: "Claude Code",
                sampleCount: 42,
                avgPromptTokens: 118_400,
                maxPromptTokens: 176_200,
                windowSize: 200_000,
                avgFillRatio: 0.592,
                avgTurns: 6.4,
                parts: [
                    ContextPartShare(id: "system", kind: "system", tokens: 14_200, share: 0.12),
                    ContextPartShare(id: "tools", kind: "tools", tokens: 34_700, share: 0.29),
                    ContextPartShare(id: "history", kind: "history", tokens: 69_500, share: 0.59)
                ]
            ),
            ContextAgentSummary(
                id: "codex",
                agent: "Codex",
                sampleCount: 31,
                avgPromptTokens: 96_800,
                maxPromptTokens: 158_400,
                windowSize: 272_000,
                avgFillRatio: 0.356,
                avgTurns: 4.8,
                parts: [
                    ContextPartShare(id: "system", kind: "system", tokens: 8_700, share: 0.09),
                    ContextPartShare(id: "tools", kind: "tools", tokens: 23_200, share: 0.24),
                    ContextPartShare(id: "history", kind: "history", tokens: 64_900, share: 0.67)
                ]
            ),
            ContextAgentSummary(
                id: "pi",
                agent: "pi",
                sampleCount: 19,
                avgPromptTokens: 54_100,
                maxPromptTokens: 88_000,
                windowSize: 128_000,
                avgFillRatio: 0.423,
                avgTurns: 3.6,
                parts: [
                    ContextPartShare(id: "system", kind: "system", tokens: 6_400, share: 0.12),
                    ContextPartShare(id: "tools", kind: "tools", tokens: 19_200, share: 0.35),
                    ContextPartShare(id: "history", kind: "history", tokens: 28_500, share: 0.53)
                ]
            ),
            ContextAgentSummary(
                id: "antigravity",
                agent: "Antigravity",
                sampleCount: 14,
                avgPromptTokens: 186_000,
                maxPromptTokens: 412_000,
                windowSize: 1_000_000,
                avgFillRatio: 0.186,
                avgTurns: 2.4,
                parts: [
                    ContextPartShare(id: "system", kind: "system", tokens: 18_600, share: 0.10),
                    ContextPartShare(id: "tools", kind: "tools", tokens: 72_500, share: 0.39),
                    ContextPartShare(id: "history", kind: "history", tokens: 94_900, share: 0.51)
                ]
            )
        ]
        return RemoteContextOverviewResponse(
            generatedAt: now,
            date: date ?? dateKey(for: now),
            totalSamples: agents.reduce(0) { $0 + $1.sampleCount },
            agents: agents
        )
    }

    // MARK: - Routing

    static func routing(date: String?, now: Date) -> RemoteRoutingResponse {
        let cal = Calendar.current
        let todayKey = dateKey(for: now)
        var dates: [String] = []
        for offset in 0..<7 {
            if let d = cal.date(byAdding: .day, value: -offset, to: now) {
                dates.append(dateKey(for: d))
            }
        }
        let targetDate = date ?? todayKey
        let isToday = targetDate == todayKey

        let routes: [RoutingRecord]
        if isToday {
            routes = todayRoutes(now: now)
        } else {
            routes = historicalRoutes(dateKey: targetDate, now: now)
        }
        let stats = RoutingStageStats(
            totalCount: routes.count,
            reroutedCount: routes.filter(\.isRerouted).count,
            errorCount: routes.filter(\.isError).count
        )
        return RemoteRoutingResponse(
            generatedAt: now,
            selectedDate: targetDate,
            isToday: isToday,
            availableDates: dates,
            latestID: routes.map(\.id).max() ?? 0,
            stats: stats,
            routes: routes,
            fxRateCNY: 7.18,
            liveSource: "trace",
            traceSeq: 42,
            gatewayAddress: "127.0.0.1:3426"
        )
    }

    private static func candidate(
        id: String,
        provider: String,
        name: String,
        account: String,
        plan: String,
        model: String,
        usedPercent: Double?,
        usedWindow: String?,
        weekLow: Bool,
        isFallback: Bool,
        now: Date,
        icon: String? = nil,
        isFast: Bool = false,
        isResting: Bool = false,
        restReason: String? = nil,
        contextWindow: Int? = nil,
        lateTps: Double? = nil
    ) -> RoutingCandidate {
        let resolvedIcon: String = icon ?? {
            let lower = provider.lowercased()
            if lower.contains("claude") || lower.contains("anthropic") { return "claude-color" }
            if lower.contains("codex") || lower.contains("openai") { return "codex-color" }
            if lower.contains("antigravity") || lower.contains("gemini") || lower.contains("google") { return "antigravity-color" }
            if lower.contains("speedbear") { return "file:1530ae5fdbf8a9c9.ico" }
            if lower.contains("deepseek") { return "deepseek-color" }
            if lower.contains("qwen") { return "qwen-color" }
            if lower.contains("openrouter") { return "openrouter" }
            return provider.lowercased()
        }()
        return RoutingCandidate(
            id: id,
            provider: provider,
            name: name,
            accountLabel: account,
            kind: "subscription",
            plan: plan,
            model: model,
            routing: isFallback ? "fallback" : "primary",
            usedPercent: usedPercent,
            usedWindow: usedWindow,
            weekLow: weekLow,
            isFallback: isFallback,
            renewsAt: now.addingTimeInterval(3 * 86400),
            icon: resolvedIcon,
            isFast: isFast,
            isResting: isResting,
            restReason: restReason,
            contextWindow: contextWindow ?? 200_000,
            lateTps: lateTps,
            dueAt: now.addingTimeInterval(3 * 86400)
        )
    }

    /// Rich 7-part Magpie prompt summary (system / tools / skills / memory / files / results / chat)
    /// with believable items tailored per agent & folder, so Demo Mode showcases the treemap,
    /// 400-cell grid, contents breakdown and session sparkline immediately.
    private static func promptSummary(
        promptTokens: Int, window: Int, turns: Int,
        agent: String = "Claude Code", folder: String = "tide", counted: Bool = true
    ) -> RoutingPromptSummary {
        typealias Spec = (name: String, tag: String?, weight: Double, count: Int?)
        let key = agent.lowercased()
        let shares: [(String, Double)]
        if key.contains("codex") {
            shares = [("system", 0.05), ("tools", 0.10), ("skills", 0.02), ("memory", 0.05), ("files", 0.30), ("results", 0.28), ("chat", 0.20)]
        } else if key == "pi" || key.contains("gemini") {
            shares = [("system", 0.04), ("tools", 0.08), ("skills", 0.03), ("memory", 0.04), ("files", 0.40), ("results", 0.22), ("chat", 0.19)]
        } else if key.contains("t3") {
            shares = [("system", 0.07), ("tools", 0.18), ("skills", 0.05), ("memory", 0.08), ("files", 0.18), ("results", 0.16), ("chat", 0.28)]
        } else {
            shares = [("system", 0.06), ("tools", 0.14), ("skills", 0.04), ("memory", 0.07), ("files", 0.24), ("results", 0.21), ("chat", 0.24)]
        }

        let filesByFolder: [String: [Spec]] = [
            "tide": [
                ("TideIOS/TideIOSApp/Views/RoutingStageView.swift", "read", 0.24, nil),
                ("TideIOS/TideIOSApp/Views/RoutingView.swift", "read", 0.16, nil),
                ("Sources/TideModels/RoutingAndLedgerModels.swift", "read", 0.15, nil),
                ("TideIOS/TideIOSApp/TideIOSDemoFixtures.swift", "read", 0.13, nil),
                ("Sources/TideCore/Analytics/MagpieRoutingReader.swift", "read", 0.10, nil),
                ("TideIOS/TideIOSApp/Views/RouteDetailSheet.swift", "read", 0.07, nil),
                ("TideIOS/TideIOSApp/Views/MagpieHubLogoView.swift", "read", 0.03, nil),
                ("TideIOS/TideIOSApp/Views/TideColorBrandIcon.swift", "read", 0.03, nil),
                ("TideIOS/TideIOSApp/Views/UsageContextView.swift", "read", 0.025, nil),
                ("TideIOS/TideIOSApp/Views/SettingsView.swift", "read", 0.02, nil),
                ("TideIOS/TideIOSApp/Views/OverviewView.swift", "read", 0.025, nil)
            ],
            "superbear": [
                ("apps/desktop/src/main/updater.ts", "read", 0.26, nil),
                ("apps/desktop/src/renderer/memory/MemoryPage.tsx", "read", 0.20, nil),
                ("packages/core/src/routing/longpoll.ts", "read", 0.16, nil),
                ("docs/adr/0012-local-memory.md", "read", 0.12, nil),
                ("apps/desktop/mygo.json", "read", 0.04, nil),
                ("packages/core/src/routing/trace.ts", "read", 0.10, nil),
                ("packages/core/src/routing/jsonl.ts", "read", 0.07, nil),
                ("packages/core/src/routing/index.ts", "read", 0.05, nil)
            ],
            "network-hub": [
                ("clients/mihomo/mihomo-sukka-template.yaml", "read", 0.34, nil),
                ("clients/surge/template.conf", "read", 0.24, nil),
                ("docs/10-对外分享-DMIT节点.md", "read", 0.14, nil),
                ("scripts/sync-surge.sh", "read", 0.10, nil),
                ("Makefile", "read", 0.06, nil),
                ("image", "image", 0.12, nil)
            ]
        ]
        let isCodex = key.contains("codex")
        let specs: [String: [Spec]] = [
            "system": [
                ("prompt", nil, 0.70, nil),
                ("harness", nil, 0.15, nil),
                ("environment", nil, 0.12, nil),
                ("billing", nil, 0.03, nil)
            ],
            "tools": isCodex ? [
                ("shell", nil, 0.30, nil),
                ("apply_patch", nil, 0.26, nil),
                ("mcp__magpie__context7__query-docs", "mcp", 0.18, nil),
                ("mcp__t3-code__delegate_task", "mcp", 0.14, nil),
                ("update_plan", nil, 0.12, nil)
            ] : [
                ("Bash", nil, 0.18, nil),
                ("Edit", nil, 0.14, nil),
                ("Read", nil, 0.12, nil),
                ("mcp__magpie__brave-search__brave_web_search", "mcp", 0.12, nil),
                ("mcp__magpie__context7__query-docs", "mcp", 0.10, nil),
                ("mcp__t3-code__delegate_task", "mcp", 0.10, nil),
                ("Grep", nil, 0.08, nil),
                ("Agent", nil, 0.07, nil),
                ("WebFetch", nil, 0.05, nil),
                ("TodoWrite", nil, 0.04, nil)
            ],
            "skills": [
                ("skills", "skills", 0.46, nil),
                ("model-routing", "skills", 0.22, nil),
                ("code-review", "skills", 0.18, nil),
                ("diagnosing-bugs", "skills", 0.14, nil)
            ],
            "memory": [
                ("~/.claude/CLAUDE.md", "user", 0.38, nil),
                ("\(folder)/AGENTS.md", "project", 0.30, nil),
                ("reminders", "reminder", 0.20, nil),
                ("memory/MEMORY.md", "memory", 0.12, nil)
            ],
            "files": filesByFolder[folder] ?? filesByFolder["tide"]!,
            "results": isCodex ? [
                ("shell", "shell", 0.52, 9),
                ("apply_patch", "result", 0.22, 4),
                ("mcp__magpie__context7__query-docs", "mcp", 0.26, 2)
            ] : [
                ("Bash", "shell", 0.40, 7),
                ("Grep", "result", 0.18, 5),
                ("mcp__magpie__brave-search__brave_web_search", "mcp", 0.16, 2),
                ("Agent", "result", 0.14, 1),
                ("WebFetch", "result", 0.12, 2)
            ]
        ]

        func items(kind: String, total: Int) -> [ContextPromptItem] {
            if kind == "chat" {
                let recent = max(1, min(turns, 4))
                var list: [Spec] = []
                for offset in 0..<recent {
                    let turn = turns - offset
                    list.append(("\(turn)", "turn", offset == 0 ? 0.34 : 0.18 - Double(offset) * 0.02, nil))
                }
                if turns > recent {
                    list.append(("\(turns - recent)", "turns", 0.22, turns - recent))
                }
                return distribute(kind: kind, specs: list, total: total)
            }
            return distribute(kind: kind, specs: specs[kind] ?? [], total: total)
        }

        func distribute(kind: String, specs: [Spec], total: Int) -> [ContextPromptItem] {
            let weightSum = max(0.0001, specs.reduce(0) { $0 + $1.weight })
            var remaining = total
            return specs.enumerated().map { index, spec in
                let tokens = index == specs.count - 1
                    ? max(0, remaining)
                    : Int(Double(total) * spec.weight / weightSum)
                remaining -= tokens
                return ContextPromptItem(id: "\(kind)-\(index)", name: spec.name, tag: spec.tag, tokens: tokens, count: spec.count)
            }
        }

        var remaining = promptTokens
        let parts: [ContextPartShare] = shares.enumerated().map { index, entry in
            let tokens = index == shares.count - 1 ? max(0, remaining) : Int(Double(promptTokens) * entry.1)
            remaining -= tokens
            return ContextPartShare(
                id: entry.0, kind: entry.0, tokens: tokens,
                share: Double(tokens) / Double(max(1, promptTokens)),
                items: items(kind: entry.0, total: tokens)
            )
        }
        return RoutingPromptSummary(window: window, tokens: promptTokens, turns: turns, parts: parts, counted: counted, held: false)
    }

    private static func todayRoutes(now: Date) -> [RoutingRecord] {
        let claudeCandidates = [
            candidate(id: "c-claude-main", provider: "Claude", name: "Claude", account: maskedAccounts[0], plan: "Max", model: "claude-opus-5-5", usedPercent: 91, usedWindow: "5h", weekLow: true, isFallback: false, now: now, isFast: true, lateTps: 44.2),
            candidate(id: "c-claude-alt", provider: "Claude", name: "Claude", account: maskedAccounts[1], plan: "Max", model: "claude-opus-5-5", usedPercent: 8, usedWindow: "5h", weekLow: false, isFallback: true, now: now, isResting: false, lateTps: 51.8)
        ]
        let codexCandidates = [
            candidate(id: "c-codex-main", provider: "Codex", name: "Codex", account: maskedAccounts[3], plan: "Pro", model: "gpt-6.3-astra", usedPercent: 17, usedWindow: "7d", weekLow: false, isFallback: false, now: now, contextWindow: 272_000, lateTps: 62.4),
            candidate(id: "c-codex-personal", provider: "Codex", name: "Codex", account: maskedAccounts[4], plan: "Plus", model: "gpt-6.3-astra", usedPercent: 54, usedWindow: "7d", weekLow: false, isFallback: true, now: now, contextWindow: 272_000, lateTps: 58.6)
        ]
        let agyCandidates = [
            candidate(id: "c-agy", provider: "Antigravity", name: "Antigravity", account: "默认", plan: "AI Ultra", model: "gemini-4-neon", usedPercent: 78, usedWindow: "7d", weekLow: true, isFallback: false, now: now, contextWindow: 1_000_000, lateTps: 49.8)
        ]

        return [
            RoutingRecord(
                id: 1006, timestamp: now.addingTimeInterval(-480), agent: "Claude Code", provider: "Claude",
                sessionID: "sess-demo-7f3a9c21", folder: "tide", model: "claude-opus-5-5", servedModel: "claude-opus-5-5",
                isModelMismatch: false, effort: "high",
                group: RoutingGroupInfo(id: "claude-cli", ref: "claude", name: "Claude CLI", routing: "smart", affinity: "session", isAuto: true, members: [maskedAccounts[0], maskedAccounts[1]]),
                affinity: RoutingAffinityInfo(mode: "session", turn: 6, within: true, last: maskedAccounts[0], kept: true, why: "同会话缓存命中", cacheRead: 86_400, cacheWrite: 1_200),
                candidates: claudeCandidates,
                attempts: [RoutingAttempt(id: "a-1006-1", candidateID: "c-claude-main", model: "claude-opus-5-5", servedModel: "claude-opus-5-5", effort: "high", startedAt: now.addingTimeInterval(-480), done: true, status: 200, durationMs: 2480, ttftMs: 760, firstTextMs: 820, firstReasoningMs: 520, flowMs: 1720, error: nil)],
                prompt: promptSummary(promptTokens: 118_400, window: 200_000, turns: 6, agent: "Claude Code", folder: "tide"),
                masked: RoutingMaskedSummary(count: 4, distinctCount: 3, kinds: ["email": 2, "phone": 1, "token": 1]),
                done: true, status: 200, durationMs: 2480, ttftMs: 760, flowMs: 1720,
                inputTokens: 10_400, outputTokens: 2_180, cacheReadTokens: 86_400, cacheWriteTokens: 1_200, reasoningTokens: 640,
                costUSD: 0.86, cacheSavingsUSD: 0.22, isRerouted: false, isError: false, tokensPerSecond: 44.2,
                sessionTitle: "迁移路由舞台到 1:1 视觉", fastBolts: 1, icon: "claude-color"
            ),
            RoutingRecord(
                id: 1005, timestamp: now.addingTimeInterval(-1320), agent: "Claude Code", provider: "Claude",
                sessionID: "sess-demo-7f3a9c21", folder: "tide", model: "claude-opus-5-5", servedModel: "claude-sonnet-5-5",
                isModelMismatch: true, effort: "high",
                group: RoutingGroupInfo(id: "claude-cli", ref: "claude", name: "Claude CLI", routing: "smart", affinity: "session", isAuto: true, members: [maskedAccounts[0], maskedAccounts[1]]),
                affinity: RoutingAffinityInfo(mode: "session", turn: 5, within: true, last: maskedAccounts[0], kept: true, why: "5h 额度紧张，降级轻量模型", cacheRead: 64_200, cacheWrite: 1_600),
                candidates: claudeCandidates,
                attempts: [RoutingAttempt(id: "a-1005-1", candidateID: "c-claude-main", model: "claude-opus-5-5", servedModel: "claude-sonnet-5-5", effort: "high", startedAt: now.addingTimeInterval(-1320), done: true, status: 200, durationMs: 1860, ttftMs: 540, firstTextMs: 610, firstReasoningMs: nil, flowMs: 1320, error: nil)],
                prompt: promptSummary(promptTokens: 92_100, window: 200_000, turns: 5, agent: "Claude Code", folder: "tide"),
                masked: RoutingMaskedSummary(count: 2, distinctCount: 2, kinds: ["email": 2]),
                done: true, status: 200, durationMs: 1860, ttftMs: 540, flowMs: 1320,
                inputTokens: 8_200, outputTokens: 1_640, cacheReadTokens: 64_200, cacheWriteTokens: 1_600, reasoningTokens: 320,
                costUSD: 0.42, cacheSavingsUSD: 0.14, isRerouted: false, isError: false, tokensPerSecond: 58.6,
                sessionTitle: "优化用量账本 KPI 布局", icon: "claude-color"
            ),
            RoutingRecord(
                id: 1004, timestamp: now.addingTimeInterval(-3300), agent: "Codex", provider: "Codex",
                sessionID: "sess-demo-1b2c3d4e", folder: "superbear", model: "gpt-6.3-astra", servedModel: "gpt-6.3-astra",
                isModelMismatch: false, effort: "medium",
                group: RoutingGroupInfo(id: "codex-cli", ref: "codex", name: "Codex CLI", routing: "auto", affinity: "session", isAuto: true, members: [maskedAccounts[3], maskedAccounts[4]]),
                affinity: RoutingAffinityInfo(mode: "session", turn: 3, within: true, last: maskedAccounts[3], kept: true, why: "同会话缓存命中", cacheRead: 48_900, cacheWrite: 900),
                candidates: codexCandidates,
                attempts: [RoutingAttempt(id: "a-1004-1", candidateID: "c-codex-main", model: "gpt-6.3-astra", servedModel: "gpt-6.3-astra", effort: "medium", startedAt: now.addingTimeInterval(-3300), done: true, status: 200, durationMs: 1620, ttftMs: 430, firstTextMs: 470, firstReasoningMs: 310, flowMs: 1190, error: nil)],
                prompt: promptSummary(promptTokens: 96_800, window: 272_000, turns: 3, agent: "Codex", folder: "superbear"),
                masked: RoutingMaskedSummary(count: 1, distinctCount: 1, kinds: ["email": 1]),
                done: true, status: 200, durationMs: 1620, ttftMs: 430, flowMs: 1190,
                inputTokens: 6_900, outputTokens: 1_920, cacheReadTokens: 48_900, cacheWriteTokens: 900, reasoningTokens: 480,
                costUSD: 0.64, cacheSavingsUSD: 0.18, isRerouted: false, isError: false, tokensPerSecond: 62.4,
                sessionTitle: "修复 macOS 菜单栏长轮询", fastBolts: 1, icon: "codex-color"
            ),
            RoutingRecord(
                id: 1003, timestamp: now.addingTimeInterval(-7200), agent: "pi", provider: "Antigravity",
                sessionID: "sess-demo-9a8b7c6d", folder: "network-hub", model: "gemini-4-neon", servedModel: "gemini-4-neon",
                isModelMismatch: false, effort: "medium",
                group: RoutingGroupInfo(id: "agy", ref: "antigravity", name: "Antigravity", routing: "auto", affinity: "none", isAuto: true, members: ["默认"]),
                affinity: nil,
                candidates: agyCandidates,
                attempts: [RoutingAttempt(id: "a-1003-1", candidateID: "c-agy", model: "gemini-4-neon", servedModel: "gemini-4-neon", effort: "medium", startedAt: now.addingTimeInterval(-7200), done: true, status: 200, durationMs: 2140, ttftMs: 680, firstTextMs: 740, firstReasoningMs: 410, flowMs: 1460, error: nil)],
                prompt: promptSummary(promptTokens: 186_000, window: 1_000_000, turns: 2, agent: "pi", folder: "network-hub"),
                masked: RoutingMaskedSummary(count: 0, distinctCount: 0, kinds: [:]),
                done: true, status: 200, durationMs: 2140, ttftMs: 680, flowMs: 1460,
                inputTokens: 9_600, outputTokens: 2_400, cacheReadTokens: 54_000, cacheWriteTokens: 600, reasoningTokens: 520,
                costUSD: 0.31, cacheSavingsUSD: 0.06, isRerouted: false, isError: false, tokensPerSecond: 49.8,
                sessionTitle: "整理原型对比笔记", icon: "antigravity-color"
            ),
            RoutingRecord(
                id: 1002, timestamp: now.addingTimeInterval(-14400), agent: "Claude Code", provider: "Claude",
                sessionID: "sess-demo-7f3a9c21", folder: "tide", model: "claude-opus-5-5", servedModel: nil,
                isModelMismatch: false, effort: "high",
                group: RoutingGroupInfo(id: "claude-cli", ref: "claude", name: "Claude CLI", routing: "smart", affinity: "session", isAuto: true, members: [maskedAccounts[0], maskedAccounts[1]]),
                affinity: RoutingAffinityInfo(mode: "session", turn: 4, within: true, last: maskedAccounts[0], kept: true, why: "同会话缓存命中", cacheRead: 38_000, cacheWrite: 0),
                candidates: claudeCandidates,
                attempts: [
                    RoutingAttempt(id: "a-1002-1", candidateID: "c-claude-main", model: "claude-opus-5-5", servedModel: nil, effort: "high", startedAt: now.addingTimeInterval(-14400), done: true, status: 429, durationMs: 240, ttftMs: nil, firstTextMs: nil, firstReasoningMs: nil, flowMs: nil, error: "rate_limit_error"),
                    RoutingAttempt(id: "a-1002-2", candidateID: "c-claude-alt", model: "claude-opus-5-5", servedModel: nil, effort: "high", startedAt: now.addingTimeInterval(-14390), done: true, status: 500, durationMs: 610, ttftMs: nil, firstTextMs: nil, firstReasoningMs: nil, flowMs: nil, error: "upstream_unavailable")
                ],
                prompt: promptSummary(promptTokens: 88_000, window: 200_000, turns: 4, agent: "Claude Code", folder: "tide"),
                masked: RoutingMaskedSummary(count: 3, distinctCount: 2, kinds: ["email": 2, "phone": 1]),
                done: true, status: 500, durationMs: 850, ttftMs: nil, flowMs: nil,
                inputTokens: 8_800, outputTokens: 0, cacheReadTokens: 38_000, cacheWriteTokens: 0, reasoningTokens: 0,
                costUSD: 0.0, cacheSavingsUSD: 0.0, isRerouted: true, isError: true, tokensPerSecond: nil,
                sessionTitle: "重放 429 故障转移", movedTo: "speedbear", movedWhy: "主账号 429 限流", icon: "claude-color"
            ),
            RoutingRecord(
                id: 1001, timestamp: now.addingTimeInterval(-21600), agent: "T3 Code", provider: "Claude",
                sessionID: "sess-demo-5e4f3a2b", folder: "tide", model: "claude-sonnet-5-5", servedModel: "claude-sonnet-5-5",
                isModelMismatch: false, effort: "medium",
                group: RoutingGroupInfo(id: "claude-cli", ref: "claude", name: "Claude CLI", routing: "smart", affinity: "session", isAuto: true, members: [maskedAccounts[0], maskedAccounts[1]]),
                affinity: RoutingAffinityInfo(mode: "session", turn: 2, within: true, last: maskedAccounts[0], kept: true, why: "同会话缓存命中", cacheRead: 32_400, cacheWrite: 700),
                candidates: claudeCandidates,
                attempts: [RoutingAttempt(id: "a-1001-1", candidateID: "c-claude-main", model: "claude-sonnet-5-5", servedModel: "claude-sonnet-5-5", effort: "medium", startedAt: now.addingTimeInterval(-21600), done: true, status: 200, durationMs: 1520, ttftMs: 460, firstTextMs: 500, firstReasoningMs: nil, flowMs: 1060, error: nil)],
                prompt: promptSummary(promptTokens: 64_000, window: 200_000, turns: 2, agent: "T3 Code", folder: "tide"),
                masked: RoutingMaskedSummary(count: 1, distinctCount: 1, kinds: ["email": 1]),
                done: true, status: 200, durationMs: 1520, ttftMs: 460, flowMs: 1060,
                inputTokens: 5_200, outputTokens: 1_280, cacheReadTokens: 32_400, cacheWriteTokens: 700, reasoningTokens: 140,
                costUSD: 0.28, cacheSavingsUSD: 0.08, isRerouted: false, isError: false, tokensPerSecond: 54.0,
                sessionTitle: "补全账本详情延迟瀑布", icon: "claude-color"
            )
        ]
    }

    private static func historicalRoutes(dateKey target: String, now: Date) -> [RoutingRecord] {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar.current
        formatter.dateFormat = "yyyy-MM-dd"
        let base = formatter.date(from: target) ?? now.addingTimeInterval(-86400)
        let candidates = [
            candidate(id: "c-claude-main", provider: "Claude", name: "Claude", account: maskedAccounts[0], plan: "Max", model: "claude-opus-5-5", usedPercent: 46, usedWindow: "7d", weekLow: false, isFallback: false, now: base, lateTps: 46.5),
            candidate(id: "c-claude-alt", provider: "Claude", name: "Claude", account: maskedAccounts[1], plan: "Max", model: "claude-opus-5-5", usedPercent: 21, usedWindow: "7d", weekLow: false, isFallback: true, now: base, lateTps: 52.0)
        ]
        let group = RoutingGroupInfo(id: "claude-cli", ref: "claude", name: "Claude CLI", routing: "smart", affinity: "session", isAuto: true, members: [maskedAccounts[0], maskedAccounts[1]])
        return [
            RoutingRecord(
                id: 905, timestamp: base.addingTimeInterval(15 * 3600), agent: "Claude Code", provider: "Claude",
                sessionID: "sess-demo-hist-2", folder: "tide", model: "claude-opus-5-5", servedModel: "claude-opus-5-5",
                isModelMismatch: false, effort: "high", group: group,
                affinity: RoutingAffinityInfo(mode: "session", turn: 4, within: true, last: maskedAccounts[0], kept: true, why: "同会话缓存命中", cacheRead: 72_000, cacheWrite: 1_000),
                candidates: candidates,
                attempts: [RoutingAttempt(id: "a-905-1", candidateID: "c-claude-main", model: "claude-opus-5-5", servedModel: "claude-opus-5-5", effort: "high", startedAt: base.addingTimeInterval(15 * 3600), done: true, status: 200, durationMs: 2240, ttftMs: 720, firstTextMs: 780, firstReasoningMs: 460, flowMs: 1520, error: nil)],
                prompt: promptSummary(promptTokens: 102_000, window: 200_000, turns: 4, agent: "Claude Code", folder: "tide"),
                masked: RoutingMaskedSummary(count: 2, distinctCount: 2, kinds: ["email": 2]),
                done: true, status: 200, durationMs: 2240, ttftMs: 720, flowMs: 1520,
                inputTokens: 9_100, outputTokens: 1_980, cacheReadTokens: 72_000, cacheWriteTokens: 1_000, reasoningTokens: 520,
                costUSD: 0.78, cacheSavingsUSD: 0.19, isRerouted: false, isError: false, tokensPerSecond: 46.5,
                sessionTitle: "回顾历史路由记录", icon: "claude-color"
            ),
            RoutingRecord(
                id: 904, timestamp: base.addingTimeInterval(11 * 3600), agent: "T3 Code", provider: "Claude",
                sessionID: "sess-demo-hist-1", folder: "superbear", model: "claude-sonnet-5-5", servedModel: "claude-sonnet-5-5",
                isModelMismatch: false, effort: "medium", group: group,
                affinity: nil, candidates: candidates,
                attempts: [RoutingAttempt(id: "a-904-1", candidateID: "c-claude-main", model: "claude-sonnet-5-5", servedModel: "claude-sonnet-5-5", effort: "medium", startedAt: base.addingTimeInterval(11 * 3600), done: true, status: 200, durationMs: 1380, ttftMs: 420, firstTextMs: 460, firstReasoningMs: nil, flowMs: 960, error: nil)],
                prompt: promptSummary(promptTokens: 58_000, window: 200_000, turns: 2, agent: "T3 Code", folder: "superbear"),
                masked: RoutingMaskedSummary(count: 1, distinctCount: 1, kinds: ["email": 1]),
                done: true, status: 200, durationMs: 1380, ttftMs: 420, flowMs: 960,
                inputTokens: 4_800, outputTokens: 1_120, cacheReadTokens: 28_000, cacheWriteTokens: 400, reasoningTokens: 120,
                costUSD: 0.24, cacheSavingsUSD: 0.06, isRerouted: false, isError: false, tokensPerSecond: 56.2,
                sessionTitle: "核对渠道分组详情", fastBolts: 1, icon: "claude-color"
            ),
            RoutingRecord(
                id: 903, timestamp: base.addingTimeInterval(9 * 3600), agent: "pi", provider: "Claude",
                sessionID: "sess-demo-hist-3", folder: "network-hub", model: "claude-opus-5-5", servedModel: "claude-opus-5-5",
                isModelMismatch: false, effort: "medium", group: group,
                affinity: nil, candidates: candidates,
                attempts: [
                    RoutingAttempt(id: "a-903-1", candidateID: "c-claude-main", model: "claude-opus-5-5", servedModel: nil, effort: "medium", startedAt: base.addingTimeInterval(9 * 3600), done: true, status: 429, durationMs: 210, ttftMs: nil, firstTextMs: nil, firstReasoningMs: nil, flowMs: nil, error: "rate_limit_error"),
                    RoutingAttempt(id: "a-903-2", candidateID: "c-claude-alt", model: "claude-opus-5-5", servedModel: "claude-opus-5-5", effort: "medium", startedAt: base.addingTimeInterval(9 * 3600 + 12), done: true, status: 200, durationMs: 1960, ttftMs: 610, firstTextMs: 660, firstReasoningMs: 380, flowMs: 1350, error: nil)
                ],
                prompt: promptSummary(promptTokens: 76_000, window: 200_000, turns: 3, agent: "pi", folder: "network-hub"),
                masked: RoutingMaskedSummary(count: 2, distinctCount: 1, kinds: ["email": 2]),
                done: true, status: 200, durationMs: 2170, ttftMs: 610, flowMs: 1350,
                inputTokens: 7_200, outputTokens: 1_640, cacheReadTokens: 44_000, cacheWriteTokens: 600, reasoningTokens: 380,
                costUSD: 0.58, cacheSavingsUSD: 0.12, isRerouted: true, isError: false, tokensPerSecond: 48.1,
                sessionTitle: "429 后改派备用账号", movedTo: "Claude 备用账号", movedWhy: "主账号 429 限流", icon: "claude-color"
            )
        ]
    }

    /// Demo-only helper used by `simulateDemoRoute(failover:)`.
    /// Spawns an in-flight (`pending`) route, optionally fails over to `speedbear` at 1.1s (429),
    /// and completes to `200 OK` at 3.2s.
    enum DemoLivePhase {
        case pending
        case failover
        case done
    }

    static func synthesizedRoute(
        id: Int64, failover: Bool, now: Date, phase: DemoLivePhase = .done
    ) -> RoutingRecord {
        let speedbearIcon = "file:1530ae5fdbf8a9c9.ico"
        let claudeCandidates = [
            candidate(id: "c-claude-main", provider: "Claude", name: "Claude", account: maskedAccounts[0], plan: "Max", model: "claude-opus-5-5", usedPercent: failover ? 97 : 86, usedWindow: "5h", weekLow: true, isFallback: false, now: now, isFast: true, isResting: failover && phase != .pending, restReason: failover && phase != .pending ? "429 休息中" : nil, lateTps: 45.6),
            candidate(id: "c-claude-alt", provider: "Claude", name: "Claude", account: maskedAccounts[1], plan: "Max", model: "claude-opus-5-5", usedPercent: 8, usedWindow: "5h", weekLow: false, isFallback: true, now: now, lateTps: 51.2)
        ]
        let speedbearCandidate = candidate(
            id: "c-speedbear", provider: "speedbear", name: "speedbear", account: "speedbear", plan: "API",
            model: "claude-opus-5-5", usedPercent: 31, usedWindow: "5h", weekLow: false, isFallback: false,
            now: now, icon: speedbearIcon, isFast: true, lateTps: 48.4
        )
        let candidates: [RoutingCandidate] = failover ? [claudeCandidates[0], speedbearCandidate, claudeCandidates[1]] : claudeCandidates

        let started = now
        let attempts: [RoutingAttempt]
        if failover {
            let first = RoutingAttempt(
                id: "a-\(id)-1", candidateID: "c-claude-main", model: "claude-opus-5-5", servedModel: nil,
                effort: "high", startedAt: started, done: phase != .pending,
                status: phase == .pending ? nil : 429, durationMs: phase == .pending ? nil : 220,
                ttftMs: nil, firstTextMs: nil, firstReasoningMs: nil, flowMs: nil,
                error: phase == .pending ? nil : "rate_limit_error"
            )
            if phase == .pending {
                attempts = [first]
            } else if phase == .failover {
                attempts = [
                    first,
                    RoutingAttempt(
                        id: "a-\(id)-2", candidateID: "c-speedbear", model: "claude-opus-5-5",
                        servedModel: nil, effort: "high", startedAt: now.addingTimeInterval(1.1),
                        done: false, status: nil, durationMs: nil, ttftMs: nil, firstTextMs: nil,
                        firstReasoningMs: nil, flowMs: nil, error: nil
                    )
                ]
            } else {
                attempts = [
                    first,
                    RoutingAttempt(
                        id: "a-\(id)-2", candidateID: "c-speedbear", model: "claude-opus-5-5",
                        servedModel: "claude-opus-5-5", effort: "high", startedAt: now.addingTimeInterval(1.1),
                        done: true, status: 200, durationMs: 1980, ttftMs: 590, firstTextMs: 640,
                        firstReasoningMs: 360, flowMs: 1390, error: nil
                    )
                ]
            }
        } else {
            attempts = [
                RoutingAttempt(
                    id: "a-\(id)-1", candidateID: "c-claude-main", model: "claude-opus-5-5",
                    servedModel: phase == .done ? "claude-opus-5-5" : nil, effort: "high",
                    startedAt: started, done: phase == .done, status: phase == .done ? 200 : nil,
                    durationMs: phase == .done ? 2140 : nil, ttftMs: phase == .done ? 620 : nil,
                    firstTextMs: phase == .done ? 680 : nil, firstReasoningMs: phase == .done ? 400 : nil,
                    flowMs: phase == .done ? 1520 : nil, error: nil
                )
            ]
        }

        let isDone = phase == .done
        let movedTo: String? = (failover && phase != .pending) ? "speedbear" : nil
        let movedWhy: String? = (failover && phase != .pending) ? "主账号 429，切换备用供应商" : nil
        let provider: String = movedTo == "speedbear" ? "speedbear" : "Claude"
        let totalDuration = attempts.compactMap(\.durationMs).reduce(0, +)
        return RoutingRecord(
            id: id,
            timestamp: now,
            agent: "Claude Code",
            provider: provider,
            sessionID: "sess-demo-live",
            folder: "tide",
            model: "claude-opus-5-5",
            servedModel: isDone ? "claude-opus-5-5" : nil,
            isModelMismatch: false,
            effort: "high",
            group: RoutingGroupInfo(id: "claude-cli", ref: "claude", name: "Claude CLI", routing: "smart", affinity: "session", isAuto: true, members: [maskedAccounts[0], maskedAccounts[1]]),
            affinity: RoutingAffinityInfo(mode: "session", turn: failover ? 7 : 8, within: true, last: movedTo == "speedbear" ? "speedbear" : maskedAccounts[0], kept: true, why: failover ? "主账号限流，切换备用请求通道" : "同会话缓存命中", cacheRead: failover ? 21_000 : 92_400, cacheWrite: 1_100),
            candidates: candidates,
            attempts: attempts,
            prompt: promptSummary(promptTokens: 124_000, window: 200_000, turns: failover ? 7 : 8, agent: "Claude Code", folder: "tide"),
            masked: RoutingMaskedSummary(count: failover ? 3 : 2, distinctCount: 2, kinds: ["email": 2, "phone": 1]),
            done: isDone,
            status: isDone ? 200 : nil,
            durationMs: isDone ? totalDuration : nil,
            ttftMs: isDone ? (failover ? 590 : 620) : nil,
            flowMs: isDone ? (failover ? 1390 : 1520) : nil,
            inputTokens: 11_200,
            outputTokens: isDone ? 2_320 : 0,
            cacheReadTokens: isDone ? (failover ? 21_000 : 92_400) : 0,
            cacheWriteTokens: isDone ? 1_100 : 0,
            reasoningTokens: isDone ? 680 : 0,
            costUSD: isDone ? (failover ? 0.52 : 0.88) : 0,
            cacheSavingsUSD: isDone ? (failover ? 0.06 : 0.24) : 0,
            isRerouted: movedTo != nil,
            isError: false,
            tokensPerSecond: isDone ? 45.6 : nil,
            sessionTitle: failover ? "演示 · 429 改派到 speedbear" : "演示 · 实时模拟请求",
            movedTo: movedTo,
            movedWhy: movedWhy,
            isPending: !isDone,
            fastBolts: 1,
            icon: movedTo == "speedbear" ? speedbearIcon : "claude-color"
        )
    }
}
