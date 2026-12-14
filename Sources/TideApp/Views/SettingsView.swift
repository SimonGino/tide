import AppKit
import SwiftUI
import TideCore

enum SettingsTab: String, CaseIterable, Identifiable {
    case accounts = "多账号"
    case general = "通用与安全"
    var id: Self { self }
}

struct SettingsView: View {
    @Bindable var appState: TideAppState
    @State var selectedTab: SettingsTab = .accounts
    @State private var addAccountProvider: ProviderID?
    @State private var copiedAccountID: UUID?
    @State private var copiedLoginURL = false
    @State private var verificationCode: String = ""
    @State private var proxyDraft: String = ""
    @State private var proxySavedFeedback = false

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Picker("", selection: $selectedTab) {
                    ForEach(SettingsTab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 220)
                Spacer()
            }
            .padding(.vertical, 10)
            .background(Color(nsColor: .windowBackgroundColor))

            Divider()

            Group {
                switch selectedTab {
                case .accounts:
                    accountsTab
                case .general:
                    generalTab
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 520, height: 520)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            proxyDraft = appState.preferences.proxyURL
            appState.refreshDetectedLocalProxy()
        }
        .onChange(of: appState.preferences.proxyURL) { _, newValue in
            if proxyDraft != newValue {
                proxyDraft = newValue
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

    private var accountsTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ForEach(ProviderID.allCases) { provider in
                    let providerAccounts = appState.preferences.accounts
                        .filter { $0.provider == provider }
                        .sorted { $0.sortOrder < $1.sortOrder }

                    VStack(alignment: .leading, spacing: 7) {
                        HStack(spacing: 6) {
                            ProviderIconView(provider: provider, size: 14)
                            Text(provider.displayName)
                                .font(.system(size: 13, weight: .semibold))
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

                        VStack(spacing: 0) {
                            ForEach(Array(providerAccounts.enumerated()), id: \.element.id) { index, account in
                                if index > 0 {
                                    Divider()
                                        .padding(.leading, 44)
                                }
                                accountRow(account)

                                if let login = appState.activeBrowserLogin, login.accountID == account.id {
                                    Divider()
                                        .padding(.leading, 12)
                                    browserLoginCard(login, account: account)
                                }
                            }
                        }
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(cardFillColor)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(cardBorderColor, lineWidth: 0.5)
                        )
                    }
                }

                Text("每个厂商默认自动只读本机 CLI 登录作为第 1 个账号；点击对应厂商右上角「+ 添加」可接入更多独立目录、Keychain 槽位或 claude-swap 账号。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
            .padding(18)
        }
    }

    private func accountRow(_ account: AccountIdentity) -> some View {
        HStack(alignment: .center, spacing: 10) {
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

                Text(sourceDescription(account.source))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .layoutPriority(0)

            HStack(spacing: 6) {
                if shouldShowBrowserLoginButton(for: account) {
                    let isLoggingIn = appState.activeBrowserLogin?.accountID == account.id
                        && appState.activeBrowserLogin?.isInProgress == true
                    Button(isLoggingIn ? "登录中…" : "浏览器登录") {
                        verificationCode = ""
                        copiedLoginURL = false
                        appState.startBrowserLogin(for: account)
                    }
                    .font(.system(size: 11, weight: .medium))
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(isLoggingIn)
                    .help("使用系统默认浏览器完成登录授权")
                }

                if account.source != .systemDefault {
                    if appState.loginCommand(for: account) != nil {
                        Button {
                            copyLoginCommand(for: account)
                        } label: {
                            Image(systemName: copiedAccountID == account.id ? "checkmark" : "terminal")
                                .font(.system(size: 11.5))
                                .foregroundStyle(copiedAccountID == account.id ? .green : .secondary)
                                .frame(width: 22, height: 22)
                        }
                        .buttonStyle(.plain)
                        .help("复制 CLI 登录命令（可用于 Ghostty / iTerm 等任意终端）")
                    }

                    Button(role: .destructive) {
                        appState.removeAccount(id: account.id)
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .frame(width: 22, height: 22)
                    }
                    .buttonStyle(.plain)
                    .help("移除该账号")
                }
            }
            .fixedSize(horizontal: true, vertical: true)
            .layoutPriority(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private func shouldShowBrowserLoginButton(for account: AccountIdentity) -> Bool {
        guard appState.canStartBrowserLogin(for: account) else { return false }
        if account.source != .systemDefault {
            return true
        }
        guard let snap = appState.snapshot(for: account.id) else { return false }
        switch snap.state {
        case .unconfigured, .authExpired:
            return true
        default:
            return false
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
                            .onSubmit {
                                submitCurrentCode()
                            }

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
                        if appState.preferences.proxyURL.isEmpty,
                           let detected = appState.detectedLocalProxy {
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
        .padding(.horizontal, 14)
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
        guard let snap = appState.snapshot(for: account.id) else {
            return ("本机默认", .secondary, Color.secondary.opacity(0.12))
        }
        switch snap.state {
        case .loaded:
            let tint = TideTheme.fillColor(for: .normal, colorScheme: colorScheme)
            return ("已连接", tint, tint.opacity(0.14))
        case .unconfigured:
            return ("未登录", .secondary, Color.secondary.opacity(0.12))
        case .authExpired:
            let tint = TideTheme.fillColor(for: .warning, colorScheme: colorScheme)
            return ("需登录", tint, tint.opacity(0.14))
        case .rateLimited:
            let tint = TideTheme.fillColor(for: .warning, colorScheme: colorScheme)
            return ("限流中", tint, tint.opacity(0.14))
        case .error:
            let tint = TideTheme.fillColor(for: .low, colorScheme: colorScheme)
            return ("异常", tint, tint.opacity(0.14))
        case .idle, .loading:
            return ("检测中", .secondary, Color.secondary.opacity(0.12))
        }
    }

    private var cardFillColor: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.055)
            : Color(nsColor: .controlBackgroundColor)
    }

    private var cardBorderColor: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.10)
            : Color.black.opacity(0.08)
    }

    private var generalTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 7) {
                    Text("轮询与显示")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 4)

                    VStack(spacing: 0) {
                        HStack(alignment: .center, spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("自动隐藏未配置的默认厂商")
                                    .font(.system(size: 13, weight: .medium))
                                Text("未订阅或未登录的默认厂商不占弹窗空间；手动添加账号与异常提醒始终保留。")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 8)
                            Toggle("", isOn: Binding(
                                get: { appState.preferences.hideUnconfiguredAccounts },
                                set: { appState.updateHideUnconfiguredAccounts($0) }
                            ))
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.mini)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 11)

                        Divider().padding(.leading, 14)

                        HStack(alignment: .center, spacing: 12) {
                            Text("自动刷新间隔")
                                .font(.system(size: 13, weight: .medium))
                            Spacer()
                            Picker("", selection: Binding(
                                get: { appState.preferences.refreshIntervalSeconds },
                                set: { appState.updateRefreshInterval($0) }
                            )) {
                                Text("3 分钟").tag(180)
                                Text("5 分钟（推荐）").tag(300)
                                Text("10 分钟").tag(600)
                                Text("15 分钟").tag(900)
                            }
                            .labelsHidden()
                            .frame(width: 148)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)

                        Divider().padding(.leading, 14)

                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("低额度标红阈值")
                                    .font(.system(size: 13, weight: .medium))
                                Spacer()
                                Text("\(Int(appState.preferences.lowThresholdPercent))%")
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                            }
                            Slider(
                                value: Binding(
                                    get: { appState.preferences.lowThresholdPercent },
                                    set: { appState.updateLowThreshold($0) }
                                ),
                                in: 5...30,
                                step: 1
                            )
                            Text("Antigravity 遵循官方低频建议，仅在启动与手动刷新时拉取，避免触发限流。")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 11)
                    }
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(cardFillColor)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(cardBorderColor, lineWidth: 0.5)
                    )
                }

                VStack(alignment: .leading, spacing: 7) {
                    Text("网络代理")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 4)

                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            TextField("", text: $proxyDraft, prompt: Text("留空直连，或填入 http://127.0.0.1:7890"))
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
                                .font(.system(size: 11, weight: .medium))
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

                        HStack(spacing: 6) {
                            Text(proxyHelperText)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            if !appState.preferences.proxyURL.isEmpty {
                                Spacer()
                                Button("恢复直连") {
                                    proxyDraft = ""
                                    saveProxyDraft()
                                }
                                .font(.system(size: 11))
                                .buttonStyle(.plain)
                                .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(cardFillColor)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(cardBorderColor, lineWidth: 0.5)
                    )
                }

                VStack(alignment: .leading, spacing: 7) {
                    Text("凭证与隐私边界")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 4)

                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("允许静默读取 Claude Code 系统 Keychain 凭证")
                                .font(.system(size: 13, weight: .medium))
                            Text("默认关闭以避免触发 macOS 密码弹窗；开启后后台仍采用 fail-closed 无弹窗模式读取。")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 8)
                        Toggle("", isOn: Binding(
                            get: { appState.preferences.allowClaudeKeychainRead },
                            set: { appState.updateClaudeKeychainConsent($0) }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(cardFillColor)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(cardBorderColor, lineWidth: 0.5)
                    )
                }
            }
            .padding(18)
        }
    }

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

    private func sourceDescription(_ source: AccountSource) -> String {
        switch source {
        case .systemDefault:
            "自动只读本机默认 CLI 登录"
        case .isolatedProfile(let path):
            "独立目录：\(path)"
        case .externalSwitcher(let tool, let slot):
            "外部切号器：\(tool) (槽位 \(slot))"
        case .appKeychain(let slotID):
            "Tide Keychain 槽位：\(slotID)"
        }
    }
}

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
