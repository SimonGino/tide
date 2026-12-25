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

    /// Strip local identities before deriving either the hero or the response snapshots.
    private static func remoteSnapshot(_ snapshot: AccountSnapshot) -> AccountSnapshot {
        let alias: String
        switch snapshot.alias {
        case "主力", "备用", "默认": alias = snapshot.alias
        default:
            let masked = AccountPrivacyMasker.maskEmailOrAccount(snapshot.alias) ?? "默认"
            alias = String(masked.prefix { $0 != "@" })
        }
        let source: AccountSource = switch snapshot.source {
        case .systemDefault: .systemDefault
        case .isolatedProfile: .isolatedProfile(path: "isolated")
        case .externalSwitcher: .externalSwitcher(tool: "external", slot: "slot")
        case .appKeychain: .appKeychain(slotID: "keychain")
        }
        func publicLabel(_ value: String) -> Bool {
            !value.contains("@") && !value.contains("/Users/") && !value.contains("/home/") && !value.contains("~/")
        }
        func sanitized(_ payload: QuotaPayload) -> QuotaPayload {
            QuotaPayload(
                planBadge: payload.planBadge.flatMap { publicLabel($0) ? $0 : nil },
                windows: payload.windows.enumerated().map { index, window in
                    QuotaWindow(id: publicLabel(window.id) ? window.id : "window-\(index)",
                                label: publicLabel(window.label) ? window.label : "额度",
                                remainingPercent: window.remainingPercent, resetsAt: window.resetsAt)
                },
                fetchedAt: payload.fetchedAt,
                sourceLabel: payload.sourceLabel.flatMap { publicLabel($0) ? $0 : nil }, accountEmail: nil
            )
        }
        // Provider errors and setup hints can contain CLI paths or login names.
        let state: AccountLoadState = switch snapshot.state {
        case .idle: .idle
        case .loading(let cached): .loading(cached: cached.map(sanitized))
        case .loaded(let payload): .loaded(sanitized(payload))
        case .unconfigured: .unconfigured(hint: "请在 Mac 上配置账号。")
        // Keep older iOS decoders compatible and discard any pre-suspension quota.
        case .accountSuspended: .error(message: "账号已暂停或受限，请在 Mac 上查看详情。", cached: nil)
        case .authExpired(_, let cached): .authExpired(message: "请在 Mac 上重新登录。", cached: cached.map(sanitized))
        case .rateLimited(let retry, let cached): .rateLimited(retryAt: retry, cached: cached.map(sanitized))
        case .error(_, let cached): .error(message: "额度刷新失败，请在 Mac 上查看详情。", cached: cached.map(sanitized))
        }
        return AccountSnapshot(accountID: snapshot.accountID, provider: snapshot.provider, alias: alias,
                               source: source, isActive: snapshot.isActive, state: state)
    }

    public func buildOverview(
        snapshots: [AccountSnapshot],
        fxRateCNY: Double?,
        hostName: String = ProcessInfo.processInfo.hostName,
        now: Date? = nil,
        calendar: Calendar = .current
    ) async -> RemoteOverviewResponse {
        let snapshots = snapshots.map(Self.remoteSnapshot)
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
            todayCacheSavingsUSD: todayTotals.cacheSavingsUSD,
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
        formatter.timeZone = calendar.timeZone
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

    public func buildRecap(
        year: Int? = nil, fxRateCNY: Double?, now: Date? = nil, calendar: Calendar = .current
    ) async -> RemoteRecapResponse {
        let now = now ?? clock.now()
        let years = await store.fetchAvailableYears(calendar: calendar)
        let selected = year ?? years.first ?? calendar.component(.year, from: now)
        var totals = UsageTotals()
        var days: [String: UsageTotals] = [:], models: [String: UsageTotals] = [:]
        var agents: [String: UsageTotals] = [:], providers: [String: UsageTotals] = [:]
        if years.contains(selected), let start = calendar.date(from: DateComponents(year: selected, month: 1, day: 1)),
           let end = calendar.date(byAdding: .year, value: 1, to: start) {
            let rows = await store.fetchHourlyRows(from: Int64(start.timeIntervalSince1970), to: Int64(end.timeIntervalSince1970))
            for row in rows where row.totals.calls > 0 {
                let date = Date(timeIntervalSince1970: Double(row.hourEpoch))
                totals.add(row.totals)
                days[MagpieLog.dayKey(date, calendar: calendar), default: .zero].add(row.totals)
                models[MagpieLog.display(row.model) ?? "unknown", default: .zero].add(row.totals)
                agents[MagpieLog.display(row.agent) ?? "other", default: .zero].add(row.totals)
                providers[MagpieLog.display(row.provider) ?? "unknown", default: .zero].add(row.totals)
            }
        }
        func rank(_ items: [String: UsageTotals]) -> [RecapRankItem] {
            items.map { name, usage in
                RecapRankItem(id: name, name: name, calls: usage.calls, totalTokens: usage.totalTokens,
                              costUSD: usage.costUSD, shareOfTokens: Double(usage.totalTokens) / Double(max(1, totals.totalTokens)))
            }.sorted { a, b in
                a.totalTokens == b.totalTokens ? a.name < b.name : a.totalTokens > b.totalTokens
            }
        }
        let busiest = days.max { a, b in
            if a.value.calls != b.value.calls { return a.value.calls < b.value.calls }
            if a.value.totalTokens != b.value.totalTokens { return a.value.totalTokens < b.value.totalTokens }
            return a.key > b.key
        }.map { key, usage in
            RecapBusiestDay(dateKey: key, calls: usage.calls, totalTokens: usage.totalTokens, costUSD: usage.costUSD)
        }
        return RemoteRecapResponse(
            generatedAt: now, year: selected, availableYears: years, fromDate: days.keys.min(), toDate: days.keys.max(),
            totalCalls: totals.calls, totalTokens: totals.totalTokens, inputTokens: totals.inputTokens,
            outputTokens: totals.outputTokens, cacheReadTokens: totals.cacheReadTokens, cacheWriteTokens: totals.cacheWriteTokens,
            reasoningTokens: totals.reasoningTokens, costUSD: totals.costUSD, cacheSavingsUSD: totals.cacheSavingsUSD,
            activeDays: days.count, busiestDay: busiest, topModels: rank(models), topAgents: rank(agents),
            topProviders: rank(providers), fxRateCNY: fxRateCNY
        )
    }

    // MARK: - Heatmap & Shareable AI Bill

    public func buildHeatmap(
        days requestedDays: Int = 90,
        fxRateCNY: Double?,
        now: Date? = nil,
        calendar: Calendar = .current
    ) async -> RemoteHeatmapResponse {
        let dayCount = min(max(requestedDays, 7), 371)
        let referenceNow = now ?? clock.now()
        let todayStart = calendar.startOfDay(for: referenceNow)
        let tomorrowStart = calendar.date(byAdding: .day, value: 1, to: todayStart) ?? todayStart.addingTimeInterval(86_400)
        let startDay = calendar.date(byAdding: .day, value: -(dayCount - 1), to: todayStart)
            ?? todayStart.addingTimeInterval(-Double(dayCount - 1) * 86_400)

        let rows = await store.fetchHourlyRows(
            from: Int64(startDay.timeIntervalSince1970),
            to: Int64(tomorrowStart.timeIntervalSince1970)
        )

        struct DayAccum {
            var costUSD: Double = 0
            var cacheSavingsUSD: Double = 0
            var totalTokens: Int = 0
            var calls: Int = 0
            var modelCost: [String: Double] = [:]
            var agentCost: [String: Double] = [:]
        }

        var byDayEpoch: [Int64: DayAccum] = [:]
        for row in rows {
            let dayStart = calendar.startOfDay(for: Date(timeIntervalSince1970: TimeInterval(row.hourEpoch)))
            let key = Int64(dayStart.timeIntervalSince1970)
            var acc = byDayEpoch[key] ?? DayAccum()
            acc.costUSD += row.totals.costUSD
            acc.cacheSavingsUSD += row.totals.cacheSavingsUSD
            acc.totalTokens += row.totals.totalTokens
            acc.calls += row.totals.calls
            acc.modelCost[row.model, default: 0] += row.totals.costUSD
            acc.agentCost[row.agent, default: 0] += row.totals.costUSD
            byDayEpoch[key] = acc
        }

        let keyFormatter = DateFormatter()
        keyFormatter.calendar = calendar
        keyFormatter.timeZone = calendar.timeZone
        keyFormatter.locale = Locale(identifier: "en_US_POSIX")
        keyFormatter.dateFormat = "yyyy-MM-dd"

        var items: [HeatmapDayItem] = []
        items.reserveCapacity(dayCount)

        var activeDays = 0
        var totalCostUSD = 0.0
        var totalCacheSavingsUSD = 0.0
        var totalTokens = 0
        var maxDayCostUSD = 0.0
        var longestStreak = 0
        var runningStreak = 0

        for offset in 0..<dayCount {
            guard let dayDate = calendar.date(byAdding: .day, value: offset, to: startDay) else { continue }
            let epoch = Int64(dayDate.timeIntervalSince1970)
            let dateKey = keyFormatter.string(from: dayDate)
            let acc = byDayEpoch[epoch]

            let cost = acc?.costUSD ?? 0
            let savings = acc?.cacheSavingsUSD ?? 0
            let tokens = acc?.totalTokens ?? 0
            let calls = acc?.calls ?? 0
            let topModel = acc?.modelCost.max(by: { $0.value < $1.value })?.key
            let topAgent = acc?.agentCost.max(by: { $0.value < $1.value })?.key

            if calls > 0 {
                activeDays += 1
                runningStreak += 1
                longestStreak = max(longestStreak, runningStreak)
            } else {
                runningStreak = 0
            }

            totalCostUSD += cost
            totalCacheSavingsUSD += savings
            totalTokens += tokens
            maxDayCostUSD = max(maxDayCostUSD, cost)

            items.append(HeatmapDayItem(
                dateKey: dateKey,
                dayStart: dayDate,
                costUSD: cost,
                cacheSavingsUSD: savings,
                totalTokens: tokens,
                calls: calls,
                topModel: topModel,
                topAgent: topAgent
            ))
        }

        // Current streak: consecutive active days ending today (or yesterday if today hasn't started yet).
        var currentStreak = 0
        var idx = items.count - 1
        if idx >= 0 && items[idx].calls == 0 {
            idx -= 1
        }
        while idx >= 0 && items[idx].calls > 0 {
            currentStreak += 1
            idx -= 1
        }

        return RemoteHeatmapResponse(
            generatedAt: referenceNow,
            days: items,
            activeDays: activeDays,
            currentStreakDays: currentStreak,
            longestStreakDays: longestStreak,
            totalCostUSD: totalCostUSD,
            totalCacheSavingsUSD: totalCacheSavingsUSD,
            totalTokens: totalTokens,
            maxDayCostUSD: maxDayCostUSD,
            fxRateCNY: fxRateCNY
        )
    }

    public func buildBill(
        dateKey rawDateKey: String? = nil,
        periodKind: BillPeriodKind = .daily,
        fxRateCNY: Double?,
        now: Date? = nil,
        calendar: Calendar = .current
    ) async -> RemoteBillResponse {
        let referenceNow = now ?? clock.now()
        let keyFormatter = DateFormatter()
        keyFormatter.calendar = calendar
        keyFormatter.timeZone = calendar.timeZone
        keyFormatter.locale = Locale(identifier: "en_US_POSIX")
        keyFormatter.dateFormat = "yyyy-MM-dd"

        let targetDayStart: Date
        if let rawDateKey, let parsed = keyFormatter.date(from: rawDateKey.trimmingCharacters(in: .whitespacesAndNewlines)) {
            targetDayStart = calendar.startOfDay(for: parsed)
        } else {
            targetDayStart = calendar.startOfDay(for: referenceNow)
        }
        let resolvedDateKey = keyFormatter.string(from: targetDayStart)
        let endExclusive = calendar.date(byAdding: .day, value: 1, to: targetDayStart)
            ?? targetDayStart.addingTimeInterval(86_400)

        let periodStart: Date
        switch periodKind {
        case .daily:
            periodStart = targetDayStart
        case .weekly:
            periodStart = calendar.date(byAdding: .day, value: -6, to: targetDayStart)
                ?? targetDayStart.addingTimeInterval(-6 * 86_400)
        }

        let prior7Start = calendar.date(byAdding: .day, value: -7, to: periodStart)
            ?? periodStart.addingTimeInterval(-7 * 86_400)

        let allRows = await store.fetchHourlyRows(
            from: Int64(prior7Start.timeIntervalSince1970),
            to: Int64(endExclusive.timeIntervalSince1970)
        )

        let periodStartEpoch = Int64(periodStart.timeIntervalSince1970)
        let periodRows = allRows.filter { $0.hourEpoch >= periodStartEpoch }
        let priorRows = allRows.filter { $0.hourEpoch < periodStartEpoch }

        var totals = UsageTotals.zero
        var modelMap: [String: UsageTotals] = [:]
        var agentMap: [String: UsageTotals] = [:]
        var agentModelMap: [String: [String: UsageTotals]] = [:]
        var providerMap: [String: UsageTotals] = [:]
        var lateNightCalls = 0
        var unpricedCalls = 0

        for row in periodRows {
            totals.add(row.totals)
            if row.totals.totalTokens > 0 {
                unpricedCalls += max(0, row.totals.calls - row.totals.pricedCalls)
            }
            var m = modelMap[row.model] ?? .zero
            m.add(row.totals)
            modelMap[row.model] = m

            var a = agentMap[row.agent] ?? .zero
            a.add(row.totals)
            agentMap[row.agent] = a

            var perAgentModels = agentModelMap[row.agent] ?? [:]
            var am = perAgentModels[row.model] ?? .zero
            am.add(row.totals)
            perAgentModels[row.model] = am
            agentModelMap[row.agent] = perAgentModels

            var p = providerMap[row.provider] ?? .zero
            p.add(row.totals)
            providerMap[row.provider] = p

            let hour = calendar.component(.hour, from: Date(timeIntervalSince1970: TimeInterval(row.hourEpoch)))
            if hour >= 23 || hour < 5 {
                lateNightCalls += row.totals.calls
            }
        }

        // Compute prior 7d average daily spend for ratio comparison.
        var priorByDay: [Int64: Double] = [:]
        for row in priorRows {
            let d = calendar.startOfDay(for: Date(timeIntervalSince1970: TimeInterval(row.hourEpoch)))
            priorByDay[Int64(d.timeIntervalSince1970), default: 0] += row.totals.costUSD
        }
        let vsSevenDayRatio: Double? = {
            guard !priorByDay.isEmpty else { return nil }
            let avgDay = priorByDay.values.reduce(0, +) / Double(priorByDay.count)
            guard avgDay > 0.01 else { return nil }
            let baseline = periodKind == .weekly ? (avgDay * 7.0) : avgDay
            return totals.costUSD / baseline
        }()

        let series: [TimeBucketUsage]
        switch periodKind {
        case .daily:
            series = buildHourlyBuckets(rows: periodRows, dayStart: targetDayStart, calendar: calendar)
        case .weekly:
            series = buildDailyBuckets(rows: periodRows, startDay: periodStart, dayCount: 7, calendar: calendar)
        }

        let peakBucket = series.max { lhs, rhs in
            if abs(lhs.totals.costUSD - rhs.totals.costUSD) > 0.0001 {
                return lhs.totals.costUSD < rhs.totals.costUSD
            }
            return lhs.totals.calls < rhs.totals.calls
        }
        let peakLabel = (peakBucket?.totals.calls ?? 0) > 0 ? peakBucket?.label : nil
        let peakCost = (peakBucket?.totals.calls ?? 0) > 0 ? peakBucket?.totals.costUSD : nil

        let hasBillableSpend = totals.costUSD > 0
        let allModels = buildBreakdown(from: modelMap, overall: totals)
        let allAgents = buildBreakdown(from: agentMap, overall: totals)
        let allProviders = buildBreakdown(from: providerMap, overall: totals)

        let filteredModels = hasBillableSpend ? allModels.filter { $0.totals.costUSD > 0 } : allModels
        let filteredAgents = hasBillableSpend ? allAgents.filter { $0.totals.costUSD > 0 } : allAgents
        let filteredProviders = hasBillableSpend ? allProviders.filter { $0.totals.costUSD > 0 } : allProviders

        let topModels = Array(filteredModels.prefix(6))
        let topAgents = Array(filteredAgents.prefix(5))
        let topProviders = Array(filteredProviders.prefix(5))

        let agentBreakdowns: [BillAgentBreakdown] = filteredAgents
            .prefix(10)
            .map { agentItem in
                let nestedMap = agentModelMap[agentItem.name] ?? [:]
                let rawNested = buildBreakdown(from: nestedMap, overall: agentItem.totals)
                let nestedModels = Array(
                    (hasBillableSpend ? rawNested.filter { $0.totals.costUSD > 0 } : rawNested).prefix(8)
                )
                return BillAgentBreakdown(
                    name: agentItem.name,
                    totals: agentItem.totals,
                    shareOfCost: agentItem.shareOfCost,
                    models: nestedModels
                )
            }

        let currentStreakDays = await computeStreakDays(upToDayStart: targetDayStart, calendar: calendar)

        let topSession = await store.fetchTopSessions(
            fromDayEpoch: periodStartEpoch,
            toDayEpoch: Int64(endExclusive.timeIntervalSince1970),
            limit: 1
        ).first

        let (title, subtitle, receiptNumber) = Self.formatBillHeader(
            periodKind: periodKind,
            periodStart: periodStart,
            targetDayStart: targetDayStart,
            dateKey: resolvedDateKey,
            calendar: calendar
        )

        let lateNightRatio = totals.calls > 0 ? Double(lateNightCalls) / Double(totals.calls) : 0
        let (personaTitle, personaEmoji, personaTagline) = Self.classifyBillPersona(
            periodKind: periodKind,
            totals: totals,
            agentCount: agentMap.count,
            lateNightRatio: lateNightRatio,
            vsSevenDayRatio: vsSevenDayRatio
        )

        let funFacts = Self.buildFunFacts(
            totals: totals,
            peakLabel: peakLabel,
            periodKind: periodKind
        )

        return RemoteBillResponse(
            generatedAt: referenceNow,
            periodKind: periodKind,
            dateKey: resolvedDateKey,
            title: title,
            subtitle: subtitle,
            receiptNumber: receiptNumber,
            totals: totals,
            currentStreakDays: currentStreakDays,
            unpricedCalls: unpricedCalls,
            vsSevenDayRatio: vsSevenDayRatio,
            peakBucketLabel: peakLabel,
            peakBucketCostUSD: peakCost,
            series: series,
            topModels: topModels,
            topAgents: topAgents,
            topProviders: topProviders,
            agentBreakdowns: agentBreakdowns,
            topSession: topSession,
            personaTitle: personaTitle,
            personaEmoji: personaEmoji,
            personaTagline: personaTagline,
            funFacts: funFacts,
            fxRateCNY: fxRateCNY
        )
    }

    private func computeStreakDays(upToDayStart targetDayStart: Date, calendar: Calendar) async -> Int {
        let lookbackDays = 365
        let startDay = calendar.date(byAdding: .day, value: -(lookbackDays - 1), to: targetDayStart)
            ?? targetDayStart.addingTimeInterval(-Double(lookbackDays - 1) * 86_400)
        let endExclusive = calendar.date(byAdding: .day, value: 1, to: targetDayStart)
            ?? targetDayStart.addingTimeInterval(86_400)

        let rows = await store.fetchHourlyRows(
            from: Int64(startDay.timeIntervalSince1970),
            to: Int64(endExclusive.timeIntervalSince1970)
        )
        var activeDayEpochs = Set<Int64>()
        for row in rows where row.totals.calls > 0 {
            let day = calendar.startOfDay(for: Date(timeIntervalSince1970: TimeInterval(row.hourEpoch)))
            activeDayEpochs.insert(Int64(day.timeIntervalSince1970))
        }

        var cursor = targetDayStart
        if !activeDayEpochs.contains(Int64(cursor.timeIntervalSince1970)) {
            guard let previous = calendar.date(byAdding: .day, value: -1, to: cursor) else { return 0 }
            cursor = previous
        }

        var streak = 0
        while streak < lookbackDays && activeDayEpochs.contains(Int64(cursor.timeIntervalSince1970)) {
            streak += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = previous
        }
        return streak
    }

    private static func formatBillHeader(
        periodKind: BillPeriodKind,
        periodStart: Date,
        targetDayStart: Date,
        dateKey: String,
        calendar: Calendar
    ) -> (title: String, subtitle: String, receiptNumber: String) {
        let compactDate = dateKey.replacingOccurrences(of: "-", with: "")
        switch periodKind {
        case .daily:
            let comps = calendar.dateComponents([.year, .month, .day, .weekday], from: targetDayStart)
            let weekdayNames = ["", "周日", "周一", "周二", "周三", "周四", "周五", "周六"]
            let wd = (comps.weekday ?? 0) >= 1 && (comps.weekday ?? 0) <= 7 ? weekdayNames[comps.weekday!] : ""
            let title = String(format: "%04d年%02d月%02d日", comps.year ?? 0, comps.month ?? 0, comps.day ?? 0)
            return (title, "\(wd) · AI 算力日账单", "TD-\(compactDate)")
        case .weekly:
            let fmt = DateFormatter()
            fmt.calendar = calendar
            fmt.timeZone = calendar.timeZone
            fmt.locale = Locale(identifier: "en_US_POSIX")
            fmt.dateFormat = "MM.dd"
            let rangeText = "\(fmt.string(from: periodStart)) – \(fmt.string(from: targetDayStart))"
            return ("AI 算力周战报", rangeText, "TW-\(compactDate)")
        }
    }

    private static func classifyBillPersona(
        periodKind: BillPeriodKind,
        totals: UsageTotals,
        agentCount: Int,
        lateNightRatio: Double,
        vsSevenDayRatio: Double?
    ) -> (title: String, emoji: String, tagline: String) {
        guard totals.calls > 0 else {
            return ("平静海面", "🌊", "休养生息，算力满格待发")
        }
        let dailyScale = periodKind == .weekly ? (totals.costUSD / 7.0) : totals.costUSD
        if lateNightRatio >= 0.25 {
            return ("深夜炼丹师", "🦉", "凌晨屏幕微光里，代码与灵感齐飞")
        }
        if dailyScale >= 250 || (vsSevenDayRatio ?? 0) >= 1.8 {
            return ("算力巨鲸", "🐋", "火力全开，直接拉满算力引擎")
        }
        if (totals.cacheHitRate ?? 0) >= 0.93 && totals.cacheSavingsUSD >= 50 {
            return ("缓存魔术师", "⚡️", "超高缓存命中，把每一分算力花在刀刃上")
        }
        if agentCount >= 4 {
            return ("多端指挥官", "🧭", "多 Agent 协同作战，游刃有余")
        }
        if (totals.reasoningRatio ?? 0) >= 0.50 {
            return ("深度思考者", "🧠", "重度推理驱动，专啃硬核难题")
        }
        return ("稳健航海家", "⛵️", "节奏平稳，持续输出高质量代码")
    }

    private static func buildFunFacts(
        totals: UsageTotals,
        peakLabel: String?,
        periodKind: BillPeriodKind
    ) -> [BillFunFact] {
        var facts: [BillFunFact] = []

        // ~500,000 tokens ≈ 1 full-length sci-fi novel (~350k Chinese chars / ~375k English words)
        if totals.totalTokens >= 50_000 {
            let books = Double(totals.totalTokens) / 500_000.0
            let booksText = books >= 10 ? String(format: "%.0f 本《三体》", books) : String(format: "%.1f 本《三体》", books)
            facts.append(BillFunFact(
                id: "books",
                icon: "book.closed.fill",
                label: "吞吐体量",
                value: "约 \(booksText)"
            ))
        }

        if let saveRate = totals.cacheSavingsRate, saveRate > 0.05 {
            facts.append(BillFunFact(
                id: "cache-save",
                icon: "sparkles",
                label: "缓存折扣",
                value: "省下 \(QuotaFormatter.percentString(saveRate * 100)) 算力费"
            ))
        }

        if let peakLabel {
            facts.append(BillFunFact(
                id: "peak",
                icon: "flame.fill",
                label: periodKind == .daily ? "最肝时段" : "峰值日期",
                value: peakLabel
            ))
        }

        return facts
    }
}
