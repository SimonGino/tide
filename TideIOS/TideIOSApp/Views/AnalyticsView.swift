import Charts
import SwiftUI
import TideModels

struct AnalyticsView: View {
    @Bindable var store: TideIOSStore
    @State private var breakdownDimension: BreakdownDimension = .agent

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
                        summaryKPIStrip(analytics)
                        trendChartCard(analytics)
                        breakdownCard(analytics)
                        if !analytics.topSessions.isEmpty {
                            topSessionsCard(analytics.topSessions)
                        }
                        healthCard(analytics.health)
                        if !analytics.subscriptionValues.isEmpty {
                            subscriptionValueCard(analytics.subscriptionValues)
                        }
                    } else if !store.isConfigured {
                        ContentUnavailableView(
                            "尚未连接 Mac",
                            systemImage: "chart.xyaxis.line",
                            description: Text("请先在「设置」中配置 Tailscale 地址和配对 Token。")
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
        }
    }

    // MARK: - KPI Strip

    private func summaryKPIStrip(_ analytics: RemoteAnalyticsResponse) -> some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
            kpiTile(
                title: "估算等价费用",
                value: TideIOSStyle.currencyText(
                    usd: analytics.totals.costUSD,
                    currency: store.currency,
                    fxRateCNY: store.effectiveFXRateCNY
                ),
                subtitle: "\(analytics.totals.calls) 次请求"
            )
            kpiTile(
                title: "总 Token",
                value: QuotaFormatter.compactTokenString(analytics.totals.totalTokens),
                subtitle: "输入 \(QuotaFormatter.compactTokenString(analytics.totals.inputTokens)) · 输出 \(QuotaFormatter.compactTokenString(analytics.totals.outputTokens))"
            )
        }
    }

    private func kpiTile(title: String, value: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title2.weight(.bold))
                .monospacedDigit()
            Text(subtitle)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: - Trend Chart

    private func trendChartCard(_ analytics: RemoteAnalyticsResponse) -> some View {
        let scale = (store.currency == .cny) ? (store.effectiveFXRateCNY ?? 1.0) : 1.0
        return VStack(alignment: .leading, spacing: 10) {
            Text(analytics.range == .day1 ? "分时消耗趋势" : "每日消耗趋势")
                .font(.headline)

            Chart(analytics.series) { bucket in
                BarMark(
                    x: .value("时间", bucket.label),
                    y: .value("费用", bucket.totals.costUSD * scale)
                )
                .foregroundStyle(Color.accentColor.gradient)
                .cornerRadius(4)
            }
            .chartXAxis {
                if analytics.range == .day1 {
                    AxisMarks(values: ["00:00", "06:00", "12:00", "18:00", "23:00"])
                } else if analytics.range == .day30 {
                    AxisMarks(values: .automatic(desiredCount: 5))
                } else {
                    AxisMarks()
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
        let items: [BreakdownItem] = switch breakdownDimension {
        case .agent: analytics.byAgent
        case .model: analytics.byModel
        case .provider: analytics.byProvider
        }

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
                                Circle()
                                    .fill(itemTint)
                                    .frame(width: 8, height: 8)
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
                HStack {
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
