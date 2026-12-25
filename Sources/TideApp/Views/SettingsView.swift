import AppKit
import SwiftUI
import TideCore

enum SettingsTab: String, CaseIterable, Identifiable {
    case accounts = "账号"
    case quota = "额度"
    case networkAndPrivacy = "网络与隐私"
    case about = "关于"
    var id: Self { self }
}

struct SettingsView: View {
    @Bindable var appState: TideAppState
    @State var selectedTab: SettingsTab = .quota
    @State private var showAdvancedQuota = false
    @State private var addAccountProvider: ProviderID?
    @State private var copiedAccountID: UUID?
    @State private var copiedLoginURL = false
    @State private var verificationCode: String = ""
    @State private var proxyDraft: String = ""
    @State private var proxySavedFeedback = false
    @State private var portDraft: String = "18421"
    @State private var copiedRemoteToken = false
    @State private var copiedPairingCode = false
    @State private var copiedTailscaleCmd = false
    @State private var copiedEndpointURL: String?
    @State private var showPairingQR = true
    @State private var customRemoteURLDraft: String = ""
    @State private var webhookURLDraft: String = ""
    @State private var webhookBudgetDraft: String = ""
    @FocusState private var isVerificationCodeFocused: Bool

    @Environment(\.colorScheme) private var colorScheme

    private static let refreshIntervalOptions: [(label: String, seconds: Int)] = [
        ("3分", 180),
        ("5分", 300),
        ("10分", 600),
        ("15分", 900)
    ]

    private static let lowThresholdOptions: [Double] = [5, 10, 15, 20, 25, 30]

    var body: some View {
        VStack(spacing: 0) {
            topTabBar

            Divider()
                .opacity(colorScheme == .dark ? 0.65 : 0.45)

            Group {
                switch selectedTab {
                case .accounts:
                    accountsTab
                case .quota:
                    quotaTab
                case .networkAndPrivacy:
                    networkAndPrivacyTab
                case .about:
                    aboutTab
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 620, height: 540)
        .background(pageBackgroundColor)
        .onAppear {
            proxyDraft = appState.preferences.proxyURL
            portDraft = "\(appState.preferences.remoteServerPort)"
            webhookURLDraft = appState.preferences.webhookAlert.endpointURL
            if let budget = appState.preferences.webhookAlert.dailyBudgetUSD, budget > 0 {
                webhookBudgetDraft = String(format: "%.0f", budget)
            } else {
                webhookBudgetDraft = ""
            }
            appState.refreshDetectedLocalProxy()
            appState.refreshReachableAddresses()
        }
        .onChange(of: appState.preferences.proxyURL) { _, newValue in
            if proxyDraft != newValue {
                proxyDraft = newValue
            }
        }
        .onChange(of: appState.preferences.remoteServerPort) { _, newValue in
            let text = "\(newValue)"
            if portDraft != text {
                portDraft = text
            }
        }
        .onChange(of: appState.settingsPresentationRequest, initial: true) { _, request in
            guard let request else { return }
            selectedTab = request.tab
            if request.focusVerificationCode {
                focusVerificationCodeFieldIfNeeded()
            }
        }
        .onChange(of: appState.activeBrowserLogin?.phase) { _, phase in
            if case .awaitingBrowser(_, let acceptsCode, _) = phase, acceptsCode, NSApp.isActive {
                focusVerificationCodeFieldIfNeeded()
            }
        }
        .sheet(item: $addAccountProvider) { initialProvider in
            AddAccountSheet(initialProvider: initialProvider) { newAccount, secretToken, startLogin in
                appState.addAccount(
                    newAccount,
                    secretToken: secretToken,
                    startBrowserLoginAfterAdd: startLogin
                )
            }
        }
    }

    // MARK: - Top Navigation Bar

    private var topTabBar: some View {
        HStack(spacing: 20) {
            ForEach(SettingsTab.allCases) { tab in
                let isSelected = selectedTab == tab
                Button {
                    withAnimation(.easeInOut(duration: 0.14)) {
                        selectedTab = tab
                    }
                } label: {
                    Text(tab.rawValue)
                        .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                        .foregroundStyle(isSelected ? .primary : .secondary)
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 10)
        .background(headerBackgroundColor)
    }

    // MARK: - Quota Tab

    private var quotaTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                settingsCard {
                    settingsRow(title: "菜单栏显示额度") {
                        menuBarQuotaPicker
                    }

                    rowDivider

                    if !appState.preferences.menuBarQuotaSlots.isEmpty {
                        settingsRow(title: "菜单栏厂商图标") {
                            SettingsSegmentedPill(
                                selection: Binding(
                                    get: { appState.preferences.menuBarShowLogos },
                                    set: appState.updateMenuBarShowLogos
                                ),
                                options: [(true, "显示"), (false, "仅数字")]
                            )
                        }
                        rowDivider
                        settingsRow(title: "菜单栏应用图标") {
                            SettingsSegmentedPill(
                                selection: Binding(
                                    get: { appState.preferences.menuBarShowAppIcon },
                                    set: appState.updateMenuBarShowAppIcon
                                ),
                                options: [(true, "显示"), (false, "隐藏")]
                            )
                        }
                        rowDivider
                    }

                    settingsRow(title: "额度显示") {
                        SettingsSegmentedPill(
                            selection: Binding(
                                get: { appState.preferences.quotaDisplayMode },
                                set: { appState.updateQuotaDisplayMode($0) }
                            ),
                            options: [
                                (.used, "已用"),
                                (.remaining, "剩余")
                            ]
                        )
                    }

                    rowDivider

                    settingsRow(title: "多账号排布") {
                        SettingsSegmentedPill(
                            selection: Binding(
                                get: { appState.preferences.multiAccountLayout },
                                set: { appState.updateMultiAccountLayout($0) }
                            ),
                            options: [
                                (.stacked, "全部展开"),
                                (.compact, "智能折叠"),
                                (.pills, "胶囊切换")
                            ]
                        )
                    }

                    rowDivider

                    settingsRow(title: "额度刷新") {
                        SettingsSegmentedPill(
                            selection: Binding(
                                get: { appState.preferences.autoRefreshEnabled },
                                set: { appState.updateAutoRefreshEnabled($0) }
                            ),
                            options: [
                                (true, "自动"),
                                (false, "仅手动")
                            ]
                        )
                    }

                    if appState.preferences.autoRefreshEnabled {
                        rowDivider

                        settingsRow(title: "刷新间隔") {
                            SettingsSegmentedPill(
                                selection: Binding(
                                    get: { appState.preferences.refreshIntervalSeconds },
                                    set: { appState.updateRefreshInterval($0) }
                                ),
                                options: Self.refreshIntervalOptions.map { ($0.seconds, $0.label) }
                            )
                        }
                    }

                    rowDivider

                    settingsRow(title: "低额度标红阈值") {
                        SettingsSegmentedPill(
                            selection: Binding(
                                get: { snappedLowThreshold(appState.preferences.lowThresholdPercent) },
                                set: { appState.updateLowThreshold($0) }
                            ),
                            options: Self.lowThresholdOptions.map { ($0, "\(Int($0))%") }
                        )
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            showAdvancedQuota.toggle()
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Text("高级")
                                .font(.system(size: 12.5, weight: .medium))
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .semibold))
                                .rotationEffect(.degrees(showAdvancedQuota ? 90 : 0))
                        }
                        .foregroundStyle(.primary.opacity(0.82))
                        .padding(.leading, 4)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if showAdvancedQuota {
                        settingsCard {
                            settingsRow(
                                title: "隐藏未登录默认厂商",
                                subtitle: "未订阅或未登录的默认厂商不占弹窗空间；手动添加账号与异常提醒始终保留。"
                            ) {
                                SettingsSegmentedPill(
                                    selection: Binding(
                                        get: { appState.preferences.hideUnconfiguredAccounts },
                                        set: { appState.updateHideUnconfiguredAccounts($0) }
                                    ),
                                    options: [
                                        (false, "关闭"),
                                        (true, "开启")
                                    ]
                                )
                            }

                            rowDivider

                            HStack(alignment: .center, spacing: 8) {
                                Image(systemName: "info.circle")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                                Text("Antigravity 遵循官方低频建议，仅在启动与手动刷新时拉取，避免触发限流。")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 18)
                            .padding(.vertical, 12)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("提醒")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.leading, 4)

                    settingsCard {
                        settingsRow(
                            title: "额度提醒",
                            subtitle: "当任一额度窗口低于 \(Int(appState.preferences.lowThresholdPercent))% 时发送系统通知。"
                        ) {
                            SettingsSegmentedPill(
                                selection: Binding(
                                    get: { appState.preferences.lowQuotaNotificationsEnabled },
                                    set: { appState.updateLowQuotaNotificationsEnabled($0) }
                                ),
                                options: [
                                    (false, "关闭"),
                                    (true, "开启")
                                ]
                            )
                        }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 18)
        }
    }

    private var menuBarQuotaPicker: some View {
        let accounts = appState.preferences.accounts.filter(\.isEnabled)
        let providers = ProviderID.allCases.filter { provider in accounts.contains { $0.provider == provider } }
        let unavailable = appState.preferences.menuBarQuotaSlots.filter { slot in
            switch slot {
            case .tightest: false
            case .providerActive(let provider): !providers.contains(provider)
            case .account(let id): !accounts.contains { $0.id == id }
            }
        }
        return Menu {
            Button(action: appState.clearMenuBarQuotaSlots) {
                menuSelectionLabel("关闭", selected: appState.preferences.menuBarQuotaSlots.isEmpty)
            }
            slotButton(.tightest)
            if !accounts.isEmpty {
                Section("跟随厂商当前账号") {
                    ForEach(providers) { provider in
                        slotButton(.providerActive(provider))
                    }
                }
                Section("指定账号") {
                    ForEach(providers) { provider in
                        let ordered = accounts.filter { $0.provider == provider }.sorted { $0.sortOrder < $1.sortOrder }
                        ForEach(ordered) { account in
                            slotButton(.account(account.id))
                        }
                    }
                }
            }
            if !unavailable.isEmpty {
                Section("暂不可用，点按移除") {
                    ForEach(unavailable, id: \.self) { slot in slotButton(slot) }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(menuBarQuotaDisplayLabel)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 5.5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(controlTrackColor)
            )
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .help("最多选择 \(MenuBarQuotaSlot.limit) 项，按选择顺序显示")
    }

    private func slotButton(_ slot: MenuBarQuotaSlot) -> some View {
        let slots = appState.preferences.menuBarQuotaSlots
        let selected = slots.contains(slot)
        return Button {
            appState.toggleMenuBarQuotaSlot(slot)
        } label: {
            menuSelectionLabel(slotTitle(slot), selected: selected)
        }
        .disabled(!selected && slots.count >= MenuBarQuotaSlot.limit)
    }

    @ViewBuilder
    private func menuSelectionLabel(_ title: String, selected: Bool) -> some View {
        if selected {
            Label(title, systemImage: "checkmark")
        } else {
            Text(title)
        }
    }

    private var menuBarQuotaDisplayLabel: String {
        let slots = appState.preferences.menuBarQuotaSlots
        guard let first = slots.first else { return "关闭" }
        return slots.count == 1 ? slotTitle(first) : "已选 \(slots.count) 项"
    }

    private func slotTitle(_ slot: MenuBarQuotaSlot) -> String {
        switch slot {
        case .tightest:
            return "全局最低额度"
        case .providerActive(let provider):
            return "\(provider.displayName) · 当前账号"
        case .account(let id):
            guard let account = appState.preferences.accounts.first(where: { $0.id == id }) else { return "账号不可用" }
            return "\(account.provider.displayName) · \(account.alias.isEmpty ? "默认" : account.alias)"
        }
    }

    private func snappedLowThreshold(_ raw: Double) -> Double {
        Self.lowThresholdOptions.min(by: { abs($0 - raw) < abs($1 - raw) }) ?? 15
    }

    // MARK: - Accounts Tab

    private var accountsTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ForEach(ProviderID.allCases) { provider in
                    let providerAccounts = appState.preferences.accounts
                        .filter { $0.provider == provider }
                        .sorted { $0.sortOrder < $1.sortOrder }

                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            ProviderIconView(provider: provider, size: 14)
                            Text(provider.displayName)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(.primary)
                            Spacer()
                            Button {
                                addAccountProvider = provider
                            } label: {
                                Label("添加", systemImage: "plus")
                                    .font(.system(size: 11.5, weight: .medium))
                            }
                            .buttonStyle(.borderless)
                            .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 4)

                        settingsCard {
                            ForEach(Array(providerAccounts.enumerated()), id: \.element.id) { index, account in
                                if index > 0 {
                                    rowDivider
                                }
                                accountRow(account)

                                if let login = appState.activeBrowserLogin, login.accountID == account.id {
                                    rowDivider
                                    browserLoginCard(login, account: account)
                                }
                            }
                        }
                    }
                }

                Text("每个厂商默认自动只读本机 CLI 登录或 Magpie 托管额度快照作为第 1 个账号；点击对应厂商右上角「+ 添加」可接入更多独立目录、Keychain 槽位或 claude-swap 账号。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 18)
        }
    }

    private func accountRow(_ account: AccountIdentity) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Toggle("", isOn: bindingForEnabled(account.id))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
                .fixedSize()

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    TextField("", text: bindingForAlias(account.id), prompt: Text("账号别名"))
                        .labelsHidden()
                        .textFieldStyle(.plain)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: true, vertical: false)
                        .frame(minWidth: 32, alignment: .leading)

                    statusBadge(for: account)
                    Spacer(minLength: 0)
                }

                Text(sourceDescription(for: account))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                if let detail = accountStatusDetail(for: account) {
                    Text(detail.text)
                        .font(.system(size: 10.5))
                        .foregroundStyle(detail.color)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .layoutPriority(0)

            accountActions(for: account)
                .fixedSize(horizontal: true, vertical: true)
                .layoutPriority(1)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
    }

    private enum PrimaryAccountAction {
        case openAppeal(URL)
        case browserLogin
        case retry(isLoading: Bool)
        case none
    }

    private func primaryAccountAction(for account: AccountIdentity) -> PrimaryAccountAction {
        guard account.isEnabled else { return .none }
        guard let snap = appState.snapshot(for: account.id) else {
            return appState.canStartBrowserLogin(for: account) && account.source != .systemDefault
                ? .browserLogin
                : .none
        }
        switch snap.state {
        case .accountSuspended:
            guard account.provider == .claude, let url = URL(string: "https://claude.ai/restricted") else { return .none }
            return .openAppeal(url)
        case .unconfigured, .authExpired:
            return appState.canStartBrowserLogin(for: account) ? .browserLogin : .none
        case .error, .rateLimited:
            return .retry(isLoading: false)
        case .loading(cached: .some):
            return .retry(isLoading: true)
        case .loaded, .idle, .loading(cached: nil):
            return .none
        }
    }

    @ViewBuilder
    private func accountActions(for account: AccountIdentity) -> some View {
        let primary = primaryAccountAction(for: account)
        let isLoggingIn = appState.activeBrowserLogin?.accountID == account.id
            && appState.activeBrowserLogin?.isInProgress == true
        let canLogin = appState.canStartBrowserLogin(for: account)
        let hasLoginCmd = appState.loginCommand(for: account) != nil

        HStack(spacing: 6) {
            switch primary {
            case .browserLogin:
                Button(isLoggingIn ? "登录中…" : "浏览器登录") {
                    verificationCode = ""
                    copiedLoginURL = false
                    appState.startBrowserLogin(for: account)
                }
                .font(.system(size: 11.5, weight: .medium))
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(isLoggingIn)
                .help("使用系统默认浏览器完成登录授权")

                if hasLoginCmd {
                    Button {
                        copyLoginCommand(for: account)
                    } label: {
                        Image(systemName: copiedAccountID == account.id ? "checkmark" : "terminal")
                            .font(.system(size: 11.5))
                            .foregroundStyle(copiedAccountID == account.id ? .green : .secondary)
                            .frame(width: 24, height: 24)
                    }
                    .buttonStyle(.plain)
                    .help("复制 CLI 登录命令（可用于 Ghostty / iTerm 等任意终端）")
                }

                if account.source != .systemDefault {
                    Button(role: .destructive) {
                        appState.removeAccount(id: account.id)
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .frame(width: 24, height: 24)
                    }
                    .buttonStyle(.plain)
                    .help("移除该账号")
                }

            case .retry(let isLoading):
                Button(isLoading ? "刷新中…" : "重试") {
                    Task { await appState.refreshAccount(id: account.id) }
                }
                .font(.system(size: 11.5, weight: .medium))
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(isLoading)
                .help("仅重试刷新该账号额度")

                if canLogin || hasLoginCmd || account.source != .systemDefault {
                    accountOverflowMenu(
                        for: account,
                        includeRefresh: false,
                        canLogin: canLogin,
                        hasLoginCmd: hasLoginCmd,
                        isLoggingIn: isLoggingIn
                    )
                }

            case .openAppeal, .none:
                if case .openAppeal(let url) = primary {
                    Button("查看申诉") { NSWorkspace.shared.open(url) }
                        .font(.system(size: 11.5, weight: .medium))
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                if account.isEnabled || canLogin || hasLoginCmd || account.source != .systemDefault {
                    accountOverflowMenu(
                        for: account,
                        includeRefresh: account.isEnabled,
                        canLogin: canLogin,
                        hasLoginCmd: hasLoginCmd,
                        isLoggingIn: isLoggingIn
                    )
                }
            }
        }
    }

    private func accountOverflowMenu(
        for account: AccountIdentity,
        includeRefresh: Bool,
        canLogin: Bool,
        hasLoginCmd: Bool,
        isLoggingIn: Bool
    ) -> some View {
        Menu {
            if includeRefresh {
                Button("刷新额度") {
                    Task { await appState.refreshAccount(id: account.id) }
                }
            }
            if canLogin {
                Button(isLoggingIn ? "登录中…" : "重新浏览器登录") {
                    verificationCode = ""
                    copiedLoginURL = false
                    appState.startBrowserLogin(for: account)
                }
                .disabled(isLoggingIn)
            }
            if hasLoginCmd {
                Button(copiedAccountID == account.id ? "已复制 CLI 登录命令" : "复制 CLI 登录命令") {
                    copyLoginCommand(for: account)
                }
            }
            if account.source != .systemDefault {
                Divider()
                Button("移除账号", role: .destructive) {
                    appState.removeAccount(id: account.id)
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .frame(width: 24, height: 24)
        .help("更多操作")
    }

    private struct AccountStatusDetail {
        let text: String
        let color: Color
    }

    private func accountStatusDetail(for account: AccountIdentity) -> AccountStatusDetail? {
        guard account.isEnabled, let snap = appState.snapshot(for: account.id) else {
            return nil
        }
        let now = Date()
        switch snap.state {
        case .error(let msg, .some(let payload)):
            let age = QuotaFormatter.cacheAgeString(from: payload.fetchedAt, now: now)
            return AccountStatusDetail(
                text: "\(msg)（当前显示\(age)）",
                color: TideTheme.fillColor(for: .warning, colorScheme: colorScheme)
            )
        case .error(let msg, nil), .accountSuspended(let msg, _):
            return AccountStatusDetail(
                text: msg,
                color: TideTheme.fillColor(for: .low, colorScheme: colorScheme)
            )
        case .authExpired(let msg, .some(let payload)):
            let age = QuotaFormatter.cacheAgeString(from: payload.fetchedAt, now: now)
            return AccountStatusDetail(
                text: "\(msg)（当前显示\(age)）",
                color: TideTheme.fillColor(for: .warning, colorScheme: colorScheme)
            )
        case .authExpired(let msg, nil):
            return AccountStatusDetail(
                text: msg,
                color: TideTheme.fillColor(for: .warning, colorScheme: colorScheme)
            )
        case .rateLimited(let retryAt, let cached):
            let wait = QuotaFormatter.resetCountdown(from: now, to: retryAt) ?? "稍后"
            let suffix = cached.map { "，当前显示\(QuotaFormatter.cacheAgeString(from: $0.fetchedAt, now: now))" } ?? ""
            return AccountStatusDetail(
                text: "触发频率限制，建议 \(wait) 后重试\(suffix)",
                color: TideTheme.fillColor(for: .warning, colorScheme: colorScheme)
            )
        case .loaded(let payload):
            if let email = payload.accountEmail?.trimmingCharacters(in: .whitespacesAndNewlines),
               !email.isEmpty {
                let lower = email.lowercased()
                let duplicateAliases = appState.preferences.accounts
                    .filter { $0.id != account.id && $0.isEnabled && $0.provider == account.provider }
                    .compactMap { other -> String? in
                        guard let otherEmail = appState.snapshot(for: other.id)?.state.activePayload?.accountEmail?
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                            .lowercased(),
                              otherEmail == lower else {
                            return nil
                        }
                        return other.alias
                    }
                if !duplicateAliases.isEmpty {
                    let joined = duplicateAliases.joined(separator: "、")
                    return AccountStatusDetail(
                        text: "与「\(joined)」登录了同一账号（\(email)），可能发生串号；请点击右侧「⋯」→「重新浏览器登录」切换账号",
                        color: TideTheme.fillColor(for: .warning, colorScheme: colorScheme)
                    )
                }
            }
            if account.provider == .antigravity,
               account.source == .systemDefault,
               payload.sourceLabel != MagpieQuotaReader.sourceLabel {
                let enabledAgyCount = appState.preferences.accounts.filter { $0.provider == .antigravity && $0.isEnabled }.count
                if enabledAgyCount > 1,
                   !AntigravityProvider.hasManagedFileToken(for: account.id) {
                    let text = AntigravityProvider.hasFileToken(inHome: NSHomeDirectory())
                        ? "当前使用共享 ~/.gemini 文件凭证，其他工具刷新 agy 时可能将其清理；点击右侧「⋯」→「重新浏览器登录」可迁移至 Tide 独立目录"
                        : "当前读取共享系统 Keychain，易与其他工具串号；点击右侧「⋯」→「重新浏览器登录」可切换至 Tide 独立目录隔离存储"
                    return AccountStatusDetail(
                        text: text,
                        color: TideTheme.fillColor(for: .warning, colorScheme: colorScheme)
                    )
                }
            }
            return nil
        case .unconfigured, .idle, .loading:
            return nil
        }
    }

    private func browserLoginCard(_ login: ActiveBrowserLogin, account: AccountIdentity) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                switch login.phase {
                case .starting, .awaitingBrowser, .submitting:
                    ProgressView()
                        .controlSize(.small)
                case .failed:
                    Image(systemName: "exclamationmark.circle.fill")
                        .foregroundStyle(TideTheme.fillColor(for: .low, colorScheme: colorScheme))
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text("请在浏览器中完成 \(login.provider.displayName)（\(login.alias)）登录")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.primary)

                    Text(browserLoginSubtitle(for: login.phase))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 8)

                Button("取消") {
                    verificationCode = ""
                    appState.cancelBrowserLogin()
                }
                .font(.system(size: 11.5))
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }

            switch login.phase {
            case .starting:
                EmptyView()

            case .awaitingBrowser(let url, let acceptsCode, let deviceCode):
                browserURLRow(url)

                if let deviceCode {
                    HStack(spacing: 8) {
                        Text("一次性验证码：")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                        Text(deviceCode)
                            .font(.system(size: 13, weight: .semibold, design: .monospaced))
                            .textSelection(.enabled)
                        Button("复制") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(deviceCode, forType: .string)
                        }
                        .font(.system(size: 11))
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                }

                if acceptsCode {
                    HStack(spacing: 8) {
                        TextField("", text: $verificationCode, prompt: Text("粘贴页面显示的验证码或完整回调链接"))
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12))
                            .focused($isVerificationCodeFocused)
                            .onSubmit {
                                submitCurrentCode()
                            }

                        Button {
                            pasteVerificationCodeFromClipboard()
                        } label: {
                            Image(systemName: "doc.on.clipboard")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .frame(width: 24, height: 24)
                        }
                        .buttonStyle(.plain)
                        .help("从剪贴板粘贴验证码")

                        Button("完成登录") {
                            submitCurrentCode()
                        }
                        .font(.system(size: 12, weight: .medium))
                        .buttonStyle(.borderedProminent)
                        .controlSize(.regular)
                        .disabled(verificationCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }

            case .submitting(let url):
                browserURLRow(url)
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.mini)
                    Text("正在验证授权码并同步额度…")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }

            case .failed(let message):
                VStack(alignment: .leading, spacing: 8) {
                    Text(message)
                        .font(.system(size: 11.5))
                        .foregroundStyle(TideTheme.fillColor(for: .low, colorScheme: colorScheme))
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)

                    HStack(spacing: 8) {
                        let effectiveProxy = ProxyConfiguration.effectiveProxyURL(
                            mode: appState.preferences.proxyMode,
                            customProxyURL: appState.preferences.proxyURL,
                            systemProxyResolver: { appState.detectedSystemProxy }
                        )
                        if let detected = appState.detectedLocalProxy,
                           effectiveProxy != detected {
                            Button("使用本机代理（\(detected.replacingOccurrences(of: "http://", with: ""))）重试") {
                                verificationCode = ""
                                proxyDraft = detected
                                appState.applyProxyAndRetryLogin(proxyURL: detected, account: account)
                            }
                            .font(.system(size: 11, weight: .medium))
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }

                        Spacer()

                        Button("重试") {
                            verificationCode = ""
                            appState.startBrowserLogin(for: account)
                        }
                        .font(.system(size: 11, weight: .medium))
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(
            colorScheme == .dark
                ? Color.white.opacity(0.03)
                : Color.black.opacity(0.022)
        )
    }

    private func browserURLRow(_ url: URL) -> some View {
        HStack(spacing: 8) {
            Text(url.absoluteString)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(colorScheme == .dark ? Color.black.opacity(0.25) : Color.white)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(cardBorderColor, lineWidth: 0.75)
                )
                .textSelection(.enabled)

            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(url.absoluteString, forType: .string)
                copiedLoginURL = true
                Task {
                    try? await Task.sleep(for: .seconds(1.5))
                    copiedLoginURL = false
                }
            } label: {
                Image(systemName: copiedLoginURL ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 12))
                    .foregroundStyle(copiedLoginURL ? .green : .secondary)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .help("复制登录链接")

            Button("重新打开") {
                NSWorkspace.shared.open(url)
            }
            .font(.system(size: 11.5, weight: .medium))
            .buttonStyle(.plain)
            .foregroundStyle(Color.accentColor)
        }
    }

    private func browserLoginSubtitle(for phase: ActiveBrowserLogin.Phase) -> String {
        switch phase {
        case .starting:
            "正在准备登录链接…"
        case .awaitingBrowser(_, let acceptsCode, _):
            acceptsCode
                ? "已打开系统默认浏览器，完成授权后如页面显示代码，请粘贴到下方。"
                : "请在系统默认浏览器中完成授权，授权完成后将自动同步额度。"
        case .submitting:
            "已提交授权码，正在等待认证完成…"
        case .failed:
            "登录过程中出现问题"
        }
    }

    private func focusVerificationCodeFieldIfNeeded() {
        guard appState.activeBrowserLogin?.isAwaitingCodeInput == true else { return }
        DispatchQueue.main.async {
            isVerificationCodeFocused = true
        }
    }

    private func pasteVerificationCodeFromClipboard() {
        guard let raw = NSPasteboard.general.string(forType: .string) else { return }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        verificationCode = trimmed
        isVerificationCodeFocused = true
    }

    private func submitCurrentCode() {
        let trimmed = verificationCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        appState.submitBrowserLoginCode(trimmed)
    }

    private func statusBadge(for account: AccountIdentity) -> some View {
        let (text, fg, bg) = statusBadgeStyle(for: account)
        return Text(text)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(fg)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Capsule().fill(bg))
            .fixedSize(horizontal: true, vertical: true)
    }

    private func statusBadgeStyle(for account: AccountIdentity) -> (String, Color, Color) {
        guard account.isEnabled else {
            return ("已停用", .secondary, Color.secondary.opacity(0.12))
        }
        guard let snap = appState.snapshot(for: account.id) else {
            return ("本机默认", .secondary, Color.secondary.opacity(0.12))
        }
        switch snap.state {
        case .loaded:
            let tint = TideTheme.fillColor(for: .normal, colorScheme: colorScheme)
            return ("已连接", tint, tint.opacity(0.14))
        case .unconfigured:
            return ("未登录", .secondary, Color.secondary.opacity(0.12))
        case .accountSuspended:
            let tint = TideTheme.fillColor(for: .low, colorScheme: colorScheme)
            return ("已暂停", tint, tint.opacity(0.14))
        case .authExpired:
            let tint = TideTheme.fillColor(for: .warning, colorScheme: colorScheme)
            return ("需登录", tint, tint.opacity(0.14))
        case .rateLimited:
            let tint = TideTheme.fillColor(for: .warning, colorScheme: colorScheme)
            return ("限流中", tint, tint.opacity(0.14))
        case .error(_, .some):
            let tint = TideTheme.fillColor(for: .warning, colorScheme: colorScheme)
            return ("刷新失败", tint, tint.opacity(0.14))
        case .error(_, nil):
            let tint = TideTheme.fillColor(for: .low, colorScheme: colorScheme)
            return ("异常", tint, tint.opacity(0.14))
        case .loading(cached: .some):
            return ("刷新中", .secondary, Color.secondary.opacity(0.12))
        case .idle, .loading(cached: nil):
            return ("检测中", .secondary, Color.secondary.opacity(0.12))
        }
    }

    // MARK: - Network & Privacy Tab

    private var networkAndPrivacyTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("网络代理")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.leading, 4)

                    settingsCard {
                        settingsRow(
                            title: "代理模式",
                            subtitle: "同时作用于各厂商额度刷新与浏览器登录（含 agy 等 CLI 子进程）。"
                        ) {
                            SettingsSegmentedPill(
                                selection: Binding(
                                    get: { appState.preferences.proxyMode },
                                    set: { newMode in
                                        if newMode == .custom,
                                           proxyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                                           let detected = appState.detectedLocalProxy {
                                            proxyDraft = detected
                                            saveProxyDraft()
                                        } else {
                                            appState.updateProxyMode(newMode)
                                        }
                                    }
                                ),
                                options: [
                                    (.system, "跟随系统"),
                                    (.custom, "自定义"),
                                    (.direct, "直连")
                                ]
                            )
                        }

                        rowDivider

                        switch appState.preferences.proxyMode {
                        case .system:
                            HStack(alignment: .center, spacing: 10) {
                                Text(systemProxyStatusText)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 8)
                                if appState.detectedSystemProxy == nil,
                                   let localProxy = appState.detectedLocalProxy {
                                    Button("改用该代理") {
                                        proxyDraft = localProxy
                                        saveProxyDraft()
                                    }
                                    .font(.system(size: 11.5, weight: .medium))
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                            }
                            .padding(.horizontal, 18)
                            .padding(.vertical, 12)

                        case .custom:
                            VStack(alignment: .leading, spacing: 10) {
                                HStack(spacing: 8) {
                                    TextField("", text: $proxyDraft, prompt: Text("例如 http://127.0.0.1:7890 或 socks5://127.0.0.1:7891"))
                                        .labelsHidden()
                                        .textFieldStyle(.roundedBorder)
                                        .font(.system(size: 12, design: .monospaced))
                                        .onSubmit {
                                            saveProxyDraft()
                                        }

                                    if let detected = appState.detectedLocalProxy,
                                       proxyDraft.trimmingCharacters(in: .whitespacesAndNewlines) != detected {
                                        Button("填入检测值") {
                                            proxyDraft = detected
                                            saveProxyDraft()
                                        }
                                        .font(.system(size: 11.5, weight: .medium))
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)
                                    }

                                    Button(proxySavedFeedback ? "已应用" : "应用") {
                                        saveProxyDraft()
                                    }
                                    .font(.system(size: 11.5, weight: .medium))
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.small)
                                }

                                Text(proxyHelperText)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(.horizontal, 18)
                            .padding(.vertical, 13)

                        case .direct:
                            Text("已忽略 macOS 系统代理与环境变量，强制直连各厂商接口。")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal, 18)
                                .padding(.vertical, 12)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("凭证与隐私边界")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.leading, 4)

                    settingsCard {
                        settingsRow(
                            title: "静默读取 Claude Code Keychain 凭证",
                            subtitle: "默认关闭以避免触发 macOS 密码弹窗；开启后后台仍采用 fail-closed 无弹窗模式读取。"
                        ) {
                            SettingsSegmentedPill(
                                selection: Binding(
                                    get: { appState.preferences.allowClaudeKeychainRead },
                                    set: { appState.updateClaudeKeychainConsent($0) }
                                ),
                                options: [
                                    (false, "关闭"),
                                    (true, "开启")
                                ]
                            )
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("手机与局域网访问")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.leading, 4)

                    settingsCard {
                        settingsRow(
                            title: "只读 API 服务",
                            subtitle: remoteServerSubtitle
                        ) {
                            SettingsSegmentedPill(
                                selection: Binding(
                                    get: { appState.preferences.remoteServerEnabled },
                                    set: { appState.updateRemoteServerEnabled($0) }
                                ),
                                options: [
                                    (false, "关闭"),
                                    (true, "开启")
                                ]
                            )
                        }

                        rowDivider

                        settingsRow(
                            title: "监听范围",
                            subtitle: appState.preferences.remoteServerBindScope == .lanAndMesh
                                ? "监听全部网卡（0.0.0.0），同 Wi-Fi 局域网及 Tailscale / ZeroTier / WireGuard 等组网可直接访问。"
                                : "仅监听本机 127.0.0.1，需搭配 Tailscale Serve 或反向代理转发访问。"
                        ) {
                            SettingsSegmentedPill(
                                selection: Binding(
                                    get: { appState.preferences.remoteServerBindScope },
                                    set: { appState.updateRemoteServerBindScope($0) }
                                ),
                                options: [
                                    (.lanAndMesh, "局域网与组网"),
                                    (.loopbackOnly, "仅本机")
                                ]
                            )
                        }

                        rowDivider

                        settingsRow(
                            title: "监听端口",
                            subtitle: "所有请求均需携带 256-bit Bearer Token 鉴权，仅提供只读脱敏数据。"
                        ) {
                            HStack(spacing: 6) {
                                TextField("18421", text: $portDraft)
                                    .labelsHidden()
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 12, design: .monospaced))
                                    .frame(width: 78)
                                    .onSubmit { applyPortDraft() }

                                Button("应用") {
                                    applyPortDraft()
                                }
                                .font(.system(size: 11.5, weight: .medium))
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }

                        rowDivider

                        VStack(alignment: .leading, spacing: 8) {
                            HStack(alignment: .center, spacing: 8) {
                                Text("可访问地址")
                                    .font(.system(size: 12.5, weight: .medium))
                                Spacer()
                                Button {
                                    appState.refreshReachableAddresses()
                                } label: {
                                    Image(systemName: "arrow.clockwise")
                                        .font(.system(size: 11, weight: .medium))
                                }
                                .buttonStyle(.borderless)
                                .foregroundStyle(.secondary)
                                .help("重新扫描本机局域网与组网网卡地址")
                            }

                            let activePairingURL = appState.effectiveRemoteBaseURL(override: customRemoteURLDraft)
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(appState.reachableAddresses) { endpoint in
                                    let isSelectedForPairing = activePairingURL == endpoint.url
                                        && customRemoteURLDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                    HStack(spacing: 8) {
                                        Text(endpoint.label)
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(.secondary)
                                            .frame(width: 94, alignment: .leading)
                                            .lineLimit(1)

                                        Text(endpoint.url)
                                            .font(.system(size: 11.5, design: .monospaced))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                            .textSelection(.enabled)

                                        Spacer(minLength: 6)

                                        if endpoint.isRemoteReachable {
                                            if isSelectedForPairing {
                                                Text("当前配对")
                                                    .font(.system(size: 10.5, weight: .medium))
                                                    .foregroundStyle(Color.accentColor)
                                                    .padding(.horizontal, 6)
                                                    .padding(.vertical, 2)
                                                    .background(Color.accentColor.opacity(0.12), in: Capsule())
                                            } else {
                                                Button("用于配对") {
                                                    customRemoteURLDraft = ""
                                                    appState.selectPairingBaseURL(endpoint.url)
                                                }
                                                .font(.system(size: 10.5, weight: .medium))
                                                .buttonStyle(.bordered)
                                                .controlSize(.mini)
                                            }
                                        }

                                        Button {
                                            NSPasteboard.general.clearContents()
                                            NSPasteboard.general.setString(endpoint.url, forType: .string)
                                            copiedEndpointURL = endpoint.url
                                            Task { @MainActor in
                                                try? await Task.sleep(for: .seconds(1.5))
                                                if copiedEndpointURL == endpoint.url {
                                                    copiedEndpointURL = nil
                                                }
                                            }
                                        } label: {
                                            Image(systemName: copiedEndpointURL == endpoint.url ? "checkmark" : "doc.on.doc")
                                                .font(.system(size: 11))
                                                .foregroundStyle(copiedEndpointURL == endpoint.url ? Color.green : Color.secondary)
                                                .frame(width: 18, height: 18)
                                        }
                                        .buttonStyle(.plain)
                                        .help("复制地址")
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 18)
                        .padding(.vertical, 12)

                        rowDivider

                        settingsRow(
                            title: "配对 Token",
                            subtitle: appState.remoteTokenPreview.isEmpty
                                ? "开启服务或点击复制后自动生成 256-bit 随机令牌。"
                                : "当前令牌：\(appState.remoteTokenPreview)"
                        ) {
                            HStack(spacing: 6) {
                                Button(copiedRemoteToken ? "已复制" : "复制 Token") {
                                    if appState.copyRemoteAccessToken() {
                                        copiedRemoteToken = true
                                        Task { @MainActor in
                                            try? await Task.sleep(for: .seconds(1.8))
                                            copiedRemoteToken = false
                                        }
                                    }
                                }
                                .font(.system(size: 11.5, weight: .medium))
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)

                                Button("重置") {
                                    appState.rotateRemoteAccessToken()
                                }
                                .font(.system(size: 11.5, weight: .medium))
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }

                        rowDivider

                        VStack(alignment: .leading, spacing: 10) {
                            HStack(alignment: .center, spacing: 10) {
                                Text("iPhone 扫码配对")
                                    .font(.system(size: 12.5, weight: .medium))
                                Spacer()
                                Button(copiedPairingCode ? "已复制配对码" : "复制配对码") {
                                    if appState.copyPairingPayloadString(customBaseURL: customRemoteURLDraft) {
                                        copiedPairingCode = true
                                        Task { @MainActor in
                                            try? await Task.sleep(for: .seconds(1.8))
                                            copiedPairingCode = false
                                        }
                                    }
                                }
                                .font(.system(size: 11.5, weight: .medium))
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .disabled(appState.effectiveRemoteBaseURL(override: customRemoteURLDraft) == nil)

                                Button(showPairingQR ? "隐藏二维码" : "显示二维码") {
                                    withAnimation(.easeInOut(duration: 0.15)) {
                                        showPairingQR.toggle()
                                    }
                                }
                                .font(.system(size: 11.5, weight: .medium))
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }

                            if showPairingQR {
                                HStack(alignment: .center, spacing: 16) {
                                    let _ = appState.pairingQRRevision
                                    if let qrImage = appState.generatePairingQRCodeImage(customBaseURL: customRemoteURLDraft) {
                                        Image(nsImage: qrImage)
                                            .interpolation(.none)
                                            .resizable()
                                            .scaledToFit()
                                            .frame(width: 140, height: 140)
                                            .padding(10)
                                            .background(Color.white, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                    .strokeBorder(Color.black.opacity(0.08), lineWidth: 1)
                                            )
                                    } else {
                                        VStack(spacing: 6) {
                                            Image(systemName: "qrcode")
                                                .font(.system(size: 28))
                                                .foregroundStyle(.secondary)
                                            Text(appState.preferences.remoteServerBindScope == .loopbackOnly
                                                ? "仅本机模式需填写反代地址"
                                                : "未检测到局域网或组网地址")
                                                .font(.system(size: 11))
                                                .foregroundStyle(.secondary)
                                                .multilineTextAlignment(.center)
                                                .padding(.horizontal, 8)
                                        }
                                        .frame(width: 160, height: 160)
                                        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    }

                                    VStack(alignment: .leading, spacing: 8) {
                                        Text("打开 iPhone 端 Tide → 设置 →「扫码配对」，扫左侧二维码即可一键填入地址与 Token。点上方地址后的「用于配对」可随时切换。")
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(.secondary)
                                            .fixedSize(horizontal: false, vertical: true)

                                        if let effectiveURL = appState.effectiveRemoteBaseURL(override: customRemoteURLDraft) {
                                            Text("当前配对地址：\(effectiveURL)")
                                                .font(.system(size: 11, design: .monospaced))
                                                .foregroundStyle(.primary)
                                                .textSelection(.enabled)
                                        }

                                        TextField(
                                            "",
                                            text: $customRemoteURLDraft,
                                            prompt: Text("可选：自定义服务地址（如 http://100.x.x.x:18421 或 https://...）")
                                        )
                                        .labelsHidden()
                                        .textFieldStyle(.roundedBorder)
                                        .font(.system(size: 11.5, design: .monospaced))
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 18)
                        .padding(.vertical, 12)

                        if appState.preferences.remoteServerBindScope == .loopbackOnly || appState.detectedTailscaleHost != nil {
                            rowDivider

                            HStack(alignment: .center, spacing: 10) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("可选 · Tailscale Serve（内网 HTTPS 转发）")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(.secondary)
                                    Text(appState.tailscaleServeCommand())
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                                Spacer(minLength: 8)
                                Button(copiedTailscaleCmd ? "已复制命令" : "复制命令") {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(appState.tailscaleServeCommand(), forType: .string)
                                    copiedTailscaleCmd = true
                                    Task { @MainActor in
                                        try? await Task.sleep(for: .seconds(1.8))
                                        copiedTailscaleCmd = false
                                    }
                                }
                                .font(.system(size: 11.5, weight: .medium))
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                            .padding(.horizontal, 18)
                            .padding(.vertical, 11)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("手机推送告警（Bark / Webhook）")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.leading, 4)

                    settingsCard {
                        settingsRow(
                            title: "启用远程告警推送",
                            subtitle: "覆盖低余量、预计提前触顶、日预算超限与渠道高错误率。"
                        ) {
                            SettingsSegmentedPill(
                                selection: Binding(
                                    get: { appState.preferences.webhookAlert.isEnabled },
                                    set: { enabled in
                                        var updated = appState.preferences.webhookAlert
                                        updated.isEnabled = enabled
                                        appState.updateWebhookAlert(updated)
                                    }
                                ),
                                options: [
                                    (false, "关闭"),
                                    (true, "开启")
                                ]
                            )
                        }

                        rowDivider

                        settingsRow(title: "推送通道") {
                            SettingsSegmentedPill(
                                selection: Binding(
                                    get: { appState.preferences.webhookAlert.provider },
                                    set: { provider in
                                        var updated = appState.preferences.webhookAlert
                                        updated.provider = provider
                                        appState.updateWebhookAlert(updated)
                                    }
                                ),
                                options: [
                                    (.bark, "Bark"),
                                    (.ntfy, "ntfy"),
                                    (.genericJSON, "JSON")
                                ]
                            )
                        }

                        rowDivider

                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 8) {
                                TextField(
                                    "",
                                    text: $webhookURLDraft,
                                    prompt: Text("例如 https://api.day.app/<你的BarkKey>")
                                )
                                .labelsHidden()
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12, design: .monospaced))
                                .onSubmit { applyWebhookDraft() }

                                Button("保存") {
                                    applyWebhookDraft()
                                }
                                .font(.system(size: 11.5, weight: .medium))
                                .buttonStyle(.bordered)
                                .controlSize(.small)

                                Button("测试") {
                                    applyWebhookDraft()
                                    appState.sendTestWebhookAlert()
                                }
                                .font(.system(size: 11.5, weight: .medium))
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                            }

                            HStack(spacing: 8) {
                                Text("单日预算告警（USD，留空关闭）")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                TextField("例如 100", text: $webhookBudgetDraft)
                                    .labelsHidden()
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 12, design: .monospaced))
                                    .frame(width: 90)
                                    .onSubmit { applyWebhookDraft() }
                            }

                            if let status = appState.webhookTestStatus {
                                Text(status)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.horizontal, 18)
                        .padding(.vertical, 12)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 18)
        }
    }

    private var remoteServerSubtitle: String {
        switch appState.remoteServerStatus {
        case .stopped:
            return "未启动。开启后可通过局域网或 Tailscale / ZeroTier / WireGuard 等组网查询余量与消耗分析。"
        case .running(let port, let bindScope):
            return "运行中：http://\(bindScope.displayHost):\(port)（只读脱敏接口，不暴露任何上游凭证）。"
        case .failed(let message):
            return "启动失败：\(message)"
        }
    }

    private func applyPortDraft() {
        let trimmed = portDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if let parsed = Int(trimmed) {
            appState.updateRemoteServerPort(parsed)
        } else {
            portDraft = "\(appState.preferences.remoteServerPort)"
        }
    }

    private func applyWebhookDraft() {
        var updated = appState.preferences.webhookAlert
        updated.endpointURL = webhookURLDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let budgetTrimmed = webhookBudgetDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if let value = Double(budgetTrimmed), value > 0 {
            updated.dailyBudgetUSD = value
        } else {
            updated.dailyBudgetUSD = nil
        }
        updated.lowQuotaThresholdPercent = appState.preferences.lowThresholdPercent
        appState.updateWebhookAlert(updated)
    }

    // MARK: - About Tab

    private var aboutTab: some View {
        VStack {
            Spacer()
            settingsCard {
                AboutView(embeddedInSettings: true)
                    .padding(.vertical, 8)
            }
            .frame(maxWidth: 420)
            Spacer()
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 18)
    }

    // MARK: - Shared Card & Row Helpers

    private func settingsCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) {
            content()
        }
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(cardFillColor)
        )
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(cardBorderColor, lineWidth: 0.75)
        )
    }

    private func settingsRow<Control: View>(
        title: String,
        subtitle: String? = nil,
        @ViewBuilder control: () -> Control
    ) -> some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(.primary)

                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            control()
                .fixedSize()
        }
        .padding(.horizontal, 18)
        .padding(.vertical, subtitle == nil ? 9.5 : 11)
        .frame(minHeight: 44)
    }

    private var rowDivider: some View {
        Divider()
            .opacity(colorScheme == .dark ? 0.55 : 0.65)
    }

    // MARK: - Palette

    private var pageBackgroundColor: Color {
        colorScheme == .dark
            ? Color(nsColor: .windowBackgroundColor)
            : Color(red: 0.96, green: 0.962, blue: 0.97)
    }

    private var headerBackgroundColor: Color {
        colorScheme == .dark
            ? Color(nsColor: .windowBackgroundColor)
            : Color(red: 0.975, green: 0.977, blue: 0.982)
    }

    private var cardFillColor: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.055)
            : Color.white
    }

    private var cardBorderColor: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.10)
            : Color.black.opacity(0.075)
    }

    private var controlTrackColor: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.085)
            : Color.black.opacity(0.05)
    }

    // MARK: - Helpers

    private func bindingForEnabled(_ id: UUID) -> Binding<Bool> {
        Binding(
            get: { appState.preferences.accounts.first(where: { $0.id == id })?.isEnabled ?? true },
            set: { appState.setAccountEnabled(id: id, enabled: $0) }
        )
    }

    private func bindingForAlias(_ id: UUID) -> Binding<String> {
        Binding(
            get: { appState.preferences.accounts.first(where: { $0.id == id })?.alias ?? "" },
            set: { appState.renameAccount(id: id, alias: $0) }
        )
    }

    private var systemProxyStatusText: String {
        if let system = appState.detectedSystemProxy {
            return "当前已自动跟随 macOS 系统代理：\(system)"
        }
        if let local = appState.detectedLocalProxy {
            return "当前未开启 macOS 系统代理；检测到本机代理端口 \(local)（如 TUN 模式下遇到 EOF 中断可改用该代理）。"
        }
        return "当前未开启 macOS 系统代理，将直连各厂商接口。"
    }

    private var proxyHelperText: String {
        if let detected = appState.detectedLocalProxy {
            return "检测到本机代理 \(detected)。使用 FlClash / Clash TUN 模式若出现 EOF 中断，填写本地 HTTP 代理可同时作用于登录与额度刷新。"
        }
        return "支持 http:// 或 socks5:// 代理地址；填写后同时作用于浏览器登录与各厂商额度刷新。"
    }

    private func saveProxyDraft() {
        appState.updateProxyURL(proxyDraft)
        proxySavedFeedback = true
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            proxySavedFeedback = false
        }
    }

    private func copyLoginCommand(for account: AccountIdentity) {
        guard let cmd = appState.loginCommand(for: account) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(cmd, forType: .string)
        copiedAccountID = account.id
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            if copiedAccountID == account.id {
                copiedAccountID = nil
            }
        }
    }

    private func sourceDescription(for account: AccountIdentity) -> String {
        let payload = appState.snapshot(for: account.id)?.state.activePayload
        let emailSuffix = payload?.accountEmail.map { " · \($0)" } ?? ""
        switch account.source {
        case .systemDefault:
            if payload?.sourceLabel == MagpieQuotaReader.sourceLabel {
                return "已自动只读 Magpie 托管额度快照\(emailSuffix)"
            }
            if account.provider == .antigravity {
                let storage: String
                if AntigravityProvider.hasManagedFileToken(for: account.id) {
                    storage = "Tide 独立目录隔离凭证"
                } else if AntigravityProvider.hasFileToken(inHome: NSHomeDirectory()) {
                    storage = "默认 CLI（共享 ~/.gemini 文件凭证）"
                } else {
                    storage = "默认 CLI（系统 Keychain）"
                }
                return "\(storage)\(emailSuffix)"
            }
            return "自动只读本机默认 CLI / Magpie 托管额度\(emailSuffix)"
        case .isolatedProfile(let path):
            return "独立目录：\(path)\(emailSuffix)"
        case .externalSwitcher(let tool, let slot):
            return "外部切号器：\(tool) (槽位 \(slot))\(emailSuffix)"
        case .appKeychain(let slotID):
            return "Tide Keychain 槽位：\(slotID)\(emailSuffix)"
        }
    }
}

// MARK: - Segmented Pill Control

private struct SettingsSegmentedPill<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [(value: Value, label: String)]

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                let isSelected = selection == option.value
                Button {
                    withAnimation(.easeInOut(duration: 0.14)) {
                        selection = option.value
                    }
                } label: {
                    Text(option.label)
                        .font(.system(size: 12, weight: isSelected ? .medium : .regular))
                        .foregroundStyle(isSelected ? .primary : .secondary)
                        .monospacedDigit()
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4.5)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(selectedFill(isSelected: isSelected))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .strokeBorder(selectedBorder(isSelected: isSelected), lineWidth: 0.5)
                                )
                                .shadow(
                                    color: isSelected
                                        ? Color.black.opacity(colorScheme == .dark ? 0.28 : 0.08)
                                        : .clear,
                                    radius: 2,
                                    y: 1
                                )
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2.5)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(colorScheme == .dark ? Color.white.opacity(0.085) : Color.black.opacity(0.048))
        )
    }

    private func selectedFill(isSelected: Bool) -> Color {
        guard isSelected else { return .clear }
        return colorScheme == .dark ? Color.white.opacity(0.18) : Color.white
    }

    private func selectedBorder(isSelected: Bool) -> Color {
        guard isSelected else { return .clear }
        return colorScheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.06)
    }
}

// MARK: - Add Account Sheet

private struct AddAccountSheet: View {
    enum Mode: String, CaseIterable, Identifiable {
        case isolatedDir = "独立配置目录"
        case keychainToken = "存入 Tide Keychain"
        case claudeSwap = "claude-swap 槽位"
        var id: Self { self }
    }

    let onAdd: (AccountIdentity, String?, Bool) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var provider: ProviderID
    @State private var alias: String = "备用"
    @State private var mode: Mode = .isolatedDir
    @State private var profilePath: String = ""
    @State private var oauthToken: String = ""
    @State private var swapToolPath: String = "/opt/homebrew/bin/cswap"
    @State private var swapSlot: String = "2"

    init(initialProvider: ProviderID, onAdd: @escaping (AccountIdentity, String?, Bool) -> Void) {
        self._provider = State(initialValue: initialProvider)
        self.onAdd = onAdd
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                ProviderIconView(provider: provider, size: 16)
                Text("添加 \(provider.displayName) 账号")
                    .font(.headline)
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)

            Form {
                Picker("模型厂商", selection: $provider) {
                    ForEach(ProviderID.allCases) { p in
                        Text(p.displayName).tag(p)
                    }
                }
                .onChange(of: provider) { _, newValue in
                    if newValue == .antigravity {
                        mode = .isolatedDir
                    } else if newValue == .codex && mode == .claudeSwap {
                        mode = .isolatedDir
                    }
                }

                TextField("账号别名", text: $alias, prompt: Text("如：备用、公司"))

                Picker("接入方式", selection: $mode) {
                    ForEach(availableModes) { m in
                        Text(m.rawValue).tag(m)
                    }
                }

                switch mode {
                case .isolatedDir:
                    LabeledContent("独立目录") {
                        HStack(spacing: 6) {
                            TextField("", text: $profilePath, prompt: Text("留空自动创建"))
                                .labelsHidden()
                            Button("选择…") { pickFolder() }
                        }
                    }
                    Text(isolatedLoginTip)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)

                case .keychainToken:
                    SecureField("OAuth Token", text: $oauthToken, prompt: Text("粘贴 Access Token"))
                    Text("Token 仅存本机 Tide Keychain（com.tide.secrets.*），绝不落盘明文或覆盖外部 CLI。")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)

                case .claudeSwap:
                    TextField("cswap 路径", text: $swapToolPath)
                    TextField("槽位编号", text: $swapSlot, prompt: Text("如 2"))
                }
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                Button(willStartBrowserLogin ? "保存并浏览器登录" : "保存并刷新") {
                    submit()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(alias.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 16)
        }
        .frame(width: 460, height: 350)
    }

    private var willStartBrowserLogin: Bool {
        mode == .isolatedDir && profilePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var availableModes: [Mode] {
        switch provider {
        case .claude: [.isolatedDir, .keychainToken, .claudeSwap]
        case .codex: [.isolatedDir, .keychainToken]
        case .antigravity: [.isolatedDir]
        }
    }

    private var isolatedLoginTip: String {
        "留空将自动创建隔离目录，保存后直接唤起系统默认浏览器完成登录，不影响你的主号，也不依赖特定终端。"
    }

    private func pickFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url {
            profilePath = url.path
        }
    }

    private func submit() {
        let cleanAlias = alias.trimmingCharacters(in: .whitespacesAndNewlines)
        let id = UUID()
        let source: AccountSource
        var secret: String? = nil

        switch mode {
        case .isolatedDir:
            let trimmed = profilePath.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                    ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
                let dir = support.appendingPathComponent("Tide/profiles/\(provider.rawValue)-\(id.uuidString.prefix(8))").path
                try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
                source = .isolatedProfile(path: dir)
            } else {
                source = .isolatedProfile(path: trimmed)
            }
        case .keychainToken:
            let slotID = "\(provider.rawValue)-\(id.uuidString.prefix(8))"
            source = .appKeychain(slotID: slotID)
            secret = oauthToken.trimmingCharacters(in: .whitespacesAndNewlines)
        case .claudeSwap:
            source = .externalSwitcher(
                tool: swapToolPath.trimmingCharacters(in: .whitespacesAndNewlines),
                slot: swapSlot.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }

        let account = AccountIdentity(
            id: id,
            provider: provider,
            alias: cleanAlias,
            source: source,
            isEnabled: true,
            isDefaultActive: false,
            sortOrder: 99
        )
        onAdd(account, secret, willStartBrowserLogin)
        dismiss()
    }
}
