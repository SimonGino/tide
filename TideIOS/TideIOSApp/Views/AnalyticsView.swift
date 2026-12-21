import Charts
import SwiftUI
import TideModels

struct SectionLoadFailure: View {
    let message: String?
    let retry: @MainActor () async -> Void

    var body: some View {
        ContentUnavailableView {
            Label(message == nil ? "暂无数据" : "加载失败", systemImage: "arrow.clockwise.circle")
        } description: {
            if let message { Text(message) }
        } actions: {
            Button("重新加载") { Task { await retry() } }
        }
        .padding(.top, 32)
    }
}

struct AnalyticsView: View {
    @Bindable var store: TideIOSStore
    @State private var section: AnalyticsSection = .overview
    @State private var breakdownDimension: BreakdownDimension = .agent
    @State private var selectedHeatmapDay: HeatmapDayItem?
    @State private var heatmapMetric: HeatmapMetric = .cost
    @State private var billRequest: BillPresentationRequest?
    @State private var isShowingRecap = false
    @State private var isShowingQuotaHistory = false
    @State private var isEditingBudget = false

    private enum AnalyticsSection: String, CaseIterable, Identifiable {
        case overview = "总览"
        case ledger = "账本"
        case sessions = "会话"
        case context = "上下文"
        var id: Self { self }
    }

    private enum BreakdownDimension: String, CaseIterable, Identifiable {
        case agent = "工具"
        case model = "模型"
        case provider = "渠道"
        var id: Self { self }
    }

    private enum HeatmapMetric: String, CaseIterable, Identifiable {
        case calls = "次数"
        case tokens = "Token"
        case cost = "费用"
        var id: Self { self }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    Picker("视图", selection: $section) {
                        ForEach(AnalyticsSection.allCases) { item in
                            Text(item.rawValue).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)

                    switch section {
                    case .overview:
                        overviewContent
                    case .ledger:
                        UsageLedgerView(store: store)
                    case .sessions:
                        sessionsContent
                    case .context:
                        UsageContextView(store: store)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("用量")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        store.strictAccountMasking.toggle()
                    } label: {
                        Label(
                            store.strictAccountMasking ? "已隐藏" : "2A脱敏",
                            systemImage: store.strictAccountMasking ? "eye.slash.fill" : "eye"
                        )
                        .font(.caption.weight(.semibold))
                    }
                    .accessibilityLabel(store.strictAccountMasking ? "已开启严格账号隐藏" : "开启严格账号隐藏")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            isShowingRecap = true
                        } label: {
                            Label("年度回顾 Recap", systemImage: "calendar")
                        }
                        Button {
                            isShowingQuotaHistory = true
                        } label: {
                            Label("配额历史走势", systemImage: "chart.xyaxis.line")
                        }
                        Button {
                            billRequest = BillPresentationRequest(
                                dateKey: nil,
                                periodKind: store.selectedRange == .day1 ? .daily : .weekly
                            )
                        } label: {
                            Label("生成小票账单", systemImage: "doc.text.image")
                        }
                        Divider()
                        Button {
                            store.currency = (store.currency == .usd) ? .cny : .usd
                        } label: {
                            Label("切换币种（当前 \(store.currency == .usd ? "USD $" : "CNY ¥")）", systemImage: "arrow.left.arrow.right")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.subheadline.weight(.semibold))
                    }
                    .accessibilityLabel("更多分析与账单操作")
                }
            }
            .refreshable {
                switch section {
                case .overview, .sessions: await store.refreshAnalytics(for: store.selectedRange)
                case .ledger: await store.refreshLedger()
                case .context: await store.refreshContextOverview()
                }
            }
            .task(id: store.selectedRange) {
                if store.currentAnalytics == nil && (store.isConfigured || store.isDemoMode) {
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
            .sheet(isPresented: $isShowingRecap) {
                UsageRecapSheet(store: store)
            }
            .sheet(isPresented: $isShowingQuotaHistory) {
                QuotaHistorySheet(store: store)
            }
            .sheet(isPresented: $isEditingBudget) {
                DailyBudgetEditSheet(store: store)
            }
        }
    }

    // MARK: - Sections

    private var periodPicker: some View {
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
    }

    @ViewBuilder
    private var overviewContent: some View {
        periodPicker
        if let analytics = store.currentAnalytics {
            summaryHeroCard(analytics)
            budgetCard(analytics)
            trendChartCard(analytics)
            breakdownCard(analytics)
            if let heatmap = store.heatmap {
                heatmapCard(heatmap)
            }
            healthCard(analytics.health)
            if !analytics.subscriptionValues.isEmpty {
                subscriptionValueCard(analytics.subscriptionValues)
            }
        } else if !store.isConfigured && !store.isDemoMode {
            ContentUnavailableView {
                Label("尚未连接 Mac", systemImage: "chart.xyaxis.line")
            } description: {
                Text("请先在「设置」中配置 Mac 服务地址和配对 Token，或先体验演示数据。")
            } actions: {
                Button("一键体验原型演示数据") {
                    store.enableDemoMode()
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(.top, 50)
        } else if store.isLoadingAnalytics {
            ProgressView("加载分析数据…")
                .padding(.top, 50)
        } else {
            SectionLoadFailure(message: store.sectionErrors[.analytics]) {
                await store.refreshAnalytics(for: store.selectedRange)
            }
        }
    }

    @ViewBuilder
    private var sessionsContent: some View {
        periodPicker
        if let analytics = store.currentAnalytics {
            topSessionsCard(analytics.topSessions)
        } else if !store.isConfigured && !store.isDemoMode {
            ContentUnavailableView(
                "尚未连接 Mac",
                systemImage: "bubble.left.and.text.bubble.right",
                description: Text("配对 Mac 后即可查看单次会话消耗排行。")
            )
            .padding(.top, 40)
        } else if store.isLoadingAnalytics {
            ProgressView("加载会话数据…")
                .padding(.top, 50)
        } else {
            SectionLoadFailure(message: store.sectionErrors[.analytics]) {
                await store.refreshAnalytics(for: store.selectedRange)
            }
        }
    }

    // MARK: - Daily Budget Progress Card

    private func budgetCard(_ analytics: RemoteAnalyticsResponse) -> some View {
        let todayCost: Double = {
            if let hero = store.overview?.hero {
                return hero.todayCostUSD
            }
            if analytics.range == .day1 {
                return analytics.totals.costUSD
            }
            return store.overview?.dailyLast7Days.last?.totals.costUSD ?? 0
        }()
        let budget = max(1.0, store.dailyBudgetUSD)
        let ratio = todayCost / budget
        let percent = min(999, max(0, ratio * 100))
        let tint: Color = ratio >= 1.0 ? .red : (ratio >= 0.85 ? .orange : TideIOSStyle.tideAccent)
        let fx = store.effectiveFXRateCNY

        return VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 8) {
                Image(systemName: ratio >= 1.0 ? "exclamationmark.triangle.fill" : "target")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(tint)
                Text("每日预算")
                    .font(.headline)
                Spacer()
                Button {
                    isEditingBudget = true
                } label: {
                    Text("调整预算")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(tint.opacity(0.13), in: Capsule())
                        .foregroundStyle(tint)
                }
                .buttonStyle(.plain)
            }

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(TideIOSStyle.currencyText(usd: todayCost, currency: store.currency, fxRateCNY: fx))
                    .font(.system(size: 26, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Text("/ \(TideIOSStyle.currencyText(usd: budget, currency: store.currency, fxRateCNY: fx))")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Spacer()
                Text(QuotaFormatter.percentString(percent))
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(tint)
                    .monospacedDigit()
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color(.systemGray5))
                    Capsule()
                        .fill(tint.gradient)
                        .frame(width: max(4, geo.size.width * min(1.0, max(0.0, ratio))))
                }
            }
            .frame(height: 8)

            Text(budgetFootnote(ratio: ratio, todayCost: todayCost, budget: budget, fx: fx))
                .font(.caption2)
                .foregroundStyle(ratio >= 1.0 ? .red : (ratio >= 0.85 ? .orange : .secondary))
                .monospacedDigit()
        }
        .padding(15)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func budgetFootnote(ratio: Double, todayCost: Double, budget: Double, fx: Double?) -> String {
        if ratio >= 1.0 {
            let over = todayCost - budget
            return "已超出今日预算 \(TideIOSStyle.currencyText(usd: over, currency: store.currency, fxRateCNY: fx))"
        }
        if ratio >= 0.85 {
            let left = budget - todayCost
            return "接近预算上限，今日还可支出 \(TideIOSStyle.currencyText(usd: left, currency: store.currency, fxRateCNY: fx))"
        }
        let left = budget - todayCost
        return "今日还可支出 \(TideIOSStyle.currencyText(usd: left, currency: store.currency, fxRateCNY: fx))"
    }

    // MARK: - 53-Week Burn Heatmap

    private func heatmapCard(_ heatmap: RemoteHeatmapResponse) -> some View {
        let weeks = chunkHeatmapIntoWeeks(heatmap.days)
        let fx = heatmap.fxRateCNY ?? store.effectiveFXRateCNY
        let savedText = TideIOSStyle.currencyText(
            usd: heatmap.totalCacheSavingsUSD,
            currency: store.currency,
            fxRateCNY: fx
        )
        let maxValue = maxMetricValue(heatmap, metric: heatmapMetric)

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("近 53 周算力热力图")
                        .font(.headline)
                    Text("活跃 \(heatmap.activeDays) 天 · 连续 \(heatmap.currentStreakDays) 天 · 缓存省 \(savedText)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Spacer(minLength: 6)
                Picker("指标", selection: $heatmapMetric) {
                    ForEach(HeatmapMetric.allCases) { metric in
                        Text(metric.rawValue).tag(metric)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 168)
            }

            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 3) {
                        ForEach(Array(weeks.enumerated()), id: \.offset) { idx, week in
                            VStack(spacing: 3) {
                                ForEach(0..<7, id: \.self) { rowIdx in
                                    if let day = week[rowIdx] {
                                        let isSelected = selectedHeatmapDay?.dateKey == day.dateKey
                                        Button {
                                            withAnimation(.easeInOut(duration: 0.14)) {
                                                selectedHeatmapDay = isSelected ? nil : day
                                            }
                                        } label: {
                                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                                .fill(heatmapCellColor(
                                                    value: metricValue(day, metric: heatmapMetric),
                                                    maxValue: maxValue
                                                ))
                                                .frame(width: 11, height: 11)
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                                                        .strokeBorder(isSelected ? Color.primary : .clear, lineWidth: 1.5)
                                                )
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityLabel("\(day.dateKey)，\(day.calls) 次，\(QuotaFormatter.compactTokenString(day.totalTokens)) Token")
                                    } else {
                                        Color.clear
                                            .frame(width: 11, height: 11)
                                    }
                                }
                            }
                            .id(idx)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .onAppear {
                    scrollHeatmapToLatest(proxy, weekCount: weeks.count, animated: false)
                }
                .onChange(of: weeks.count) { _, newCount in
                    scrollHeatmapToLatest(proxy, weekCount: newCount, animated: false)
                }
            }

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
                    Text("左右滑动查看 53 周 · 点击日期生成账单")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                    Spacer()
                    Text("低")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.tertiary)
                    ForEach([0.0, 0.2, 0.45, 0.72, 1.0], id: \.self) { level in
                        RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                            .fill(heatmapCellColor(value: level, maxValue: 1.0))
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

    private func scrollHeatmapToLatest(_ proxy: ScrollViewProxy, weekCount: Int, animated: Bool) {
        guard weekCount > 0 else { return }
        let target = weekCount - 1
        DispatchQueue.main.async {
            if animated {
                withAnimation(.easeOut(duration: 0.2)) {
                    proxy.scrollTo(target, anchor: .trailing)
                }
            } else {
                proxy.scrollTo(target, anchor: .trailing)
            }
        }
    }

    private func metricValue(_ day: HeatmapDayItem, metric: HeatmapMetric) -> Double {
        switch metric {
        case .cost: return day.costUSD
        case .tokens: return Double(day.totalTokens)
        case .calls: return Double(day.calls)
        }
    }

    private func maxMetricValue(_ heatmap: RemoteHeatmapResponse, metric: HeatmapMetric) -> Double {
        switch metric {
        case .cost: return max(heatmap.maxDayCostUSD, 0.001)
        case .tokens: return max(Double(heatmap.days.map(\.totalTokens).max() ?? 1), 1)
        case .calls: return max(Double(heatmap.days.map(\.calls).max() ?? 1), 1)
        }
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

    private func heatmapCellColor(value: Double, maxValue: Double) -> Color {
        guard value > 0.001, maxValue > 0 else {
            return Color(.systemGray5)
        }
        let ratio = min(1.0, max(0.0, value / maxValue))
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
                                TideColorBrandIcon(
                                    name: item.name,
                                    kind: iconKind,
                                    size: 20,
                                    cornerRadius: 5,
                                    tint: itemTint,
                                    pairing: store.pairingConfig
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

            if sessions.isEmpty {
                Text("当前周期暂无会话记录。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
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
                    TideColorBrandIcon(
                        name: item.provider,
                        kind: .provider,
                        size: 24,
                        cornerRadius: 6,
                        tint: chTint,
                        pairing: store.pairingConfig
                    )

                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(item.provider) · \(displayAccountLabel(item.accountLabel))")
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

    private func displayAccountLabel(_ raw: String) -> String {
        store.strictAccountMasking ? AccountPrivacyMasker.strictHide(raw) : raw
    }
}

// MARK: - Daily Budget Quick Edit Sheet

private struct DailyBudgetEditSheet: View {
    @Bindable var store: TideIOSStore
    @Environment(\.dismiss) private var dismiss

    private let presets: [Double] = [10, 25, 50, 100]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Text("每日预算（USD）")
                        Spacer()
                        Text(String(format: "$%.0f", store.dailyBudgetUSD))
                            .font(.headline)
                            .monospacedDigit()
                    }
                    Stepper(
                        "以 $5 为步进调整",
                        value: Binding(
                            get: { store.dailyBudgetUSD },
                            set: { store.dailyBudgetUSD = min(1000, max(5, $0)) }
                        ),
                        in: 5...500,
                        step: 5
                    )
                } footer: {
                    Text("预算进度条显示在「用量 → 总览」顶部；达到 85% 变琥珀色，达到 100% 变红色。")
                }

                Section("快捷预设") {
                    HStack(spacing: 8) {
                        ForEach(presets, id: \.self) { value in
                            Button {
                                store.dailyBudgetUSD = value
                            } label: {
                                Text("$\(Int(value))")
                                    .font(.subheadline.weight(.semibold))
                                    .monospacedDigit()
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 7)
                                    .background(
                                        store.dailyBudgetUSD == value
                                            ? TideIOSStyle.tideAccent.opacity(0.18)
                                            : Color(.tertiarySystemGroupedBackground),
                                        in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    )
                                    .foregroundStyle(store.dailyBudgetUSD == value ? TideIOSStyle.tideAccent : .primary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .navigationTitle("每日预算")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .font(.subheadline.weight(.semibold))
                }
            }
        }
    }
}
