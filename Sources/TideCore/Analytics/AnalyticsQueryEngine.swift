import Foundation

/// High-level query facade combining Tide's live quota snapshots, SQLite usage history,
/// Magpie pricing/FX rates, and read-only balance snapshots into mobile-ready DTOs.
public struct AnalyticsQueryEngine: Sendable {
    private let store: UsageHistoryStore
    private let balanceReader: MagpieBalanceReader
    private let clock: ClockProviding

    public init(
        store: UsageHistoryStore,
        balanceReader: MagpieBalanceReader = MagpieBalanceReader(),
        clock: ClockProviding = SystemClock()
    ) {
        self.store = store
        self.balanceReader = balanceReader
        self.clock = clock
    }

    public func buildOverview(
        snapshots: [AccountSnapshot],
        fxRateCNY: Double?,
        hostName: String = ProcessInfo.processInfo.hostName,
        now: Date? = nil,
        calendar: Calendar = .current
    ) async -> RemoteOverviewResponse {
        let referenceNow = now ?? clock.now()
        let todayStart = calendar.startOfDay(for: referenceNow)
        let tomorrowStart = calendar.date(byAdding: .day, value: 1, to: todayStart) ?? todayStart.addingTimeInterval(86_400)
        let sevenDaysAgoStart = calendar.date(byAdding: .day, value: -7, to: todayStart) ?? todayStart.addingTimeInterval(-7 * 86_400)

        let rows8Days = await store.fetchHourlyRows(
            from: Int64(sevenDaysAgoStart.timeIntervalSince1970),
            to: Int64(tomorrowStart.timeIntervalSince1970)
        )

        let todayStartEpoch = Int64(todayStart.timeIntervalSince1970)
        let todayRows = rows8Days.filter { $0.hourEpoch >= todayStartEpoch }
        let prior7dRows = rows8Days.filter { $0.hourEpoch < todayStartEpoch }

        var todayTotals = UsageTotals.zero
        var dailyProviderSpendUSD: [String: Double] = [:]
        for row in todayRows {
            todayTotals.add(row.totals)
            dailyProviderSpendUSD[row.provider, default: 0] += row.totals.costUSD
        }

        // Compute 7-day average daily spend across the preceding 7 calendar days (or active days if fewer).
        var priorByDay: [Int64: Double] = [:]
        var provider7dTotalUSD: [String: Double] = [:]
        for row in prior7dRows {
            let dayStart = calendar.startOfDay(for: Date(timeIntervalSince1970: TimeInterval(row.hourEpoch)))
            let key = Int64(dayStart.timeIntervalSince1970)
            priorByDay[key, default: 0] += row.totals.costUSD
            provider7dTotalUSD[row.provider, default: 0] += row.totals.costUSD
        }
        // Include today for provider 7d runway denominator if no prior days exist.
        let providerDivisor = Double(max(1, priorByDay.count))
        var avg7dProviderSpendUSD: [String: Double] = [:]
        if priorByDay.isEmpty {
            avg7dProviderSpendUSD = dailyProviderSpendUSD
        } else {
            for (prov, sum) in provider7dTotalUSD {
                avg7dProviderSpendUSD[prov] = sum / providerDivisor
            }
        }

        let sevenDayAvgCostUSD: Double
        if !priorByDay.isEmpty {
            let sum = priorByDay.values.reduce(0, +)
            sevenDayAvgCostUSD = sum / Double(priorByDay.count)
        } else {
            sevenDayAvgCostUSD = todayTotals.costUSD
        }

        let todayVsRatio: Double? = sevenDayAvgCostUSD > 0.01
            ? (todayTotals.costUSD / sevenDayAvgCostUSD)
            : nil

        let deltas = await store.computeWindowDeltas(for: snapshots, now: referenceNow, calendar: calendar)
        let deltaLookup = Dictionary(uniqueKeysWithValues: deltas.map { ("\($0.accountID.uuidString):\($0.windowID)", $0) })

        // Identify the tightest window across all loaded snapshots.
        var tightestMatch: (snapshot: AccountSnapshot, window: QuotaWindow)?
        for snap in snapshots {
            for win in snap.windows {
                if let current = tightestMatch {
                    if win.remainingPercent < current.window.remainingPercent {
                        tightestMatch = (snap, win)
                    }
                } else {
                    tightestMatch = (snap, win)
                }
            }
        }

        let tightestDelta = tightestMatch.flatMap {
            deltaLookup["\($0.snapshot.accountID.uuidString):\($0.window.id)"]
        }

        let hero = OverviewHeroSummary(
            tightestAccountAlias: tightestMatch?.snapshot.alias,
            tightestProvider: tightestMatch?.snapshot.provider,
            tightestWindowLabel: tightestMatch?.window.label,
            tightestRemainingPercent: tightestMatch?.window.remainingPercent,
            tightestResetsAt: tightestMatch?.window.resetsAt,
            tightestWillExhaustBeforeReset: tightestDelta?.willExhaustBeforeReset ?? false,
            tightestEstimatedMinutesToExhaustion: tightestDelta?.estimatedMinutesToExhaustion,
            todayCostUSD: todayTotals.costUSD,
            todayCalls: todayTotals.calls,
            todayEffectiveTokens: todayTotals.effectiveTokens,
            todayTotalTokens: todayTotals.totalTokens,
            sevenDayAvgCostUSD: sevenDayAvgCostUSD,
            todayVsSevenDayRatio: todayVsRatio,
            fxRateCNY: fxRateCNY
        )

        let hourlyToday = buildHourlyBuckets(rows: todayRows, dayStart: todayStart, calendar: calendar)
        let last7Start = calendar.date(byAdding: .day, value: -6, to: todayStart) ?? todayStart.addingTimeInterval(-6 * 86_400)
        let dailyLast7Days = buildDailyBuckets(
            rows: rows8Days.filter { $0.hourEpoch >= Int64(last7Start.timeIntervalSince1970) },
            startDay: last7Start,
            dayCount: 7,
            calendar: calendar
        )

        let balances = balanceReader.readBalances(
            dailyProviderSpendUSD: dailyProviderSpendUSD,
            avg7dProviderSpendUSD: avg7dProviderSpendUSD,
            fxRateCNY: fxRateCNY
        )

        return RemoteOverviewResponse(
            generatedAt: referenceNow,
            hostName: hostName,
            hero: hero,
            snapshots: snapshots,
            windowDeltas: deltas,
            balances: balances,
            hourlyToday: hourlyToday,
            dailyLast7Days: dailyLast7Days,
            fxRateCNY: fxRateCNY
        )
    }

    public func buildAnalytics(
        range: AnalyticsRange,
        fxRateCNY: Double?,
        now: Date? = nil,
        calendar: Calendar = .current,
        sessionLimit: Int = 10
    ) async -> RemoteAnalyticsResponse {
        let referenceNow = now ?? clock.now()
        let todayStart = calendar.startOfDay(for: referenceNow)
        let tomorrowStart = calendar.date(byAdding: .day, value: 1, to: todayStart) ?? todayStart.addingTimeInterval(86_400)
        let rangeStart = calendar.date(byAdding: .day, value: -(range.dayCount - 1), to: todayStart)
            ?? todayStart.addingTimeInterval(-Double(range.dayCount - 1) * 86_400)

        let rows = await store.fetchHourlyRows(
            from: Int64(rangeStart.timeIntervalSince1970),
            to: Int64(tomorrowStart.timeIntervalSince1970)
        )

        var totals = UsageTotals.zero
        var agentMap: [String: UsageTotals] = [:]
        var modelMap: [String: UsageTotals] = [:]
        var providerMap: [String: UsageTotals] = [:]

        struct ChannelAccum {
            var calls: Int = 0
            var errorCalls: Int = 0
            var latencySum: Int64 = 0
            var latencyCount: Int = 0
            var ttftSum: Int64 = 0
            var ttftCount: Int = 0
        }
        var channelMap: [String: ChannelAccum] = [:]

        struct SubAccum {
            let provider: String
            let accountLabel: String
            var costUSD: Double = 0
            var calls: Int = 0
        }
        var subMap: [String: SubAccum] = [:]
        let subscriptionProviders: Set<String> = ["claude", "codex", "agy-tui", "chatgpt-api"]

        for row in rows {
            totals.add(row.totals)

            var a = agentMap[row.agent] ?? .zero
            a.add(row.totals)
            agentMap[row.agent] = a

            var m = modelMap[row.model] ?? .zero
            m.add(row.totals)
            modelMap[row.model] = m

            var p = providerMap[row.provider] ?? .zero
            p.add(row.totals)
            providerMap[row.provider] = p

            var ch = channelMap[row.provider] ?? ChannelAccum()
            ch.calls += row.totals.calls
            ch.errorCalls += row.totals.errorCalls
            ch.latencySum += row.latencyMsSum
            ch.latencyCount += row.latencyCount
            ch.ttftSum += row.ttftMsSum
            ch.ttftCount += row.ttftCount
            channelMap[row.provider] = ch

            if subscriptionProviders.contains(row.provider.lowercased()) {
                let key = "\(row.provider)|\(row.accountLabel)"
                var sub = subMap[key] ?? SubAccum(provider: row.provider, accountLabel: row.accountLabel)
                sub.costUSD += row.totals.costUSD
                sub.calls += row.totals.calls
                subMap[key] = sub
            }
        }

        let series: [TimeBucketUsage]
        switch range {
        case .day1:
            series = buildHourlyBuckets(rows: rows, dayStart: todayStart, calendar: calendar)
        case .day7, .day30:
            series = buildDailyBuckets(rows: rows, startDay: rangeStart, dayCount: range.dayCount, calendar: calendar)
        }

        let byAgent = buildBreakdown(from: agentMap, overall: totals)
        let byModel = buildBreakdown(from: modelMap, overall: totals)
        let byProvider = buildBreakdown(from: providerMap, overall: totals)

        let topSessions = await store.fetchTopSessions(
            fromDayEpoch: Int64(rangeStart.timeIntervalSince1970),
            toDayEpoch: Int64(tomorrowStart.timeIntervalSince1970),
            limit: sessionLimit
        )

        let channelHealth = channelMap.map { provider, acc -> ChannelHealthItem in
            let rate = acc.calls > 0 ? Double(acc.errorCalls) / Double(acc.calls) : 0
            let avgLat = acc.latencyCount > 0 ? Int(acc.latencySum / Int64(acc.latencyCount)) : nil
            let avgTTFT = acc.ttftCount > 0 ? Int(acc.ttftSum / Int64(acc.ttftCount)) : nil
            return ChannelHealthItem(
                provider: provider,
                calls: acc.calls,
                errorCalls: acc.errorCalls,
                errorRate: rate,
                avgLatencyMs: avgLat,
                avgTTFTMs: avgTTFT
            )
        }.sorted { lhs, rhs in
            if lhs.errorCalls != rhs.errorCalls { return lhs.errorCalls > rhs.errorCalls }
            return lhs.calls > rhs.calls
        }

        let health = HealthMetrics(
            cacheHitRate: totals.cacheHitRate,
            reasoningRatio: totals.reasoningRatio,
            overallErrorRate: totals.errorRate,
            totalErrorCalls: totals.errorCalls,
            channelHealth: channelHealth
        )

        // Combine range-computed subscription equivalent value with Magpie's window-holds when available.
        var subscriptionValues: [SubscriptionValueSummary] = subMap.values.map { sub in
            SubscriptionValueSummary(
                id: "\(sub.provider):\(sub.accountLabel):\(range.rawValue)",
                provider: sub.provider,
                accountLabel: sub.accountLabel,
                windowLabel: range.rawValue,
                equivalentCostUSD: sub.costUSD,
                calls: sub.calls,
                usedPercent: nil
            )
        }
        if subscriptionValues.isEmpty {
            subscriptionValues = balanceReader.readSubscriptionWindowValues()
        }
        subscriptionValues.sort { $0.equivalentCostUSD > $1.equivalentCostUSD }

        return RemoteAnalyticsResponse(
            generatedAt: referenceNow,
            range: range,
            totals: totals,
            series: series,
            byAgent: byAgent,
            byModel: byModel,
            byProvider: byProvider,
            topSessions: topSessions,
            health: health,
            subscriptionValues: subscriptionValues,
            fxRateCNY: fxRateCNY
        )
    }

    // MARK: - Helpers

    private func buildHourlyBuckets(
        rows: [HourlyUsageRow],
        dayStart: Date,
        calendar: Calendar
    ) -> [TimeBucketUsage] {
        var totalsByHour: [Int64: UsageTotals] = [:]
        for row in rows {
            var acc = totalsByHour[row.hourEpoch] ?? .zero
            acc.add(row.totals)
            totalsByHour[row.hourEpoch] = acc
        }

        let dayStartEpoch = Int64(dayStart.timeIntervalSince1970)
        return (0..<24).map { hourOffset in
            let epoch = dayStartEpoch + Int64(hourOffset * 3600)
            let date = Date(timeIntervalSince1970: TimeInterval(epoch))
            let label = String(format: "%02d:00", hourOffset)
            return TimeBucketUsage(
                id: "\(epoch)",
                bucketStart: date,
                label: label,
                totals: totalsByHour[epoch] ?? .zero
            )
        }
    }

    private func buildDailyBuckets(
        rows: [HourlyUsageRow],
        startDay: Date,
        dayCount: Int,
        calendar: Calendar
    ) -> [TimeBucketUsage] {
        var totalsByDay: [Int64: UsageTotals] = [:]
        for row in rows {
            let dayStart = calendar.startOfDay(for: Date(timeIntervalSince1970: TimeInterval(row.hourEpoch)))
            let key = Int64(dayStart.timeIntervalSince1970)
            var acc = totalsByDay[key] ?? .zero
            acc.add(row.totals)
            totalsByDay[key] = acc
        }

        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "MM-dd"

        return (0..<dayCount).compactMap { offset -> TimeBucketUsage? in
            guard let dayDate = calendar.date(byAdding: .day, value: offset, to: startDay) else { return nil }
            let epoch = Int64(dayDate.timeIntervalSince1970)
            let label = formatter.string(from: dayDate)
            return TimeBucketUsage(
                id: "\(epoch)",
                bucketStart: dayDate,
                label: label,
                totals: totalsByDay[epoch] ?? .zero
            )
        }
    }

    private func buildBreakdown(
        from map: [String: UsageTotals],
        overall: UsageTotals
    ) -> [BreakdownItem] {
        let totalCost = overall.costUSD
        let totalCalls = overall.calls

        return map.map { name, totals in
            let shareCost = totalCost > 0 ? (totals.costUSD / totalCost) : 0
            let shareCalls = totalCalls > 0 ? (Double(totals.calls) / Double(totalCalls)) : 0
            return BreakdownItem(
                id: name,
                name: name,
                subtitle: nil,
                totals: totals,
                shareOfCost: shareCost,
                shareOfCalls: shareCalls
            )
        }.sorted { lhs, rhs in
            if abs(lhs.totals.costUSD - rhs.totals.costUSD) > 0.0001 {
                return lhs.totals.costUSD > rhs.totals.costUSD
            }
            return lhs.totals.calls > rhs.totals.calls
        }
    }
}
