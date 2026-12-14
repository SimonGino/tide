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
    private var inFlightAccountIDs: Set<UUID> = []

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

    /// Refreshes eligible accounts concurrently with per-account deduplication and streaming updates.
    /// Fast providers emit immediately via `onUpdate` without waiting for slower providers (e.g. `agy`).
    public func refresh(
        accounts: [AccountIdentity],
        manual: Bool,
        onUpdate: (@Sendable (AccountSnapshot) async -> Void)? = nil
    ) async -> [AccountSnapshot] {
        let now = clock.now()
        let enabled = accounts.filter(\.isEnabled)
        var toFetch: [AccountIdentity] = []

        for account in enabled {
            if inFlightAccountIDs.contains(account.id) {
                continue
            }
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
