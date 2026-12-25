import Foundation

public struct RefreshPolicy: Sendable {
    /// Minimum interval between automatic background refreshes for `agy usage --json`
    /// (follows Google Antigravity polling guidance to avoid rate limits).
    public var antigravityAutoInterval: TimeInterval
    /// Bounded exponential backoff intervals for automatic retry after transient `.error` failures
    /// so a single network glitch does not lock an account into stale/error state for 30 minutes.
    public var transientErrorBackoffIntervals: [TimeInterval]

    public init(
        antigravityAutoInterval: TimeInterval = 30 * 60,
        transientErrorBackoffIntervals: [TimeInterval] = [120, 300, 900]
    ) {
        self.antigravityAutoInterval = antigravityAutoInterval
        self.transientErrorBackoffIntervals = transientErrorBackoffIntervals
    }

    func backoffDuration(forFailureCount count: Int) -> TimeInterval {
        guard !transientErrorBackoffIntervals.isEmpty else { return 120 }
        let idx = min(max(count - 1, 0), transientErrorBackoffIntervals.count - 1)
        return transientErrorBackoffIntervals[idx]
    }
}

public actor QuotaRefreshCoordinator {
    private let registry: ProviderRegistry
    private let clock: ClockProviding
    private let policy: RefreshPolicy

    private var snapshotsByAccount: [UUID: AccountSnapshot] = [:]
    private var lastAutoFetchByAccount: [UUID: Date] = [:]
    private var retryNotBeforeByAccount: [UUID: Date] = [:]
    private var transientFailureCountByAccount: [UUID: Int] = [:]
    private var inFlightAccountIDs: Set<UUID> = []

    public init(
        registry: ProviderRegistry,
        clock: ClockProviding = SystemClock(),
        policy: RefreshPolicy = RefreshPolicy(),
        initialSnapshots: [AccountSnapshot] = []
    ) {
        self.registry = registry
        self.clock = clock
        self.policy = policy
        for snap in initialSnapshots {
            self.snapshotsByAccount[snap.accountID] = snap
        }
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

    /// Refreshes eligible accounts concurrently with per-account deduplication and streaming updates.
    /// Fast providers emit immediately via `onUpdate` without waiting for slower providers (e.g. `agy`).
    /// Pass `targetAccountIDs` to retry or refresh only a specific subset of enabled accounts.
    public func refresh(
        accounts: [AccountIdentity],
        targetAccountIDs: Set<UUID>? = nil,
        manual: Bool,
        onUpdate: (@Sendable (AccountSnapshot) async -> Void)? = nil
    ) async -> [AccountSnapshot] {
        let now = clock.now()
        let enabled = accounts.filter(\.isEnabled)
        var toFetch: [AccountIdentity] = []

        for account in enabled {
            if let targetAccountIDs, !targetAccountIDs.contains(account.id) {
                continue
            }
            if inFlightAccountIDs.contains(account.id) {
                continue
            }
            if !manual {
                if let retryAt = retryNotBeforeByAccount[account.id], retryAt > now {
                    continue
                }
                let isRecoveringFromError: Bool = if case .error = snapshotsByAccount[account.id]?.state {
                    true
                } else {
                    false
                }
                if account.provider == .antigravity,
                   !isRecoveringFromError,
                   let lastFetch = lastAutoFetchByAccount[account.id],
                   now.timeIntervalSince(lastFetch) < policy.antigravityAutoInterval {
                    continue
                }
            }
            inFlightAccountIDs.insert(account.id)
            toFetch.append(account)

            let previousPayload = snapshotsByAccount[account.id]?.state.activePayload
            let loadingSnap = AccountSnapshot(
                accountID: account.id,
                provider: account.provider,
                alias: account.alias,
                source: account.source,
                isActive: account.isDefaultActive,
                state: .loading(cached: previousPayload)
            )
            snapshotsByAccount[account.id] = loadingSnap
            if let onUpdate {
                await onUpdate(loadingSnap)
            }
        }

        if !toFetch.isEmpty {
            let registry = self.registry
            await withTaskGroup(of: AccountSnapshot.self) { group in
                for account in toFetch {
                    group.addTask {
                        await registry.fetch(account: account)
                    }
                }
                for await fresh in group {
                    let merged = self.commitResult(fresh)
                    if let onUpdate {
                        await onUpdate(merged)
                    }
                }
            }
        }

        let validIDs = Set(enabled.map(\.id))
        snapshotsByAccount = snapshotsByAccount.filter { validIDs.contains($0.key) }

        return currentSnapshots(for: enabled)
    }

    private func commitResult(_ fresh: AccountSnapshot) -> AccountSnapshot {
        inFlightAccountIDs.remove(fresh.accountID)
        let finishedAt = clock.now()
        let previousPayload = snapshotsByAccount[fresh.accountID]?.state.activePayload

        let mergedState: AccountLoadState = switch fresh.state {
        case .loaded:
            fresh.state
        case .rateLimited(let retryAt, _):
            .rateLimited(retryAt: retryAt, cached: previousPayload)
        case .accountSuspended(let msg, let cached):
            .accountSuspended(message: msg, cached: cached)
        case .authExpired(let msg, _):
            .authExpired(message: msg, cached: previousPayload)
        case .error(let msg, _):
            .error(message: msg, cached: previousPayload)
        case .unconfigured, .idle, .loading:
            fresh.state
        }

        switch mergedState {
        case .loaded:
            retryNotBeforeByAccount.removeValue(forKey: fresh.accountID)
            transientFailureCountByAccount.removeValue(forKey: fresh.accountID)
            lastAutoFetchByAccount[fresh.accountID] = finishedAt
        case .rateLimited(let retryAt, _):
            retryNotBeforeByAccount[fresh.accountID] = retryAt ?? finishedAt.addingTimeInterval(180)
            transientFailureCountByAccount.removeValue(forKey: fresh.accountID)
            lastAutoFetchByAccount[fresh.accountID] = finishedAt
        case .error:
            let nextCount = (transientFailureCountByAccount[fresh.accountID] ?? 0) + 1
            transientFailureCountByAccount[fresh.accountID] = nextCount
            let backoff = policy.backoffDuration(forFailureCount: nextCount)
            retryNotBeforeByAccount[fresh.accountID] = finishedAt.addingTimeInterval(backoff)
        case .unconfigured, .authExpired, .accountSuspended, .idle, .loading:
            retryNotBeforeByAccount.removeValue(forKey: fresh.accountID)
            transientFailureCountByAccount.removeValue(forKey: fresh.accountID)
            lastAutoFetchByAccount[fresh.accountID] = finishedAt
        }

        let merged = AccountSnapshot(
            accountID: fresh.accountID,
            provider: fresh.provider,
            alias: fresh.alias,
            source: fresh.source,
            isActive: fresh.isActive,
            state: mergedState
        )
        snapshotsByAccount[fresh.accountID] = merged
        return merged
    }
}
