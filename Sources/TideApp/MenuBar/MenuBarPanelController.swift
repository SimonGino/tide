import AppKit
import Observation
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
final class MenuBarPanelController: NSObject, NSPopoverDelegate, NSMenuDelegate {
    private let appState: TideAppState
    private let onBeforeOpenPopover: () -> Void
    private let onAfterClosePopover: () -> Void
    private let onResumeBrowserLogin: () -> Void
    private let onOpenSettings: () -> Void
    private let onOpenAbout: () -> Void
    private let onQuit: () -> Void

    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var hostingController: NSHostingController<AnyView>?
    private var toggleGate = PanelToggleGate()
    private var cellHitRanges: [MenuBarStatusImageRenderer.HitRange] = []

    init(
        appState: TideAppState,
        onBeforeOpenPopover: @escaping () -> Void,
        onAfterClosePopover: @escaping () -> Void,
        onResumeBrowserLogin: @escaping () -> Void,
        onOpenSettings: @escaping () -> Void,
        onOpenAbout: @escaping () -> Void,
        onQuit: @escaping () -> Void
    ) {
        self.appState = appState
        self.onBeforeOpenPopover = onBeforeOpenPopover
        self.onAfterClosePopover = onAfterClosePopover
        self.onResumeBrowserLogin = onResumeBrowserLogin
        self.onOpenSettings = onOpenSettings
        self.onOpenAbout = onOpenAbout
        self.onQuit = onQuit
        super.init()
        setupStatusItem()
        startObservingMenuBarBadge()
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.imageScaling = .scaleNone
            button.imagePosition = .imageOnly
            button.target = self
            button.action = #selector(handleStatusItemClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        statusItem = item
    }

    static func loadMenuBarIcon() -> NSImage? {
        if let url = Bundle.module.url(
            forResource: "tide-wave",
            withExtension: "svg",
            subdirectory: "MenuBarIcon"
        ),
           let image = NSImage(contentsOf: url) {
            image.size = NSSize(width: 19, height: 19)
            image.isTemplate = true
            image.accessibilityDescription = "Tide"
            return image
        }
        let fallback = NSImage(systemSymbolName: "water.waves", accessibilityDescription: "Tide")
        fallback?.isTemplate = true
        return fallback
    }

    private func startObservingMenuBarBadge() {
        withObservationTracking {
            applyMenuBarPresentation(
                appState.menuBarQuotaPresentation,
                showLogos: appState.preferences.menuBarShowLogos,
                showAppIcon: appState.preferences.menuBarShowAppIcon
            )
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.startObservingMenuBarBadge()
            }
        }
    }

    private func applyMenuBarPresentation(
        _ presentation: MenuBarQuotaPresentation, showLogos: Bool, showAppIcon: Bool
    ) {
        guard let statusItem, let button = statusItem.button else { return }
        button.toolTip = presentation.tooltip
        guard !presentation.cells.isEmpty else {
            cellHitRanges = []
            statusItem.length = NSStatusItem.squareLength
            button.image = Self.loadMenuBarIcon()
            return
        }
        let rendered = MenuBarStatusImageRenderer.render(
            cells: presentation.cells, showLogos: showLogos, showAppIcon: showAppIcon
        )
        cellHitRanges = rendered.cellHitRanges
        statusItem.length = NSStatusItem.variableLength
        button.image = rendered.image
    }

    private func clickedCell() -> MenuBarQuotaCell? {
        guard let event = NSApp.currentEvent, event.type == .leftMouseUp,
              let button = statusItem?.button, let image = button.image else { return nil }
        let x = button.convert(event.locationInWindow, from: nil).x - (button.bounds.midX - image.size.width / 2)
        return cellHitRanges.first { $0.range.contains(x) }?.cell
    }

    private static func isSecondaryClick(_ event: NSEvent?) -> Bool {
        guard let event else { return false }
        switch event.type {
        case .rightMouseUp, .rightMouseDown:
            return true
        case .leftMouseUp, .leftMouseDown:
            return event.modifierFlags.contains(.control)
        default:
            return false
        }
    }

    @objc private func handleStatusItemClick(_ sender: Any?) {
        guard statusItem?.menu == nil else { return }

        if Self.isSecondaryClick(NSApp.currentEvent) {
            if popover?.isShown == true {
                popover?.performClose(nil)
            }
            toggleGate.clearSuppression()
            showContextMenu()
            return
        }

        if appState.activeBrowserLogin?.isInProgress == true {
            if popover?.isShown == true {
                popover?.performClose(sender)
            }
            toggleGate.clearSuppression()
            onResumeBrowserLogin()
            return
        }

        guard !toggleGate.consumeSuppression() else { return }

        if popover?.isShown == true {
            popover?.performClose(sender)
        } else {
            if let cell = clickedCell() {
                appState.focusAccountFromMenuBar(provider: cell.provider, accountID: cell.accountID)
            }
            openPopover()
        }
    }

    private func showContextMenu() {
        guard let statusItem, let button = statusItem.button else { return }
        let menu = buildContextMenu()
        menu.delegate = self
        statusItem.menu = menu
        button.performClick(nil)
    }

    private func buildContextMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false

        let refreshItem = NSMenuItem(
            title: appState.isRefreshing ? "正在刷新…" : "立即刷新",
            action: #selector(handleMenuRefresh(_:)),
            keyEquivalent: "r"
        )
        refreshItem.target = self
        refreshItem.isEnabled = !appState.isRefreshing
        refreshItem.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: nil)
        menu.addItem(refreshItem)

        let toggle = NSMenuItem(
            title: appState.preferences.quotaDisplayMode == .remaining ? "切换为已用额度" : "切换为剩余额度",
            action: #selector(handleMenuToggleQuotaMode), keyEquivalent: ""
        )
        toggle.target = self
        toggle.image = NSImage(systemSymbolName: "arrow.left.arrow.right", accessibilityDescription: nil)
        menu.addItem(toggle)

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(
            title: "设置…",
            action: #selector(handleMenuOpenSettings(_:)),
            keyEquivalent: ","
        )
        settingsItem.target = self
        settingsItem.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)
        menu.addItem(settingsItem)

        let aboutItem = NSMenuItem(
            title: "关于 Tide",
            action: #selector(handleMenuOpenAbout(_:)),
            keyEquivalent: ""
        )
        aboutItem.target = self
        aboutItem.image = NSImage(systemSymbolName: "info.circle", accessibilityDescription: nil)
        menu.addItem(aboutItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: "退出 Tide",
            action: #selector(handleMenuQuit(_:)),
            keyEquivalent: "q"
        )
        quitItem.target = self
        quitItem.image = NSImage(systemSymbolName: "power", accessibilityDescription: nil)
        menu.addItem(quitItem)

        return menu
    }

    @objc private func handleMenuToggleQuotaMode() {
        appState.toggleQuotaDisplayMode()
    }

    @objc private func handleMenuRefresh(_ sender: Any?) {
        Task { await appState.refreshNow(manual: true) }
    }

    @objc private func handleMenuOpenSettings(_ sender: Any?) {
        onOpenSettings()
    }

    @objc private func handleMenuOpenAbout(_ sender: Any?) {
        onOpenAbout()
    }

    @objc private func handleMenuQuit(_ sender: Any?) {
        onQuit()
    }

    func menuDidClose(_ menu: NSMenu) {
        if statusItem?.menu === menu {
            statusItem?.menu = nil
        }
    }

    func openPopover() {
        guard let button = statusItem?.button else { return }

        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
        self.popover = popover

        // Hide any background settings/about windows before activating so clicking the menu bar icon
        // does not pull unrelated windows in front of the user's current workspace.
        onBeforeOpenPopover()
        appState.refreshPopoverObservability()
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
            self?.onAfterClosePopover()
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
            multiAccountLayout: appState.preferences.multiAccountLayout,
            quotaDisplayMode: appState.preferences.quotaDisplayMode,
            lowThresholdPercent: appState.preferences.lowThresholdPercent,
            isRefreshing: appState.isRefreshing,
            lastUpdated: appState.lastUpdated,
            now: Date(),
            enablesScrollOverflow: true,
            expandedAccountIDs: appState.preferences.expandedAccountIDs,
            focusedAccountID: appState.focusedAccountID,
            onToggleExpandAccount: appState.toggleAccountExpanded,
            onToggleQuotaDisplayMode: appState.toggleQuotaDisplayMode,
            onSelectAccount: { provider, id in
                appState.selectAccount(provider: provider, id: id)
            },
            onRefresh: {
                Task { await appState.refreshNow(manual: true) }
            },
            onRefreshAccount: { accountID in
                Task { await appState.refreshAccount(id: accountID) }
            },
            onOpenSettings: onOpenSettings,
            onQuit: onQuit,
            onNaturalHeightChange: onHeightChange,
            popoverTab: appState.popoverTab,
            onSelectTab: { appState.popoverTab = $0 },
            onPollRoutingIncremental: { await appState.refreshPopoverRoutingIncremental() },
            routing: appState.recentRouting,
            todayOverview: appState.todayOverviewSummary,
            todayTopModels: appState.todayTopModels,
            todayMismatchCount: appState.todayMismatchCount,
            todayReroutedCount: appState.todayReroutedCount,
            dailyBudgetUSD: appState.popoverDailyBudgetUSD,
            isDemoMode: appState.isDemoMode
        )
        .onChange(of: appState.popoverTab) { _, newTab in
            if newTab != .quotas {
                appState.refreshPopoverObservability()
            }
        }
    }
}
