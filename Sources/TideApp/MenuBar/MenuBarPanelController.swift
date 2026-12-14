import AppKit
import SwiftUI
import TideCore

private struct PanelToggleGate {
    private(set) var suppressesNextToggle = false

    mutating func panelDidClose() {
        suppressesNextToggle = true
    }

    mutating func consumeSuppression() -> Bool {
        guard suppressesNextToggle else { return false }
        suppressesNextToggle = false
        return true
    }

    mutating func clearSuppression() {
        suppressesNextToggle = false
    }
}

@MainActor
final class MenuBarPanelController: NSObject, NSPopoverDelegate {
    private let appState: TideAppState
    private let onOpenSettings: () -> Void
    private let onQuit: () -> Void

    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var hostingController: NSHostingController<AnyView>?
    private var toggleGate = PanelToggleGate()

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
            button.action = #selector(togglePopover(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        statusItem = item
    }

    @objc private func togglePopover(_ sender: Any?) {
        guard !toggleGate.consumeSuppression() else { return }

        if popover?.isShown == true {
            popover?.performClose(sender)
        } else {
            openPopover()
        }
    }

    func openPopover() {
        guard let button = statusItem?.button else { return }

        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
        self.popover = popover

        // Activate first so Liquid Glass / vibrancy resolves its active appearance for LSUIElement apps.
        NSApp.activate(ignoringOtherApps: true)

        let rootView = AnyView(
            PopoverRootView(
                appState: appState,
                onHeightChange: { [weak self] height in
                    self?.updatePopoverHeight(height)
                },
                onOpenSettings: { [weak self] in
                    self?.popover?.performClose(nil)
                    self?.onOpenSettings()
                },
                onQuit: onQuit
            )
        )

        let host = NSHostingController(rootView: rootView)
        host.sizingOptions = [.preferredContentSize]
        let measured = host.sizeThatFits(
            in: NSSize(width: TideTheme.popoverWidth, height: .greatestFiniteMagnitude)
        )
        let initialSize = clampedSize(for: measured.height)
        host.preferredContentSize = initialSize
        popover.contentViewController = host
        popover.contentSize = initialSize
        self.hostingController = host

        popover.show(
            relativeTo: button.bounds,
            of: button,
            preferredEdge: .minY
        )
        popover.contentViewController?.view.window?.makeKey()
    }

    func updatePopoverHeight(_ rawHeight: CGFloat) {
        guard rawHeight.isFinite, rawHeight > 20, let popover, popover.isShown else { return }
        let targetSize = clampedSize(for: rawHeight)
        guard abs(popover.contentSize.height - targetSize.height) >= 1.0 else { return }
        hostingController?.preferredContentSize = targetSize
        popover.contentSize = targetSize
    }

    private func clampedSize(for rawHeight: CGFloat) -> NSSize {
        let screenHeight = (statusItem?.button?.window?.screen ?? NSScreen.main)?.visibleFrame.height ?? 900
        let maxHeight = max(200, screenHeight - 60)
        let clamped = ceil(min(max(rawHeight, 80), maxHeight))
        return NSSize(width: TideTheme.popoverWidth, height: clamped)
    }

    func popoverDidClose(_ notification: Notification) {
        guard let closed = notification.object as? NSPopover, closed === popover else { return }
        toggleGate.panelDidClose()
        popover?.delegate = nil
        popover?.contentViewController = nil
        popover = nil
        hostingController = nil
        DispatchQueue.main.async { [weak self] in
            self?.toggleGate.clearSuppression()
        }
    }
}

private struct PopoverRootView: View {
    @Bindable var appState: TideAppState
    let onHeightChange: (CGFloat) -> Void
    let onOpenSettings: () -> Void
    let onQuit: () -> Void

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
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.height
        } action: { newHeight in
            onHeightChange(newHeight)
        }
    }
}
