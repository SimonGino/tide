import Charts
import SwiftUI
import TideModels

struct OverviewView: View {
    @Bindable var store: TideIOSStore
    var onOpenSettings: (() -> Void)? = nil
    @State private var chartMode: ChartMode = .hourlyToday
    @State private var isShowingScanner = false
    @State private var isShowingQuotaHistory = false
    @State private var billRequest: BillPresentationRequest?

    private enum ChartMode: String, CaseIterable, Identifiable {
        case hourlyToday = "今日 24h"
        case daily7d = "近 7 天"
        var id: Self { self }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if store.isDemoMode {
                        demoModeBanner
                    }

                    if store.isOffline || store.errorMessage != nil {
                        statusBanner
                    }

                    if let overview = store.overview {
                        heroCard(overview.hero, generatedAt: overview.generatedAt)
                        subscriptionSection(overview)
                        if !overview.balances.isEmpty {
                            balancesSection(overview.balances)
                        }
                        burnChartCard(overview)
                    } else if !store.isConfigured {
                        unconfiguredPlaceholder
                    } else if store.isLoading {
                        ProgressView("正在同步 Mac 数据…")
                            .padding(.top, 60)
                    } else {
                        emptyRetryPlaceholder
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Tide 概览")
            .toolbar {
                ToolbarItemGroup(placement: .topBarLeading) {
                    Button {
                        store.currency = (store.currency == .usd) ? .cny : .usd
                    } label: {
                        Text(store.currency == .usd ? "USD $" : "CNY ¥")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(.thinMaterial, in: Capsule())
                    }

                    Button {
                        store.strictAccountMasking.toggle()
                    } label: {
                        Label(
                            store.strictAccountMasking ? "已隐藏" : "2A脱敏",
                            systemImage: store.strictAccountMasking ? "eye.slash.fill" : "eye"
                        )
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.thinMaterial, in: Capsule())
                    }
                    .accessibilityLabel(store.strictAccountMasking ? "已开启严格账号隐藏" : "开启严格账号隐藏")
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        isShowingQuotaHistory = true
                    } label: {
                        Image(systemName: "chart.xyaxis.line")
                    }
                    .disabled(!store.isConfigured && !store.isDemoMode)

                    Button {
                        billRequest = BillPresentationRequest(dateKey: nil, periodKind: .daily)
                    } label: {
                        Image(systemName: "doc.text.image")
                    }
                    .disabled(!store.isConfigured)

                    Button {
                        Task { await store.triggerRemoteMacRefresh() }
                    } label: {
                        if store.isTriggeringRemoteRefresh {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    .disabled((!store.isConfigured && !store.isDemoMode) || store.isTriggeringRemoteRefresh)
                }
            }
            .refreshable {
                await store.refreshAll()
            }
            .sheet(item: $billRequest) { req in
                DailyBillSheet(
                    store: store,
                    initialDateKey: req.dateKey,
                    initialPeriodKind: req.periodKind
                )
            }
            .sheet(isPresented: $isShowingQuotaHistory) {
                QuotaHistorySheet(store: store)
            }
        }
    }

    // MARK: - Demo Banner

    private var demoModeBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "sparkles")
                .font(.caption.weight(.semibold))
                .foregroundStyle(TideIOSStyle.tideAccent)
            Text("演示模式 · 本地模拟数据")
                .font(.caption.weight(.semibold))
            Spacer()
            Button("退出") {
                store.exitDemoMode()
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(TideIOSStyle.tideAccent)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(TideIOSStyle.tideAccent.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: - Status Banner

    private var statusBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: store.isOffline ? "wifi.slash" : "exclamationmark.triangle.fill")
                .foregroundStyle(store.isOffline ? .orange : .red)
            VStack(alignment: .leading, spacing: 2) {
                if store.isOffline {
                    let syncText = store.lastSyncedAt.map {
                        QuotaFormatter.relativeUpdatedString(from: $0, now: Date())
                    } ?? "暂无缓存"
                    Text("Mac 离线 · \(syncText)")
                        .font(.subheadline.weight(.semibold))
                }
                if let msg = store.errorMessage {
                    Text(msg)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            Spacer()
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: - Hero Card

    private func heroCard(_ hero: OverviewHeroSummary, generatedAt: Date) -> some View {
        VStack(spacing: 14) {
            HStack(alignment: .center, spacing: 14) {
                // Tightest Quota Ring
                tightestRing(hero)

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("今日等价燃烧")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        Spacer()
                        if let ratioText = TideIOSStyle.ratioBadgeText(hero.todayVsSevenDayRatio) {
                            let hot = (hero.todayVsSevenDayRatio ?? 0) >= 1.3
                            Text(ratioText)
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background((hot ? Color.orange : Color.blue).opacity(0.16), in: Capsule())
                                .foregroundStyle(hot ? .orange : .blue)
                        }
                    }

                    Text(TideIOSStyle.currencyText(
                        usd: hero.todayCostUSD,
                        currency: store.currency,
                        fxRateCNY: store.effectiveFXRateCNY
                    ))
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .monospacedDigit()

                    HStack(spacing: 12) {
                        Label("\(hero.todayCalls) 次", systemImage: "bolt.fill")
                        Label("总 Token \(QuotaFormatter.compactTokenString(hero.todayTotalTokens))", systemImage: "cpu")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                }
            }

            if hero.tightestWillExhaustBeforeReset, let eta = hero.tightestEstimatedMinutesToExhaustion {
                HStack(spacing: 8) {
                    Image(systemName: "flame.fill")
                        .foregroundStyle(.orange)
                    Text("按当前速率，\(hero.tightestProvider?.displayName ?? "") \(hero.tightestWindowLabel ?? "") 预计 \(QuotaFormatter.durationString(seconds: eta * 60)) 后触顶")
                        .font(.caption.weight(.medium))
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            if hero.todayCacheSavingsUSD > 0.01 {
                Button {
                    billRequest = BillPresentationRequest(dateKey: nil, periodKind: .daily)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkles")
                            .foregroundStyle(.green)
                        Text("今日 Prompt Cache 已省 \(TideIOSStyle.currencyText(usd: hero.todayCacheSavingsUSD, currency: store.currency, fxRateCNY: store.effectiveFXRateCNY))")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                        Spacer()
                        Text("生成账单")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.green)
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.green)
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 8)
                    .background(Color.green.opacity(0.11), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
            }

            HStack {
                Text("7 日均值 \(TideIOSStyle.currencyText(usd: hero.sevenDayAvgCostUSD, currency: store.currency, fxRateCNY: store.effectiveFXRateCNY))/天")
                Spacer()
                Text(QuotaFormatter.relativeUpdatedString(from: generatedAt, now: Date()))
            }
            .font(.caption2)
            .foregroundStyle(.tertiary)
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func tightestRing(_ hero: OverviewHeroSummary) -> some View {
        let remaining = hero.tightestRemainingPercent ?? 100
        let displayed = store.quotaDisplayMode.displayedPercent(fromRemaining: remaining)
        let fraction = store.quotaDisplayMode.barFraction(fromRemaining: remaining)
        let ringColor = TideIOSStyle.remainingBarColor(
            remainingPercent: remaining,
            lowThreshold: store.lowThresholdPercent
        )

        return VStack(spacing: 4) {
            ZStack {
                Circle()
                    .stroke(ringColor.opacity(0.18), lineWidth: 8)
                Circle()
                    .trim(from: 0, to: hero.tightestRemainingPercent == nil ? 0 : fraction)
                    .stroke(ringColor, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack(spacing: 1) {
                    Text(hero.tightestRemainingPercent == nil ? "--" : QuotaFormatter.percentString(displayed))
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                        .monospacedDigit()
                    Text(store.quotaDisplayMode == .used ? "已用" : "最紧")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 68, height: 68)

            if let provider = hero.tightestProvider, let label = hero.tightestWindowLabel {
                Text("\(provider.displayName) \(label)")
                    .font(.caption2.weight(.medium))
                    .lineLimit(1)
            }
            if let reset = QuotaFormatter.resetCountdown(from: Date(), to: hero.tightestResetsAt) {
                Text("\(reset) 重置")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
        .frame(width: 86)
    }

    // MARK: - Subscription Quotas

    private func subscriptionSection(_ overview: RemoteOverviewResponse) -> some View {
        let deltaLookup = Dictionary(
            uniqueKeysWithValues: overview.windowDeltas.map { ("\($0.accountID.uuidString):\($0.windowID)", $0) }
        )
        let visibleSnapshots = overview.snapshots.filter { !$0.shouldHideInPopover(hideUnconfigured: true) }

        return VStack(alignment: .leading, spacing: 10) {
            Text("订阅额度")
                .font(.headline)
                .padding(.horizontal, 4)

            if visibleSnapshots.isEmpty {
                Text("Mac 端尚未返回订阅快照，下拉或点击右上角刷新。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            } else {
                ForEach(visibleSnapshots) { snapshot in
                    accountQuotaCard(snapshot, deltaLookup: deltaLookup)
                }
            }
        }
    }

    private func accountQuotaCard(
        _ snapshot: AccountSnapshot,
        deltaLookup: [String: QuotaWindowDelta]
    ) -> some View {
        let accent = TideIOSStyle.providerColor(snapshot.provider)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                TideColorBrandIcon(
                    name: snapshot.provider.displayName,
                    kind: .provider,
                    size: 24,
                    cornerRadius: 6,
                    tint: accent,
                    pairing: store.pairingConfig
                )

                Text(snapshot.provider.displayName)
                    .font(.subheadline.weight(.semibold))

                if !snapshot.alias.isEmpty {
                    Text(displayAccountLabel(snapshot.alias))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }

                if case .accountSuspended = snapshot.state {
                    Text("已暂停")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.red.opacity(0.14), in: Capsule())
                        .foregroundStyle(.red)
                } else if let badge = snapshot.planBadge {
                    Text(badge)
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(accent.opacity(0.14), in: Capsule())
                        .foregroundStyle(accent)
                }

                Spacer()

                if snapshot.state.isStale {
                    Text("缓存")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
            }

            if !snapshot.windows.isEmpty {
                VStack(spacing: 9) {
                    ForEach(snapshot.windows) { window in
                        let delta = deltaLookup["\(snapshot.accountID.uuidString):\(window.id)"]
                        quotaWindowRow(window, delta: delta)
                    }
                }
            } else {
                Text(statusDescription(for: snapshot.state))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onTapGesture {
            isShowingQuotaHistory = true
        }
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("查看 7 天与 30 天配额历史走势")
    }

    private func displayAccountLabel(_ raw: String) -> String {
        store.strictAccountMasking ? AccountPrivacyMasker.strictHide(raw) : raw
    }

    private func quotaWindowRow(_ window: QuotaWindow, delta: QuotaWindowDelta?) -> some View {
        let displayed = store.quotaDisplayMode.displayedPercent(fromRemaining: window.remainingPercent)
        let fraction = store.quotaDisplayMode.barFraction(fromRemaining: window.remainingPercent)
        let barColor = TideIOSStyle.remainingBarColor(
            remainingPercent: window.remainingPercent,
            lowThreshold: store.lowThresholdPercent
        )

        return VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(window.label)
                    .font(.caption.weight(.semibold))

                if let delta, delta.todayConsumedPercent >= 0.5 {
                    Text("今日 -\(QuotaFormatter.percentString(delta.todayConsumedPercent))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }

                Spacer()

                if let countdown = QuotaFormatter.resetCountdown(from: Date(), to: window.resetsAt) {
                    Text("\(countdown) 重置")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }

                Text(QuotaFormatter.percentString(displayed))
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(barColor)
                    .monospacedDigit()
                    .frame(minWidth: 40, alignment: .trailing)
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color(.systemGray5))
                    Capsule()
                        .fill(barColor)
                        .frame(width: max(4, geo.size.width * fraction))
                }
            }
            .frame(height: 7)
        }
    }

    private func statusDescription(for state: AccountLoadState) -> String {
        switch state {
        case .idle, .loading:
            return "等待刷新…"
        case .unconfigured(let hint):
            return hint
        case .authExpired(let msg, _), .accountSuspended(let msg, _):
            return msg
        case .rateLimited(let retryAt, _):
            let wait = QuotaFormatter.resetCountdown(from: Date(), to: retryAt) ?? "稍后"
            return "接口限流，\(wait) 后重试"
        case .error(let msg, _):
            return msg
        case .loaded:
            return ""
        }
    }

    // MARK: - Pay-as-you-go Balances

    private func balancesSection(_ balances: [BalanceAccountSnapshot]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("按量 / 中转余额")
                .font(.headline)
                .padding(.horizontal, 4)

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                ForEach(balances) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(item.provider)
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                            Spacer()
                            Text(item.currency)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }

                        Text(TideIOSStyle.balanceText(amount: item.balance, currencyCode: item.currency))
                            .font(.title3.weight(.bold))
                            .foregroundStyle(item.balance < 0 ? .red : .primary)
                            .monospacedDigit()

                        if let runway = item.estimatedRunwayDays {
                            Text(String(format: "预计可用 %.1f 天", runway))
                                .font(.caption2)
                                .foregroundStyle(runway < 5 ? .orange : .secondary)
                        } else if let today = item.todaySpend, today > 0.01 {
                            Text("今日 \(TideIOSStyle.balanceText(amount: today, currencyCode: item.currency))")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        } else {
                            Text("近 7 日低消耗")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }
        }
    }

    // MARK: - Burn Rhythm Chart

    private func burnChartCard(_ overview: RemoteOverviewResponse) -> some View {
        let isHourly = chartMode == .hourlyToday
        let buckets = isHourly ? overview.hourlyToday : overview.dailyLast7Days
        let scale = (store.currency == .cny) ? (store.effectiveFXRateCNY ?? 1.0) : 1.0
        let labelLookup = TideChartAxis.labelLookup(for: buckets)
        let ticks = TideChartAxis.tickDates(for: buckets, isHourly: isHourly, maxDailyTicks: 5)

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("燃烧节奏")
                    .font(.headline)
                Spacer()
                Picker("周期", selection: $chartMode) {
                    ForEach(ChartMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 160)
            }

            Chart(buckets) { bucket in
                BarMark(
                    x: .value("时间", bucket.bucketStart, unit: isHourly ? .hour : .day),
                    y: .value("费用", bucket.totals.costUSD * scale)
                )
                .foregroundStyle(Color.accentColor.gradient)
                .cornerRadius(4)
            }
            .id(chartMode)
            .chartXAxis {
                if isHourly {
                    AxisMarks(values: ticks) { value in
                        AxisGridLine()
                        AxisTick()
                        AxisValueLabel {
                            if let date = value.as(Date.self) {
                                Text(TideChartAxis.labelText(for: date, lookup: labelLookup, isHourly: true))
                            }
                        }
                    }
                } else {
                    AxisMarks(values: .stride(by: .day, count: 1)) { value in
                        AxisGridLine()
                        AxisTick()
                        AxisValueLabel(centered: true) {
                            if let date = value.as(Date.self) {
                                Text(TideChartAxis.labelText(for: date, lookup: labelLookup, isHourly: false))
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

    // MARK: - Empty States

    private var unconfiguredPlaceholder: some View {
        ContentUnavailableView {
            Label("尚未连接 Mac", systemImage: "qrcode.viewfinder")
        } description: {
            Text("扫描 Mac 端 Tide「设置 → 网络与隐私」中的配对二维码即可一键连接，也可以先用演示数据体验全部界面。")
        } actions: {
            Button("前往设置配对 Mac") {
                onOpenSettings?()
            }
            .buttonStyle(.borderedProminent)

            Button("扫码配对 Mac") {
                isShowingScanner = true
            }
            .buttonStyle(.bordered)

            Button("一键体验原型演示数据") {
                store.enableDemoMode()
            }
            .buttonStyle(.bordered)
        }
        .padding(.top, 40)
        .sheet(isPresented: $isShowingScanner) {
            QRScannerSheet { config in
                store.serverURL = config.baseURL
                store.bearerToken = config.token
                Task { await store.refreshAll() }
            }
        }
    }

    private var emptyRetryPlaceholder: some View {
        ContentUnavailableView {
            Label("暂无数据", systemImage: "chart.bar.xaxis")
        } description: {
            Text("下拉刷新或检查 Mac 端 Tide 远程服务是否已开启。")
        } actions: {
            Button("立即重试") {
                Task { await store.refreshAll() }
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(.top, 50)
    }
}
