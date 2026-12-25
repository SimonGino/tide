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
    var expandedAccountIDs: [UUID] = []
    var focusedAccountID: UUID?
    var onToggleExpandAccount: (UUID) -> Void = { _ in }
    var onToggleQuotaDisplayMode: () -> Void = {}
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
    @State private var showingAllProviders: Set<ProviderID> = []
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
                        ScrollViewReader { proxy in
                            ScrollView(.vertical) {
                                tabSection
                                    .padding(.horizontal, 13)
                                    .padding(.top, 12)
                            }
                            .scrollIndicators(.automatic)
                            .onAppear {
                                if let focusedAccountID { proxy.scrollTo(focusedAccountID, anchor: .center) }
                            }
                            .onChange(of: focusedAccountID) { _, id in
                                if let id {
                                    withAnimation(.easeOut(duration: 0.2)) {
                                        proxy.scrollTo(id, anchor: .center)
                                    }
                                }
                            }
                        }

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
                        expandedAccountIDs: expandedAccountIDs,
                        focusedAccountID: focusedAccountID,
                        showingAll: showingAllProviders.contains(group.provider),
                        onToggleShowAll: {
                            if !showingAllProviders.insert(group.provider).inserted {
                                showingAllProviders.remove(group.provider)
                            }
                        },
                        onToggleExpandAccount: onToggleExpandAccount,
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
                    .lineLimit(1)

                Button(action: onToggleQuotaDisplayMode) {
                    Text(quotaDisplayMode == .remaining ? "剩余" : "已用")
                        .font(.system(size: 10.5, weight: .medium))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(TideTheme.trayBackground(for: colorScheme), in: Capsule())
                }
                .buttonStyle(.plain)
                .fixedSize()
                .help(quotaDisplayMode == .remaining ? "切换为已用额度" : "切换为剩余额度")

                Spacer(minLength: 0)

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
        "\(QuotaFormatter.relativeUpdatedString(from: lastUpdated, now: now)) · \(totalAccounts) 账号"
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

private struct SuspendedBadge: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let tint = TideTheme.fillColor(for: .low, colorScheme: colorScheme)
        Text("已暂停")
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(tint)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(tint.opacity(0.14), in: Capsule())
            .fixedSize()
    }
}

private struct ProviderCardView: View {
    let group: ProviderGroup
    let selectedAccountID: UUID?
    let multiAccountLayout: MultiAccountLayoutStyle
    let quotaDisplayMode: QuotaDisplayMode
    let lowThresholdPercent: Double
    let now: Date
    let expandedAccountIDs: [UUID]
    let focusedAccountID: UUID?
    let showingAll: Bool
    let onToggleShowAll: () -> Void
    let onToggleExpandAccount: (UUID) -> Void
    let onSelectAccount: (UUID) -> Void
    let onRefreshAccount: (UUID) -> Void
    let onOpenSettings: () -> Void

    var body: some View {
        let isMultiAccount = group.accounts.count > 1
        let selected = group.resolvedSelectedAccount(selectedID: selectedAccountID)

        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 6) {
                ProviderIconView(provider: group.provider, size: 15)

                Text(group.provider.displayName)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                    .fixedSize()

                // Stacked and compact layouts label each account in its own tray.
                if !isMultiAccount || multiAccountLayout == .pills, case .accountSuspended = selected?.state {
                    SuspendedBadge()
                } else if isMultiAccount, multiAccountLayout == .pills, let plan = selected?.planBadge {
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
                ForEach(group.accounts) { account in
                    tray(account, showHeader: true)
                }
            } else if let selected {
                tray(selected, showHeader: isMultiAccount && multiAccountLayout == .compact)
                if isMultiAccount && multiAccountLayout == .compact {
                    secondaryAccounts(excluding: selected.accountID)
                }
            }
        }
    }

    @ViewBuilder
    private func secondaryAccounts(excluding primary: UUID) -> some View {
        let secondary = group.accounts.filter { $0.accountID != primary }
        let collapsed = secondary.filter { !expandedAccountIDs.contains($0.accountID) }
        let hidden = secondary.count > 4 ? Set(collapsed.dropFirst(3).map(\.accountID)) : []
        ForEach(secondary) { account in
            if expandedAccountIDs.contains(account.accountID) {
                tray(account, showHeader: true, collapsible: true)
            } else if showingAll || !hidden.contains(account.accountID) {
                CompactAccountBriefRow(
                    snapshot: account, quotaDisplayMode: quotaDisplayMode, lowThresholdPercent: lowThresholdPercent,
                    onExpand: { onToggleExpandAccount(account.accountID) }
                )
            }
        }
        if !hidden.isEmpty {
            Button(showingAll ? "收起其余账号" : "展开其余 \(hidden.count) 个账号", action: onToggleShowAll)
                .font(.system(size: 11, weight: .medium))
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 2)
        }
    }

    private func tray(_ account: AccountSnapshot, showHeader: Bool, collapsible: Bool = false) -> some View {
        let focused = focusedAccountID == account.accountID
        return AccountMetricsTray(
            snapshot: account, showAccountHeader: showHeader, quotaDisplayMode: quotaDisplayMode,
            lowThresholdPercent: lowThresholdPercent, now: now,
            onRefresh: { onRefreshAccount(account.accountID) }, onOpenSettings: onOpenSettings,
            onCollapse: collapsible ? { onToggleExpandAccount(account.accountID) } : nil
        )
        .overlay {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color.accentColor, lineWidth: 1.5)
                .opacity(focused ? 0.65 : 0)
                .animation(.easeOut(duration: 0.3), value: focused)
                .allowsHitTesting(false)
        }
        .id(account.accountID)
    }
}

private struct CompactAccountBriefRow: View {
    let snapshot: AccountSnapshot
    let quotaDisplayMode: QuotaDisplayMode
    let lowThresholdPercent: Double
    let onExpand: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Button(action: onExpand) {
            HStack(spacing: 5) {
                AccountStatusDot(snapshot: snapshot, lowThresholdPercent: lowThresholdPercent)
                Text(snapshot.alias.isEmpty ? "默认" : snapshot.alias)
                    .font(.system(size: 11.5, weight: .medium))
                    .layoutPriority(1)
                if let plan = snapshot.planBadge {
                    Text(plan)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Text(summary)
                    .font(.system(size: 10.5).monospacedDigit())
                    .foregroundStyle(summaryColor)
                    .layoutPriority(2)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(TideTheme.trayBackground(for: colorScheme), in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var summaryColor: Color {
        if case .accountSuspended = snapshot.state {
            return TideTheme.fillColor(for: .low, colorScheme: colorScheme)
        }
        return .secondary
    }

    private var summary: String {
        let windows = MenuBarQuotaResolver.primaryWindows(for: snapshot)
        switch snapshot.state {
        case .accountSuspended: return "已暂停"
        case _ where !windows.isEmpty:
            return windows.map { window in
                let label = window.label.components(separatedBy: " · ").last ?? window.label
                let percent = quotaDisplayMode.displayedPercent(fromRemaining: window.remainingPercent)
                return "\(label) \(QuotaFormatter.percentString(percent))"
            }.joined(separator: " · ")
        case .idle, .loading: return "获取中…"
        case .authExpired: return "需登录"
        case .unconfigured: return "未配置"
        case .rateLimited: return "已限流"
        case .error: return "获取失败"
        case .loaded: return "暂无额度"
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
    @State private var fadingEdges: Edge.Set = [.trailing]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            pills.fixedSize()
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    pills.fixedSize().padding(.vertical, 2)
                }
                .fixedSize(horizontal: false, vertical: true)
                .onScrollGeometryChange(for: Edge.Set.self) { geometry in
                    var edges: Edge.Set = []
                    if geometry.visibleRect.minX > 1 { edges.insert(.leading) }
                    if geometry.visibleRect.maxX < geometry.contentSize.width - 1 { edges.insert(.trailing) }
                    return edges
                } action: { _, edges in
                    fadingEdges = edges
                }
                .mask {
                    HStack(spacing: 0) {
                        if fadingEdges.contains(.leading) {
                            LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                                .frame(width: 12)
                        }
                        Color.black
                        if fadingEdges.contains(.trailing) {
                            LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                                .frame(width: 12)
                        }
                    }
                }
                .onChange(of: selectedID, initial: true) { _, id in
                    if let id { proxy.scrollTo(id.uuidString, anchor: .center) }
                }
            }
        }
    }

    private var pills: some View {
        HStack(spacing: 4) {
            ForEach(accounts) { account in
                let isSelected = account.accountID == selectedID
                Button {
                    onSelect(account.accountID)
                } label: {
                    HStack(spacing: 4) {
                        AccountStatusDot(snapshot: account, lowThresholdPercent: lowThresholdPercent)
                        Text(account.alias.isEmpty ? "默认" : account.alias)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: 90)
                        if case .accountSuspended = account.state {
                            Text("已暂停")
                                .foregroundStyle(TideTheme.fillColor(for: .low, colorScheme: colorScheme))
                                .fixedSize()
                        } else if let percent = account.tightestPercent {
                            Text(QuotaFormatter.percentString(quotaDisplayMode.displayedPercent(fromRemaining: percent)))
                                .monospacedDigit()
                        }
                    }
                    .font(.system(size: 10.5, weight: isSelected ? .semibold : .medium))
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
                .id(account.accountID.uuidString)
            }
        }
    }
}

private struct AccountStatusDot: View {
    let snapshot: AccountSnapshot
    let lowThresholdPercent: Double
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Circle().fill(color).frame(width: 5.5, height: 5.5)
    }

    private var color: Color {
        if case .accountSuspended = snapshot.state {
            return TideTheme.fillColor(for: .low, colorScheme: colorScheme)
        }
        if !snapshot.windows.isEmpty {
            return TideTheme.fillColor(for: snapshot.tightestSeverity(lowThreshold: lowThresholdPercent), colorScheme: colorScheme)
        }
        switch snapshot.state {
        case .authExpired, .rateLimited: return TideTheme.fillColor(for: .warning, colorScheme: colorScheme)
        case .error: return TideTheme.fillColor(for: .low, colorScheme: colorScheme)
        default: return Color.secondary.opacity(0.55)
        }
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
    let onCollapse: (() -> Void)?

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if showAccountHeader {
                HStack(alignment: .center, spacing: 5) {
                    AccountStatusDot(snapshot: snapshot, lowThresholdPercent: lowThresholdPercent)

                    Text(snapshot.alias.isEmpty ? "默认" : snapshot.alias)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    if case .accountSuspended = snapshot.state {
                        SuspendedBadge()
                    } else if let plan = snapshot.planBadge {
                        Text(plan)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    if let onCollapse {
                        Button(action: onCollapse) {
                            Image(systemName: "chevron.up")
                                .font(.system(size: 9, weight: .semibold))
                                .frame(width: 16, height: 16)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .help("收起账号")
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
        case .authExpired(let msg, .some(let payload)), .accountSuspended(let msg, .some(let payload)):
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
        case .accountSuspended(let msg, _), .authExpired(let msg, _):
            let suspended = if case .accountSuspended = snapshot.state { true } else { false }
            HStack(alignment: .center, spacing: 8) {
                Label(msg, systemImage: suspended ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(TideTheme.fillColor(for: suspended ? .low : .warning, colorScheme: colorScheme))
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
