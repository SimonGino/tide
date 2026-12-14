import AppKit
import SwiftUI
import TideCore

private final class TideFloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class MenuBarPanelController: NSObject, NSWindowDelegate {
    private let appState: TideAppState
    private let onOpenSettings: () -> Void
    private let onQuit: () -> Void

    private var statusItem: NSStatusItem?
    private var panel: TideFloatingPanel?
    private var hostingView: NSHostingView<AnyView>?
    private var eventMonitor: Any?
    private var lastResignTime: Date = .distantPast
    private var pinnedTopY: CGFloat?
    private var lastMeasuredHeight: CGFloat?

    init(
        appState: TideAppState,
        onOpenSettings: @escaping () -> Void,
        onQuit: @escaping () -> Void
    ) {
        self.appState = appState
        self.onOpenSettings = onOpenSettings
        self.onQuit = onQuit
        super.init()
        setupStatusItem()
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            let image = NSImage(systemSymbolName: "water.waves", accessibilityDescription: "Tide")
            image?.isTemplate = true
            button.image = image
            button.target = self
            button.action = #selector(togglePanel)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        statusItem = item
    }

    @objc private func togglePanel() {
        if let panel, panel.isVisible {
            closePanel()
            return
        }
        // Prevent reopen immediately after resignKey caused by clicking the status bar button itself.
        if Date().timeIntervalSince(lastResignTime) < 0.2 {
            return
        }
        openPanel()
    }

    func openPanel() {
        let panel = ensurePanel()
        guard let button = statusItem?.button,
              let buttonWindow = button.window else {
            return
        }

        let contentHeight = measureCurrentContentHeight()
        let width = TideTheme.popoverWidth
        let buttonRectInWindow = button.convert(button.bounds, to: nil)
        let buttonRectOnScreen = buttonWindow.convertToScreen(buttonRectInWindow)
        let screenFrame = (buttonWindow.screen ?? NSScreen.main)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        let topY = buttonRectOnScreen.minY - 6
        pinnedTopY = topY

        var originX = buttonRectOnScreen.midX - width / 2
        originX = min(originX, screenFrame.maxX - width - 8)
        originX = max(originX, screenFrame.minX + 8)

        let maxHeight = max(160, screenFrame.height - 40)
        let clampedHeight = min(max(contentHeight, 80), maxHeight)

        let frame = NSRect(
            x: round(originX),
            y: round(topY - clampedHeight),
            width: width,
            height: round(clampedHeight)
        )
        panel.setFrame(frame, display: true)
        panel.invalidateShadow()
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        installOutsideClickMonitor()
    }

    func closePanel() {
        removeOutsideClickMonitor()
        panel?.orderOut(nil)
        pinnedTopY = nil
    }

    func updateContentHeight(_ rawHeight: CGFloat) {
        guard rawHeight.isFinite, rawHeight > 20 else { return }
        lastMeasuredHeight = ceil(rawHeight)
        guard let panel else { return }
        let screenHeight = (panel.screen ?? NSScreen.main)?.visibleFrame.height ?? 900
        let targetHeight = round(min(max(ceil(rawHeight), 80), max(160, screenHeight - 40)))
        guard abs(panel.frame.height - targetHeight) >= 0.5 else { return }

        let anchorTopY = pinnedTopY ?? panel.frame.maxY
        let newFrame = NSRect(
            x: panel.frame.origin.x,
            y: round(anchorTopY - targetHeight),
            width: TideTheme.popoverWidth,
            height: targetHeight
        )
        panel.setFrame(newFrame, display: true, animate: false)
        panel.invalidateShadow()
    }

    private func ensurePanel() -> TideFloatingPanel {
        if let existing = panel {
            return existing
        }

        let created = TideFloatingPanel(
            contentRect: NSRect(x: 0, y: 0, width: TideTheme.popoverWidth, height: 180),
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        created.isOpaque = false
        created.backgroundColor = .clear
        created.hasShadow = true
        created.level = .statusBar
        created.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        created.hidesOnDeactivate = false
        created.isMovable = false
        created.delegate = self

        let visualEffect = NSVisualEffectView()
        visualEffect.material = .popover
        visualEffect.blendingMode = .behindWindow
        visualEffect.state = .active
        visualEffect.wantsLayer = true
        visualEffect.layer?.cornerRadius = 16
        visualEffect.layer?.masksToBounds = true
        visualEffect.translatesAutoresizingMaskIntoConstraints = true
        visualEffect.autoresizingMask = [.width, .height]

        let rootView = AnyView(
            PanelRootView(
                appState: appState,
                onHeightChange: { [weak self] height in
                    self?.updateContentHeight(height)
                },
                onOpenSettings: { [weak self] in
                    self?.closePanel()
                    self?.onOpenSettings()
                },
                onQuit: onQuit
            )
        )

        let host = NSHostingView(rootView: rootView)
        host.sizingOptions = []
        host.translatesAutoresizingMaskIntoConstraints = false
        visualEffect.addSubview(host)

        NSLayoutConstraint.activate([
            host.topAnchor.constraint(equalTo: visualEffect.topAnchor),
            host.leadingAnchor.constraint(equalTo: visualEffect.leadingAnchor),
            host.trailingAnchor.constraint(equalTo: visualEffect.trailingAnchor),
            host.bottomAnchor.constraint(equalTo: visualEffect.bottomAnchor)
        ])

        created.contentView = visualEffect
        self.hostingView = host
        self.panel = created
        return created
    }

    private func measureCurrentContentHeight() -> CGFloat {
        if let lastMeasuredHeight, lastMeasuredHeight > 20 {
            return lastMeasuredHeight
        }
        guard let host = hostingView else { return 180 }
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize
        return size.height > 20 ? ceil(size.height) : 180
    }

    private func installOutsideClickMonitor() {
        removeOutsideClickMonitor()
        eventMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in
                self?.closePanel()
            }
        }
    }

    private func removeOutsideClickMonitor() {
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
            eventMonitor = nil
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        lastResignTime = Date()
        closePanel()
    }
}

private struct PanelRootView: View {
    @Bindable var appState: TideAppState
    let onHeightChange: (CGFloat) -> Void
    let onOpenSettings: () -> Void
    let onQuit: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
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
            onOpenSettings: onOpenSettings,
            onQuit: onQuit
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    colorScheme == .dark
                        ? Color.white.opacity(0.14)
                        : Color.black.opacity(0.08),
                    lineWidth: 0.5
                )
        )
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.height
        } action: { newHeight in
            onHeightChange(newHeight)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onKeyPress(.escape) {
            NSApp.keyWindow?.orderOut(nil)
            return .handled
        }
    }
}
