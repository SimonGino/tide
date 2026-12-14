import Foundation

public struct RefreshPolicy: Sendable {
    /// Minimum interval between automatic background refreshes for `agy usage --json`
    /// (follows Google Antigravity polling guidance to avoid rate limits).
    public var antigravityAutoInterval: TimeInterval

    public init(antigravityAutoInterval: TimeInterval = 30 * 60) {
        self.antigravityAutoInterval = antigravityAutoInterval
    }
}

public actor QuotaRefreshCoordinator {
    private let registry: ProviderRegistry
    private let clock: ClockProviding
    private let policy: RefreshPolicy

    private var snapshotsByAccount: [UUID: AccountSnapshot] = [:]
    private var lastAutoFetchByAccount: [UUID: Date] = [:]
    private var retryNotBeforeByAccount: [UUID: Date] = [:]
    private var isRefreshing = false

    public init(
        registry: ProviderRegistry,
        clock: ClockProviding = SystemClock(),
        policy: RefreshPolicy = RefreshPolicy()
    ) {
        self.registry = registry
        self.clock = clock
        self.policy = policy
    }

    public func currentSnapshots(for accounts: [AccountIdentity]) -> [AccountSnapshot] {
        accounts.filter(\.isEnabled).map { account in
            if let existing = snapshotsByAccount[account.id] {
                return existing
            }
            return AccountSnapshot(
                accountID: account.id,
                provider: account.provider,
                alias: account.alias,
                source: account.source,
                isActive: account.isDefaultActive,
                state: .idle
            )
        }
    }

    /// Refreshes eligible accounts concurrently while preserving stale cached payloads on transient errors or 429s.
    public func refresh(accounts: [AccountIdentity], manual: Bool) async -> [AccountSnapshot] {
        guard !isRefreshing else {
            return currentSnapshots(for: accounts)
        }
        isRefreshing = true
        defer { isRefreshing = false }

        let now = clock.now()
        let enabled = accounts.filter(\.isEnabled)
        var toFetch: [AccountIdentity] = []

        for account in enabled {
            if !manual {
                if let retryAt = retryNotBeforeByAccount[account.id], retryAt > now {
                    continue
                }
                if account.provider == .antigravity,
                   let lastFetch = lastAutoFetchByAccount[account.id],
                   now.timeIntervalSince(lastFetch) < policy.antigravityAutoInterval {
                    continue
                }
            }
            toFetch.append(account)
        }

        if !toFetch.isEmpty {
            let freshSnapshots = await registry.fetchAll(accounts: toFetch)
            let finishedAt = clock.now()
            for fresh in freshSnapshots {
                let previousPayload = snapshotsByAccount[fresh.accountID]?.state.activePayload
                let mergedState: AccountLoadState = switch fresh.state {
                case .loaded:
                    fresh.state
                case .rateLimited(let retryAt, _):
                    .rateLimited(retryAt: retryAt, cached: previousPayload)
                case .authExpired(let msg, _):
                    .authExpired(message: msg, cached: previousPayload)
                case .error(let msg, _):
                    .error(message: msg, cached: previousPayload)
                case .unconfigured, .idle, .loading:
                    fresh.state
                }

                if case .rateLimited(let retryAt, _) = mergedState {
                    retryNotBeforeByAccount[fresh.accountID] = retryAt ?? finishedAt.addingTimeInterval(180)
                } else if case .loaded = mergedState {
                    retryNotBeforeByAccount.removeValue(forKey: fresh.accountID)
                }

                lastAutoFetchByAccount[fresh.accountID] = finishedAt
                snapshotsByAccount[fresh.accountID] = AccountSnapshot(
                    accountID: fresh.accountID,
                    provider: fresh.provider,
                    alias: fresh.alias,
                    source: fresh.source,
                    isActive: fresh.isActive,
                    state: mergedState
                )
            }
        }

        // Remove stale entries for deleted accounts.
        let validIDs = Set(enabled.map(\.id))
        snapshotsByAccount = snapshotsByAccount.filter { validIDs.contains($0.key) }

        return currentSnapshots(for: enabled)
    }
}
