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
        window.isReleasedWhenClosed = false
        window.center()
        window.makeKeyAndOrderFront(nil)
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
    }
}
