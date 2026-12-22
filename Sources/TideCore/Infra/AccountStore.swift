import Foundation

public enum MultiAccountLayoutStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    /// Show every account under a provider stacked vertically as separate cards/trays.
    case stacked
    /// Show the current account in full and collapse other accounts to summaries.
    case compact
    /// Keep one compact tray per provider with interactive account pills in the header.
    case pills

    public var id: Self { self }
}

public enum MenuBarQuotaDisplay: Codable, Equatable, Hashable, Sendable {
    case off
    case tightest
    case account(UUID)

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        switch raw {
        case "off":
            self = .off
        case "tightest":
            self = .tightest
        default:
            if raw.hasPrefix("account:"),
               let id = UUID(uuidString: String(raw.dropFirst("account:".count))) {
                self = .account(id)
            } else {
                self = .off
            }
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .off:
            try container.encode("off")
        case .tightest:
            try container.encode("tightest")
        case .account(let id):
            try container.encode("account:\(id.uuidString)")
        }
    }
}

public struct MenuBarQuotaBadge: Equatable, Sendable {
    public let remainingPercent: Double
    public let displayedPercent: Double
    public let text: String
    public let isLow: Bool

    public init(
        remainingPercent: Double,
        displayedPercent: Double,
        text: String,
        isLow: Bool
    ) {
        self.remainingPercent = remainingPercent
        self.displayedPercent = displayedPercent
        self.text = text
        self.isLow = isLow
    }
}

public enum MenuBarQuotaResolver {
    public static func resolve(
        display: MenuBarQuotaDisplay,
        snapshots: [AccountSnapshot],
        displayMode: QuotaDisplayMode,
        lowThresholdPercent: Double,
        hideUnconfiguredAccounts: Bool
    ) -> MenuBarQuotaBadge? {
        let remaining: Double?
        switch display {
        case .off:
            return nil
        case .tightest:
            let visible = snapshots.filter { !$0.shouldHideInPopover(hideUnconfigured: hideUnconfiguredAccounts) }
            remaining = visible.compactMap(\.tightestPercent).min()
        case .account(let accountID):
            remaining = snapshots.first(where: { $0.accountID == accountID })?.tightestPercent
        }

        guard let remaining else { return nil }
        let displayed = displayMode.displayedPercent(fromRemaining: remaining)
        return MenuBarQuotaBadge(
            remainingPercent: remaining,
            displayedPercent: displayed,
            text: QuotaFormatter.percentString(displayed),
            isLow: remaining <= lowThresholdPercent
        )
    }
}

public struct TidePreferences: Codable, Equatable, Sendable {
    public var accounts: [AccountIdentity]
    public var allowClaudeKeychainRead: Bool
    public var hideUnconfiguredAccounts: Bool
    public var multiAccountLayout: MultiAccountLayoutStyle
    // Store the legacy projection for synthesized encoding. Both setters route through slots.
    private var legacyDisplay: MenuBarQuotaDisplay
    public var menuBarQuotaDisplay: MenuBarQuotaDisplay {
        get { legacyDisplay }
        set { menuBarQuotaSlots = newValue.slots }
    }
    public var menuBarQuotaSlots: [MenuBarQuotaSlot] {
        didSet {
            menuBarQuotaSlots = MenuBarQuotaSlot.sanitized(menuBarQuotaSlots)
            legacyDisplay = MenuBarQuotaDisplay(slots: menuBarQuotaSlots)
        }
    }
    public var menuBarShowLogos: Bool
    public var menuBarShowAppIcon: Bool
    public var expandedAccountIDs: [UUID]
    public var quotaDisplayMode: QuotaDisplayMode
    public var autoRefreshEnabled: Bool
    public var lowThresholdPercent: Double
    public var lowQuotaNotificationsEnabled: Bool
    public var refreshIntervalSeconds: Int
    public var proxyMode: ProxyMode
    public var proxyURL: String
    public var selectedAccountByProvider: [ProviderID: UUID]
    public var remoteServerEnabled: Bool
    public var remoteServerPort: Int
    public var remoteServerBindScope: RemoteServerBindScope
    public var webhookAlert: WebhookAlertConfig

    public init(
        accounts: [AccountIdentity] = AccountIdentity.defaultAccounts(),
        allowClaudeKeychainRead: Bool = false,
        hideUnconfiguredAccounts: Bool = true,
        multiAccountLayout: MultiAccountLayoutStyle = .stacked,
        menuBarQuotaDisplay: MenuBarQuotaDisplay = .off,
        menuBarQuotaSlots: [MenuBarQuotaSlot]? = nil,
        menuBarShowLogos: Bool = true,
        menuBarShowAppIcon: Bool = true,
        expandedAccountIDs: [UUID] = [],
        quotaDisplayMode: QuotaDisplayMode = .remaining,
        autoRefreshEnabled: Bool = true,
        lowThresholdPercent: Double = 15.0,
        lowQuotaNotificationsEnabled: Bool = false,
        refreshIntervalSeconds: Int = 300,
        proxyMode: ProxyMode = .system,
        proxyURL: String = "",
        selectedAccountByProvider: [ProviderID: UUID] = [:],
        remoteServerEnabled: Bool = false,
        remoteServerPort: Int = 18421,
        remoteServerBindScope: RemoteServerBindScope = .lanAndMesh,
        webhookAlert: WebhookAlertConfig = WebhookAlertConfig()
    ) {
        self.accounts = accounts
        self.allowClaudeKeychainRead = allowClaudeKeychainRead
        self.hideUnconfiguredAccounts = hideUnconfiguredAccounts
        self.multiAccountLayout = multiAccountLayout
        let slots = MenuBarQuotaSlot.sanitized(menuBarQuotaSlots ?? menuBarQuotaDisplay.slots)
        self.menuBarQuotaSlots = slots
        self.legacyDisplay = MenuBarQuotaDisplay(slots: slots)
        self.menuBarShowLogos = menuBarShowLogos
        self.menuBarShowAppIcon = menuBarShowAppIcon
        self.expandedAccountIDs = expandedAccountIDs
        self.quotaDisplayMode = quotaDisplayMode
        self.autoRefreshEnabled = autoRefreshEnabled
        self.lowThresholdPercent = lowThresholdPercent
        self.lowQuotaNotificationsEnabled = lowQuotaNotificationsEnabled
        self.refreshIntervalSeconds = refreshIntervalSeconds
        self.proxyMode = proxyMode
        self.proxyURL = proxyURL
        self.selectedAccountByProvider = selectedAccountByProvider
        self.remoteServerEnabled = remoteServerEnabled
        self.remoteServerPort = Self.sanitizedPort(remoteServerPort)
        self.remoteServerBindScope = remoteServerBindScope
        self.webhookAlert = webhookAlert
    }

    public static func sanitizedPort(_ raw: Int) -> Int {
        (1024...65535).contains(raw) ? raw : 18421
    }

    enum CodingKeys: String, CodingKey {
        case accounts
        case allowClaudeKeychainRead
        case hideUnconfiguredAccounts
        case multiAccountLayout
        case legacyDisplay = "menuBarQuotaDisplay"
        case menuBarQuotaSlots
        case menuBarShowLogos
        case menuBarShowAppIcon
        case expandedAccountIDs
        case quotaDisplayMode
        case autoRefreshEnabled
        case lowThresholdPercent
        case lowQuotaNotificationsEnabled
        case refreshIntervalSeconds
        case proxyMode
        case proxyURL
        case selectedAccountByProvider
        case remoteServerEnabled
        case remoteServerPort
        case remoteServerBindScope
        case webhookAlert
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.accounts = try container.decodeIfPresent([AccountIdentity].self, forKey: .accounts)
            ?? AccountIdentity.defaultAccounts()
        self.allowClaudeKeychainRead = try container.decodeIfPresent(Bool.self, forKey: .allowClaudeKeychainRead) ?? false
        self.hideUnconfiguredAccounts = try container.decodeIfPresent(Bool.self, forKey: .hideUnconfiguredAccounts) ?? true
        self.multiAccountLayout = try container.decodeIfPresent(MultiAccountLayoutStyle.self, forKey: .multiAccountLayout) ?? .stacked
        let legacy = try container.decodeIfPresent(MenuBarQuotaDisplay.self, forKey: .legacyDisplay) ?? .off
        // Ignore unknown future slot kinds without losing unrelated preferences.
        let rawSlots = try container.decodeIfPresent([String].self, forKey: .menuBarQuotaSlots)
        let slots = MenuBarQuotaSlot.sanitized(rawSlots?.compactMap(MenuBarQuotaSlot.init(rawValue:)) ?? legacy.slots)
        self.menuBarQuotaSlots = slots
        self.legacyDisplay = MenuBarQuotaDisplay(slots: slots)
        self.menuBarShowLogos = try container.decodeIfPresent(Bool.self, forKey: .menuBarShowLogos) ?? true
        self.menuBarShowAppIcon = try container.decodeIfPresent(Bool.self, forKey: .menuBarShowAppIcon) ?? true
        self.expandedAccountIDs = try container.decodeIfPresent([UUID].self, forKey: .expandedAccountIDs) ?? []
        self.quotaDisplayMode = try container.decodeIfPresent(QuotaDisplayMode.self, forKey: .quotaDisplayMode) ?? .remaining
        self.autoRefreshEnabled = try container.decodeIfPresent(Bool.self, forKey: .autoRefreshEnabled) ?? true
        self.lowThresholdPercent = try container.decodeIfPresent(Double.self, forKey: .lowThresholdPercent) ?? 15.0
        self.lowQuotaNotificationsEnabled = try container.decodeIfPresent(Bool.self, forKey: .lowQuotaNotificationsEnabled) ?? false
        self.refreshIntervalSeconds = try container.decodeIfPresent(Int.self, forKey: .refreshIntervalSeconds) ?? 300
        let decodedProxyURL = try container.decodeIfPresent(String.self, forKey: .proxyURL) ?? ""
        self.proxyURL = decodedProxyURL
        if let decodedMode = try container.decodeIfPresent(ProxyMode.self, forKey: .proxyMode) {
            self.proxyMode = decodedMode
        } else {
            self.proxyMode = decodedProxyURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .system : .custom
        }
        self.selectedAccountByProvider = try container.decodeIfPresent([ProviderID: UUID].self, forKey: .selectedAccountByProvider) ?? [:]
        self.remoteServerEnabled = try container.decodeIfPresent(Bool.self, forKey: .remoteServerEnabled) ?? false
        let decodedPort = try container.decodeIfPresent(Int.self, forKey: .remoteServerPort) ?? 18421
        self.remoteServerPort = Self.sanitizedPort(decodedPort)
        self.remoteServerBindScope = try container.decodeIfPresent(RemoteServerBindScope.self, forKey: .remoteServerBindScope) ?? .lanAndMesh
        self.webhookAlert = try container.decodeIfPresent(WebhookAlertConfig.self, forKey: .webhookAlert) ?? WebhookAlertConfig()
    }
}

/// Persists non-secret account metadata and UI preferences in Application Support.
public actor AccountStore {
    private let fileAccess: FileAccessing
    private let storagePath: String

    public init(
        fileAccess: FileAccessing = LocalFileAccessor(),
        storagePath: String? = nil
    ) {
        self.fileAccess = fileAccess
        if let storagePath {
            self.storagePath = storagePath
        } else {
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
            self.storagePath = support.appendingPathComponent("Tide/preferences.json").path
        }
    }

    public func load() -> TidePreferences {
        guard fileAccess.fileExists(atPath: storagePath),
              let data = try? fileAccess.readData(atPath: storagePath) else {
            return TidePreferences()
        }
        let decoder = JSONDecoder()
        return (try? decoder.decode(TidePreferences.self, from: data)) ?? TidePreferences()
    }

    public func save(_ preferences: TidePreferences) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(preferences)
        try fileAccess.writeDataAtomically(data, toPath: storagePath)
    }
}
