import Foundation

public enum MenuBarQuotaSlot: RawRepresentable, Codable, Hashable, Sendable {
    case tightest
    case providerActive(ProviderID)
    case account(UUID)

    public static let limit = 4

    public var rawValue: String {
        switch self {
        case .tightest: "tightest"
        case .providerActive(let provider): "provider:\(provider.rawValue)"
        case .account(let id): "account:\(id.uuidString)"
        }
    }

    public init?(rawValue: String) {
        if rawValue == "tightest" {
            self = .tightest
        } else if rawValue.hasPrefix("provider:"),
                  let provider = ProviderID(rawValue: String(rawValue.dropFirst("provider:".count))) {
            self = .providerActive(provider)
        } else if rawValue.hasPrefix("account:"),
                  let id = UUID(uuidString: String(rawValue.dropFirst("account:".count))) {
            self = .account(id)
        } else {
            return nil
        }
    }

    static func sanitized(_ slots: [Self]) -> [Self] {
        var result: [Self] = []
        for slot in slots where !result.contains(slot) {
            result.append(slot)
            if result.count == limit { break }
        }
        return result
    }
}

extension MenuBarQuotaDisplay {
    var slots: [MenuBarQuotaSlot] {
        switch self {
        case .off: []
        case .tightest: [.tightest]
        case .account(let id): [.account(id)]
        }
    }

    init(slots: [MenuBarQuotaSlot]) {
        guard slots.count == 1 else { self = .off; return }
        switch slots[0] {
        case .tightest: self = .tightest
        case .account(let id): self = .account(id)
        case .providerActive: self = .off
        }
    }
}

public struct MenuBarQuotaCell: Equatable, Sendable {
    public var id: String { slot.rawValue }
    public let slot: MenuBarQuotaSlot
    public let provider: ProviderID?
    public let accountID: UUID?
    public let accountAlias: String?
    public let rows: [String]
    public let rowIsLow: [Bool]
    public let isLow: Bool
    public let tooltipBlock: String
}

public struct MenuBarQuotaPresentation: Equatable, Sendable {
    public let cells: [MenuBarQuotaCell]
    public let tooltip: String
}

extension MenuBarQuotaResolver {
    /// Shared by compact account rows and menu bar cells. Never mix two Antigravity pools.
    public static func primaryWindows(for account: AccountSnapshot) -> [QuotaWindow] {
        var windows = account.windows
        if account.provider == .antigravity,
           let tightest = windows.min(by: { $0.remainingPercent < $1.remainingPercent }),
           let separator = tightest.label.range(of: " · ", options: .backwards) {
            let prefix = tightest.label[..<separator.upperBound]
            windows = windows.filter { $0.label.hasPrefix(prefix) }
        }
        func window(_ label: String) -> QuotaWindow? {
            windows.first { $0.label == label || $0.label.hasSuffix(" · \(label)") }
        }
        if let short = window("5h"), let weekly = window("7d") { return [short, weekly] }
        return Array(windows.prefix(2))
    }

    public static func resolveCells(
        slots: [MenuBarQuotaSlot],
        snapshots: [AccountSnapshot],
        selectedAccountByProvider: [ProviderID: UUID],
        displayMode: QuotaDisplayMode,
        lowThresholdPercent: Double,
        hideUnconfiguredAccounts: Bool,
        now: Date = Date()
    ) -> MenuBarQuotaPresentation {
        let visible = snapshots.filter {
            !$0.windows.isEmpty && !$0.shouldHideInPopover(hideUnconfigured: hideUnconfiguredAccounts)
        }
        func resolveAccount(_ slot: MenuBarQuotaSlot) -> AccountSnapshot? {
            switch slot {
            case .tightest:
                return visible.min { ($0.tightestPercent ?? .infinity) < ($1.tightestPercent ?? .infinity) }
            case .providerActive(let provider):
                let group = ProviderGroup(provider: provider, accounts: visible.filter { $0.provider == provider })
                return group.resolvedSelectedAccount(selectedID: selectedAccountByProvider[provider])
            case .account(let id):
                return snapshots.first { $0.accountID == id && !$0.windows.isEmpty }
            }
        }
        func percent(_ remaining: Double) -> String {
            QuotaFormatter.percentString(displayMode.displayedPercent(fromRemaining: remaining))
        }
        let cells = MenuBarQuotaSlot.sanitized(slots).compactMap { slot -> MenuBarQuotaCell? in
            guard let account = resolveAccount(slot), let minimum = account.tightestPercent else { return nil }
            let values = slot == .tightest ? [minimum] : primaryWindows(for: account).map(\.remainingPercent)
            let alias = account.alias.isEmpty ? "默认" : account.alias
            let header = (slot == .tightest ? "最低额度 · " : "") + "\(account.provider.displayName) · \(alias)"
            let lines = account.windows.map { window in
                var line = "\(window.label) \(percent(window.remainingPercent)) \(displayMode == .used ? "已用" : "剩余")"
                if let reset = window.resetsAt, let wait = QuotaFormatter.resetCountdown(from: now, to: reset) {
                    line += reset <= now ? " · 即将重置" : " · \(wait)后重置"
                }
                return line
            }
            let rowLowFlags = values.map { $0 <= lowThresholdPercent }
            return MenuBarQuotaCell(
                slot: slot, provider: account.provider, accountID: account.accountID, accountAlias: alias,
                rows: values.map(percent), rowIsLow: rowLowFlags, isLow: rowLowFlags.contains(true),
                tooltipBlock: ([header] + lines).joined(separator: "\n")
            )
        }
        return MenuBarQuotaPresentation(
            cells: cells, tooltip: cells.isEmpty ? "Tide" : cells.map(\.tooltipBlock).joined(separator: "\n\n")
        )
    }
}
