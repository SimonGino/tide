import Charts
import Foundation
import SwiftUI
import TideModels
import WidgetKit

struct TideQuotaEntry: TimelineEntry {
    let date: Date
    let configuration: TideWidgetConfigIntent
    let overview: RemoteOverviewResponse?
    let isOffline: Bool
    let isPlaceholder: Bool

    static func sample(configuration: TideWidgetConfigIntent = TideWidgetConfigIntent()) -> TideQuotaEntry {
        let now = Date()
        let snapshots: [AccountSnapshot] = [
            AccountSnapshot(
                accountID: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
                provider: .claude,
                alias: "主力",
                source: .systemDefault,
                isActive: true,
                state: .loaded(QuotaPayload(
                    planBadge: "Pro",
                    windows: [QuotaWindow(id: "5h", label: "5h", remainingPercent: 46, resetsAt: now.addingTimeInterval(4900))],
                    fetchedAt: now
                ))
            ),
            AccountSnapshot(
                accountID: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!,
                provider: .antigravity,
                alias: "默认",
                source: .systemDefault,
                isActive: true,
                state: .loaded(QuotaPayload(
                    planBadge: "Pro",
                    windows: [QuotaWindow(id: "g-5h", label: "5h", remainingPercent: 72, resetsAt: now.addingTimeInterval(7200))],
                    fetchedAt: now
                ))
            ),
            AccountSnapshot(
                accountID: UUID(uuidString: "00000000-0000-0000-0000-000000000003")!,
                provider: .codex,
                alias: "主力",
                source: .systemDefault,
                isActive: true,
                state: .loaded(QuotaPayload(
                    planBadge: "Plus",
                    windows: [QuotaWindow(id: "5h", label: "5h", remainingPercent: 84, resetsAt: now.addingTimeInterval(10800))],
                    fetchedAt: now
                ))
            )
        ]

        let daily: [TimeBucketUsage] = [18, 26, 42, 31, 55, 29, 38].enumerated().map { idx, cost in
            let day = now.addingTimeInterval(Double(idx - 6) * 86_400)
            return TimeBucketUsage(
                id: "d\(idx)",
                bucketStart: day,
                label: "D\(idx + 1)",
                totals: UsageTotals(calls: Int(cost * 15), costUSD: Double(cost), pricedCalls: Int(cost * 15))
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
        .configurationDisplayName("Tide 最紧余量")
        .description("锁屏一瞥最紧订阅额度与重置倒计时。")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular])
    }
}

struct TideLockScreenWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: TideQuotaEntry

    var body: some View {
        switch family {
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
        let remaining = entry.overview?.hero.tightestRemainingPercent
        let displayed = remaining.map { mode.displayedPercent(fromRemaining: $0) }
        let fraction = remaining.map { mode.barFraction(fromRemaining: $0) } ?? 0

        return Gauge(value: fraction) {
            Text(entry.overview?.hero.tightestProvider?.displayName.prefix(3) ?? "Tide")
                .font(.system(size: 8, weight: .semibold))
        } currentValueLabel: {
            Text(displayed.map(QuotaFormatter.percentString) ?? "--")
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .monospacedDigit()
        }
        .gaugeStyle(.accessoryCircular)
    }

    private var rectangularView: some View {
        let mode = entry.configuration.displayMode.mode
        let currency = entry.configuration.currency.mode
        let hero = entry.overview?.hero

        return VStack(alignment: .leading, spacing: 2) {
            if let hero {
                HStack(spacing: 4) {
                    Text(hero.tightestProvider?.displayName ?? "Tide")
                        .font(.caption.weight(.bold))
                    if let label = hero.tightestWindowLabel {
                        Text(label)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let pct = hero.tightestRemainingPercent {
                        Text(QuotaFormatter.percentString(mode.displayedPercent(fromRemaining: pct)))
                            .font(.caption.weight(.bold))
                            .monospacedDigit()
                    }
                }

                if let reset = QuotaFormatter.resetCountdown(from: entry.date, to: hero.tightestResetsAt) {
                    Text("\(reset) 重置\(entry.isOffline ? " · 离线" : "")")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Text("今日 \(TideIOSStyle.currencyText(usd: hero.todayCostUSD, currency: currency, fxRateCNY: hero.fxRateCNY))")
                    .font(.caption2.weight(.medium))
                    .monospacedDigit()
            } else {
                Text("Tide 未配对")
                    .font(.caption.weight(.semibold))
                Text("请先在 Tide App 扫码配对")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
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
        .configurationDisplayName("Tide 额度与日耗")
        .description("展示多账号订阅进度条、今日等价燃烧与近 7 天趋势。")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct TideHomeSummaryWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: TideQuotaEntry

    var body: some View {
        if let overview = entry.overview {
            switch family {
            case .systemSmall:
                smallView(overview)
            default:
                mediumView(overview)
            }
        } else {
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
    }

    private func compactAccountTitle(for snapshot: AccountSnapshot, among all: [AccountSnapshot]) -> String {
        let sameProviderCount = all.filter { $0.provider == snapshot.provider }.count
        guard sameProviderCount > 1, !snapshot.alias.isEmpty else {
            return snapshot.provider.displayName
        }
        let prefix: String = switch snapshot.provider {
        case .antigravity: "Agy"
        case .claude: "Claude"
        case .codex: "Codex"
        }
        return "\(prefix)·\(snapshot.alias)"
    }

    private func compactWindowLabel(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.contains("·") else { return trimmed }
        let parts = trimmed.split(separator: "·").map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 2, let firstChar = parts[0].first else { return trimmed }
        return "\(firstChar)·\(parts[1])"
    }

    @ViewBuilder
    private func smallView(_ overview: RemoteOverviewResponse) -> some View {
        let mode = entry.configuration.displayMode.mode
        let currency = entry.configuration.currency.mode
        let allVisible = overview.snapshots.filter { !$0.windows.isEmpty }

        switch allVisible.count {
        case 0, 1:
            smallSingleAccountView(overview, snapshot: allVisible.first, mode: mode, currency: currency)
        case 2:
            smallTwoAccountView(overview, accounts: allVisible, mode: mode, currency: currency)
        default:
            smallMultiAccountView(overview, allVisible: allVisible, mode: mode, currency: currency)
        }
    }

    private func smallHeader(title: String, dotColor: Color? = nil) -> some View {
        HStack(spacing: 4) {
            if let dotColor {
                Circle()
                    .fill(dotColor)
                    .frame(width: 6, height: 6)
            }
            Text(title)
                .font(.caption.weight(.bold))
                .lineLimit(1)
            if entry.isOffline {
                Image(systemName: "wifi.slash")
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }
            Spacer(minLength: 4)
            Button(intent: RefreshTideWidgetIntent()) {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
    }

    private func smallSingleAccountView(
        _ overview: RemoteOverviewResponse,
        snapshot: AccountSnapshot?,
        mode: QuotaDisplayMode,
        currency: CurrencyMode
    ) -> some View {
        let tightest = snapshot?.windows.min(by: { $0.remainingPercent < $1.remainingPercent })
        let remaining = tightest?.remainingPercent ?? overview.hero.tightestRemainingPercent
        let color = TideIOSStyle.remainingBarColor(remainingPercent: remaining ?? 100)
        let displayed = remaining.map { mode.displayedPercent(fromRemaining: $0) }
        let fraction = remaining.map { mode.barFraction(fromRemaining: $0) } ?? 0
        let windowText = (tightest?.label ?? overview.hero.tightestWindowLabel).map(compactWindowLabel)
        let resetDate = tightest?.resetsAt ?? overview.hero.tightestResetsAt
        let provider = snapshot?.provider ?? overview.hero.tightestProvider
        let title = provider?.displayName ?? "Tide"

        return VStack(alignment: .leading, spacing: 0) {
            smallHeader(title: title, dotColor: provider.map(TideIOSStyle.providerColor))

            Spacer(minLength: 6)

            HStack(alignment: .center, spacing: 10) {
                ZStack {
                    Circle()
                        .stroke(color.opacity(0.16), lineWidth: 6)
                    if fraction > 0 {
                        Circle()
                            .trim(from: 0, to: max(0.03, fraction))
                            .stroke(color, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                    }
                    Text(displayed.map(QuotaFormatter.percentString) ?? "--")
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .foregroundStyle(remaining == nil ? .secondary : color)
                        .monospacedDigit()
                }
                .frame(width: 54, height: 54)

                VStack(alignment: .leading, spacing: 4) {
                    if let windowText {
                        Text(windowText)
                            .font(.system(size: 10.5, weight: .semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(color.opacity(0.12), in: Capsule())
                            .foregroundStyle(color)
                            .lineLimit(1)
                    }
                    if let reset = QuotaFormatter.resetCountdown(from: entry.date, to: resetDate) {
                        Text("\(reset) 重置")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .monospacedDigit()
                    }
                }
            }

            Spacer(minLength: 4)
            Divider()
            Spacer(minLength: 4)

            smallTodayFooter(overview: overview, currency: currency, compact: false, extraCount: 0)
        }
        .padding(2)
    }

    private func smallTodayFooter(
        overview: RemoteOverviewResponse,
        currency: CurrencyMode,
        compact: Bool,
        extraCount: Int
    ) -> some View {
        let costText = TideIOSStyle.currencyText(
            usd: overview.hero.todayCostUSD,
            currency: currency,
            fxRateCNY: overview.fxRateCNY
        )
        let tokenText = QuotaFormatter.compactTokenString(overview.hero.todayTotalTokens)

        return Group {
            if compact {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(costText)
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text("·")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.tertiary)
                    Text(tokenText)
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Spacer(minLength: 2)
                    if extraCount > 0 {
                        Text("+\(extraCount)")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                }
            } else {
                HStack(alignment: .bottom, spacing: 6) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("今日消耗")
                            .font(.system(size: 9))
                            .foregroundStyle(.secondary)
                        Text(costText)
                            .font(.system(size: 13, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    Spacer(minLength: 4)
                    VStack(alignment: .trailing, spacing: 1) {
                        Text("Token")
                            .font(.system(size: 9))
                            .foregroundStyle(.secondary)
                        Text(tokenText)
                            .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                }
            }
        }
    }

    private func smallTwoAccountView(
        _ overview: RemoteOverviewResponse,
        accounts: [AccountSnapshot],
        mode: QuotaDisplayMode,
        currency: CurrencyMode
    ) -> some View {
        return VStack(alignment: .leading, spacing: 0) {
            smallHeader(title: "Tide")

            Spacer(minLength: 6)

            HStack(spacing: 8) {
                ForEach(accounts) { snap in
                    if let tightest = snap.windows.min(by: { $0.remainingPercent < $1.remainingPercent }) {
                        let color = TideIOSStyle.remainingBarColor(remainingPercent: tightest.remainingPercent)
                        let shownPct = mode.displayedPercent(fromRemaining: tightest.remainingPercent)
                        let fraction = mode.barFraction(fromRemaining: tightest.remainingPercent)

                        VStack(spacing: 4) {
                            ZStack {
                                Circle()
                                    .stroke(color.opacity(0.16), lineWidth: 5.5)
                                if fraction > 0 {
                                    Circle()
                                        .trim(from: 0, to: max(0.03, fraction))
                                        .stroke(color, style: StrokeStyle(lineWidth: 5.5, lineCap: .round))
                                        .rotationEffect(.degrees(-90))
                                }
                                VStack(spacing: 0) {
                                    Text(QuotaFormatter.percentString(shownPct))
                                        .font(.system(size: 13, weight: .bold, design: .rounded))
                                        .foregroundStyle(color)
                                        .monospacedDigit()
                                    Text(compactWindowLabel(tightest.label))
                                        .font(.system(size: 8))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            .frame(width: 50, height: 50)

                            HStack(spacing: 3) {
                                Circle()
                                    .fill(TideIOSStyle.providerColor(snap.provider))
                                    .frame(width: 4.5, height: 4.5)
                                Text(compactAccountTitle(for: snap, among: accounts))
                                    .font(.system(size: 10, weight: .semibold))
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }

            Spacer(minLength: 4)
            Divider()
            Spacer(minLength: 4)

            smallTodayFooter(overview: overview, currency: currency, compact: false, extraCount: 0)
        }
        .padding(2)
    }

    private func smallMultiAccountView(
        _ overview: RemoteOverviewResponse,
        allVisible: [AccountSnapshot],
        mode: QuotaDisplayMode,
        currency: CurrencyMode
    ) -> some View {
        let shown = Array(allVisible.prefix(4))
        let extraCount = max(0, allVisible.count - shown.count)
        let compact = shown.count >= 4

        return VStack(alignment: .leading, spacing: compact ? 4.5 : 5.5) {
            smallHeader(title: "Tide")

            VStack(spacing: compact ? 4.5 : 6) {
                ForEach(shown) { snap in
                    if let tightest = snap.windows.min(by: { $0.remainingPercent < $1.remainingPercent }) {
                        let barColor = TideIOSStyle.remainingBarColor(remainingPercent: tightest.remainingPercent)
                        let shownPct = mode.displayedPercent(fromRemaining: tightest.remainingPercent)
                        let fraction = mode.barFraction(fromRemaining: tightest.remainingPercent)

                        VStack(alignment: .leading, spacing: compact ? 2 : 2.5) {
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(TideIOSStyle.providerColor(snap.provider))
                                    .frame(width: 5, height: 5)
                                Text(compactAccountTitle(for: snap, among: allVisible))
                                    .font(.system(size: compact ? 10.5 : 11, weight: .semibold))
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                    .layoutPriority(1)
                                Text(compactWindowLabel(tightest.label))
                                    .font(.system(size: 9))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .layoutPriority(-1)
                                Spacer(minLength: 2)
                                Text(QuotaFormatter.percentString(shownPct))
                                    .font(.system(size: compact ? 10.5 : 11.5, weight: .bold, design: .rounded))
                                    .foregroundStyle(barColor)
                                    .monospacedDigit()
                            }
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Color(.systemGray5))
                                    Capsule()
                                        .fill(barColor)
                                        .frame(width: max(3, geo.size.width * fraction))
                                }
                            }
                            .frame(height: compact ? 3.5 : 4)
                        }
                    }
                }
            }

            Spacer(minLength: 0)

            if !compact {
                Divider()
            }

            smallTodayFooter(overview: overview, currency: currency, compact: compact, extraCount: extraCount)
        }
        .padding(2)
    }

    private func mediumView(_ overview: RemoteOverviewResponse) -> some View {
        let mode = entry.configuration.displayMode.mode
        let currency = entry.configuration.currency.mode
        let allVisible = overview.snapshots.filter { !$0.windows.isEmpty }
        let visible = Array(allVisible.prefix(4))
        let extraCount = max(0, allVisible.count - visible.count)
        let compact = visible.count >= 4
        let scale = (currency == .cny) ? (overview.fxRateCNY ?? 1.0) : 1.0

        return HStack(spacing: 14) {
            // Left: Up to 4 subscription compact bars
            VStack(alignment: .leading, spacing: compact ? 5 : 8) {
                HStack(spacing: 4) {
                    Text("Tide 额度")
                        .font(.caption.weight(.bold))
                    if entry.isOffline {
                        Image(systemName: "wifi.slash")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }
                    Spacer()
                    if extraCount > 0 {
                        Text("+\(extraCount)")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                }

                if visible.isEmpty {
                    Text("暂无订阅快照")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                } else {
                    ForEach(visible) { snap in
                        if let tightest = snap.windows.min(by: { $0.remainingPercent < $1.remainingPercent }) {
                            let barColor = TideIOSStyle.remainingBarColor(remainingPercent: tightest.remainingPercent)
                            let shown = mode.displayedPercent(fromRemaining: tightest.remainingPercent)
                            let fraction = mode.barFraction(fromRemaining: tightest.remainingPercent)

                            VStack(alignment: .leading, spacing: compact ? 2 : 3) {
                                HStack(spacing: 4) {
                                    Circle()
                                        .fill(TideIOSStyle.providerColor(snap.provider))
                                        .frame(width: 5, height: 5)
                                    Text(compactAccountTitle(for: snap, among: allVisible))
                                        .font(.caption2.weight(.semibold))
                                        .lineLimit(1)
                                        .layoutPriority(1)
                                    Text(compactWindowLabel(tightest.label))
                                        .font(.system(size: 9))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .layoutPriority(-1)
                                    Spacer(minLength: 2)
                                    Text(QuotaFormatter.percentString(shown))
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(barColor)
                                        .monospacedDigit()
                                }
                                GeometryReader { geo in
                                    ZStack(alignment: .leading) {
                                        Capsule().fill(Color(.systemGray5))
                                        Capsule()
                                            .fill(barColor)
                                            .frame(width: max(3, geo.size.width * fraction))
                                    }
                                }
                                .frame(height: compact ? 4 : 5)
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
            .frame(maxWidth: .infinity)

            Divider()

            // Right: Today equivalent burn + 7-day mini bar chart
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("今日燃烧")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(intent: RefreshTideWidgetIntent()) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }

                Text(TideIOSStyle.currencyText(
                    usd: overview.hero.todayCostUSD,
                    currency: currency,
                    fxRateCNY: overview.fxRateCNY
                ))
                .font(.title3.weight(.bold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)

                HStack(spacing: 4) {
                    Text("\(QuotaFormatter.compactTokenString(overview.hero.todayTotalTokens)) tok")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                    if let ratio = TideIOSStyle.ratioBadgeText(overview.hero.todayVsSevenDayRatio) {
                        Text("·")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.tertiary)
                        Text(ratio)
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle((overview.hero.todayVsSevenDayRatio ?? 0) >= 1.3 ? .orange : .secondary)
                            .lineLimit(1)
                    }
                }
                .minimumScaleFactor(0.8)

                Spacer(minLength: 2)

                if !overview.dailyLast7Days.isEmpty {
                    Chart(overview.dailyLast7Days) { bucket in
                        BarMark(
                            x: .value("日", bucket.label),
                            y: .value("费", bucket.totals.costUSD * scale)
                        )
                        .foregroundStyle(Color.accentColor.gradient)
                        .cornerRadius(2)
                    }
                    .chartXAxis(.hidden)
                    .chartYAxis(.hidden)
                    .frame(height: 44)
                }
            }
            .frame(width: 118)
        }
        .padding(2)
    }
}
