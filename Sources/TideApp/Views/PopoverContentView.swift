import SwiftUI
import TideCore

struct PopoverContentView: View {
    let groups: [ProviderGroup]
    let selectedAccountByProvider: [ProviderID: UUID]
    var multiAccountLayout: MultiAccountLayoutStyle = .stacked
    var quotaDisplayMode: QuotaDisplayMode = .remaining
    let lowThresholdPercent: Double
    let isRefreshing: Bool
    let lastUpdated: Date?
    let now: Date
    var enablesScrollOverflow: Bool = false
    let onSelectAccount: (ProviderID, UUID) -> Void
    let onRefresh: () -> Void
    var onRefreshAccount: ((UUID) -> Void)? = nil
    let onOpenSettings: () -> Void
    let onQuit: () -> Void
    var onNaturalHeightChange: ((CGFloat) -> Void)? = nil
    var popoverTab: MacPopoverTab = .quotas
    var onSelectTab: ((MacPopoverTab) -> Void)? = nil
    var onPollRoutingIncremental: (() async -> Void)? = nil
    var routing: RemoteRoutingResponse? = nil
    var todayOverview: RemoteOverviewResponse? = nil
    var todayTopModels: [BreakdownItem] = []
    var todayMismatchCount: Int = 0
    var todayReroutedCount: Int = 0
    var dailyBudgetUSD: Double = 25.0
    var isDemoMode: Bool = false

    @Environment(\.colorScheme) private var colorScheme
    @State private var expandedRouteID: Int64?
    @State private var measuredCardsHeight: CGFloat = 0
    @State private var measuredFooterHeight: CGFloat = 0

    private var totalAccounts: Int {
        groups.reduce(0) { $0 + $1.accounts.count }
    }

    var body: some View {
        Group {
            if enablesScrollOverflow {
                ViewThatFits(in: .vertical) {
                    staticBody

                    VStack(alignment: .leading, spacing: 11) {
                        ScrollView(.vertical) {
                            tabSection
                                .padding(.horizontal, 13)
                                .padding(.top, 12)
                        }
                        .scrollIndicators(.automatic)

                        footerSection
                            .padding(.horizontal, 13)
                            .padding(.bottom, 12)
                    }
                    .frame(width: TideTheme.popoverWidth)
                }
            } else {
                staticBody
            }
        }
        .onChange(of: routing?.selectedDate) { expandedRouteID = nil }
        .task(id: popoverTab) {
            guard popoverTab == .routing, !isDemoMode, let onPollRoutingIncremental else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                await onPollRoutingIncremental()
            }
        }
    }

    private var staticBody: some View {
        VStack(alignment: .leading, spacing: 11) {
            tabSection
            footerSection
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 12)
        .frame(width: TideTheme.popoverWidth)
        .fixedSize(horizontal: true, vertical: true)
    }

    private var tabSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            tabSwitcher
            tabContent
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.height
        } action: { newHeight in
            measuredCardsHeight = newHeight
            reportNaturalHeight()
        }
    }

    private var tabSwitcher: some View {
        HStack(spacing: 3) {
            ForEach(MacPopoverTab.allCases) { tab in
                let isSelected = popoverTab == tab
                Button {
                    onSelectTab?(tab)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: tab.systemImage)
                            .font(.system(size: 9.5, weight: .semibold))
                        Text(tab.title)
                            .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5)
                    .background(
                        Capsule()
                            .fill(isSelected ? TideTheme.pillBackground(isSelected: true, colorScheme: colorScheme) : Color.clear)
                            .shadow(
                                color: isSelected ? Color.black.opacity(colorScheme == .dark ? 0.28 : 0.08) : .clear,
                                radius: 2,
                                y: 1
                            )
                    )
                    .foregroundStyle(isSelected ? .primary : .secondary)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(
            Capsule()
                .fill(TideTheme.pillBackground(isSelected: false, colorScheme: colorScheme))
        )
    }

    @ViewBuilder
    private var tabContent: some View {
        switch popoverTab {
        case .quotas:
            cardsList
        case .routing:
            PopoverRoutingObservabilityView(routing: routing, isDemoMode: isDemoMode, expandedRouteID: $expandedRouteID)
        case .today:
            PopoverTodayObservabilityView(
                overview: todayOverview,
                topModels: todayTopModels,
                mismatchCount: todayMismatchCount,
                reroutedCount: todayReroutedCount,
                dailyBudgetUSD: dailyBudgetUSD
            )
        }
    }

    private var cardsList: some View {
        VStack(alignment: .leading, spacing: 11) {
            if groups.isEmpty {
                emptyPopoverCard
            } else {
                ForEach(groups) { group in
                    ProviderCardView(
                        group: group,
                        selectedAccountID: selectedAccountByProvider[group.provider],
                        multiAccountLayout: multiAccountLayout,
                        quotaDisplayMode: quotaDisplayMode,
                        lowThresholdPercent: lowThresholdPercent,
                        now: now,
                        onSelectAccount: { id in onSelectAccount(group.provider, id) },
                        onRefreshAccount: { id in
                            if let onRefreshAccount {
                                onRefreshAccount(id)
                            } else {
                                onRefresh()
                            }
                        },
                        onOpenSettings: onOpenSettings
                    )
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var footerSection: some View {
        VStack(alignment: .leading, spacing: 11) {
            Divider()
                .opacity(0.5)
                .padding(.top, 1)

            HStack(spacing: 10) {
                Text(footerSummaryText)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()

                Spacer()

                Button(action: onRefresh) {
                    Group {
                        if isRefreshing {
                            ProgressView()
                                .controlSize(.mini)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 12, weight: .medium))
                        }
                    }
                    .frame(width: 16, height: 16)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .disabled(isRefreshing)
                .help("立即刷新 (⌘R)")

                Button(action: onOpenSettings) {
                    Image(systemName: "gearshape")
                        .font(.system(size: 12, weight: .medium))
                        .frame(width: 16, height: 16)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("账号与设置 (⌘,)")

                Button(action: onQuit) {
                    Image(systemName: "power")
                        .font(.system(size: 11.5, weight: .medium))
                        .frame(width: 16, height: 16)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("退出 Tide (⌘Q)")
            }
        }
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.height
        } action: { newHeight in
            measuredFooterHeight = newHeight
            reportNaturalHeight()
        }
    }

    private func reportNaturalHeight() {
        guard measuredCardsHeight > 0, measuredFooterHeight > 0 else { return }
        // top padding (12) + cards + spacing (11) + footer + bottom padding (12)
        onNaturalHeightChange?(measuredCardsHeight + measuredFooterHeight + 35)
    }

    private var footerSummaryText: String {
        let base = "\(QuotaFormatter.relativeUpdatedString(from: lastUpdated, now: now)) · \(totalAccounts) 账号"
        return quotaDisplayMode == .used ? "\(base) · 已用" : base
    }

    private var emptyPopoverCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            if isRefreshing {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("正在检测本机已登录账号…")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("暂无已配置的模型账号")
                    .font(.system(size: 13, weight: .semibold))
                Text("已自动隐藏未登录的默认厂商。你可以先登录对应 CLI，或在设置中添加独立账号。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("打开设置", action: onOpenSettings)
                    .font(.system(size: 11.5, weight: .medium))
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(TideTheme.trayBackground(for: colorScheme))
        )
    }
}

private struct ProviderCardView: View {
    let group: ProviderGroup
    let selectedAccountID: UUID?
    let multiAccountLayout: MultiAccountLayoutStyle
    let quotaDisplayMode: QuotaDisplayMode
    let lowThresholdPercent: Double
    let now: Date
    let onSelectAccount: (UUID) -> Void
    let onRefreshAccount: (UUID) -> Void
    let onOpenSettings: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let isMultiAccount = group.accounts.count > 1
        let selected = group.resolvedSelectedAccount(selectedID: selectedAccountID)

        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 6) {
                ProviderIconView(provider: group.provider, size: 15)

                Text(group.provider.displayName)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)

                if isMultiAccount, multiAccountLayout == .pills, let plan = selected?.planBadge {
                    Text(plan)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                if isMultiAccount {
                    if multiAccountLayout == .pills {
                        AccountPillSwitcher(
                            accounts: group.accounts,
                            selectedID: selected?.accountID,
                            quotaDisplayMode: quotaDisplayMode,
                            lowThresholdPercent: lowThresholdPercent,
                            onSelect: onSelectAccount
                        )
                    } else {
                        Text("\(group.accounts.count) 账号")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                } else if let plan = selected?.planBadge {
                    Text(plan)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 2)

            if isMultiAccount && multiAccountLayout == .stacked {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(group.accounts) { account in
                        AccountMetricsTray(
                            snapshot: account,
                            showAccountHeader: true,
                            quotaDisplayMode: quotaDisplayMode,
                            lowThresholdPercent: lowThresholdPercent,
                            now: now,
                            onRefresh: { onRefreshAccount(account.accountID) },
                            onOpenSettings: onOpenSettings
                        )
                    }
                }
            } else if let selected {
                AccountMetricsTray(
                    snapshot: selected,
                    showAccountHeader: false,
                    quotaDisplayMode: quotaDisplayMode,
                    lowThresholdPercent: lowThresholdPercent,
                    now: now,
                    onRefresh: { onRefreshAccount(selected.accountID) },
                    onOpenSettings: onOpenSettings
                )
            }
        }
    }
}

private struct AccountPillSwitcher: View {
    let accounts: [AccountSnapshot]
    let selectedID: UUID?
    let quotaDisplayMode: QuotaDisplayMode
    let lowThresholdPercent: Double
    let onSelect: (UUID) -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 4) {
            ForEach(accounts) { account in
                let isSelected = account.accountID == selectedID
                let severity = account.tightestSeverity(lowThreshold: lowThresholdPercent)
                Button {
                    onSelect(account.accountID)
                } label: {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(TideTheme.fillColor(for: severity, colorScheme: colorScheme))
                            .frame(width: 5, height: 5)
                        Text(pillLabel(for: account))
                            .font(.system(size: 10.5, weight: isSelected ? .semibold : .medium))
                            .monospacedDigit()
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(
                        Capsule()
                            .fill(TideTheme.pillBackground(isSelected: isSelected, colorScheme: colorScheme))
                            .shadow(
                                color: isSelected ? Color.black.opacity(colorScheme == .dark ? 0.3 : 0.08) : .clear,
                                radius: 2,
                                y: 1
                            )
                    )
                    .foregroundStyle(isSelected ? .primary : .secondary)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func pillLabel(for account: AccountSnapshot) -> String {
        if let pct = account.tightestPercent {
            let displayed = quotaDisplayMode.displayedPercent(fromRemaining: pct)
            return "\(account.alias) \(QuotaFormatter.percentString(displayed))"
        }
        return account.alias
    }
}

private struct AccountMetricsTray: View {
    let snapshot: AccountSnapshot
    let showAccountHeader: Bool
    let quotaDisplayMode: QuotaDisplayMode
    let lowThresholdPercent: Double
    let now: Date
    let onRefresh: () -> Void
    let onOpenSettings: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if showAccountHeader {
                HStack(alignment: .center, spacing: 5) {
                    Circle()
                        .fill(headerDotColor)
                        .frame(width: 5.5, height: 5.5)

                    Text(snapshot.alias.isEmpty ? "默认" : snapshot.alias)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    if let plan = snapshot.planBadge {
                        Text(plan)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Divider()
                    .opacity(0.35)
            }

            if !snapshot.windows.isEmpty {
                ForEach(snapshot.windows) { window in
                    QuotaRowView(
                        window: window,
                        quotaDisplayMode: quotaDisplayMode,
                        lowThresholdPercent: lowThresholdPercent,
                        now: now
                    )
                }
                if let banner = staleStatusBanner {
                    HStack(alignment: .center, spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 9.5))
                            .foregroundStyle(TideTheme.fillColor(for: .warning, colorScheme: colorScheme))

                        Text(banner.text)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)

                        Spacer(minLength: 4)

                        switch banner.action {
                        case .retry:
                            Button("重试", action: onRefresh)
                                .font(.system(size: 10, weight: .medium))
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                        case .openSettings:
                            Button("去设置", action: onOpenSettings)
                                .font(.system(size: 10, weight: .medium))
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                        }
                    }
                    .padding(.top, 3)
                }
            } else {
                emptyStateRow
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(TideTheme.trayBackground(for: colorScheme))
        )
    }

    private var headerDotColor: Color {
        if !snapshot.windows.isEmpty {
            let severity = snapshot.tightestSeverity(lowThreshold: lowThresholdPercent)
            return TideTheme.fillColor(for: severity, colorScheme: colorScheme)
        }
        switch snapshot.state {
        case .authExpired, .rateLimited:
            return TideTheme.fillColor(for: .warning, colorScheme: colorScheme)
        case .error:
            return TideTheme.fillColor(for: .low, colorScheme: colorScheme)
        default:
            return Color.secondary.opacity(0.55)
        }
    }

    private struct StaleBannerInfo {
        enum Action {
            case retry
            case openSettings
        }
        let text: String
        let action: Action
    }

    private var staleStatusBanner: StaleBannerInfo? {
        switch snapshot.state {
        case .rateLimited(let retryAt, .some(let payload)):
            let wait = QuotaFormatter.resetCountdown(from: now, to: retryAt) ?? "稍后"
            let age = QuotaFormatter.cacheAgeString(from: payload.fetchedAt, now: now)
            return StaleBannerInfo(text: "接口限流中（\(age)，\(wait)后重试）", action: .retry)
        case .authExpired(let msg, .some(let payload)):
            let age = QuotaFormatter.cacheAgeString(from: payload.fetchedAt, now: now)
            return StaleBannerInfo(text: "\(msg)（\(age)）", action: .openSettings)
        case .error(let msg, .some(let payload)):
            let age = QuotaFormatter.cacheAgeString(from: payload.fetchedAt, now: now)
            let compact = compactRetryMessage(msg)
            return StaleBannerInfo(text: "\(compact)（\(age)）", action: .retry)
        default:
            return nil
        }
    }

    private func compactRetryMessage(_ message: String) -> String {
        var result = message
        for suffix in ["，请稍后重试", "，请重试", ", 请重试", "，请检查网络或代理"] {
            if result.hasSuffix(suffix) {
                result = String(result.dropLast(suffix.count))
                break
            }
        }
        return result
    }

    @ViewBuilder
    private var emptyStateRow: some View {
        switch snapshot.state {
        case .idle, .loading:
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.small)
                Text("正在获取额度…")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
        case .unconfigured(let hint):
            HStack(alignment: .center, spacing: 8) {
                Text(hint)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Button("去设置", action: onOpenSettings)
                    .font(.system(size: 10.5, weight: .medium))
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
            }
        case .authExpired(let msg, _):
            HStack(alignment: .center, spacing: 8) {
                Label(msg, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(TideTheme.fillColor(for: .warning, colorScheme: colorScheme))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Button("去设置", action: onOpenSettings)
                    .font(.system(size: 10.5, weight: .medium))
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
            }
        case .rateLimited(let retryAt, _):
            let wait = QuotaFormatter.resetCountdown(from: now, to: retryAt) ?? "稍后"
            Text("触发频率限制，请于 \(wait) 后重试")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
        case .error(let msg, _):
            HStack(alignment: .center, spacing: 8) {
                Text(msg)
                    .font(.system(size: 11))
                    .foregroundStyle(TideTheme.fillColor(for: .low, colorScheme: colorScheme))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Button("重试", action: onRefresh)
                    .font(.system(size: 10.5, weight: .medium))
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
            }
        case .loaded:
            Text("暂无额度窗口数据")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
        }
    }
}

private struct QuotaRowView: View {
    let window: QuotaWindow
    let quotaDisplayMode: QuotaDisplayMode
    let lowThresholdPercent: Double
    let now: Date

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let severity = window.severity(lowThreshold: lowThresholdPercent)
        let fillColor = TideTheme.fillColor(for: severity, colorScheme: colorScheme)
        let resetText = QuotaFormatter.resetCountdown(from: now, to: window.resetsAt) ?? ""
        let displayedPercent = quotaDisplayMode.displayedPercent(fromRemaining: window.remainingPercent)

        HStack(spacing: 7) {
            Text(window.label)
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(.primary)
                .lineLimit(1)

            Spacer(minLength: 4)

            if !resetText.isEmpty {
                Text(resetText)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(TideTheme.trackBackground(for: colorScheme))
                    .frame(width: TideTheme.barWidth, height: TideTheme.barHeight)

                Capsule()
                    .fill(fillColor)
                    .frame(
                        width: barFillWidth(severity: severity),
                        height: TideTheme.barHeight
                    )
            }

            Text(QuotaFormatter.percentString(displayedPercent))
                .font(.system(size: 11.5, weight: severity == .low ? .semibold : .medium))
                .foregroundStyle(severity == .low ? fillColor : .primary)
                .monospacedDigit()
                .frame(width: 34, alignment: .trailing)
        }
    }

    private func barFillWidth(severity: QuotaSeverity) -> CGFloat {
        let raw = CGFloat(quotaDisplayMode.barFraction(fromRemaining: window.remainingPercent)) * TideTheme.barWidth
        if severity == .low {
            return max(raw, TideTheme.barHeight)
        }
        return raw
    }
}
