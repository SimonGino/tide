import AppKit
import SwiftUI
import TideCore

@main
struct TideApp: App {
    @State private var appState: TideAppState
    @Environment(\.openWindow) private var openWindow

    init() {
        let args = CommandLine.arguments
        if let idx = args.firstIndex(of: "--render-preview"), idx + 1 < args.count {
            let outputDir = args[idx + 1]
            MainActor.assumeIsolated {
                Self.renderPreviewImages(to: outputDir)
            }
            Foundation.exit(0)
        }
        let isDemo = args.contains("--demo")
        _appState = State(initialValue: TideAppState(demoMode: isDemo))
    }

    var body: some Scene {
        MenuBarExtra {
            PopoverContentView(
                groups: appState.visibleProviderGroups,
                selectedAccountByProvider: appState.preferences.selectedAccountByProvider,
                lowThresholdPercent: appState.preferences.lowThresholdPercent,
                isRefreshing: appState.isRefreshing,
                lastUpdated: appState.lastUpdated,
                now: Date(),
                onSelectAccount: { provider, id in
                    appState.selectAccount(provider: provider, id: id)
                },
                onRefresh: {
                    Task { await appState.refreshNow(manual: true) }
                },
                onOpenSettings: {
                    NSApp.activate(ignoringOtherApps: true)
                    openWindow(id: "settings")
                },
                onQuit: {
                    NSApp.terminate(nil)
                }
            )
            .onAppear {
                Task { await appState.bootstrapIfNeeded() }
            }
        } label: {
            Image(systemName: "water.waves")
                .accessibilityLabel("Tide")
        }
        .menuBarExtraStyle(.window)

        Window("Tide 设置", id: "settings") {
            SettingsView(appState: appState)
        }
        .windowResizability(.contentSize)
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
