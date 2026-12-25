import Foundation
import Testing
@testable import TideCore

private final class MutableClock: ClockProviding, @unchecked Sendable {
    var current: Date
    init(_ date: Date) { self.current = date }
    func now() -> Date { current }
}

private final class ScriptedAdapter: QuotaProviderAdapter, @unchecked Sendable {
    let providerID: ProviderID
    private let lock = NSLock()
    private var responses: [AccountLoadState]
    private(set) var callCount = 0

    init(providerID: ProviderID, responses: [AccountLoadState]) {
        self.providerID = providerID
        self.responses = responses
    }

    func fetch(account: AccountIdentity) async -> AccountSnapshot {
        let nextState: AccountLoadState = lock.withLock {
            callCount += 1
            if responses.count > 1 {
                return responses.removeFirst()
            }
            return responses.first ?? .idle
        }
        return AccountSnapshot(
            accountID: account.id,
            provider: providerID,
            alias: account.alias,
            source: account.source,
            isActive: account.isDefaultActive,
            state: nextState
        )
    }
}

@Suite("QuotaRefreshCoordinator Tests")
struct CoordinatorTests {
    @Test("Preserves cached payload across 429 rate-limit and skips auto poll until retryAt")
    func staleCacheAndBackoff() async {
        let t0 = Date(timeIntervalSince1970: 1_797_220_000)
        let clock = MutableClock(t0)
        let payload = QuotaPayload(
            planBadge: "Max",
            windows: [QuotaWindow(id: "5h", label: "5h", remainingPercent: 64)],
            fetchedAt: t0
        )
        let adapter = ScriptedAdapter(
            providerID: .claude,
            responses: [
                .loaded(payload),
                .rateLimited(retryAt: t0.addingTimeInterval(300), cached: nil),
                .loaded(payload)
            ]
        )
        let coordinator = QuotaRefreshCoordinator(
            registry: ProviderRegistry(adapters: [adapter]),
            clock: clock
        )
        let account = AccountIdentity(provider: .claude, alias: "主力", source: .systemDefault)

        // 1st refresh loads payload
        let r1 = await coordinator.refresh(accounts: [account], manual: false)
        #expect(r1.first?.tightestPercent == 64)
        #expect(adapter.callCount == 1)

        // 2nd refresh hits 429 -> retains cached payload!
        clock.current = t0.addingTimeInterval(60)
        let r2 = await coordinator.refresh(accounts: [account], manual: false)
        #expect(r2.first?.state.isStale == true)
        #expect(r2.first?.tightestPercent == 64)
        #expect(adapter.callCount == 2)

        // 3rd auto refresh before retryAt is skipped!
        clock.current = t0.addingTimeInterval(120)
        _ = await coordinator.refresh(accounts: [account], manual: false)
        #expect(adapter.callCount == 2)

        // Manual refresh overrides backoff
        let r4 = await coordinator.refresh(accounts: [account], manual: true)
        #expect(adapter.callCount == 3)
        #expect(r4.first?.state.isStale == false)
    }

    @Test("Suspension discards a previously healthy quota and remains visible")
    func suspensionDropsCache() async throws {
        let payload = QuotaPayload(planBadge: "Max", windows: [.init(id: "5h", label: "5h", remainingPercent: 100)], fetchedAt: Date())
        let suspended = AccountLoadState.accountSuspended(message: "已暂停", cached: nil)
        let adapter = ScriptedAdapter(providerID: .claude, responses: [.loaded(payload), suspended])
        let coordinator = QuotaRefreshCoordinator(registry: ProviderRegistry(adapters: [adapter]))
        let account = AccountIdentity(provider: .claude, alias: "主力", source: .systemDefault)
        let first = await coordinator.refresh(accounts: [account], manual: true)
        #expect(first.first?.tightestPercent == 100)
        let next = await coordinator.refresh(accounts: [account], manual: true)
        let result = try #require(next.first)
        #expect(result.state == suspended)
        #expect(result.windows.isEmpty)
        #expect(!result.shouldHideInPopover(hideUnconfigured: true))
        #expect(AccountLoadState.accountSuspended(message: "已暂停", cached: payload).isStale)
    }

    @Test("Antigravity skips frequent background auto polls but honors manual refresh")
    func antigravityLowFrequencyPolicy() async {
        let t0 = Date(timeIntervalSince1970: 1_797_220_000)
        let clock = MutableClock(t0)
        let payload = QuotaPayload(
            planBadge: "AI Ultra",
            windows: [QuotaWindow(id: "g5", label: "Gemini · 5h", remainingPercent: 88)],
            fetchedAt: t0
        )
        let adapter = ScriptedAdapter(providerID: .antigravity, responses: [.loaded(payload)])
        let coordinator = QuotaRefreshCoordinator(
            registry: ProviderRegistry(adapters: [adapter]),
            clock: clock,
            policy: RefreshPolicy(antigravityAutoInterval: 1800)
        )
        let account = AccountIdentity(provider: .antigravity, alias: "默认", source: .systemDefault)

        _ = await coordinator.refresh(accounts: [account], manual: false)
        #expect(adapter.callCount == 1)

        // 5 minutes later -> auto poll skipped for Antigravity
        clock.current = t0.addingTimeInterval(300)
        _ = await coordinator.refresh(accounts: [account], manual: false)
        #expect(adapter.callCount == 1)

        // Manual refresh runs immediately
        _ = await coordinator.refresh(accounts: [account], manual: true)
        #expect(adapter.callCount == 2)
    }

    @Test("Fast provider streams result before slow provider finishes and deduplicates in-flight fetches")
    func streamingAndInFlightDedup() async {
        final class SlowAdapter: QuotaProviderAdapter, @unchecked Sendable {
            let providerID: ProviderID
            let delayNs: UInt64
            let lock = NSLock()
            private(set) var calls = 0

            init(providerID: ProviderID, delayNs: UInt64) {
                self.providerID = providerID
                self.delayNs = delayNs
            }

            func fetch(account: AccountIdentity) async -> AccountSnapshot {
                lock.withLock { calls += 1 }
                if delayNs > 0 {
                    try? await Task.sleep(nanoseconds: delayNs)
                }
                return AccountSnapshot(
                    accountID: account.id,
                    provider: providerID,
                    alias: account.alias,
                    source: account.source,
                    isActive: account.isDefaultActive,
                    state: .loaded(QuotaPayload(
                        planBadge: nil,
                        windows: [QuotaWindow(id: "5h", label: "5h", remainingPercent: 80)],
                        fetchedAt: Date()
                    ))
                )
            }
        }

        final class EventCollector: @unchecked Sendable {
            let lock = NSLock()
            var loadedOrder: [ProviderID] = []
            func record(_ snap: AccountSnapshot) {
                if case .loaded = snap.state {
                    lock.withLock { loadedOrder.append(snap.provider) }
                }
            }
        }

        let fastCodex = SlowAdapter(providerID: .codex, delayNs: 0)
        let slowAgy = SlowAdapter(providerID: .antigravity, delayNs: 120_000_000)
        let coordinator = QuotaRefreshCoordinator(
            registry: ProviderRegistry(adapters: [fastCodex, slowAgy])
        )
        let accounts = [
            AccountIdentity(provider: .antigravity, alias: "默认", source: .systemDefault),
            AccountIdentity(provider: .codex, alias: "主力", source: .systemDefault)
        ]
        let collector = EventCollector()

        async let firstRun = coordinator.refresh(accounts: accounts, manual: true) { snap in
            collector.record(snap)
        }
        try? await Task.sleep(nanoseconds: 25_000_000)
        // Overlapping refresh while slowAgy is still running must NOT spawn a second agy call
        async let secondRun = coordinator.refresh(accounts: accounts, manual: true)

        _ = await (firstRun, secondRun)
        #expect(slowAgy.calls == 1)
        #expect(collector.loadedOrder.first == .codex)
    }

    @Test("Antigravity transient error uses bounded short backoff instead of 30m lock and self-heals")
    func antigravityTransientErrorBackoffAndSelfHeal() async {
        let t0 = Date(timeIntervalSince1970: 1_797_220_000)
        let clock = MutableClock(t0)
        let payload1 = QuotaPayload(
            planBadge: "AI Ultra",
            windows: [QuotaWindow(id: "g5", label: "Gemini · 5h", remainingPercent: 63)],
            fetchedAt: t0
        )
        let payload2 = QuotaPayload(
            planBadge: "AI Ultra",
            windows: [QuotaWindow(id: "g5", label: "Gemini · 5h", remainingPercent: 61)],
            fetchedAt: t0.addingTimeInterval(600)
        )
        let adapter = ScriptedAdapter(
            providerID: .antigravity,
            responses: [
                .loaded(payload1),
                .error(message: "Antigravity 网络连接中断（EOF），请重试", cached: nil),
                .error(message: "Antigravity 网络连接中断（EOF），请重试", cached: nil),
                .loaded(payload2)
            ]
        )
        let coordinator = QuotaRefreshCoordinator(
            registry: ProviderRegistry(adapters: [adapter]),
            clock: clock,
            policy: RefreshPolicy(
                antigravityAutoInterval: 1800,
                transientErrorBackoffIntervals: [120, 300, 900]
            )
        )
        let account = AccountIdentity(provider: .antigravity, alias: "备用", source: .isolatedProfile(path: "/tmp/agy-alt"))

        // Initial load succeeds
        let r1 = await coordinator.refresh(accounts: [account], manual: true)
        #expect(r1.first?.tightestPercent == 63)
        #expect(adapter.callCount == 1)

        // Manual refresh 1m later hits transient EOF -> preserves cached payload
        clock.current = t0.addingTimeInterval(60)
        let r2 = await coordinator.refresh(accounts: [account], manual: true)
        #expect(r2.first?.state.isStale == true)
        #expect(r2.first?.tightestPercent == 63)
        #expect(adapter.callCount == 2)

        // Auto poll 1m after failure (before 120s backoff) is skipped
        clock.current = t0.addingTimeInterval(120)
        _ = await coordinator.refresh(accounts: [account], manual: false)
        #expect(adapter.callCount == 2)

        // Auto poll 2m after failure (>= 120s backoff, well under 30m) retries! Fails again -> 300s backoff.
        clock.current = t0.addingTimeInterval(180)
        let r3 = await coordinator.refresh(accounts: [account], manual: false)
        #expect(adapter.callCount == 3)
        #expect(r3.first?.state.isStale == true)
        #expect(r3.first?.tightestPercent == 63)

        // Auto poll 3m after 2nd failure (before 300s backoff) is skipped
        clock.current = t0.addingTimeInterval(360)
        _ = await coordinator.refresh(accounts: [account], manual: false)
        #expect(adapter.callCount == 3)

        // Auto poll 5m after 2nd failure (>= 300s backoff) retries and self-heals!
        clock.current = t0.addingTimeInterval(480)
        let r4 = await coordinator.refresh(accounts: [account], manual: false)
        #expect(adapter.callCount == 4)
        #expect(r4.first?.state.isStale == false)
        #expect(r4.first?.tightestPercent == 61)

        // After recovery, normal 30m Antigravity auto interval applies again
        clock.current = t0.addingTimeInterval(480 + 600)
        _ = await coordinator.refresh(accounts: [account], manual: false)
        #expect(adapter.callCount == 4)
    }

    @Test("Targeted account refresh only fetches selected account and initialSnapshots preserves cache")
    func targetedRefreshAndInitialSnapshots() async {
        let t0 = Date(timeIntervalSince1970: 1_797_220_000)
        let clock = MutableClock(t0)
        let accClaude = AccountIdentity(provider: .claude, alias: "主力", source: .systemDefault)
        let accAgy = AccountIdentity(provider: .antigravity, alias: "备用", source: .isolatedProfile(path: "/tmp/agy-alt"))

        let cachedAgy = AccountSnapshot(
            accountID: accAgy.id,
            provider: .antigravity,
            alias: accAgy.alias,
            source: accAgy.source,
            state: .loaded(QuotaPayload(
                planBadge: nil,
                windows: [QuotaWindow(id: "g5", label: "Gemini · 5h", remainingPercent: 72)],
                fetchedAt: t0
            ))
        )
        let cachedClaude = AccountSnapshot(
            accountID: accClaude.id,
            provider: .claude,
            alias: accClaude.alias,
            source: accClaude.source,
            state: .loaded(QuotaPayload(
                planBadge: "Max",
                windows: [QuotaWindow(id: "5h", label: "5h", remainingPercent: 85)],
                fetchedAt: t0
            ))
        )

        let claudeAdapter = ScriptedAdapter(providerID: .claude, responses: [.loaded(cachedClaude.state.activePayload!)])
        let agyAdapter = ScriptedAdapter(
            providerID: .antigravity,
            responses: [.error(message: "Antigravity 请求超时，请重试", cached: nil)]
        )
        let coordinator = QuotaRefreshCoordinator(
            registry: ProviderRegistry(adapters: [claudeAdapter, agyAdapter]),
            clock: clock,
            initialSnapshots: [cachedClaude, cachedAgy]
        )

        let result = await coordinator.refresh(
            accounts: [accClaude, accAgy],
            targetAccountIDs: [accAgy.id],
            manual: true
        )
        #expect(claudeAdapter.callCount == 0)
        #expect(agyAdapter.callCount == 1)
        let agySnap = result.first(where: { $0.accountID == accAgy.id })
        let claudeSnap = result.first(where: { $0.accountID == accClaude.id })
        #expect(agySnap?.state.isStale == true)
        #expect(agySnap?.tightestPercent == 72)
        #expect(claudeSnap?.tightestPercent == 85)
    }
}
