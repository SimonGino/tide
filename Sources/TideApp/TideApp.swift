import AppKit
import SwiftUI
import TideCore

@MainActor
final class TideAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var appState: TideAppState?
    private var menuBarController: MenuBarPanelController?
    private var settingsWindow: NSWindow?
    private var aboutWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        let isDemo = CommandLine.arguments.contains("--demo")
        let state = TideAppState(demoMode: isDemo)
        self.appState = state

        self.menuBarController = MenuBarPanelController(
            appState: state,
            onBeforeOpenPopover: { [weak self] in
                self?.prepareForPopoverOpen()
            },
            onAfterClosePopover: { [weak self] in
                self?.syncActivationPolicy()
            },
            onResumeBrowserLogin: { [weak self] in
                self?.openSettingsWindow(tab: .accounts, focusVerificationCode: true)
            },
            onOpenSettings: { [weak self] in
                let focusLogin = state.activeBrowserLogin?.isInProgress == true
                self?.openSettingsWindow(
                    tab: focusLogin ? .accounts : nil,
                    focusVerificationCode: focusLogin
                )
            },
            onOpenAbout: { [weak self] in
                self?.openAboutWindow()
            },
            onQuit: {
                NSApp.terminate(nil)
            }
        )
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if let settingsWindow, settingsWindow.isVisible || settingsWindow.isMiniaturized {
            let focusLogin = appState?.activeBrowserLogin?.isInProgress == true
            openSettingsWindow(
                tab: focusLogin ? .accounts : nil,
                focusVerificationCode: focusLogin
            )
            return false
        }
        if let aboutWindow, aboutWindow.isVisible || aboutWindow.isMiniaturized {
            openAboutWindow()
            return false
        }
        return true
    }

    func windowWillClose(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in
            self?.syncActivationPolicy()
        }
    }

    func windowDidBecomeKey(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              window === settingsWindow,
              let appState,
              appState.activeBrowserLogin?.isAwaitingCodeInput == true else {
            return
        }
        appState.requestSettingsFocus(tab: .accounts, focusVerificationCode: true)
    }

    private var hasOpenStandardWindow: Bool {
        let settingsOpen = (settingsWindow?.isVisible == true) || (settingsWindow?.isMiniaturized == true)
        let aboutOpen = (aboutWindow?.isVisible == true) || (aboutWindow?.isMiniaturized == true)
        return settingsOpen || aboutOpen
    }

    private func syncActivationPolicy() {
        let desired: NSApplication.ActivationPolicy = hasOpenStandardWindow ? .regular : .accessory
        if NSApp.activationPolicy() != desired {
            NSApp.setActivationPolicy(desired)
        }
    }

    private func prepareForPopoverOpen() {
        let userIsInStandardWindow = NSApp.isActive && (
            settingsWindow?.isKeyWindow == true || aboutWindow?.isKeyWindow == true
        )
        guard !userIsInStandardWindow else { return }

        if let settingsWindow, settingsWindow.isVisible {
            settingsWindow.orderOut(nil)
        }
        if let aboutWindow, aboutWindow.isVisible {
            aboutWindow.orderOut(nil)
        }
    }

    private func promoteStandardWindow(_ window: NSWindow, keepFirstResponder: Bool = false) {
        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }
        if window.isMiniaturized {
            window.deminiaturize(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        if !keepFirstResponder {
            window.makeFirstResponder(nil)
        }
    }

    private func openAboutWindow() {
        let window: NSWindow
        if let existing = aboutWindow {
            window = existing
        } else {
            let hosting = NSHostingController(rootView: AboutView())
            let created = NSWindow(contentViewController: hosting)
            created.title = "关于 Tide"
            created.styleMask = [.titled, .closable]
            created.titleVisibility = .visible
            created.titlebarAppearsTransparent = false
            created.isReleasedWhenClosed = false
            created.delegate = self
            created.setContentSize(NSSize(width: 300, height: 240))
            created.center()
            self.aboutWindow = created
            window = created
        }

        promoteStandardWindow(window)
        DispatchQueue.main.async {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
        }
    }

    private func openSettingsWindow(tab: SettingsTab? = nil, focusVerificationCode: Bool = false) {
        guard let appState else { return }
        if let tab {
            appState.requestSettingsFocus(tab: tab, focusVerificationCode: focusVerificationCode)
        }

        let window: NSWindow
        if let existing = settingsWindow {
            window = existing
        } else {
            let hosting = NSHostingController(rootView: SettingsView(appState: appState))
            let created = NSWindow(contentViewController: hosting)
            created.title = "Tide 设置"
            created.styleMask = [.titled, .closable, .miniaturizable]
            created.titleVisibility = .visible
            created.titlebarAppearsTransparent = false
            created.isReleasedWhenClosed = false
            created.delegate = self
            created.setContentSize(NSSize(width: 620, height: 540))
            created.center()
            self.settingsWindow = created
            window = created
        }

        promoteStandardWindow(window, keepFirstResponder: focusVerificationCode)
        DispatchQueue.main.async { [weak appState] in
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            if let tab, focusVerificationCode {
                appState?.requestSettingsFocus(tab: tab, focusVerificationCode: true)
            }
        }
    }
}

@main
struct TideApp: App {
    @NSApplicationDelegateAdaptor(TideAppDelegate.self) private var appDelegate

    init() {
        let args = CommandLine.arguments
        if let idx = args.firstIndex(of: "--render-preview"), idx + 1 < args.count {
            let outputDir = args[idx + 1]
            MainActor.assumeIsolated {
                Self.renderPreviewImages(to: outputDir)
            }
            Foundation.exit(0)
        }
    }

    var body: some Scene {
        Settings {
            EmptyView()
        }
    }

    @MainActor
    private static func renderPreviewImages(to dirPath: String) {
        _ = NSApplication.shared
        let now = Date()
        let snapshots = PreviewFixtures.multiAccountSnapshots(now: now)
        let overflow = PreviewFixtures.overflowSnapshots(now: now)
        let dirURL = URL(fileURLWithPath: dirPath)
        try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)

        for (name, scheme, layout) in [
            ("popover-light.png", ColorScheme.light, MultiAccountLayoutStyle.stacked),
            ("popover-dark.png", .dark, .stacked),
            ("popover-compact-light.png", .light, .compact),
            ("popover-compact-dark.png", .dark, .compact),
            ("popover-pills-overflow-light.png", .light, .pills)
        ] {
            let bg = scheme == .light ? Color(white: 0.985) : Color(red: 0.13, green: 0.14, blue: 0.16)
            let source = layout == .stacked ? snapshots : overflow
            let groups = ProviderID.allCases.map { p in
                ProviderGroup(provider: p, accounts: source.filter { $0.provider == p })
            }
            let view = PopoverContentView(
                groups: groups,
                selectedAccountByProvider: [:],
                multiAccountLayout: layout,
                lowThresholdPercent: 15.0,
                isRefreshing: false,
                lastUpdated: now,
                now: now,
                onSelectAccount: { _, _ in },
                onRefresh: {},
                onOpenSettings: {},
                onQuit: {}
            )
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(bg)
                    .shadow(color: .black.opacity(scheme == .dark ? 0.45 : 0.14), radius: 14, y: 6)
            )
            .padding(20)
            .environment(\.colorScheme, scheme)

            // ImageRenderer omits AppKit-backed scroll views (including overflow pills).
            let host = NSHostingView(rootView: view)
            renderHostedPreview(host, size: host.fittingSize, dark: scheme == .dark, to: dirURL.appendingPathComponent(name))
        }

        // Also render Settings Accounts & General tabs for visual verification.
        let demoState = TideAppState(demoMode: true)
        demoState.preferences.menuBarQuotaSlots = [
            .providerActive(.claude), .providerActive(.codex), .providerActive(.antigravity), .tightest
        ]
        demoState.preferences.multiAccountLayout = .compact
        for dark in [false, true] {
            let name = dark ? "menubar-multislot-dark.png" : "menubar-multislot-light.png"
            let png = MenuBarStatusImageRenderer.renderPNGData(cells: demoState.menuBarQuotaPresentation.cells, dark: dark)
            try? png?.write(to: dirURL.appendingPathComponent(name))
        }
        demoState.preferences.accounts = [
            AccountIdentity(
                id: UUID(uuidString: "11111111-1111-1111-1111-111111111111")!,
                provider: .claude, alias: "主力", source: .systemDefault, isDefaultActive: true, sortOrder: 0
            ),
            AccountIdentity(
                id: UUID(uuidString: "22222222-2222-2222-2222-222222222221")!,
                provider: .antigravity, alias: "默认", source: .systemDefault, isDefaultActive: true, sortOrder: 0
            ),
            AccountIdentity(
                id: UUID(uuidString: "22222222-2222-2222-2222-222222222222")!,
                provider: .antigravity, alias: "备用",
                source: .isolatedProfile(path: "/Users/wqq/Library/Application Support/Tide/profiles/antigravity-A4791FB6"),
                isDefaultActive: false, sortOrder: 1
            ),
            AccountIdentity(
                id: UUID(uuidString: "33333333-3333-3333-3333-333333333331")!,
                provider: .codex, alias: "主力", source: .systemDefault, isDefaultActive: true, sortOrder: 0
            )
        ]
        demoState.snapshots = [
            AccountSnapshot(
                accountID: demoState.preferences.accounts[0].id,
                provider: .claude, alias: "主力", source: .systemDefault,
                state: .unconfigured(hint: "未登录")
            ),
            AccountSnapshot(
                accountID: demoState.preferences.accounts[1].id,
                provider: .antigravity, alias: "默认", source: .systemDefault, isActive: true,
                state: .loaded(QuotaPayload(planBadge: "AI Ultra", windows: [QuotaWindow(id: "g5", label: "Gemini · 5h", remainingPercent: 82)], fetchedAt: now))
            ),
            AccountSnapshot(
                accountID: demoState.preferences.accounts[2].id,
                provider: .antigravity, alias: "备用", source: demoState.preferences.accounts[2].source,
                state: .authExpired(message: "请登录", cached: nil)
            ),
            AccountSnapshot(
                accountID: demoState.preferences.accounts[3].id,
                provider: .codex, alias: "主力", source: .systemDefault,
                state: .unconfigured(hint: "未登录")
            )
        ]
        demoState.activeBrowserLogin = ActiveBrowserLogin(
            accountID: demoState.preferences.accounts[2].id,
            provider: .antigravity,
            alias: "备用",
            phase: .awaitingBrowser(
                url: URL(string: "https://accounts.google.com/o/oauth2/auth?access_type=offline&client_id=884354919052-demo&redirect_uri=https%3A%2F%2Fantigravity.google%2Foauth-callback")!,
                acceptsCode: true,
                deviceCode: nil
            )
        )
        for (name, tab) in [
            ("settings-quota.png", SettingsTab.quota),
            ("settings-accounts.png", SettingsTab.accounts),
            ("settings-network.png", SettingsTab.networkAndPrivacy)
        ] {
            let hosting = NSHostingView(
                rootView: SettingsView(appState: demoState, selectedTab: tab)
            )
            renderHostedPreview(
                hosting, size: NSSize(width: 620, height: 540), dark: false,
                to: dirURL.appendingPathComponent(name)
            )
        }
    }

    @MainActor
    private static func renderHostedPreview(_ hosting: NSView, size: NSSize, dark: Bool, to url: URL) {
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false
        )
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.contentView = hosting
        hosting.frame = NSRect(origin: .zero, size: size)
        window.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.08))
        hosting.layoutSubtreeIfNeeded()
        if let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) {
            hosting.cacheDisplay(in: hosting.bounds, to: rep)
            if let png = rep.representation(using: .png, properties: [:]) {
                try? png.write(to: url)
            }
        }
        window.orderOut(nil)
    }
}
