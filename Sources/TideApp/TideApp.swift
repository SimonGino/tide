import AppKit
import SwiftUI
import TideCore

@MainActor
final class TideAppDelegate: NSObject, NSApplicationDelegate {
    private var appState: TideAppState?
    private var menuBarController: MenuBarPanelController?
    private var settingsWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        let isDemo = CommandLine.arguments.contains("--demo")
        let state = TideAppState(demoMode: isDemo)
        self.appState = state

        self.menuBarController = MenuBarPanelController(
            appState: state,
            onOpenSettings: { [weak self] in
                self?.openSettingsWindow()
            },
            onQuit: {
                NSApp.terminate(nil)
            }
        )
    }

    private func openSettingsWindow() {
        guard let appState else { return }
        if let existing = settingsWindow {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let hosting = NSHostingController(rootView: SettingsView(appState: appState))
        let window = NSWindow(contentViewController: hosting)
        window.title = "Tide 设置"
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.titleVisibility = .visible
        window.titlebarAppearsTransparent = false
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 520, height: 520))
        window.center()
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.settingsWindow = window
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
        let groups = ProviderID.allCases.map { p in
            ProviderGroup(provider: p, accounts: snapshots.filter { $0.provider == p })
        }
        let dirURL = URL(fileURLWithPath: dirPath)
        try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)

        for (name, scheme, bg) in [
            ("popover-light.png", ColorScheme.light, Color(white: 0.985)),
            ("popover-dark.png", ColorScheme.dark, Color(red: 0.13, green: 0.14, blue: 0.16))
        ] {
            let view = PopoverContentView(
                groups: groups,
                selectedAccountByProvider: [:],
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

            let renderer = ImageRenderer(content: view)
            renderer.scale = 2.0
            if let nsImage = renderer.nsImage,
               let tiff = nsImage.tiffRepresentation,
               let rep = NSBitmapImageRep(data: tiff),
               let png = rep.representation(using: .png, properties: [:]) {
                try? png.write(to: dirURL.appendingPathComponent(name))
            }
        }

        // Also render Settings Accounts & General tabs for visual verification.
        let demoState = TideAppState(demoMode: true)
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
        for (name, tab) in [("settings-accounts.png", SettingsTab.accounts), ("settings-general.png", SettingsTab.general)] {
            let hosting = NSHostingView(
                rootView: SettingsView(appState: demoState, selectedTab: tab)
            )
            let size = NSSize(width: 520, height: 520)
            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            window.title = "Tide 设置"
            window.appearance = NSAppearance(named: .aqua)
            window.contentView = hosting
            hosting.frame = NSRect(origin: .zero, size: size)
            window.layoutIfNeeded()
            hosting.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.08))
            hosting.layoutSubtreeIfNeeded()
            if let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) {
                hosting.cacheDisplay(in: hosting.bounds, to: rep)
                if let png = rep.representation(using: .png, properties: [:]) {
                    try? png.write(to: dirURL.appendingPathComponent(name))
                }
            }
            window.orderOut(nil)
        }
    }
}
