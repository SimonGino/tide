import AppKit
import SwiftUI
import TideCore

struct SettingsView: View {
    @Bindable var appState: TideAppState
    @State private var showingAddSheet = false

    var body: some View {
        TabView {
            accountsTab
                .tabItem {
                    Label("多账号管理", systemImage: "person.2")
                }

            generalTab
                .tabItem {
                    Label("通用与安全", systemImage: "slider.horizontal.3")
                }
        }
        .frame(width: 500, height: 390)
        .sheet(isPresented: $showingAddSheet) {
            AddAccountSheet { newAccount, secretToken in
                appState.addAccount(newAccount, secretToken: secretToken)
            }
        }
    }

    private var accountsTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("已配置账号（第 1 个默认自动读取本机 CLI，额外账号可独立隔离）")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    showingAddSheet = true
                } label: {
                    Label("添加账号", systemImage: "plus")
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)

            List {
                ForEach(ProviderID.allCases) { provider in
                    Section {
                        let providerAccounts = appState.preferences.accounts
                            .filter { $0.provider == provider }
                            .sorted { $0.sortOrder < $1.sortOrder }

                        ForEach(providerAccounts) { account in
                            HStack(spacing: 10) {
                                Toggle("", isOn: bindingForEnabled(account.id))
                                    .labelsHidden()
                                    .toggleStyle(.checkbox)

                                VStack(alignment: .leading, spacing: 2) {
                                    TextField("别名", text: bindingForAlias(account.id))
                                        .textFieldStyle(.plain)
                                        .font(.system(size: 12.5, weight: .semibold))
                                    Text(sourceDescription(account.source))
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }

                                Spacer()

                                if account.source != .systemDefault {
                                    Button(role: .destructive) {
                                        appState.removeAccount(id: account.id)
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.system(size: 11.5))
                                    }
                                    .buttonStyle(.borderless)
                                } else {
                                    Text("本机默认")
                                        .font(.system(size: 10))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Capsule().fill(Color.secondary.opacity(0.14)))
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    } header: {
                        HStack(spacing: 6) {
                            ProviderIconView(provider: provider, size: 13)
                            Text(provider.displayName)
                        }
                    }
                }
            }
        }
    }

    private var generalTab: some View {
        Form {
            Section("轮询与显示") {
                Picker("自动刷新间隔", selection: Binding(
                    get: { appState.preferences.refreshIntervalSeconds },
                    set: { appState.updateRefreshInterval($0) }
                )) {
                    Text("3 分钟").tag(180)
                    Text("5 分钟（推荐）").tag(300)
                    Text("10 分钟").tag(600)
                    Text("15 分钟").tag(900)
                }

                VStack(alignment: .leading, spacing: 4) {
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
                Text("注：Antigravity 遵循官方低频建议，仅在启动与手动点击刷新时拉取，不受高频后台轮询影响。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Section("凭证与隐私边界") {
                Toggle(
                    "允许读取 Claude Code 系统 Keychain 凭证（静默模式）",
                    isOn: Binding(
                        get: { appState.preferences.allowClaudeKeychainRead },
                        set: { appState.updateClaudeKeychainConsent($0) }
                    )
                )
                Text("默认关闭以避免触发 macOS 密码弹窗；开启后后台仍使用 fail-closed 无弹窗模式读取。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding(.vertical, 6)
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
    @State private var provider: ProviderID = .claude
    @State private var alias: String = "备用"
    @State private var mode: Mode = .isolatedDir
    @State private var profilePath: String = ""
    @State private var oauthToken: String = ""
    @State private var swapToolPath: String = "/opt/homebrew/bin/cswap"
    @State private var swapSlot: String = "2"

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("添加多账号")
                .font(.headline)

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
                        TextField("留空自动创建独立配置目录", text: $profilePath)
                        Button("选择…") { pickFolder() }
                    }
                    Text(isolatedLoginTip)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)

                case .keychainToken:
                    SecureField("粘贴 OAuth Access Token（仅存本机 Tide Keychain）", text: $oauthToken)
                    Text("Token 写入 com.tide.secrets.*，绝不写入明文配置文件或覆盖外部 CLI。")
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
        }
        .padding(16)
        .frame(width: 440)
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
        case .claude: "添加后在终端执行：CLAUDE_CONFIG_DIR=<目录> claude 完成该账号登录。"
        case .codex: "添加后在终端执行：CODEX_HOME=<目录> codex login 完成该账号登录。"
        case .antigravity: "添加后在终端执行：ANTIGRAVITY_CONFIG_DIR=<目录> agy 完成该账号登录。"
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
