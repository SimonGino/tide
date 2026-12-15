import SwiftUI
import TideModels
import UIKit
import WidgetKit

struct SettingsView: View {
    @Bindable var store: TideIOSStore
    @State private var copiedWidgetPairing = false
    @State private var importFeedback: String?
    @State private var isShowingScanner = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button {
                        isShowingScanner = true
                    } label: {
                        Label("扫码配对 Mac（推荐）", systemImage: "qrcode.viewfinder")
                            .font(.body.weight(.semibold))
                    }

                    TextField("http://192.168.x.x:18421 或 http://100.x.x.x:18421", text: $store.serverURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .font(.system(.body, design: .monospaced))

                    SecureField("配对 Token（tide_...）", text: $store.bearerToken)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.system(.body, design: .monospaced))

                    HStack {
                        Button("测试连接") {
                            Task { await store.testConnection() }
                        }
                        Spacer()
                        Button("从剪贴板导入配对码") {
                            if let text = UIPasteboard.general.string,
                               store.applyPairingString(text) {
                                importFeedback = "已导入配置，正在测试连接…"
                                Task { await store.testConnection() }
                            } else {
                                importFeedback = "剪贴板中未找到有效配对码。"
                            }
                        }
                        .font(.footnote)
                    }

                    if let status = store.connectionTestMessage {
                        Text(status)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if let feedback = importFeedback {
                        Text(feedback)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Mac 远程服务")
                } footer: {
                    Text("在 Mac 端 Tide「网络与隐私」开启只读 API 服务，扫码或填入局域网 / Tailscale / ZeroTier / WireGuard 等组网地址与配对 Token 即可连接。Token 安全保存于 iOS Keychain。")
                }

                Section {
                    Button {
                        WidgetCenter.shared.reloadAllTimelines()
                        copiedWidgetPairing = true
                        Task { @MainActor in
                            try? await Task.sleep(for: .seconds(1.8))
                            copiedWidgetPairing = false
                        }
                    } label: {
                        Label(
                            copiedWidgetPairing ? "已触发小组件刷新" : "立即刷新小组件",
                            systemImage: copiedWidgetPairing ? "checkmark.circle.fill" : "arrow.triangle.2.circlepath"
                        )
                    }
                    .disabled(!store.isConfigured)
                } header: {
                    Text("锁屏 / 主屏小组件")
                } footer: {
                    Text("在 App 中完成扫码配对后，小组件通过共享 Keychain 自动同步连接，无需再手动配置配对码；长按小组件可切换币种与显示口径。")
                }

                Section("显示偏好") {
                    Picker("币种", selection: $store.currency) {
                        Text("美元 (USD $)").tag(CurrencyMode.usd)
                        Text("人民币 (CNY ¥)").tag(CurrencyMode.cny)
                    }

                    Picker("配额进度口径", selection: $store.quotaDisplayMode) {
                        Text("剩余百分比").tag(QuotaDisplayMode.remaining)
                        Text("已用百分比").tag(QuotaDisplayMode.used)
                    }

                    Picker("低余量警告阈值", selection: $store.lowThresholdPercent) {
                        ForEach([5.0, 10.0, 15.0, 20.0, 25.0, 30.0], id: \.self) { value in
                            Text("\(Int(value))%").tag(value)
                        }
                    }
                }

                Section {
                    Toggle("本机低余量兜底通知", isOn: $store.localNotificationsEnabled)
                } header: {
                    Text("通知告警")
                } footer: {
                    Text("App 前台或后台刷新检测到低余量时发送本地通知。如需实时秒推，建议在 Mac 端 Tide 设置中配置 Bark / Webhook 推送。")
                }

                Section("离线缓存") {
                    HStack {
                        Text("上次同步")
                        Spacer()
                        Text(store.lastSyncedAt.map { QuotaFormatter.relativeUpdatedString(from: $0, now: Date()) } ?? "从未同步")
                            .foregroundStyle(.secondary)
                    }

                    Button("清除本地缓存", role: .destructive) {
                        store.clearCache()
                    }
                }
            }
            .navigationTitle("设置")
            .sheet(isPresented: $isShowingScanner) {
                QRScannerSheet { config in
                    store.serverURL = config.baseURL
                    store.bearerToken = config.token
                    importFeedback = "扫码成功，正在连接 Mac…"
                    Task {
                        await store.testConnection()
                        await store.refreshAll()
                    }
                }
            }
        }
    }
}
