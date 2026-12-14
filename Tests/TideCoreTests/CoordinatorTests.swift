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
}
