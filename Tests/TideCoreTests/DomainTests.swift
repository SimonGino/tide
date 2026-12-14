import Foundation
import Testing
@testable import TideCore

@Suite("TideCore Domain & Store Tests")
struct DomainTests {
    @Test("QuotaFormatter formats countdowns in Clam-style units")
    func countdownFormatting() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        #expect(QuotaFormatter.resetCountdown(from: now, to: nil) == nil)
        #expect(QuotaFormatter.resetCountdown(from: now, to: now.addingTimeInterval(-10)) == "即将重置")
        #expect(QuotaFormatter.resetCountdown(from: now, to: now.addingTimeInterval(57 * 60)) == "57m")
        #expect(QuotaFormatter.resetCountdown(from: now, to: now.addingTimeInterval(68 * 60)) == "1h 8m")
        #expect(QuotaFormatter.resetCountdown(from: now, to: now.addingTimeInterval(2 * 86_400 + 14 * 3_600)) == "2d 14h")
        #expect(QuotaFormatter.resetCountdown(from: now, to: now.addingTimeInterval(3 * 86_400)) == "3d")
    }

    @Test("QuotaWindow severity and clamped bar fraction")
    func windowSeverity() {
        let low = QuotaWindow(id: "5h", label: "5h", remainingPercent: 9, resetsAt: nil)
        let warn = QuotaWindow(id: "7d", label: "7d", remainingPercent: 25, resetsAt: nil)
        let ok = QuotaWindow(id: "fable", label: "7d · Fable", remainingPercent: 61, resetsAt: nil)
        let over = QuotaWindow(id: "over", label: "5h", remainingPercent: 120, resetsAt: nil)

        #expect(low.severity() == .low)
        #expect(warn.severity() == .warning)
        #expect(ok.severity() == .normal)
        #expect(over.clampedBarFraction == 1.0)
        #expect(QuotaFormatter.percentString(low.remainingPercent) == "9%")
    }

    @Test("AccountSnapshot computes tightest window and resolves selected account")
    func multiAccountSelection() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let mainID = UUID()
        let altID = UUID()
        let main = AccountSnapshot(
            accountID: mainID,
            provider: .claude,
            alias: "主力",
            source: .systemDefault,
            isActive: true,
            state: .loaded(QuotaPayload(
                planBadge: "Max",
                windows: [
                    QuotaWindow(id: "5h", label: "5h", remainingPercent: 9),
                    QuotaWindow(id: "7d", label: "7d", remainingPercent: 7)
                ],
                fetchedAt: now
            ))
        )
        let alt = AccountSnapshot(
            accountID: altID,
            provider: .claude,
            alias: "备用",
            source: .appKeychain(slotID: "alt"),
            isActive: false,
            state: .loaded(QuotaPayload(
                planBadge: "Max",
                windows: [
                    QuotaWindow(id: "5h", label: "5h", remainingPercent: 92),
                    QuotaWindow(id: "7d", label: "7d", remainingPercent: 78)
                ],
                fetchedAt: now
            ))
        )

        #expect(main.tightestPercent == 7)
        #expect(main.tightestSeverity() == .low)
        #expect(alt.tightestPercent == 78)
        #expect(alt.tightestSeverity() == .normal)

        let group = ProviderGroup(provider: .claude, accounts: [main, alt])
        #expect(group.resolvedSelectedAccount(selectedID: nil)?.accountID == mainID)
        #expect(group.resolvedSelectedAccount(selectedID: altID)?.accountID == altID)
        #expect(group.resolvedSelectedAccount(selectedID: UUID())?.accountID == mainID)
    }

    @Test("AccountStore round-trips multi-account preferences")
    func accountStoreRoundTrip() async throws {
        let tmpPath = FileManager.default.temporaryDirectory
            .appendingPathComponent("tide-test-\(UUID().uuidString)/prefs.json").path
        let store = AccountStore(storagePath: tmpPath)

        let initial = await store.load()
        #expect(initial.accounts.count == 3)
        #expect(initial.allowClaudeKeychainRead == false)

        var updated = initial
        let extra = AccountIdentity(
            provider: .codex,
            alias: "公司",
            source: .isolatedProfile(path: "/tmp/codex-work"),
            sortOrder: 1
        )
        updated.accounts.append(extra)
        updated.selectedAccountByProvider[.codex] = extra.id
        try await store.save(updated)

        let reloaded = await store.load()
        #expect(reloaded == updated)
    }

    @Test("shouldHideInPopover hides only unconfigured default accounts when enabled")
    func popoverHideUnconfiguredRule() {
        let defaultUnconfigured = AccountSnapshot(
            accountID: UUID(),
            provider: .claude,
            alias: "主力",
            source: .systemDefault,
            state: .unconfigured(hint: "missing")
        )
        let customUnconfigured = AccountSnapshot(
            accountID: UUID(),
            provider: .claude,
            alias: "备用",
            source: .isolatedProfile(path: "/tmp/claude-alt"),
            state: .unconfigured(hint: "missing")
        )
        let defaultExpired = AccountSnapshot(
            accountID: UUID(),
            provider: .claude,
            alias: "主力",
            source: .systemDefault,
            state: .authExpired(message: "expired", cached: nil)
        )

        #expect(defaultUnconfigured.shouldHideInPopover(hideUnconfigured: true) == true)
        #expect(defaultUnconfigured.shouldHideInPopover(hideUnconfigured: false) == false)
        #expect(customUnconfigured.shouldHideInPopover(hideUnconfigured: true) == false)
        #expect(defaultExpired.shouldHideInPopover(hideUnconfigured: true) == false)
    }

    @Test("TidePreferences decodes legacy JSON without hideUnconfiguredAccounts defaulting to true")
    func legacyPreferencesDecoding() throws {
        let legacyJSON = Data("""
        {
          "accounts": [],
          "allowClaudeKeychainRead": true,
          "lowThresholdPercent": 20,
          "refreshIntervalSeconds": 600,
          "selectedAccountByProvider": []
        }
        """.utf8)
        let prefs = try JSONDecoder().decode(TidePreferences.self, from: legacyJSON)
        #expect(prefs.hideUnconfiguredAccounts == true)
        #expect(prefs.allowClaudeKeychainRead == true)
        #expect(prefs.lowThresholdPercent == 20)
    }

    @Test("ProfileLoginCommand quotes paths with spaces and uses HOME + file storage for Antigravity")
    func profileLoginCommandQuoting() {
        let agyAcc = AccountIdentity(
            provider: .antigravity,
            alias: "备用",
            source: .isolatedProfile(path: "/Users/wqq/Library/Application Support/Tide/profiles/agy-1")
        )
        let cmd = ProfileLoginCommand.command(for: agyAcc, agyPath: "/Users/wqq/.local/bin/agy")
        #expect(cmd == "HOME='/Users/wqq/Library/Application Support/Tide/profiles/agy-1' AGY_CLI_FORCE_FILE_TOKEN_STORAGE=1 '/Users/wqq/.local/bin/agy' login")

        let codexAcc = AccountIdentity(
            provider: .codex,
            alias: "公司",
            source: .isolatedProfile(path: "/tmp/codex work")
        )
        #expect(ProfileLoginCommand.command(for: codexAcc) == "CODEX_HOME='/tmp/codex work' codex login")
    }
}
