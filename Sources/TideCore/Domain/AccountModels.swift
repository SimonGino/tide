import Foundation

public enum AccountSource: Hashable, Codable, Sendable {
    /// Zero-config read-only discovery of the default local CLI login.
    case systemDefault
    /// Isolated per-account CLI configuration directory (CLAUDE_CONFIG_DIR / CODEX_HOME / agy profile dir).
    case isolatedProfile(path: String)
    /// External switcher slot (e.g. claude-swap).
    case externalSwitcher(tool: String, slot: String)
    /// App-owned Keychain OAuth slot (never touches foreign CLI storage).
    case appKeychain(slotID: String)
}

public struct AccountIdentity: Identifiable, Hashable, Codable, Sendable {
    public let id: UUID
    public let provider: ProviderID
    public var alias: String
    public var source: AccountSource
    public var isEnabled: Bool
    public var isDefaultActive: Bool
    public var sortOrder: Int

    public init(
        id: UUID = UUID(),
        provider: ProviderID,
        alias: String,
        source: AccountSource,
        isEnabled: Bool = true,
        isDefaultActive: Bool = false,
        sortOrder: Int = 0
    ) {
        self.id = id
        self.provider = provider
        self.alias = alias
        self.source = source
        self.isEnabled = isEnabled
        self.isDefaultActive = isDefaultActive
        self.sortOrder = sortOrder
    }

    public static func defaultAccounts() -> [AccountIdentity] {
        [
            AccountIdentity(
                id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
                provider: .claude,
                alias: "主力",
                source: .systemDefault,
                isDefaultActive: true,
                sortOrder: 0
            ),
            AccountIdentity(
                id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!,
                provider: .antigravity,
                alias: "默认",
                source: .systemDefault,
                isDefaultActive: true,
                sortOrder: 0
            ),
            AccountIdentity(
                id: UUID(uuidString: "00000000-0000-0000-0000-000000000003")!,
                provider: .codex,
                alias: "主力",
                source: .systemDefault,
                isDefaultActive: true,
                sortOrder: 0
            )
        ]
    }
}

public enum QuotaSeverity: String, Codable, Equatable, Sendable {
    case normal
    case warning
    case low
}

public struct QuotaWindow: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let label: String
    /// Remaining quota percentage in 0...100 (raw provider value preserved; UI clamps only progress bar fill).
    public let remainingPercent: Double
    public let resetsAt: Date?

    public init(
        id: String,
        label: String,
        remainingPercent: Double,
        resetsAt: Date? = nil
    ) {
        self.id = id
        self.label = label
        self.remainingPercent = remainingPercent
        self.resetsAt = resetsAt
    }

    public var clampedBarFraction: Double {
        min(max(remainingPercent / 100.0, 0.0), 1.0)
    }

    public func severity(lowThreshold: Double = 15.0, warningThreshold: Double = 30.0) -> QuotaSeverity {
        if remainingPercent <= lowThreshold {
            return .low
        }
        if remainingPercent <= warningThreshold {
            return .warning
        }
        return .normal
    }
}

public struct QuotaPayload: Codable, Equatable, Sendable {
    public let planBadge: String?
    public let windows: [QuotaWindow]
    public let fetchedAt: Date

    public init(planBadge: String?, windows: [QuotaWindow], fetchedAt: Date) {
        self.planBadge = planBadge
        self.windows = windows
        self.fetchedAt = fetchedAt
    }
}

public enum AccountLoadState: Codable, Equatable, Sendable {
    case idle
    case loading(cached: QuotaPayload?)
    case loaded(QuotaPayload)
    case unconfigured(hint: String)
    case authExpired(message: String, cached: QuotaPayload?)
    case rateLimited(retryAt: Date?, cached: QuotaPayload?)
    case error(message: String, cached: QuotaPayload?)

    public var activePayload: QuotaPayload? {
        switch self {
        case .loaded(let payload):
            return payload
        case .loading(let cached),
             .authExpired(_, let cached),
             .rateLimited(_, let cached),
             .error(_, let cached):
            return cached
        case .idle, .unconfigured:
            return nil
        }
    }

    public var isStale: Bool {
        switch self {
        case .authExpired(_, .some), .rateLimited(_, .some), .error(_, .some):
            return true
        default:
            return false
        }
    }
}

public struct AccountSnapshot: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID { accountID }
    public let accountID: UUID
    public let provider: ProviderID
    public let alias: String
    public let source: AccountSource
    public let isActive: Bool
    public let state: AccountLoadState

    public init(
        accountID: UUID,
        provider: ProviderID,
        alias: String,
        source: AccountSource,
        isActive: Bool = false,
        state: AccountLoadState
    ) {
        self.accountID = accountID
        self.provider = provider
        self.alias = alias
        self.source = source
        self.isActive = isActive
        self.state = state
    }

    public var planBadge: String? {
        state.activePayload?.planBadge
    }

    public var windows: [QuotaWindow] {
        state.activePayload?.windows ?? []
    }

    /// Lowest remaining percentage across all windows for pill summary & status dot.
    public var tightestPercent: Double? {
        windows.map(\.remainingPercent).min()
    }

    public func tightestSeverity(lowThreshold: Double = 15.0, warningThreshold: Double = 30.0) -> QuotaSeverity {
        guard let minPct = tightestPercent else { return .normal }
        if minPct <= lowThreshold { return .low }
        if minPct <= warningThreshold { return .warning }
        return .normal
    }

    /// Auto-hides unconfigured default providers when enabled, while keeping explicitly added accounts and error/expired states visible.
    public func shouldHideInPopover(hideUnconfigured: Bool) -> Bool {
        guard hideUnconfigured else { return false }
        if case .unconfigured = state, source == .systemDefault {
            return true
        }
        return false
    }
}

public enum ProfileLoginCommand {
    public static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    public static func command(
        for account: AccountIdentity,
        agyPath: String = "agy",
        proxyMode: ProxyMode = .custom,
        proxyURL: String? = nil,
        systemProxyResolver: () -> String? = ProxyConfiguration.systemProxyURL
    ) -> String? {
        guard case .isolatedProfile(let path) = account.source else { return nil }
        let expanded = NSString(string: path).expandingTildeInPath
        let quotedPath = shellQuote(expanded)
        let proxyPrefix: String
        if let normalized = ProxyConfiguration.effectiveProxyURL(
            mode: proxyMode,
            customProxyURL: proxyURL,
            systemProxyResolver: systemProxyResolver
        ) {
            let q = shellQuote(normalized)
            proxyPrefix = "HTTPS_PROXY=\(q) HTTP_PROXY=\(q) "
        } else {
            proxyPrefix = ""
        }
        switch account.provider {
        case .antigravity:
            let quotedBin = shellQuote(agyPath)
            return "\(proxyPrefix)HOME=\(quotedPath) AGY_CLI_FORCE_FILE_TOKEN_STORAGE=1 \(quotedBin) login"
        case .claude:
            return "\(proxyPrefix)CLAUDE_CONFIG_DIR=\(quotedPath) claude"
        case .codex:
            return "\(proxyPrefix)CODEX_HOME=\(quotedPath) codex login"
        }
    }
}

public struct ProviderGroup: Identifiable, Equatable, Sendable {
    public var id: ProviderID { provider }
    public let provider: ProviderID
    public let accounts: [AccountSnapshot]

    public init(provider: ProviderID, accounts: [AccountSnapshot]) {
        self.provider = provider
        self.accounts = accounts
    }

    public func resolvedSelectedAccount(selectedID: UUID?) -> AccountSnapshot? {
        if let selectedID, let match = accounts.first(where: { $0.accountID == selectedID }) {
            return match
        }
        return accounts.first(where: \.isActive) ?? accounts.first
    }
}

public enum ProviderFailureKind: String, Codable, Equatable, Sendable {
    case unconfigured
    case authentication
    case rateLimited
    case transient
    case invalidResponse
}

public struct ProviderFailure: Error, Equatable, Sendable {
    public let kind: ProviderFailureKind
    public let message: String
    public let retryAt: Date?

    public init(_ kind: ProviderFailureKind, _ message: String, retryAt: Date? = nil) {
        self.kind = kind
        self.message = message
        self.retryAt = retryAt
    }
}

public protocol QuotaProviderAdapter: Sendable {
    var providerID: ProviderID { get }
    func fetch(account: AccountIdentity) async -> AccountSnapshot
}
