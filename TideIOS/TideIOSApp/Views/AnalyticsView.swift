import Charts
import SwiftUI
import TideModels

struct AnalyticsView: View {
    @Bindable var store: TideIOSStore
    @State private var breakdownDimension: BreakdownDimension = .agent
    @State private var selectedHeatmapDay: HeatmapDayItem?
    @State private var billRequest: BillPresentationRequest?

    private enum BreakdownDimension: String, CaseIterable, Identifiable {
        case agent = "工具"
        case model = "模型"
        case provider = "渠道"
        var id: Self { self }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    Picker("统计周期", selection: Binding(
                        get: { store.selectedRange },
                        set: { newRange in
                            Task { await store.refreshAnalytics(for: newRange) }
                        }
                    )) {
                        ForEach(AnalyticsRange.allCases) { range in
                            Text(range.displayName).tag(range)
                        }
                    }
                    .pickerStyle(.segmented)

                    if let analytics = store.currentAnalytics {
                        summaryHeroCard(analytics)
                        trendChartCard(analytics)
                        breakdownCard(analytics)
                        if let heatmap = store.heatmap {
                            heatmapCard(heatmap)
                        }
                        healthCard(analytics.health)
                        if !analytics.topSessions.isEmpty {
                            topSessionsCard(analytics.topSessions)
                        }
                        if !analytics.subscriptionValues.isEmpty {
                            subscriptionValueCard(analytics.subscriptionValues)
                        }
                    } else if !store.isConfigured {
                        ContentUnavailableView(
                            "尚未连接 Mac",
                            systemImage: "chart.xyaxis.line",
                            description: Text("请先在「设置」中配置 Mac 服务地址和配对 Token。")
                        )
                        .padding(.top, 50)
                    } else {
                        ProgressView("加载分析数据…")
                            .padding(.top, 50)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("消耗分析")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        billRequest = BillPresentationRequest(
                            dateKey: nil,
                            periodKind: store.selectedRange == .day1 ? .daily : .weekly
                        )
                    } label: {
                        Label("生成账单", systemImage: "doc.text.image")
                            .font(.caption.weight(.semibold))
                    }
                    .disabled(!store.isConfigured)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        store.currency = (store.currency == .usd) ? .cny : .usd
                    } label: {
                        Text(store.currency == .usd ? "USD $" : "CNY ¥")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(.thinMaterial, in: Capsule())
                    }
                }
            }
            .refreshable {
                await store.refreshAnalytics(for: store.selectedRange)
            }
            .task(id: store.selectedRange) {
                if store.currentAnalytics == nil && store.isConfigured {
                    await store.refreshAnalytics(for: store.selectedRange)
                }
            }
            .sheet(item: $billRequest) { req in
                DailyBillSheet(
                    store: store,
                    initialDateKey: req.dateKey,
                    initialPeriodKind: req.periodKind
                )
            }
        }
    }

    // MARK: - 90-Day Burn Heatmap

    private func heatmapCard(_ heatmap: RemoteHeatmapResponse) -> some View {
        let weeks = chunkHeatmapIntoWeeks(heatmap.days)
        let fx = heatmap.fxRateCNY ?? store.effectiveFXRateCNY
        let savedText = TideIOSStyle.currencyText(
            usd: heatmap.totalCacheSavingsUSD,
            currency: store.currency,
            fxRateCNY: fx
        )

        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("90 天算力热力图")
                    .font(.headline)
                Text("活跃 \(heatmap.activeDays) 天 · 连续 \(heatmap.currentStreakDays) 天 · 缓存省 \(savedText)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            HStack(alignment: .top, spacing: 4) {
                ForEach(Array(weeks.enumerated()), id: \.offset) { _, week in
                    VStack(spacing: 4) {
                        ForEach(0..<7, id: \.self) { rowIdx in
                            if let day = week[rowIdx] {
                                let isSelected = selectedHeatmapDay?.dateKey == day.dateKey
                                Button {
                                    withAnimation(.easeInOut(duration: 0.14)) {
                                        selectedHeatmapDay = isSelected ? nil : day
                                    }
                                } label: {
                                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                                        .fill(heatmapCellColor(costUSD: day.costUSD, maxCost: heatmap.maxDayCostUSD))
                                        .aspectRatio(1, contentMode: .fit)
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                                .strokeBorder(isSelected ? Color.primary : .clear, lineWidth: 1.5)
                                        )
                                }
                                .buttonStyle(.plain)
                            } else {
                                Color.clear
                                    .aspectRatio(1, contentMode: .fit)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(.vertical, 2)

            if let day = selectedHeatmapDay {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(day.dateKey)
                                .font(.caption.weight(.bold))
                                .monospacedDigit()
                            if let model = day.topModel {
                                Text(model)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        Text("\(TideIOSStyle.currencyText(usd: day.costUSD, currency: store.currency, fxRateCNY: fx)) · \(QuotaFormatter.compactTokenString(day.totalTokens)) Token · \(day.calls) 次")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    Spacer()
                    Button("生成当日账单") {
                        billRequest = BillPresentationRequest(dateKey: day.dateKey, periodKind: .daily)
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
                .padding(10)
                .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else {
                HStack(spacing: 6) {
                    Text("点击任意日期可生成当日分享账单")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                    Spacer()
                    Text("低")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.tertiary)
                    ForEach([0.0, 0.2, 0.45, 0.72, 1.0], id: \.self) { level in
                        RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                            .fill(heatmapCellColor(costUSD: level, maxCost: 1.0))
                            .frame(width: 10, height: 10)
                    }
                    Text("高")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func chunkHeatmapIntoWeeks(_ days: [HeatmapDayItem]) -> [[HeatmapDayItem?]] {
        guard let first = days.first else { return [] }
        let cal = Calendar.current
        // Sunday = 1 ... Saturday = 7 -> 0...6
        let leadingPad = max(0, cal.component(.weekday, from: first.dayStart) - 1)
        var padded: [HeatmapDayItem?] = Array(repeating: nil, count: leadingPad) + days.map { Optional($0) }
        while padded.count % 7 != 0 {
            padded.append(nil)
        }
        var weeks: [[HeatmapDayItem?]] = []
        for idx in stride(from: 0, to: padded.count, by: 7) {
            weeks.append(Array(padded[idx..<min(idx + 7, padded.count)]))
        }
        return weeks
    }

    private func heatmapCellColor(costUSD: Double, maxCost: Double) -> Color {
        guard costUSD > 0.001, maxCost > 0 else {
            return Color(.systemGray5)
        }
        let ratio = min(1.0, max(0.0, costUSD / maxCost))
        switch ratio {
        case ..<0.20:
            return Color(red: 0.56, green: 0.84, blue: 0.94).opacity(0.65)
        case ..<0.45:
            return Color(red: 0.28, green: 0.70, blue: 0.88)
        case ..<0.75:
            return Color(red: 0.12, green: 0.52, blue: 0.82)
        default:
            return Color(red: 0.06, green: 0.34, blue: 0.66)
        }
    }

    // MARK: - Unified Hero Summary Card

    private func summaryHeroCard(_ analytics: RemoteAnalyticsResponse) -> some View {
        let fx = store.effectiveFXRateCNY
        let hasSavings = analytics.totals.cacheSavingsUSD > 0.01

        return VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text("估算等价费用")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(analytics.totals.calls) 次请求")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }

                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(TideIOSStyle.currencyText(
                        usd: analytics.totals.costUSD,
                        currency: store.currency,
                        fxRateCNY: fx
                    ))
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)

                    if hasSavings, let saveRate = analytics.totals.cacheSavingsRate {
                        Text("缓存省 \(QuotaFormatter.percentString(saveRate * 100))")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.green.opacity(0.14), in: Capsule())
                            .foregroundStyle(.green)
                    }
                }
            }

            Divider()

            HStack(alignment: .top, spacing: 12) {
                if hasSavings {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 4) {
                            Image(systemName: "sparkles")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.green)
                            Text("Prompt Cache 省下")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }

                        Text(TideIOSStyle.currencyText(
                            usd: analytics.totals.cacheSavingsUSD,
                            currency: store.currency,
                            fxRateCNY: fx
                        ))
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.green)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)

                        if let hitRate = analytics.totals.cacheHitRate {
                            Text("缓存命中 \(QuotaFormatter.percentString(hitRate * 100))")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Divider()
                        .frame(height: 44)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("总 Token")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text(QuotaFormatter.compactTokenString(analytics.totals.totalTokens))
                        .font(.headline.weight(.bold))
                        .monospacedDigit()
                        .lineLimit(1)
                    Text("入 \(QuotaFormatter.compactTokenString(analytics.totals.inputTokens)) · 出 \(QuotaFormatter.compactTokenString(analytics.totals.outputTokens))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // MARK: - Trend Chart

    private func trendChartCard(_ analytics: RemoteAnalyticsResponse) -> some View {
        let scale = (store.currency == .cny) ? (store.effectiveFXRateCNY ?? 1.0) : 1.0
        let isHourly = analytics.range == .day1
        let series = analytics.series
        let labelLookup = TideChartAxis.labelLookup(for: series)
        let ticks = TideChartAxis.tickDates(for: series, isHourly: isHourly, maxDailyTicks: 5)
        let useAllDailyCentered = !isHourly && series.count <= 7

        return VStack(alignment: .leading, spacing: 10) {
            Text(isHourly ? "分时消耗趋势" : "每日消耗趋势")
                .font(.headline)

            Chart(series) { bucket in
                BarMark(
                    x: .value("时间", bucket.bucketStart, unit: isHourly ? .hour : .day),
                    y: .value("费用", bucket.totals.costUSD * scale)
                )
                .foregroundStyle(Color.accentColor.gradient)
                .cornerRadius(series.count > 14 ? 3 : 4)
            }
            .id(analytics.range)
            .chartXAxis {
                if useAllDailyCentered {
                    AxisMarks(values: .stride(by: .day, count: 1)) { value in
                        AxisGridLine()
                        AxisTick()
                        AxisValueLabel(centered: true) {
                            if let date = value.as(Date.self) {
                                Text(TideChartAxis.labelText(for: date, lookup: labelLookup, isHourly: false))
                            }
                        }
                    }
                } else {
                    AxisMarks(values: ticks) { value in
                        AxisGridLine()
                        AxisTick()
                        AxisValueLabel {
                            if let date = value.as(Date.self) {
                                Text(TideChartAxis.labelText(for: date, lookup: labelLookup, isHourly: isHourly))
                            }
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading)
            }
            .frame(height: 170)
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // MARK: - 3-Way Attribution Breakdown

    private func breakdownCard(_ analytics: RemoteAnalyticsResponse) -> some View {
        let rawItems: [BreakdownItem] = switch breakdownDimension {
        case .agent: analytics.byAgent
        case .model: analytics.byModel
        case .provider: analytics.byProvider
        }
        let filteredItems = analytics.totals.costUSD > 0
            ? rawItems.filter { $0.totals.costUSD > 0 || $0.totals.totalTokens > 0 }
            : rawItems
        let items = filteredItems.isEmpty ? rawItems : filteredItems

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("归因拆解")
                    .font(.headline)
                Spacer()
                Picker("维度", selection: $breakdownDimension) {
                    ForEach(BreakdownDimension.allCases) { dim in
                        Text(dim.rawValue).tag(dim)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 180)
            }

            if items.isEmpty {
                Text("当前周期暂无调用记录。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 10) {
                    ForEach(items.prefix(8)) { item in
                        let itemTint = breakdownColor(for: item.name, dimension: breakdownDimension)
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(alignment: .center, spacing: 6) {
                                let iconKind: ReceiptBrandIcon.Kind = switch breakdownDimension {
                                case .agent: .agent
                                case .model: .model
                                case .provider: .provider
                                }
                                ReceiptBrandIcon(
                                    name: item.name,
                                    kind: iconKind,
                                    size: breakdownDimension == .model ? 12 : 13,
                                    slotWidth: 15,
                                    tint: itemTint
                                )
                                Text(item.name)
                                    .font(.subheadline.weight(.medium))
                                    .lineLimit(1)
                                Spacer()
                                Text("\(item.totals.calls) 次")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                                Text(TideIOSStyle.currencyText(
                                    usd: item.totals.costUSD,
                                    currency: store.currency,
                                    fxRateCNY: store.effectiveFXRateCNY
                                ))
                                .font(.subheadline.weight(.semibold))
                                .monospacedDigit()
                                .frame(minWidth: 62, alignment: .trailing)
                            }

                            HStack(spacing: 8) {
                                GeometryReader { geo in
                                    ZStack(alignment: .leading) {
                                        Capsule()
                                            .fill(Color(.systemGray5))
                                        Capsule()
                                            .fill(itemTint.gradient)
                                            .frame(width: max(4, geo.size.width * min(1.0, max(0.0, item.shareOfCost))))
                                    }
                                }
                                .frame(height: 6)

                                Text(QuotaFormatter.percentString(item.shareOfCost * 100))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                                    .frame(width: 34, alignment: .trailing)
                            }
                        }
                    }
                }
            }
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // MARK: - Top Sessions Leaderboard

    private func topSessionsCard(_ sessions: [SessionUsageRank]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("单次会话消耗 Top 排行")
                    .font(.headline)
                Spacer()
                Text("Top \(min(sessions.count, 10))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            VStack(spacing: 10) {
                ForEach(Array(sessions.prefix(10).enumerated()), id: \.element.id) { index, session in
                    HStack(alignment: .center, spacing: 10) {
                        Text("\(index + 1)")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(index < 3 ? .white : .secondary)
                            .frame(width: 22, height: 22)
                            .background(
                                index < 3 ? Color.accentColor : Color(.systemGray5),
                                in: Circle()
                            )

                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                let aColor = TideIOSStyle.agentColor(session.agent)
                                let mColor = TideIOSStyle.modelColor(session.primaryModel)
                                Text(session.agent)
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(aColor.opacity(0.16), in: Capsule())
                                    .foregroundStyle(aColor)

                                Circle()
                                    .fill(mColor)
                                    .frame(width: 6, height: 6)

                                Text(session.primaryModel)
                                    .font(.subheadline.weight(.medium))
                                    .lineLimit(1)
                            }

                            HStack(spacing: 8) {
                                Text("#\(String(session.sessionID.prefix(8)))")
                                Text("\(session.totals.calls) 次")
                                Text(QuotaFormatter.durationString(seconds: session.durationSeconds))
                                if let hit = session.totals.cacheHitRate {
                                    Text("缓存 \(QuotaFormatter.percentString(hit * 100))")
                                }
                            }
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                        }

                        Spacer()

                        Text(TideIOSStyle.currencyText(
                            usd: session.totals.costUSD,
                            currency: store.currency,
                            fxRateCNY: store.effectiveFXRateCNY
                        ))
                        .font(.subheadline.weight(.bold))
                        .monospacedDigit()
                    }

                    if index < min(sessions.count, 10) - 1 {
                        Divider()
                    }
                }
            }
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // MARK: - Burning Health Metrics

    private func healthCard(_ health: HealthMetrics) -> some View {
        let cachePct = health.cacheHitRate.map { $0 * 100 }
        let cacheLow = (cachePct ?? 100) < 90
        let errPct = health.overallErrorRate * 100

        return VStack(alignment: .leading, spacing: 12) {
            Text("燃烧健康度")
                .font(.headline)

            HStack(spacing: 10) {
                healthBadge(
                    title: "缓存命中率",
                    value: cachePct.map(QuotaFormatter.percentString) ?? "--",
                    tint: cacheLow ? .orange : .green
                )
                healthBadge(
                    title: "思考占比",
                    value: health.reasoningRatio.map { QuotaFormatter.percentString($0 * 100) } ?? "--",
                    tint: .blue
                )
                healthBadge(
                    title: "总体错误率",
                    value: QuotaFormatter.percentString(errPct),
                    tint: errPct >= 10 ? .red : (errPct >= 5 ? .orange : .green)
                )
            }

            if !health.channelHealth.isEmpty {
                Divider()
                VStack(spacing: 8) {
                    ForEach(health.channelHealth.prefix(6)) { channel in
                        let chErrPct = channel.errorRate * 100
                        let chTint = TideIOSStyle.channelColor(channel.provider)
                        HStack(spacing: 6) {
                            Circle()
                                .fill(chTint)
                                .frame(width: 7, height: 7)
                            Text(channel.provider)
                                .font(.caption.weight(.medium))
                                .lineLimit(1)
                            Spacer()
                            if let ttft = channel.avgTTFTMs {
                                Text("TTFT \(ttft)ms")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                            Text("\(channel.errorCalls)/\(channel.calls)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                            Text(QuotaFormatter.percentString(chErrPct))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(chErrPct >= 15 ? .red : (chErrPct >= 5 ? .orange : .secondary))
                                .monospacedDigit()
                                .frame(width: 36, alignment: .trailing)
                        }
                    }
                }
            }
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func healthBadge(title: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title3.weight(.bold))
                .foregroundStyle(tint)
                .monospacedDigit()
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func breakdownColor(for name: String, dimension: BreakdownDimension) -> Color {
        switch dimension {
        case .agent: TideIOSStyle.agentColor(name)
        case .model: TideIOSStyle.modelColor(name)
        case .provider: TideIOSStyle.channelColor(name)
        }
    }

    // MARK: - Subscription Equivalent Value

    private func subscriptionValueCard(_ values: [SubscriptionValueSummary]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("订阅等价 API 产出")
                .font(.headline)

            ForEach(values.prefix(6)) { item in
                let chTint = TideIOSStyle.channelColor(item.provider)
                HStack(spacing: 10) {
                    ReceiptBrandIcon(
                        name: item.provider,
                        kind: .provider,
                        size: 14,
                        slotWidth: 24,
                        tint: chTint
                    )
                    .frame(width: 24, height: 24)
                    .background(chTint.opacity(0.14), in: RoundedRectangle(cornerRadius: 7, style: .continuous))

                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(item.provider) · \(item.accountLabel)")
                            .font(.subheadline.weight(.medium))
                        Text("\(item.windowLabel) · \(item.calls) 次路由调用")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(TideIOSStyle.currencyText(
                        usd: item.equivalentCostUSD,
                        currency: store.currency,
                        fxRateCNY: store.effectiveFXRateCNY
                    ))
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.green)
                    .monospacedDigit()
                }
            }
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}
