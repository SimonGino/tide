import SwiftUI
import TideModels

struct UsageLedgerView: View {
    @Bindable var store: TideIOSStore
    @State private var selectedRow: UsageLedgerRow?
    @State private var retriedOnly = false

    private var dataTaskID: String {
        "\(store.ledgerPeriod.rawValue)|\(store.ledgerFilter.rawValue)|\(store.isDemoMode)"
    }

    private var displayRows: [UsageLedgerRow] {
        let rows = store.ledger?.rows ?? []
        guard retriedOnly else { return rows }
        return rows.filter { ($0.upstreamStatus ?? 0) >= 400 && !$0.isError }
    }

    private var displayAccountLabel: (String) -> String {
        { raw in store.strictAccountMasking ? AccountPrivacyMasker.strictHide(raw) : raw }
    }

    var body: some View {
        VStack(spacing: 12) {
            periodChips
            filterBar

            if let ledger = store.ledger, ledger.period == store.ledgerPeriod, store.sectionErrors[.ledger] == nil {
                LedgerKPI2x2(
                    kpis: ledger.kpis,
                    rows: ledger.rows,
                    currency: store.currency,
                    fxRateCNY: ledger.fxRateCNY ?? store.effectiveFXRateCNY,
                    activeFilter: store.ledgerFilter,
                    retriedOnly: retriedOnly,
                    onFilter: { filter in
                        retriedOnly = false
                        store.ledgerFilter = store.ledgerFilter == filter ? .all : filter
                    },
                    onRetried: {
                        store.ledgerFilter = .all
                        retriedOnly.toggle()
                    }
                )

                if displayRows.isEmpty {
                    ContentUnavailableView(
                        "暂无请求记录",
                        systemImage: "list.bullet.rectangle",
                        description: Text("当前周期或筛选条件下没有匹配的调用。")
                    )
                    .padding(.top, 20)
                } else {
                    LazyVStack(spacing: 8) {
                        ForEach(displayRows) { row in
                            Button {
                                selectedRow = row
                            } label: {
                                CompactLedgerCard(
                                    row: row,
                                    currency: store.currency,
                                    fxRateCNY: ledger.fxRateCNY ?? store.effectiveFXRateCNY,
                                    pairing: store.pairingConfig
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            } else if !store.isDemoMode && !store.isConfigured {
                ContentUnavailableView(
                    "尚未连接 Mac",
                    systemImage: "list.bullet.rectangle",
                    description: Text("配对 Mac 后即可查看逐条请求账本。")
                )
                .padding(.top, 24)
            } else if store.isLoadingLedger {
                ProgressView("正在加载账本…")
                    .padding(.top, 40)
            } else {
                SectionLoadFailure(message: store.sectionErrors[.ledger]) { await store.refreshLedger() }
            }
        }
        .task(id: dataTaskID) {
            await store.refreshLedger()
        }
        .sheet(item: $selectedRow) { row in
            LedgerRequestDetailSheet(
                row: row,
                accountLabel: displayAccountLabel(row.accountLabel),
                currency: store.currency,
                fxRateCNY: store.ledger?.fxRateCNY ?? store.effectiveFXRateCNY,
                matchingRoute: matchingRoute(for: row),
                strictAccountMasking: store.strictAccountMasking
            )
        }
    }

    private func matchingRoute(for row: UsageLedgerRow) -> RoutingRecord? {
        guard let routeID = row.routeID else { return nil }
        return store.routing?.routes.first(where: { $0.id == routeID })
    }

    private var periodChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(LedgerPeriod.allCases) { period in
                    let isSelected = store.ledgerPeriod == period
                    Button {
                        store.ledgerPeriod = period
                        retriedOnly = false
                    } label: {
                        Text(period.displayName)
                            .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(
                                isSelected ? Color(.secondarySystemGroupedBackground) : Color.clear,
                                in: Capsule()
                            )
                            .overlay(
                                Capsule().strokeBorder(
                                    isSelected ? Color(.separator).opacity(0.5) : .clear,
                                    lineWidth: 0.8
                                )
                            )
                            .foregroundStyle(isSelected ? .primary : .secondary)
                            .shadow(color: isSelected ? .black.opacity(0.06) : .clear, radius: 1.5, y: 1)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(2.5)
            .background(Color(.tertiarySystemFill), in: Capsule())
        }
    }

    private var filterBar: some View {
        HStack(spacing: 7) {
            ForEach(LedgerStatusFilter.allCases) { filter in
                let isSelected = store.ledgerFilter == filter && !retriedOnly
                Button {
                    retriedOnly = false
                    store.ledgerFilter = filter
                } label: {
                    Text(filterLabel(filter))
                        .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(
                            isSelected ? filterTint(filter).opacity(0.16) : Color(.secondarySystemGroupedBackground),
                            in: Capsule()
                        )
                        .overlay(
                            Capsule().strokeBorder(isSelected ? filterTint(filter).opacity(0.6) : Color(.separator).opacity(0.35), lineWidth: 0.75)
                        )
                        .foregroundStyle(isSelected ? filterTint(filter) : .secondary)
                }
                .buttonStyle(.plain)
            }
            if retriedOnly {
                Button {
                    retriedOnly = false
                } label: {
                    Text("重试 ✕")
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(Color.orange.opacity(0.16), in: Capsule())
                        .foregroundStyle(.orange)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func filterLabel(_ filter: LedgerStatusFilter) -> String {
        switch filter {
        case .all: "全部"
        case .errors: "失败"
        case .mismatch: "降级"
        case .fast: "⚡ Fast"
        }
    }

    private func filterTint(_ filter: LedgerStatusFilter) -> Color {
        switch filter {
        case .all: TideIOSStyle.tideAccent
        case .errors: .red
        case .mismatch: .orange
        case .fast: .purple
        }
    }
}

// MARK: - 2×2 KPI Cards (1:1 magpie-remote renderLedgerDash)

private struct LedgerKPI2x2: View {
    let kpis: LedgerKPIs
    let rows: [UsageLedgerRow]
    let currency: CurrencyMode
    let fxRateCNY: Double?
    let activeFilter: LedgerStatusFilter
    let retriedOnly: Bool
    let onFilter: (LedgerStatusFilter) -> Void
    let onRetried: () -> Void

    private var inputTokens: Int {
        let fullIn = kpis.inputTokens + kpis.cacheReadTokens + kpis.cacheWriteTokens
        if fullIn > 0 || kpis.outputTokens > 0 { return fullIn }
        return rows.reduce(0) { $0 + $1.inputTokens + $1.cacheReadTokens + $1.cacheWriteTokens }
    }
    private var outputTokens: Int {
        if kpis.outputTokens > 0 || kpis.inputTokens > 0 { return kpis.outputTokens }
        return rows.reduce(0) { $0 + $1.outputTokens }
    }
    private var errorCount: Int { max(kpis.errorCalls, rows.filter(\.isError).count) }
    private var retriedCount: Int { max(kpis.retriedCalls, rows.filter { ($0.upstreamStatus ?? 0) >= 400 && !$0.isError }.count) }
    private var mismatchCount: Int { kpis.servedMismatchCount }
    private var successRate: Double { max(0, min(1, 1 - kpis.errorRate)) }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                tokensCard
                requestsCard
            }
            HStack(spacing: 8) {
                costCard
                cacheCard
            }
        }
    }

    private var boxBackground: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Color(.secondarySystemGroupedBackground))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color(.separator).opacity(0.32), lineWidth: 0.65)
            )
    }

    private var tokensCard: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Tokens")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.tertiary)
            Text(QuotaFormatter.compactTokenString(kpis.totalTokens))
                .font(.system(size: 19, weight: .bold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text("\(QuotaFormatter.compactTokenString(inputTokens)) in · \(QuotaFormatter.compactTokenString(outputTokens)) out")
                .font(.system(size: 9.5, design: .monospaced))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(boxBackground)
    }

    private var requestsCard: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text("请求")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.tertiary)
                Spacer()
                Text(String(format: "%.1f%% 成功", successRate * 100))
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.green)
                    .monospacedDigit()
            }
            Text("\(kpis.totalCalls)")
                .font(.system(size: 19, weight: .bold, design: .rounded))
                .monospacedDigit()
            HStack(spacing: 4) {
                if errorCount > 0 {
                    filterCapsule("\(errorCount) 失败", tint: .red, active: activeFilter == .errors && !retriedOnly) {
                        onFilter(.errors)
                    }
                } else {
                    Text("无报错")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.green)
                }
                if retriedCount > 0 {
                    filterCapsule("\(retriedCount) 重试", tint: .orange, active: retriedOnly, action: onRetried)
                }
                if mismatchCount > 0 {
                    filterCapsule("\(mismatchCount) 降级", tint: .orange, active: activeFilter == .mismatch && !retriedOnly) {
                        onFilter(.mismatch)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(boxBackground)
    }

    private func filterCapsule(_ text: String, tint: Color, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text)
                .font(.system(size: 9.5, weight: .bold))
                .monospacedDigit()
                .padding(.horizontal, 5)
                .padding(.vertical, 1.5)
                .background(active ? tint : tint.opacity(0.16), in: Capsule())
                .foregroundStyle(active ? .white : tint)
                .lineLimit(1)
        }
        .buttonStyle(.plain)
    }

    private var costCard: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("预估花费")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.tertiary)
            Text(TideIOSStyle.currencyText(usd: kpis.totalCostUSD, currency: currency, fxRateCNY: fxRateCNY))
                .font(.system(size: 17, weight: .bold, design: .rounded))
                .foregroundStyle(.green)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.72)
            Text("有效定价模型")
                .font(.system(size: 9.5))
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(boxBackground)
    }

    private var cacheCard: some View {
        let hit = kpis.cacheHitRate
        let isLow = kpis.totalCalls >= 5 && (hit ?? 1.0) < 0.5
        let tint: Color = isLow ? .red : .cyan
        return VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text("缓存命中率")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.tertiary)
                Spacer()
                Text(hit.map { String(format: "%.1f%%", $0 * 100) } ?? "—")
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundStyle(tint)
                    .monospacedDigit()
            }
            ProgressView(value: min(max(hit ?? 0, 0), 1), total: 1)
                .tint(tint)
                .padding(.vertical, 1)
            Text("Prompt 缓存复用率")
                .font(.system(size: 9.5))
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(boxBackground)
    }
}

// MARK: - Compact Ledger Card (3.5pt left status bar, 1:1 magpie-remote)

private struct CompactLedgerCard: View {
    let row: UsageLedgerRow
    let currency: CurrencyMode
    let fxRateCNY: Double?
    var pairing: TidePairingConfig? = nil

    private var stripeColor: Color {
        if row.isError { return .red }
        if row.isModelMismatch { return .orange }
        return .green
    }

    private var statusChip: (text: String, tint: Color) {
        if let status = row.status {
            if row.isError || !(200..<300).contains(status) {
                return ("HTTP \(status)", .red)
            }
            return ("\(status) OK", .green)
        }
        return (row.isError ? "连接中断" : "已完成", row.isError ? .red : .green)
    }

    private var totalTokens: Int {
        row.inputTokens + row.outputTokens + row.cacheReadTokens + row.cacheWriteTokens
    }

    private var timeText: String {
        row.timestamp.formatted(.dateTime.hour().minute().second())
    }

    var body: some View {
        HStack(spacing: 0) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(stripeColor)
                .frame(width: 3.5)
                .padding(.vertical, 6)
                .padding(.leading, 8)

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .center, spacing: 8) {
                    TideColorBrandIcon(
                        name: row.agent,
                        icon: row.icon,
                        kind: .agent,
                        size: 24,
                        cornerRadius: 6,
                        pairing: pairing
                    )

                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 3) {
                            Text(row.model)
                                .font(.system(size: 13, weight: .bold, design: .monospaced))
                                .lineLimit(1)
                            if row.fastBolts > 0 {
                                Text(String(repeating: "⚡", count: min(row.fastBolts, 2)))
                                    .font(.system(size: 10))
                                    .foregroundStyle(.orange)
                            }
                        }
                        if row.isModelMismatch, let served = row.servedModel, !served.isEmpty {
                            Text("⚠ 实答 → \(served)")
                                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(.orange)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 4)

                    Text(statusChip.text)
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(statusChip.tint.opacity(0.16), in: Capsule())
                        .foregroundStyle(statusChip.tint)
                }

                HStack(spacing: 4) {
                    Text(row.agent)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Text("·")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                    Text(row.provider)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(timeText)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .monospacedDigit()
                }

                HStack(spacing: 10) {
                    HStack(spacing: 3) {
                        Image(systemName: "stopwatch")
                            .font(.system(size: 9))
                        Text(row.durationMs.map(LedgerFormat.durationText) ?? "--")
                            .font(.system(size: 10.5, design: .monospaced))
                            .monospacedDigit()
                    }
                    .foregroundStyle(.tertiary)

                    if let ttft = row.ttftMs {
                        HStack(spacing: 2) {
                            Image(systemName: "bolt.fill")
                                .font(.system(size: 8.5))
                            Text(LedgerFormat.durationText(ttft))
                                .font(.system(size: 10, design: .monospaced))
                                .monospacedDigit()
                        }
                        .foregroundStyle(.cyan)
                    }

                    HStack(spacing: 3) {
                        Image(systemName: "number")
                            .font(.system(size: 9))
                        Text(QuotaFormatter.compactTokenString(totalTokens))
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                            .monospacedDigit()
                    }
                    .foregroundStyle(.secondary)

                    Spacer(minLength: 4)

                    Text(TideIOSStyle.currencyText(usd: row.costUSD, currency: currency, fxRateCNY: fxRateCNY))
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .foregroundStyle(.green)
                        .monospacedDigit()

                    Image(systemName: "chevron.right")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8.5)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(Color(.separator).opacity(0.35), lineWidth: 0.65)
        )
        .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
    }
}

enum LedgerFormat {
    static func durationText(_ ms: Int) -> String {
        if ms >= 1000 {
            return String(format: "%.2fs", Double(ms) / 1000.0)
        }
        return "\(ms)ms"
    }
}

// MARK: - Request Detail Sheet

struct LedgerRequestDetailSheet: View {
    let row: UsageLedgerRow
    let accountLabel: String
    let currency: CurrencyMode
    let fxRateCNY: Double?
    let matchingRoute: RoutingRecord?
    let strictAccountMasking: Bool

    @Environment(\.dismiss) private var dismiss
    @State private var inspectingRoute: RoutingRecord?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    headerCard
                    latencyWaterfallCard
                    tokenSavingsCard
                    statusCard
                    if let matchingRoute {
                        Button {
                            inspectingRoute = matchingRoute
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "arrow.triangle.branch")
                                    .foregroundStyle(TideIOSStyle.tideAccent)
                                Text("查看完整路由详情 #\(String(matchingRoute.id))")
                                    .font(.subheadline.weight(.semibold))
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(14)
                            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("请求详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .font(.subheadline.weight(.semibold))
                }
            }
            .sheet(item: $inspectingRoute) { route in
                RouteDetailSheet(route: route, strictAccountMasking: strictAccountMasking)
            }
        }
    }

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                TideColorBrandIcon(name: row.agent, icon: row.icon, kind: .agent, size: 26, cornerRadius: 6)
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.model)
                        .font(.headline)
                    Text("实答 \(row.servedModel ?? row.model)")
                        .font(.caption)
                        .foregroundStyle(row.isModelMismatch ? .orange : .secondary)
                }
                Spacer()
                Text(TideIOSStyle.currencyText(usd: row.costUSD, currency: currency, fxRateCNY: fxRateCNY))
                    .font(.title3.weight(.bold))
                    .monospacedDigit()
            }

            Divider()

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 8) {
                detailPair("Agent", row.agent)
                detailPair("渠道", row.provider)
                detailPair("账号", accountLabel)
                detailPair("时间", row.timestamp.formatted(date: .abbreviated, time: .standard))
                detailPair("努力档位", row.effort ?? "--")
                detailPair("请求类型", row.requestType ?? "--")
            }
        }
        .padding(15)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func detailPair(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption.weight(.medium))
                .lineLimit(2)
        }
    }

    private var latencyWaterfallCard: some View {
        let total = max(1, row.durationMs ?? 1)
        let reasoning = min(total, max(0, row.firstReasoningMs ?? 0))
        let ttft = min(total, max(reasoning, row.ttftMs ?? reasoning))
        let flow = min(total, max(0, row.flowMs ?? max(0, total - ttft)))
        let sum = max(1, reasoning + max(0, ttft - reasoning) + flow)

        return VStack(alignment: .leading, spacing: 12) {
            Text("延迟瀑布")
                .font(.headline)

            GeometryReader { geo in
                HStack(spacing: 1.5) {
                    if reasoning > 0 {
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(Color(red: 0.56, green: 0.40, blue: 0.92))
                            .frame(width: max(2, geo.size.width * CGFloat(reasoning) / CGFloat(sum) - 1.5))
                    }
                    if ttft > reasoning {
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(Color.orange)
                            .frame(width: max(2, geo.size.width * CGFloat(ttft - reasoning) / CGFloat(sum) - 1.5))
                    }
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(TideIOSStyle.tideAccent)
                        .frame(width: max(2, geo.size.width * CGFloat(flow) / CGFloat(sum) - 1.5))
                }
                .clipShape(Capsule())
            }
            .frame(height: 12)

            VStack(spacing: 8) {
                latencyRow(color: Color(red: 0.56, green: 0.40, blue: 0.92), title: "首段推理 firstReasoning", ms: row.firstReasoningMs)
                latencyRow(color: .orange, title: "首字 TTFT", ms: row.ttftMs)
                latencyRow(color: TideIOSStyle.tideAccent, title: "流式生成 flow", ms: row.flowMs)
                Divider()
                HStack {
                    Text("总耗时")
                        .font(.caption.weight(.semibold))
                    Spacer()
                    Text(LedgerFormat.durationText(row.durationMs ?? 0))
                        .font(.caption.weight(.bold))
                        .monospacedDigit()
                }
            }
        }
        .padding(15)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func latencyRow(color: Color, title: String, ms: Int?) -> some View {
        HStack(spacing: 8) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Text(ms.map { "\($0)ms" } ?? "--")
                .font(.caption.weight(.semibold))
                .monospacedDigit()
        }
    }

    private var tokenSavingsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Token 与缓存节省")
                .font(.headline)

            VStack(spacing: 8) {
                tokenRow("输入 Token", row.inputTokens)
                tokenRow("输出 Token", row.outputTokens)
                tokenRow("缓存读 Token", row.cacheReadTokens, tint: .green)
                tokenRow("缓存写 Token", row.cacheWriteTokens, tint: .green)
                tokenRow("推理 Token", row.reasoningTokens)
                Divider()
                HStack {
                    Text("缓存节省费用")
                        .font(.caption.weight(.semibold))
                    Spacer()
                    Text(TideIOSStyle.currencyText(usd: row.cacheSavingsUSD, currency: currency, fxRateCNY: fxRateCNY))
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.green)
                        .monospacedDigit()
                }
            }
        }
        .padding(15)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func tokenRow(_ title: String, _ value: Int, tint: Color = .primary) -> some View {
        HStack {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value.formatted())
                .font(.caption.weight(.semibold))
                .foregroundStyle(tint)
                .monospacedDigit()
        }
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("状态与停止原因")
                .font(.headline)

            HStack(spacing: 12) {
                statusPill("状态码", row.status.map(String.init) ?? "--", tint: row.isError ? .red : .green)
                statusPill("上游状态", row.upstreamStatus.map(String.init) ?? "--", tint: row.upstreamStatus == 429 ? .orange : .green)
                statusPill("停止原因", row.stopReason ?? "--", tint: .secondary)
            }

            if let session = row.sessionID {
                HStack(spacing: 6) {
                    Image(systemName: "number")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                    Text(session)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                    Spacer()
                }
            }
        }
        .padding(15)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func statusPill(_ title: String, _ value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption.weight(.bold))
                .foregroundStyle(tint)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
