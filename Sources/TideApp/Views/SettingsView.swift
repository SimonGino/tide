import AppKit
import SwiftUI
import TideCore

struct SettingsView: View {
    @Bindable var appState: TideAppState
    @State private var addAccountProvider: ProviderID?
    @State private var copiedAccountID: UUID?

    var body: some View {
        TabView {
            accountsTab
                .tabItem {
                    Label("多账号", systemImage: "person.2")
                }

            generalTab
                .tabItem {
                    Label("通用与安全", systemImage: "slider.horizontal.3")
                }
        }
        .frame(width: 510, height: 440)
        .sheet(item: $addAccountProvider) { initialProvider in
            AddAccountSheet(initialProvider: initialProvider) { newAccount, secretToken in
                appState.addAccount(newAccount, secretToken: secretToken)
            }
        }
    }

    private var accountsTab: some View {
        Form {
            ForEach(ProviderID.allCases) { provider in
                let providerAccounts = appState.preferences.accounts
                    .filter { $0.provider == provider }
                    .sorted { $0.sortOrder < $1.sortOrder }

                Section {
                    ForEach(providerAccounts) { account in
                        HStack(spacing: 10) {
                            Toggle("", isOn: bindingForEnabled(account.id))
                                .labelsHidden()
                                .toggleStyle(.switch)
                                .controlSize(.mini)

                            VStack(alignment: .leading, spacing: 2) {
                                TextField("账号别名", text: bindingForAlias(account.id))
                                    .textFieldStyle(.plain)
                                    .font(.system(size: 13, weight: .medium))

                                Text(sourceDescription(account.source))
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }

                            Spacer(minLength: 8)

                            if account.source == .systemDefault {
                                Text(statusBadgeText(for: account))
                                    .font(.system(size: 10.5, weight: .medium))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Capsule().fill(Color.secondary.opacity(0.12)))
                                    .foregroundStyle(.secondary)
                            } else {
                                HStack(spacing: 6) {
                                    if appState.loginCommand(for: account) != nil {
                                        Button("终端登录") {
                                            appState.launchTerminalLogin(for: account)
                                        }
                                        .font(.system(size: 10.5, weight: .medium))
                                        .buttonStyle(.bordered)
                                        .controlSize(.mini)
                                        .help("在终端中以独立隔离目录登录该账号")

                                        Button {
                                            copyLoginCommand(for: account)
                                        } label: {
                                            Image(systemName: copiedAccountID == account.id ? "checkmark" : "doc.on.doc")
                                                .font(.system(size: 11))
                                                .foregroundStyle(copiedAccountID == account.id ? .green : .secondary)
                                        }
                                        .buttonStyle(.plain)
                                        .help("复制独立目录登录命令")
                                    }

                                    Button(role: .destructive) {
                                        appState.removeAccount(id: account.id)
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.system(size: 12))
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                    .help("移除该账号")
                                }
                            }
                        }
                        .padding(.vertical, 3)
                    }
                } header: {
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
                                .font(.system(size: 11, weight: .medium))
                        }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                    }
                }
            }

            Section {
                Text("每个厂商默认自动只读本机 CLI 登录作为第 1 个账号；点击对应厂商右上角「+ 添加」可接入更多独立目录、Keychain 槽位或 claude-swap 账号。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var generalTab: some View {
        Form {
            Section("轮询与显示") {
                Toggle(
                    "自动隐藏未配置的默认厂商",
                    isOn: Binding(
                        get: { appState.preferences.hideUnconfiguredAccounts },
                        set: { appState.updateHideUnconfiguredAccounts($0) }
                    )
                )
                Text("开启后，本机未订阅/未登录的默认厂商不会占用菜单栏弹窗空间；手动添加的账号以及过期/报错提醒始终保留展示。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)

                Picker("自动刷新间隔", selection: Binding(
                    get: { appState.preferences.refreshIntervalSeconds },
                    set: { appState.updateRefreshInterval($0) }
                )) {
                    Text("3 分钟").tag(180)
                    Text("5 分钟（推荐）").tag(300)
                    Text("10 分钟").tag(600)
                    Text("15 分钟").tag(900)
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("低额度标红阈值")
                        Spacer()
                        Text("\(Int(appState.preferences.lowThresholdPercent))%")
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
                }
                Text("Antigravity 遵循官方低频建议，仅在启动与手动点击刷新时拉取，避免触发限流。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Section("凭证与隐私边界") {
                Toggle(
                    "允许静默读取 Claude Code 系统 Keychain 凭证",
                    isOn: Binding(
                        get: { appState.preferences.allowClaudeKeychainRead },
                        set: { appState.updateClaudeKeychainConsent($0) }
                    )
                )
                Text("默认关闭以避免触发 macOS 系统密码弹窗；开启后后台仍采用 fail-closed 无弹窗模式读取。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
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

    private func statusBadgeText(for account: AccountIdentity) -> String {
        guard let snap = appState.snapshot(for: account.id) else {
            return "本机默认"
        }
        switch snap.state {
        case .loaded:
            return "已连接"
        case .unconfigured:
            return "未登录"
        case .authExpired:
            return "需重登"
        case .rateLimited:
            return "限流中"
        case .error:
            return "异常"
        case .idle, .loading:
            return "本机默认"
        }
    }

    private func sourceDescription(_ source: AccountSource) -> String {
        switch source {
        case .systemDefault:
            "自动只读本机默认 CLI 登录"
        case .isolatedProfile(let path):
            "独立配置目录：\(path)"
        case .externalSwitcher(let tool, let slot):
            "外部切号器：\(tool) (槽位 \(slot))"
        case .appKeychain(let slotID):
            "Tide 自有 Keychain 槽位：\(slotID)"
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

    let onAdd: (AccountIdentity, String?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var provider: ProviderID
    @State private var alias: String = "备用"
    @State private var mode: Mode = .isolatedDir
    @State private var profilePath: String = ""
    @State private var oauthToken: String = ""
    @State private var swapToolPath: String = "/opt/homebrew/bin/cswap"
    @State private var swapSlot: String = "2"

    init(initialProvider: ProviderID, onAdd: @escaping (AccountIdentity, String?) -> Void) {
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

                TextField("账号别名（如：备用、公司）", text: $alias)

                Picker("接入方式", selection: $mode) {
                    ForEach(availableModes) { m in
                        Text(m.rawValue).tag(m)
                    }
                }

                switch mode {
                case .isolatedDir:
                    HStack {
                        TextField("留空自动创建独立目录", text: $profilePath)
                        Button("选择…") { pickFolder() }
                    }
                    Text(isolatedLoginTip)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)

                case .keychainToken:
                    SecureField("粘贴 OAuth Access Token", text: $oauthToken)
                    Text("Token 仅存本机 Tide Keychain（com.tide.secrets.*），绝不落盘明文或覆盖外部 CLI。")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)

                case .claudeSwap:
                    TextField("cswap 可执行文件路径", text: $swapToolPath)
                    TextField("槽位编号或名称（如 2）", text: $swapSlot)
                }
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                Button("保存并刷新") {
                    submit()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(alias.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 16)
        }
        .frame(width: 440, height: 340)
    }

    private var availableModes: [Mode] {
        switch provider {
        case .claude: [.isolatedDir, .keychainToken, .claudeSwap]
        case .codex: [.isolatedDir, .keychainToken]
        case .antigravity: [.isolatedDir]
        }
    }

    private var isolatedLoginTip: String {
        switch provider {
        case .claude: "保存后点击该账号右侧「终端登录」，或执行：CLAUDE_CONFIG_DIR=<目录> claude"
        case .codex: "保存后点击该账号右侧「终端登录」，或执行：CODEX_HOME=<目录> codex login"
        case .antigravity: "保存后点击该账号右侧「终端登录」，或执行：HOME=<目录> AGY_CLI_FORCE_FILE_TOKEN_STORAGE=1 agy login"
        }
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
        onAdd(account, secret)
        dismiss()
    }
}
