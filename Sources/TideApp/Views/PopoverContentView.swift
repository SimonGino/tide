import SwiftUI
import TideCore

struct PopoverContentView: View {
    let groups: [ProviderGroup]
    let selectedAccountByProvider: [ProviderID: UUID]
    let lowThresholdPercent: Double
    let isRefreshing: Bool
    let lastUpdated: Date?
    let now: Date
    let onSelectAccount: (ProviderID, UUID) -> Void
    let onRefresh: () -> Void
    let onOpenSettings: () -> Void
    let onQuit: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    private var totalAccounts: Int {
        groups.reduce(0) { $0 + $1.accounts.count }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            if groups.isEmpty {
                emptyPopoverCard
            } else {
                ForEach(groups) { group in
                    ProviderCardView(
                        group: group,
                        selectedAccountID: selectedAccountByProvider[group.provider],
                        lowThresholdPercent: lowThresholdPercent,
                        now: now,
                        onSelectAccount: { id in onSelectAccount(group.provider, id) },
                        onRefresh: onRefresh,
                        onOpenSettings: onOpenSettings
                    )
                }
            }

            Divider()
                .opacity(0.5)
                .padding(.top, 1)

            HStack(spacing: 10) {
                Text("\(QuotaFormatter.relativeUpdatedString(from: lastUpdated, now: now)) · \(totalAccounts) 账号")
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
        .padding(.horizontal, 13)
        .padding(.vertical, 12)
        .frame(width: TideTheme.popoverWidth)
        .fixedSize(horizontal: true, vertical: true)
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
    let lowThresholdPercent: Double
    let now: Date
    let onSelectAccount: (UUID) -> Void
    let onRefresh: () -> Void
    let onOpenSettings: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let selected = group.resolvedSelectedAccount(selectedID: selectedAccountID)
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 6) {
                ProviderIconView(provider: group.provider, size: 15)

                Text(group.provider.displayName)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)

                if let plan = selected?.planBadge, group.accounts.count > 1 {
                    Text(plan)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                if group.accounts.count > 1 {
                    AccountPillSwitcher(
                        accounts: group.accounts,
                        selectedID: selected?.accountID,
                        lowThresholdPercent: lowThresholdPercent,
                        onSelect: onSelectAccount
                    )
                } else if let plan = selected?.planBadge {
                    Text(plan)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 2)

            if let selected {
                AccountMetricsTray(
                    snapshot: selected,
                    lowThresholdPercent: lowThresholdPercent,
                    now: now,
                    onRefresh: onRefresh,
                    onOpenSettings: onOpenSettings
                )
            }
        }
    }
}

private struct AccountPillSwitcher: View {
    let accounts: [AccountSnapshot]
    let selectedID: UUID?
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
            return "\(account.alias) \(QuotaFormatter.percentString(pct))"
        }
        return account.alias
    }
}

private struct AccountMetricsTray: View {
    let snapshot: AccountSnapshot
    let lowThresholdPercent: Double
    let now: Date
    let onRefresh: () -> Void
    let onOpenSettings: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !snapshot.windows.isEmpty {
                ForEach(snapshot.windows) { window in
                    QuotaRowView(
                        window: window,
                        lowThresholdPercent: lowThresholdPercent,
                        now: now
                    )
                }
                if let banner = staleStatusBanner {
                    Text(banner)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .padding(.top, 2)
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

    private var staleStatusBanner: String? {
        switch snapshot.state {
        case .rateLimited(let retryAt, .some):
            let wait = QuotaFormatter.resetCountdown(from: now, to: retryAt) ?? "稍后"
            return "接口限流中（显示缓存，\(wait)后重试）"
        case .authExpired(let msg, .some):
            return "\(msg)（显示上次缓存）"
        case .error(let msg, .some):
            return "\(msg)（显示上次缓存）"
        default:
            return nil
        }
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
    let lowThresholdPercent: Double
    let now: Date

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let severity = window.severity(lowThreshold: lowThresholdPercent)
        let fillColor = TideTheme.fillColor(for: severity, colorScheme: colorScheme)
        let resetText = QuotaFormatter.resetCountdown(from: now, to: window.resetsAt) ?? ""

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

            Text(QuotaFormatter.percentString(window.remainingPercent))
                .font(.system(size: 11.5, weight: severity == .low ? .semibold : .medium))
                .foregroundStyle(severity == .low ? fillColor : .primary)
                .monospacedDigit()
                .frame(width: 34, alignment: .trailing)
        }
    }

    private func barFillWidth(severity: QuotaSeverity) -> CGFloat {
        let raw = CGFloat(window.clampedBarFraction) * TideTheme.barWidth
        if severity == .low {
            return max(raw, TideTheme.barHeight)
        }
        return raw
    }
}
