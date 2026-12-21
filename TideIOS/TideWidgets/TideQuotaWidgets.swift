import Charts
import Foundation
import SwiftUI
import TideModels
import WidgetKit

// MARK: - Entry & Sample Data

struct TideQuotaEntry: TimelineEntry {
    let date: Date
    let configuration: TideWidgetConfigIntent
    let overview: RemoteOverviewResponse?
    let isOffline: Bool
    let isPlaceholder: Bool

    static func sample(
        configuration: TideWidgetConfigIntent = TideWidgetConfigIntent(),
        accountCount: Int = 3
    ) -> TideQuotaEntry {
        let now = Date()
        let providers: [ProviderID] = [.claude, .antigravity, .codex]
        let aliases: [String] = ["主力", "默认", "主力"]
        let remainingPercents: [Double] = [46, 72, 84, 28, 91]
        var snapshots: [AccountSnapshot] = []
        if accountCount > 0 {
            for idx in 0..<accountCount {
                let provider = providers[idx % providers.count]
                let alias = idx >= providers.count ? "工作" : aliases[idx]
                let remaining = remainingPercents[idx % remainingPercents.count]
                snapshots.append(AccountSnapshot(
                    accountID: UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", idx + 1))!,
                    provider: provider,
                    alias: alias,
                    source: .systemDefault,
                    isActive: idx == 0,
                    state: .loaded(QuotaPayload(
                        planBadge: "Pro",
                        windows: [QuotaWindow(
                            id: "w-\(idx)",
                            label: "5h",
                            remainingPercent: remaining,
                            resetsAt: now.addingTimeInterval(4900 + Double(idx) * 1800)
                        )],
                        fetchedAt: now
                    ))
                ))
            }
        }

        let daily: [TimeBucketUsage] = [18, 26, 42, 31, 55, 29, 38].enumerated().map { idx, cost in
            let day = now.addingTimeInterval(Double(idx - 6) * 86_400)
            let calls = Int(cost * 15)
            return TimeBucketUsage(
                id: "d\(idx)",
                bucketStart: day,
                label: "D\(idx + 1)",
                totals: UsageTotals(
                    calls: calls,
                    inputTokens: calls * 18_000,
                    outputTokens: calls * 4_200,
                    cacheReadTokens: calls * 240_000,
                    cacheWriteTokens: calls * 12_000,
                    costUSD: Double(cost),
                    cacheSavingsUSD: Double(cost) * 0.17,
                    pricedCalls: calls
                )
            )
        }

        let overview = RemoteOverviewResponse(
            generatedAt: now,
            hostName: "Mac-mini.local",
            hero: OverviewHeroSummary(
                tightestAccountAlias: "主力",
                tightestProvider: .claude,
                tightestWindowLabel: "5h",
                tightestRemainingPercent: 46,
                tightestResetsAt: now.addingTimeInterval(4900),
                todayCostUSD: 38.4,
                todayCacheSavingsUSD: 6.4,
                todayCalls: 640,
                todayEffectiveTokens: 4_200_000,
                todayTotalTokens: 42_500_000,
                sevenDayAvgCostUSD: 32.0,
                todayVsSevenDayRatio: 1.2,
                fxRateCNY: 6.7
            ),
            snapshots: snapshots,
            windowDeltas: [],
            balances: [],
            hourlyToday: [],
            dailyLast7Days: daily,
            fxRateCNY: 6.7
        )

        return TideQuotaEntry(
            date: now,
            configuration: configuration,
            overview: overview,
            isOffline: false,
            isPlaceholder: true
        )
    }
}

struct TideQuotaTimelineProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> TideQuotaEntry {
        .sample()
    }

    func snapshot(for configuration: TideWidgetConfigIntent, in context: Context) async -> TideQuotaEntry {
        if context.isPreview || SharedKeychainStore.loadPairing() == nil {
            return .sample(configuration: configuration)
        }
        return await fetchEntry(for: configuration)
    }

    func timeline(for configuration: TideWidgetConfigIntent, in context: Context) async -> Timeline<TideQuotaEntry> {
        let entry = await fetchEntry(for: configuration)
        let nextUpdate = Date().addingTimeInterval(15 * 60)
        return Timeline(entries: [entry], policy: .after(nextUpdate))
    }

    private func fetchEntry(for configuration: TideWidgetConfigIntent) async -> TideQuotaEntry {
        let now = Date()
        guard let pairing = SharedKeychainStore.loadPairing() else {
            return TideQuotaEntry(
                date: now,
                configuration: configuration,
                overview: nil,
                isOffline: false,
                isPlaceholder: false
            )
        }

        let client = TideAPIClient(config: pairing, timeout: 8.0)
        do {
            let overview = try await client.fetchOverview()
            WidgetDiskCache.save(overview)
            return TideQuotaEntry(
                date: now,
                configuration: configuration,
                overview: overview,
                isOffline: false,
                isPlaceholder: false
            )
        } catch {
            let cached = WidgetDiskCache.load()
            return TideQuotaEntry(
                date: now,
                configuration: configuration,
                overview: cached,
                isOffline: true,
                isPlaceholder: false
            )
        }
    }
}

private enum WidgetDiskCache {
    private static var cacheURL: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("tide-widget-overview.json")
    }

    static func save(_ overview: RemoteOverviewResponse) {
        guard let url = cacheURL else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(overview) {
            try? data.write(to: url, options: .atomic)
        }
    }

    static func load() -> RemoteOverviewResponse? {
        guard let url = cacheURL, let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(RemoteOverviewResponse.self, from: data)
    }
}

// MARK: - Account Selection & Formatting Helpers

struct WidgetAccountItem: Identifiable {
    let id: String
    let snapshot: AccountSnapshot
    let tightest: QuotaWindow
}

struct WidgetAccountSelection {
    let items: [WidgetAccountItem]
    let extraCount: Int
    let all: [AccountSnapshot]
}

enum TideWidgetAccountSelector {
    /// Keeps original order when there are up to `limit` accounts.
    /// Beyond `limit`, surfaces the lowest remaining-percent accounts with deterministic tie-breaking.
    static func select(from snapshots: [AccountSnapshot], limit: Int = 4) -> WidgetAccountSelection {
        let all = snapshots.filter { !$0.windows.isEmpty }
        let visible: [(offset: Int, item: WidgetAccountItem)] = all.enumerated().compactMap { offset, snap in
            guard let tightest = snap.windows.min(by: { $0.remainingPercent < $1.remainingPercent }) else { return nil }
            let item = WidgetAccountItem(
                id: "\(snap.accountID.uuidString)#\(offset)",
                snapshot: snap,
                tightest: tightest
            )
            return (offset, item)
        }
        guard visible.count > limit else {
            return WidgetAccountSelection(items: visible.map(\.item), extraCount: 0, all: all)
        }
        let chosenOffsets = Set(
            visible
                .sorted { lhs, rhs in
                    if lhs.item.tightest.remainingPercent != rhs.item.tightest.remainingPercent {
                        return lhs.item.tightest.remainingPercent < rhs.item.tightest.remainingPercent
                    }
                    return lhs.offset < rhs.offset
                }
                .prefix(limit)
                .map(\.offset)
        )
        let selected = visible
            .filter { chosenOffsets.contains($0.offset) }
            .map(\.item)
        return WidgetAccountSelection(items: selected, extraCount: max(0, visible.count - selected.count), all: all)
    }
}

private func widgetAccountLabel(for snapshot: AccountSnapshot, among all: [AccountSnapshot]) -> String {
    let base: String = switch snapshot.provider {
    case .claude: "Claude"
    case .antigravity: "Agy"
    case .codex: "Codex"
    }
    let sameProviderCount = all.filter { $0.provider == snapshot.provider }.count
    guard sameProviderCount > 1, !snapshot.alias.isEmpty else { return base }
    let prefix: String = switch snapshot.provider {
    case .claude: "C"
    case .antigravity: "A"
    case .codex: "X"
    }
    return "\(prefix)·\(snapshot.alias)"
}

private func widgetWindowLabel(_ raw: String) -> String {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard trimmed.contains("·") else { return trimmed }
    let parts = trimmed.split(separator: "·").map { $0.trimmingCharacters(in: .whitespaces) }
    guard parts.count == 2, let firstChar = parts[0].first else { return trimmed }
    return "\(firstChar)·\(parts[1])"
}

private func validWidgetRatio(_ ratio: Double?) -> Double? {
    guard let ratio, ratio.isFinite, ratio > 0 else { return nil }
    return ratio
}

/// Compact cost for tight circular spaces (`$0`, `$3.8`, `$38`, `¥257`, `¥1.3k`).
private func compactWidgetCostText(usd: Double, currency: CurrencyMode, fxRateCNY: Double?) -> String {
    guard usd.isFinite else { return "--" }
    let value: Double
    let symbol: String
    switch currency {
    case .usd:
        value = usd
        symbol = "$"
    case .cny:
        if let rate = fxRateCNY, rate > 0 {
            value = usd * rate
            symbol = "¥"
        } else {
            value = usd
            symbol = "$"
        }
    }
    let absVal = abs(value)
    if absVal >= 1000 {
        return String(format: "%@%.1fk", symbol, value / 1000.0)
    }
    if absVal >= 10 {
        return String(format: "%@%.0f", symbol, value)
    }
    if absVal < 0.005 {
        return "\(symbol)0"
    }
    return String(format: "%@%.1f", symbol, value)
}

// MARK: - Reusable Mini Account Ring

struct AccountQuotaRingView: View {
    let snapshot: AccountSnapshot
    let tightest: QuotaWindow
    let allSnapshots: [AccountSnapshot]
    let mode: QuotaDisplayMode
    let size: CGFloat
    let lineWidth: CGFloat
    let percentFontSize: CGFloat
    let labelFontSize: CGFloat
    var showsLabel: Bool = true
    var showsWindow: Bool = false

    var body: some View {
        let color = TideIOSStyle.remainingBarColor(remainingPercent: tightest.remainingPercent)
        let shownPct = mode.displayedPercent(fromRemaining: tightest.remainingPercent)
        let fraction = mode.barFraction(fromRemaining: tightest.remainingPercent)

        VStack(spacing: 2.5) {
            ZStack {
                Circle()
                    .stroke(color.opacity(0.16), lineWidth: lineWidth)
                if fraction > 0 {
                    Circle()
                        .trim(from: 0, to: max(0.03, fraction))
                        .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                Text(QuotaFormatter.percentString(shownPct))
                    .font(.system(size: percentFontSize, weight: .bold, design: .rounded))
                    .foregroundStyle(color)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .padding(.horizontal, lineWidth + 1)
            }
            .frame(width: size, height: size)

            if showsLabel {
                HStack(spacing: 2) {
                    Circle()
                        .fill(TideIOSStyle.providerColor(snapshot.provider))
                        .frame(width: size <= 30 ? 3.5 : 4.5, height: size <= 30 ? 3.5 : 4.5)
                    Text(widgetAccountLabel(for: snapshot, among: allSnapshots))
                        .font(.system(size: labelFontSize, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)
                    if showsWindow {
                        Text(widgetWindowLabel(tightest.label))
                            .font(.system(size: max(7.5, labelFontSize - 0.5), weight: .medium))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, size <= 30 ? 1 : 0)
            }
        }
    }
}

// MARK: - Lock Screen Widget

struct TideLockScreenWidget: Widget {
    let kind: String = "TideLockScreenWidget"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(
            kind: kind,
            intent: TideWidgetConfigIntent.self,
            provider: TideQuotaTimelineProvider()
        ) { entry in
            TideLockScreenWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Tide 今日消耗")
        .description("锁屏一瞥今日费用、Token 与账号额度。")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular])
    }
}

struct TideLockScreenWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: TideQuotaEntry
    var familyOverride: WidgetFamily? = nil

    private var resolvedFamily: WidgetFamily { familyOverride ?? family }

    var body: some View {
        switch resolvedFamily {
        case .accessoryCircular:
            circularView
        case .accessoryRectangular:
            rectangularView
        default:
            circularView
        }
    }

    private var circularView: some View {
        let mode = entry.configuration.displayMode.mode
        let currency = entry.configuration.currency.mode
        let remaining = entry.overview?.hero.tightestRemainingPercent
        let progress: Double = {
            guard entry.overview != nil, let remaining else { return 0 }
            return mode.barFraction(fromRemaining: remaining)
        }()
        let costText: String = {
            guard let overview = entry.overview else {
                return entry.isOffline ? "离线" : "--"
            }
            return compactWidgetCostText(
                usd: overview.hero.todayCostUSD,
                currency: currency,
                fxRateCNY: overview.fxRateCNY
            )
        }()
        let tokenText: String = {
            if let overview = entry.overview {
                return QuotaFormatter.compactTokenString(overview.hero.todayTotalTokens)
            }
            return entry.isOffline ? "无缓存" : "Tide"
        }()

        return Gauge(value: progress) {
            Text(tokenText)
                .font(.system(size: 8, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        } currentValueLabel: {
            Text(costText)
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .gaugeStyle(.accessoryCircular)
    }

    private var rectangularView: some View {
        let mode = entry.configuration.displayMode.mode
        let currency = entry.configuration.currency.mode

        return VStack(alignment: .leading, spacing: 2) {
            if let overview = entry.overview {
                let hero = overview.hero
                let selection = TideWidgetAccountSelector.select(from: overview.snapshots, limit: 3)
                let shown = selection.items
                let reset = QuotaFormatter.resetCountdown(from: entry.date, to: hero.tightestResetsAt)

                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(TideIOSStyle.currencyText(
                        usd: hero.todayCostUSD,
                        currency: currency,
                        fxRateCNY: overview.fxRateCNY
                    ))
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    Spacer(minLength: 4)
                    Text("\(QuotaFormatter.compactTokenString(hero.todayTotalTokens)) tok")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.75)

                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    if shown.isEmpty {
                        Text("暂无订阅快照")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)
                    } else {
                        Text(lockAccountLine(
                            items: shown,
                            all: selection.all,
                            extraCount: selection.extraCount,
                            mode: mode,
                            singleReset: selection.all.count == 1 ? reset : nil
                        ))
                        .font(.system(size: 10.5, weight: .medium))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)
                    }
                    if entry.isOffline {
                        Image(systemName: "wifi.slash")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.orange)
                    }
                }

                Text(lockDetailLine(
                    hero: hero,
                    itemCount: selection.all.count,
                    reset: reset,
                    currency: currency,
                    fxRateCNY: overview.fxRateCNY
                ))
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            } else if entry.isOffline {
                HStack(spacing: 4) {
                    Image(systemName: "wifi.slash")
                        .font(.system(size: 10, weight: .semibold))
                    Text("Tide 暂时离线")
                        .font(.system(size: 12, weight: .semibold))
                }
                Text("暂无缓存快照，稍后重试")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            } else {
                Text("Tide 未配对")
                    .font(.system(size: 12, weight: .semibold))
                Text("请先在 Tide App 扫码配对")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func lockAccountLine(
        items: [WidgetAccountItem],
        all: [AccountSnapshot],
        extraCount: Int,
        mode: QuotaDisplayMode,
        singleReset: String?
    ) -> String {
        var parts = items.map { item in
            "\(widgetAccountLabel(for: item.snapshot, among: all)) \(QuotaFormatter.percentString(mode.displayedPercent(fromRemaining: item.tightest.remainingPercent)))"
        }
        if extraCount > 0 {
            parts.append("+\(extraCount)")
        }
        var line = parts.joined(separator: " · ")
        if let singleReset {
            line += " · \(singleReset)"
        }
        return line
    }

    private func lockDetailLine(
        hero: OverviewHeroSummary,
        itemCount: Int,
        reset: String?,
        currency: CurrencyMode,
        fxRateCNY: Double?
    ) -> String {
        var parts: [String] = []
        if itemCount > 1, let reset {
            parts.append("重置 \(reset)")
        }
        if hero.sevenDayAvgCostUSD > 0 {
            let avg = TideIOSStyle.currencyText(
                usd: hero.sevenDayAvgCostUSD,
                currency: currency,
                fxRateCNY: fxRateCNY
            )
            parts.append("7日均 \(avg)")
        }
        if let ratio = validWidgetRatio(hero.todayVsSevenDayRatio) {
            parts.append(String(format: "%.1fx", ratio))
        }
        if parts.isEmpty {
            parts.append(hero.todayCalls > 0 ? "今日 \(hero.todayCalls) 次请求" : "Tide")
        }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Home Screen Widget (Small & Medium)

struct TideHomeSummaryWidget: Widget {
    let kind: String = "TideHomeSummaryWidget"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(
            kind: kind,
            intent: TideWidgetConfigIntent.self,
            provider: TideQuotaTimelineProvider()
        ) { entry in
            TideHomeSummaryWidgetView(entry: entry)
                .containerBackground(.background, for: .widget)
        }
        .configurationDisplayName("Tide 今日消耗")
        .description("今日费用与 Token 为主视觉，附账号额度环形图与近 7 天趋势。")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct TideHomeSummaryWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: TideQuotaEntry
    var familyOverride: WidgetFamily? = nil

    private var resolvedFamily: WidgetFamily { familyOverride ?? family }

    var body: some View {
        if let overview = entry.overview {
            switch resolvedFamily {
            case .systemSmall:
                smallView(overview)
            default:
                mediumView(overview)
            }
        } else if entry.isOffline {
            offlineNoCacheView
        } else {
            unpairedView
        }
    }

    private var offlineNoCacheView: some View {
        VStack(spacing: 6) {
            Image(systemName: "wifi.slash")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.orange)
            Text("Mac 暂时离线")
                .font(.caption.weight(.semibold))
                .multilineTextAlignment(.center)
            Text("暂无缓存快照")
                .font(.caption2)
                .foregroundStyle(.secondary)
            Button(intent: RefreshTideWidgetIntent()) {
                Label("重试", systemImage: "arrow.clockwise")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(TideIOSStyle.tideAccent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(TideIOSStyle.tideAccent.opacity(0.14), in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(8)
    }

    private var unpairedView: some View {
        VStack(spacing: 6) {
            Image(systemName: "wave.3.right.circle.fill")
                .font(.title2)
                .foregroundStyle(.tint)
            Text("请先在 Tide App 扫码配对")
                .font(.caption.weight(.medium))
                .multilineTextAlignment(.center)
            Text("配对后小组件自动同步")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(8)
    }

    // MARK: Small

    private func smallView(_ overview: RemoteOverviewResponse) -> some View {
        let mode = entry.configuration.displayMode.mode
        let currency = entry.configuration.currency.mode
        let selection = TideWidgetAccountSelector.select(from: overview.snapshots)
        let hero = overview.hero

        return VStack(alignment: .leading, spacing: 0) {
            smallHeader(overview: overview, extraCount: selection.extraCount)

            Spacer(minLength: 3)

            VStack(alignment: .leading, spacing: 0) {
                Text(TideIOSStyle.currencyText(
                    usd: hero.todayCostUSD,
                    currency: currency,
                    fxRateCNY: overview.fxRateCNY
                ))
                .font(.system(size: 27, weight: .bold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.65)

                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(QuotaFormatter.compactTokenString(hero.todayTotalTokens))
                        .font(.system(size: 14.5, weight: .bold, design: .rounded))
                        .foregroundStyle(TideIOSStyle.tideAccent)
                        .monospacedDigit()
                    Text("tok")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                    if hero.todayCalls > 0 {
                        Text("· \(hero.todayCalls)次")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            }

            Spacer(minLength: 4)
            Divider().opacity(0.55)
            Spacer(minLength: 4)

            smallAccountsSection(
                overview: overview,
                selection: selection,
                mode: mode,
                currency: currency
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func smallHeader(overview: RemoteOverviewResponse, extraCount: Int) -> some View {
        HStack(spacing: 4) {
            Text("今日消耗")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.secondary)
            if extraCount > 0 {
                Text("+\(extraCount)号")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            if entry.isOffline {
                Image(systemName: "wifi.slash")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.orange)
            }
            Spacer(minLength: 2)
            if let ratio = validWidgetRatio(overview.hero.todayVsSevenDayRatio) {
                let hot = ratio >= 1.3
                let tint: Color = hot ? .orange : TideIOSStyle.tideAccent
                Text(String(format: "%.1fx", ratio))
                    .font(.system(size: 9, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(tint)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(tint.opacity(0.14), in: Capsule())
            }
            Button(intent: RefreshTideWidgetIntent()) {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private func smallAccountsSection(
        overview: RemoteOverviewResponse,
        selection: WidgetAccountSelection,
        mode: QuotaDisplayMode,
        currency: CurrencyMode
    ) -> some View {
        let items = selection.items
        switch items.count {
        case 0:
            HStack(spacing: 4) {
                Image(systemName: "chart.line.uptrend.xyaxis")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text(smallFallbackSummary(overview: overview, currency: currency))
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 0)
            }
            .frame(maxHeight: .infinity, alignment: .center)
        case 1:
            smallSingleAccountRow(item: items[0], all: selection.all, mode: mode)
        case 2:
            HStack(alignment: .top, spacing: 8) {
                ForEach(items) { item in
                    AccountQuotaRingView(
                        snapshot: item.snapshot,
                        tightest: item.tightest,
                        allSnapshots: selection.all,
                        mode: mode,
                        size: 34,
                        lineWidth: 3.4,
                        percentFontSize: 10,
                        labelFontSize: 9,
                        showsWindow: true
                    )
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(maxHeight: .infinity, alignment: .center)
        case 3:
            HStack(alignment: .top, spacing: 6) {
                ForEach(items) { item in
                    AccountQuotaRingView(
                        snapshot: item.snapshot,
                        tightest: item.tightest,
                        allSnapshots: selection.all,
                        mode: mode,
                        size: 32,
                        lineWidth: 3.4,
                        percentFontSize: 9.5,
                        labelFontSize: 9
                    )
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(maxHeight: .infinity, alignment: .center)
        default:
            HStack(alignment: .top, spacing: 4) {
                ForEach(items) { item in
                    AccountQuotaRingView(
                        snapshot: item.snapshot,
                        tightest: item.tightest,
                        allSnapshots: selection.all,
                        mode: mode,
                        size: 29,
                        lineWidth: 3.0,
                        percentFontSize: 8.5,
                        labelFontSize: 8.5
                    )
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(maxHeight: .infinity, alignment: .center)
        }
    }

    private func smallSingleAccountRow(
        item: WidgetAccountItem,
        all: [AccountSnapshot],
        mode: QuotaDisplayMode
    ) -> some View {
        let color = TideIOSStyle.remainingBarColor(remainingPercent: item.tightest.remainingPercent)
        let reset = QuotaFormatter.resetCountdown(from: entry.date, to: item.tightest.resetsAt)

        return HStack(spacing: 9) {
            AccountQuotaRingView(
                snapshot: item.snapshot,
                tightest: item.tightest,
                allSnapshots: all,
                mode: mode,
                size: 32,
                lineWidth: 3.2,
                percentFontSize: 9,
                labelFontSize: 9,
                showsLabel: false
            )
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 3.5) {
                    Circle()
                        .fill(TideIOSStyle.providerColor(item.snapshot.provider))
                        .frame(width: 5, height: 5)
                    Text(widgetAccountLabel(for: item.snapshot, among: all))
                        .font(.system(size: 11, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                HStack(spacing: 5) {
                    Text(widgetWindowLabel(item.tightest.label))
                        .font(.system(size: 9.5, weight: .semibold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(color.opacity(0.12), in: Capsule())
                        .foregroundStyle(color)
                        .lineLimit(1)
                    if let reset {
                        HStack(spacing: 2) {
                            Image(systemName: "clock")
                                .font(.system(size: 8, weight: .medium))
                            Text(reset)
                                .font(.system(size: 9.5, weight: .medium))
                                .monospacedDigit()
                        }
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.78)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxHeight: .infinity, alignment: .center)
    }

    private func smallFallbackSummary(overview: RemoteOverviewResponse, currency: CurrencyMode) -> String {
        if overview.hero.sevenDayAvgCostUSD > 0 {
            let avg = TideIOSStyle.currencyText(
                usd: overview.hero.sevenDayAvgCostUSD,
                currency: currency,
                fxRateCNY: overview.fxRateCNY
            )
            return "7日均 \(avg)"
        }
        if overview.hero.todayCacheSavingsUSD > 0 {
            let saved = TideIOSStyle.currencyText(
                usd: overview.hero.todayCacheSavingsUSD,
                currency: currency,
                fxRateCNY: overview.fxRateCNY
            )
            return "缓存已省 \(saved)"
        }
        return "暂无订阅快照"
    }

    // MARK: Medium

    private func mediumView(_ overview: RemoteOverviewResponse) -> some View {
        let mode = entry.configuration.displayMode.mode
        let currency = entry.configuration.currency.mode
        let selection = TideWidgetAccountSelector.select(from: overview.snapshots)
        let scale = (currency == .cny) ? (overview.fxRateCNY ?? 1.0) : 1.0

        return HStack(alignment: .top, spacing: 12) {
            mediumMainColumn(
                overview: overview,
                hero: overview.hero,
                currency: currency,
                scale: scale
            )
            .frame(maxWidth: .infinity, alignment: .leading)

            Divider().opacity(0.55)

            mediumAccountsColumn(
                overview: overview,
                selection: selection,
                mode: mode,
                currency: currency
            )
            .frame(width: 112)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func mediumMainColumn(
        overview: RemoteOverviewResponse,
        hero: OverviewHeroSummary,
        currency: CurrencyMode,
        scale: Double
    ) -> some View {
        let ratioHot = (validWidgetRatio(hero.todayVsSevenDayRatio) ?? 0) >= 1.3

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Text("今日消耗")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                if entry.isOffline {
                    Image(systemName: "wifi.slash")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.orange)
                }
                if let badge = TideIOSStyle.ratioBadgeText(hero.todayVsSevenDayRatio) {
                    Text(badge)
                        .font(.system(size: 9, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(ratioHot ? .orange : TideIOSStyle.tideAccent)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background((ratioHot ? Color.orange : TideIOSStyle.tideAccent).opacity(0.14), in: Capsule())
                        .lineLimit(1)
                }
                Spacer(minLength: 2)
                if hero.todayCacheSavingsUSD >= 0.5 {
                    Text("省 \(TideIOSStyle.currencyText(usd: hero.todayCacheSavingsUSD, currency: currency, fxRateCNY: overview.fxRateCNY))")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.green)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
            }

            Spacer(minLength: 2)

            Text(TideIOSStyle.currencyText(
                usd: hero.todayCostUSD,
                currency: currency,
                fxRateCNY: overview.fxRateCNY
            ))
            .font(.system(size: 27, weight: .bold, design: .rounded))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.65)

            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(QuotaFormatter.compactTokenString(hero.todayTotalTokens))
                    .font(.system(size: 14.5, weight: .bold, design: .rounded))
                    .foregroundStyle(TideIOSStyle.tideAccent)
                    .monospacedDigit()
                Text("tokens")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                if hero.todayCalls > 0 {
                    Text("· \(hero.todayCalls) 次")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.75)

            Spacer(minLength: 2)

            if !overview.dailyLast7Days.isEmpty {
                mediumTrendChart(
                    buckets: overview.dailyLast7Days,
                    avgScaled: hero.sevenDayAvgCostUSD * scale,
                    scale: scale
                )
                .frame(height: 46)
            }
        }
    }

    private func mediumTrendChart(buckets: [TimeBucketUsage], avgScaled: Double, scale: Double) -> some View {
        let safeAvg = avgScaled.isFinite ? max(0, avgScaled) : 0
        return Chart {
            ForEach(Array(buckets.enumerated()), id: \.element.id) { index, bucket in
                let raw = bucket.totals.costUSD * scale
                let safeCost = raw.isFinite ? max(0, raw) : 0
                if index == buckets.count - 1 {
                    BarMark(
                        x: .value("日", bucket.bucketStart, unit: .day),
                        y: .value("费", safeCost)
                    )
                    .foregroundStyle(TideIOSStyle.tideAccent.gradient)
                    .cornerRadius(2.5)
                } else {
                    BarMark(
                        x: .value("日", bucket.bucketStart, unit: .day),
                        y: .value("费", safeCost)
                    )
                    .foregroundStyle(TideIOSStyle.tideAccent.opacity(0.32))
                    .cornerRadius(2.5)
                }
            }
            if safeAvg > 0.01 {
                RuleMark(y: .value("7日均", safeAvg))
                    .lineStyle(StrokeStyle(lineWidth: 0.8, dash: [2.5, 2.5]))
                    .foregroundStyle(Color.secondary.opacity(0.4))
            }
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartLegend(.hidden)
    }

    private func mediumAccountsColumn(
        overview: RemoteOverviewResponse,
        selection: WidgetAccountSelection,
        mode: QuotaDisplayMode,
        currency: CurrencyMode
    ) -> some View {
        let items = selection.items

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 3) {
                Text("额度")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                if selection.extraCount > 0 {
                    Text("+\(selection.extraCount)")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Spacer(minLength: 2)
                Button(intent: RefreshTideWidgetIntent()) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }

            Spacer(minLength: 4)

            switch items.count {
            case 0:
                mediumEmptyAccounts(overview: overview, currency: currency)
            case 1:
                mediumSingleAccount(item: items[0], all: selection.all, mode: mode)
            case 2:
                HStack(alignment: .top, spacing: 8) {
                    ForEach(items) { item in
                        VStack(spacing: 2) {
                            AccountQuotaRingView(
                                snapshot: item.snapshot,
                                tightest: item.tightest,
                                allSnapshots: selection.all,
                                mode: mode,
                                size: 42,
                                lineWidth: 4,
                                percentFontSize: 11,
                                labelFontSize: 8.5
                            )
                            Text(widgetWindowLabel(item.tightest.label))
                                .font(.system(size: 8, weight: .medium))
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            default:
                mediumRingGrid(items: items, all: selection.all, mode: mode)
            }

            Spacer(minLength: 0)
        }
    }

    private func mediumEmptyAccounts(overview: RemoteOverviewResponse, currency: CurrencyMode) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("7日均")
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
            Text(overview.hero.sevenDayAvgCostUSD > 0
                ? TideIOSStyle.currencyText(
                    usd: overview.hero.sevenDayAvgCostUSD,
                    currency: currency,
                    fxRateCNY: overview.fxRateCNY
                )
                : "--")
            .font(.system(size: 13, weight: .bold, design: .rounded))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            Text("暂无订阅快照")
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func mediumSingleAccount(
        item: WidgetAccountItem,
        all: [AccountSnapshot],
        mode: QuotaDisplayMode
    ) -> some View {
        let color = TideIOSStyle.remainingBarColor(remainingPercent: item.tightest.remainingPercent)
        let reset = QuotaFormatter.resetCountdown(from: entry.date, to: item.tightest.resetsAt)

        return VStack(spacing: 3) {
            AccountQuotaRingView(
                snapshot: item.snapshot,
                tightest: item.tightest,
                allSnapshots: all,
                mode: mode,
                size: 50,
                lineWidth: 4.5,
                percentFontSize: 12.5,
                labelFontSize: 10
            )
            HStack(spacing: 4) {
                Text(widgetWindowLabel(item.tightest.label))
                    .font(.system(size: 8.5, weight: .semibold))
                    .padding(.horizontal, 4.5)
                    .padding(.vertical, 1)
                    .background(color.opacity(0.12), in: Capsule())
                    .foregroundStyle(color)
                    .lineLimit(1)
                if let reset {
                    Text(reset)
                        .font(.system(size: 8.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func mediumRingGrid(
        items: [WidgetAccountItem],
        all: [AccountSnapshot],
        mode: QuotaDisplayMode
    ) -> some View {
        let rows: [[WidgetAccountItem]] = stride(from: 0, to: items.count, by: 2).map { start in
            Array(items[start..<min(start + 2, items.count)])
        }

        return VStack(spacing: 6) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(alignment: .top, spacing: 8) {
                    ForEach(row) { item in
                        AccountQuotaRingView(
                            snapshot: item.snapshot,
                            tightest: item.tightest,
                            allSnapshots: all,
                            mode: mode,
                            size: 34,
                            lineWidth: 3.4,
                            percentFontSize: 9.5,
                            labelFontSize: 8.5
                        )
                        .frame(maxWidth: .infinity)
                    }
                    if row.count == 1 {
                        Color.clear
                            .frame(maxWidth: .infinity)
                            .frame(height: 1)
                    }
                }
            }
        }
    }
}

// MARK: - Previews

#if DEBUG
#Preview("Small · 1 账号") {
    TideHomeSummaryWidgetView(entry: .sample(accountCount: 1), familyOverride: .systemSmall)
        .frame(width: 170, height: 170)
        .padding(16)
        .background(Color(.systemBackground))
}

#Preview("Small · 2 账号") {
    TideHomeSummaryWidgetView(entry: .sample(accountCount: 2), familyOverride: .systemSmall)
        .frame(width: 170, height: 170)
        .padding(16)
        .background(Color(.systemBackground))
}

#Preview("Small · 3 账号") {
    TideHomeSummaryWidgetView(entry: .sample(accountCount: 3), familyOverride: .systemSmall)
        .frame(width: 170, height: 170)
        .padding(16)
        .background(Color(.systemBackground))
}

#Preview("Small · 4 账号") {
    TideHomeSummaryWidgetView(entry: .sample(accountCount: 4), familyOverride: .systemSmall)
        .frame(width: 170, height: 170)
        .padding(16)
        .background(Color(.systemBackground))
}

#Preview("Medium · 3 账号") {
    TideHomeSummaryWidgetView(entry: .sample(accountCount: 3), familyOverride: .systemMedium)
        .frame(width: 360, height: 170)
        .padding(16)
        .background(Color(.systemBackground))
}

#Preview("Medium · 4 账号") {
    TideHomeSummaryWidgetView(entry: .sample(accountCount: 4), familyOverride: .systemMedium)
        .frame(width: 360, height: 170)
        .padding(16)
        .background(Color(.systemBackground))
}

#Preview("Lock · Circular") {
    TideLockScreenWidgetView(entry: .sample(accountCount: 3), familyOverride: .accessoryCircular)
        .frame(width: 76, height: 76)
        .padding(16)
}

#Preview("Lock · Rectangular") {
    TideLockScreenWidgetView(entry: .sample(accountCount: 3), familyOverride: .accessoryRectangular)
        .frame(width: 172, height: 76)
        .padding(16)
}
#endif
