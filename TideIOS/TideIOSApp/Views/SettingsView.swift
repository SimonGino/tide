import SwiftUI
import TideModels
import UIKit
import WidgetKit

struct SettingsView: View {
    private enum Field: Hashable {
        case serverURL
        case bearerToken
    }

    @Bindable var store: TideIOSStore
    @State private var copiedWidgetPairing = false
    @State private var importFeedback: String?
    @State private var isShowingScanner = false
    @FocusState private var focusedField: Field?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button {
                        dismissKeyboard()
                        isShowingScanner = true
                    } label: {
                        Label("扫码配对 Mac（推荐）", systemImage: "qrcode.viewfinder")
                            .font(.body.weight(.semibold))
                    }

                    TextField("http://192.168.x.x:18421 或 http://100.x.x.x:18421", text: $store.serverURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .submitLabel(store.bearerToken.isEmpty ? .next : .done)
                        .focused($focusedField, equals: .serverURL)
                        .onSubmit {
                            if store.bearerToken.isEmpty {
                                focusedField = .bearerToken
                            } else {
                                dismissKeyboard()
                            }
                        }
                        .font(.system(.body, design: .monospaced))

                    SecureField("配对 Token（tide_...）", text: $store.bearerToken)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .focused($focusedField, equals: .bearerToken)
                        .onSubmit {
                            dismissKeyboard()
                        }
                        .font(.system(.body, design: .monospaced))

                    HStack {
                        Button("测试连接") {
                            dismissKeyboard()
                            Task { await store.testConnection() }
                        }
                        Spacer()
                        Button("从剪贴板导入配对码") {
                            dismissKeyboard()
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
                        dismissKeyboard()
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
                        dismissKeyboard()
                        store.clearCache()
                    }
                }
            }
            .scrollDismissesKeyboard(.immediately)
            .background(
                KeyboardDismissTapInstaller(isEnabled: focusedField != nil) {
                    dismissKeyboard()
                }
            )
            .navigationTitle("设置")
            .toolbar {
                if focusedField != nil {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("完成") {
                            dismissKeyboard()
                        }
                        .fontWeight(.semibold)
                    }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button {
                        dismissKeyboard()
                    } label: {
                        Image(systemName: "keyboard.chevron.compact.down")
                    }
                    .accessibilityLabel("收起键盘")
                }
            }
            .onDisappear {
                dismissKeyboard()
            }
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

    private func dismissKeyboard() {
        focusedField = nil
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}

private struct KeyboardDismissTapInstaller: UIViewRepresentable {
    let isEnabled: Bool
    let onDismiss: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onDismiss: onDismiss)
    }

    func makeUIView(context: Context) -> UIView {
        let view = UIView(frame: .zero)
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.onDismiss = onDismiss
        context.coordinator.update(anchorView: uiView, isEnabled: isEnabled)
    }

    static func dismantleUIView(_ uiView: UIView, coordinator: Coordinator) {
        coordinator.detach()
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var onDismiss: () -> Void
        private weak var attachedView: UIView?
        private var attachTask: Task<Void, Never>?
        private lazy var tapRecognizer: UITapGestureRecognizer = {
            let recognizer = UITapGestureRecognizer(target: self, action: #selector(handleTap))
            recognizer.cancelsTouchesInView = false
            recognizer.delegate = self
            return recognizer
        }()

        init(onDismiss: @escaping () -> Void) {
            self.onDismiss = onDismiss
        }

        func update(anchorView: UIView, isEnabled: Bool) {
            attachIfNeeded(from: anchorView)
            tapRecognizer.isEnabled = isEnabled
        }

        func detach() {
            attachTask?.cancel()
            attachTask = nil
            if let attachedView {
                attachedView.removeGestureRecognizer(tapRecognizer)
                self.attachedView = nil
            }
        }

        private func attachIfNeeded(from anchorView: UIView) {
            attachTask?.cancel()
            attachTask = nil
            guard let targetView = nearestViewControllerView(from: anchorView) else {
                // View may not be in the responder chain yet on initial layout pass;
                // retry on the next runloop turn.
                attachTask = Task { @MainActor [weak self, weak anchorView] in
                    guard let self, let anchorView, !Task.isCancelled else { return }
                    self.attachDirectly(from: anchorView)
                }
                return
            }
            attach(to: targetView)
        }

        private func attachDirectly(from anchorView: UIView) {
            guard let targetView = nearestViewControllerView(from: anchorView) else { return }
            attach(to: targetView)
        }

        private func attach(to targetView: UIView) {
            guard attachedView !== targetView else { return }
            detach()
            targetView.addGestureRecognizer(tapRecognizer)
            attachedView = targetView
        }

        private func nearestViewControllerView(from view: UIView) -> UIView? {
            var responder: UIResponder? = view
            while let current = responder {
                if let vc = current as? UIViewController {
                    return vc.view
                }
                responder = current.next
            }
            return nil
        }

        @objc private func handleTap() {
            onDismiss()
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            var current = touch.view
            while let view = current {
                if view is UITextField || view is UITextView || view is UIControl {
                    return false
                }
                current = view.superview
            }
            return true
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            true
        }
    }
}
