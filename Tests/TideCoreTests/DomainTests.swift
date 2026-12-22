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
        #expect(QuotaFormatter.cacheAgeString(from: now.addingTimeInterval(-30), now: now) == "刚刚缓存")
        #expect(QuotaFormatter.cacheAgeString(from: now.addingTimeInterval(-12 * 60), now: now) == "12 分钟前缓存")
        #expect(QuotaFormatter.cacheAgeString(from: now.addingTimeInterval(-2 * 3_600), now: now) == "2 小时前缓存")
        #expect(QuotaFormatter.cacheAgeString(from: now.addingTimeInterval(-3 * 86_400), now: now) == "3 天前缓存")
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
        #expect(initial.multiAccountLayout == .stacked)
        #expect(initial.menuBarQuotaDisplay == .off)
        #expect(initial.quotaDisplayMode == .remaining)
        #expect(initial.autoRefreshEnabled == true)
        #expect(initial.lowQuotaNotificationsEnabled == false)

        var updated = initial
        let extra = AccountIdentity(
            provider: .codex,
            alias: "公司",
            source: .isolatedProfile(path: "/tmp/codex-work"),
            sortOrder: 1
        )
        updated.accounts.append(extra)
        updated.selectedAccountByProvider[.codex] = extra.id
        updated.multiAccountLayout = .pills
        updated.menuBarQuotaDisplay = .account(extra.id)
        updated.quotaDisplayMode = .used
        updated.autoRefreshEnabled = false
        updated.lowQuotaNotificationsEnabled = true
        try await store.save(updated)

        let reloaded = await store.load()
        #expect(reloaded == updated)
        #expect(reloaded.multiAccountLayout == .pills)
        #expect(reloaded.menuBarQuotaDisplay == .account(extra.id))
        #expect(reloaded.quotaDisplayMode == .used)
        #expect(reloaded.autoRefreshEnabled == false)
        #expect(reloaded.lowQuotaNotificationsEnabled == true)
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
        #expect(prefs.multiAccountLayout == .stacked)
        #expect(prefs.menuBarQuotaDisplay == .off)
        #expect(prefs.quotaDisplayMode == .remaining)
        #expect(prefs.autoRefreshEnabled == true)
        #expect(prefs.lowQuotaNotificationsEnabled == false)
        #expect(prefs.allowClaudeKeychainRead == true)
        #expect(prefs.lowThresholdPercent == 20)
        #expect(prefs.proxyMode == .system)
        #expect(prefs.remoteServerBindScope == .lanAndMesh)

        let legacyCustomProxyJSON = Data("""
        {
          "accounts": [],
          "proxyURL": "http://127.0.0.1:7890",
          "remoteServerBindScope": "loopback"
        }
        """.utf8)
        let customPrefs = try JSONDecoder().decode(TidePreferences.self, from: legacyCustomProxyJSON)
        #expect(customPrefs.proxyMode == .custom)
        #expect(customPrefs.proxyURL == "http://127.0.0.1:7890")
        #expect(customPrefs.remoteServerBindScope == .loopbackOnly)
    }

    @Test("Compact layout and slots migrate old preferences and keep the single-slot projection in sync")
    func quotaSlotPreferences() throws {
        let id = UUID()
        let slots: [MenuBarQuotaSlot] = [.tightest, .providerActive(.claude), .account(id)]
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        let encoded = try encoder.encode(slots)
        #expect(try decoder.decode([String].self, from: encoded) == ["tightest", "provider:claude", "account:\(id)"])
        #expect(try decoder.decode([MenuBarQuotaSlot].self, from: encoded) == slots)

        for (value, expected) in [("off", [MenuBarQuotaSlot]()), ("tightest", [.tightest]), ("account:\(id)", [.account(id)])] {
            let legacy = Data(#"{"menuBarQuotaDisplay":"\#(value)"}"#.utf8)
            let prefs = try decoder.decode(TidePreferences.self, from: legacy)
            #expect(prefs.multiAccountLayout == .stacked)
            #expect(prefs.menuBarQuotaSlots == expected)
            #expect(prefs.menuBarShowLogos && prefs.menuBarShowAppIcon)
            #expect(prefs.expandedAccountIDs.isEmpty)
        }

        var prefs = TidePreferences(
            multiAccountLayout: .compact, menuBarQuotaSlots: slots + slots + [.providerActive(.codex), .account(UUID())],
            menuBarShowLogos: false, menuBarShowAppIcon: false, expandedAccountIDs: [id]
        )
        #expect(prefs.menuBarQuotaSlots == slots + [.providerActive(.codex)])
        #expect(prefs.menuBarQuotaDisplay == .off)
        #expect(try decoder.decode(TidePreferences.self, from: encoder.encode(prefs)) == prefs)
        prefs.menuBarQuotaSlots = [.account(id), .account(id)]
        #expect(prefs.menuBarQuotaDisplay == .account(id))
        prefs.menuBarQuotaSlots.removeAll()
        #expect(prefs.menuBarQuotaDisplay == .off)
        prefs.menuBarQuotaDisplay = .tightest
        #expect(prefs.menuBarQuotaSlots == [.tightest])
        let explicit = Data(#"{"menuBarQuotaDisplay":"tightest","menuBarQuotaSlots":["provider:future"]}"#.utf8)
        #expect(try decoder.decode(TidePreferences.self, from: explicit).menuBarQuotaSlots.isEmpty)
    }

    @Test("Cells follow selection, skip accounts with no data, and cap distinct slots in order")
    func menuBarQuotaCells() throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        func account(_ alias: String, _ windows: [QuotaWindow], active: Bool = false, provider: ProviderID = .claude) -> AccountSnapshot {
            AccountSnapshot(
                accountID: UUID(), provider: provider, alias: alias, source: .systemDefault, isActive: active,
                state: .loaded(QuotaPayload(planBadge: nil, windows: windows, fetchedAt: now))
            )
        }
        func window(_ label: String, _ value: Double, reset: TimeInterval? = nil) -> QuotaWindow {
            QuotaWindow(id: label, label: label, remainingPercent: value, resetsAt: reset.map { now.addingTimeInterval($0) })
        }
        let empty = account("空", [])
        let first = account("备用", [window("7d · Fable", 44), window("7d", 15), window("5h", 92, reset: 3600)])
        let active = account("当前", [window("短", 67), window("长", 33), window("其他", 40)], active: true)
        let pooled = account("团队", [
            window("Gemini · 5h", 32), window("Claude · 7d", 3),
            window("Gemini · 7d", 49), window("Claude · 5h", 88, reset: -1)
        ], provider: .antigravity)
        func resolve(
            _ slots: [MenuBarQuotaSlot], selected: UUID? = nil, mode: QuotaDisplayMode = .remaining,
            snapshots: [AccountSnapshot]? = nil
        ) -> MenuBarQuotaPresentation {
            MenuBarQuotaResolver.resolveCells(
                slots: slots, snapshots: snapshots ?? [empty, first, active, pooled],
                selectedAccountByProvider: selected.map { [.claude: $0] } ?? [:],
                displayMode: mode, lowThresholdPercent: 15, hideUnconfiguredAccounts: true, now: now
            )
        }
        let follow = MenuBarQuotaSlot.providerActive(.claude)
        let followed = try #require(resolve([follow], selected: empty.accountID).cells.first)
        #expect(followed.accountID == active.accountID)
        #expect(followed.rows == ["67%", "33%"])
        #expect(!followed.isLow)
        #expect(resolve([follow], snapshots: [empty, first]).cells.first?.accountID == first.accountID)

        let slots: [MenuBarQuotaSlot] = [follow, .tightest, follow, .account(active.accountID), .providerActive(.antigravity), .account(first.accountID)]
        let result = resolve(slots, selected: first.accountID)
        #expect(result.cells.map(\.slot) == [follow, .tightest, .account(active.accountID), .providerActive(.antigravity)])
        #expect(result.cells.map(\.rows) == [["92%", "15%"], ["3%"], ["67%", "33%"], ["88%", "3%"]])
        #expect(result.cells.map(\.rowIsLow) == [[false, true], [true], [false, false], [false, true]])
        #expect(result.cells.map(\.isLow) == [true, true, false, true])
        #expect(result.cells.first?.id == followed.id)
        #expect(result.cells.first?.tooltipBlock == "Claude · 备用\n7d · Fable 44% 剩余\n7d 15% 剩余\n5h 92% 剩余 · 1h后重置")
        #expect(result.tooltip.contains("\n\n最低额度 · Antigravity · 团队\n"))
        #expect(result.tooltip.contains("Claude · 5h 88% 剩余 · 即将重置"))
        #expect(result.tooltip.components(separatedBy: "\n\n").count == 4)

        let used = resolve([.tightest, .account(first.accountID)], mode: .used)
        #expect(used.cells.map(\.rows) == [["97%"], ["8%", "85%"]])
        #expect(used.cells.map(\.isLow) == [true, true])
        #expect(used.tooltip.contains("5h 8% 已用 · 1h后重置"))
        #expect(used.cells.first?.accountID == pooled.accountID)
        #expect(used.cells.first?.provider == .antigravity)
        let unavailable = resolve([.account(empty.accountID), .providerActive(.codex), .account(UUID())])
        #expect(unavailable.cells.isEmpty)
        #expect(unavailable.tooltip == "Tide")
    }

    @Test("QuotaDisplayMode and MenuBarQuotaResolver compute remaining/used percentages and low state")
    func menuBarQuotaResolution() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let idA = UUID()
        let idB = UUID()
        let snapA = AccountSnapshot(
            accountID: idA,
            provider: .claude,
            alias: "主力",
            source: .systemDefault,
            state: .loaded(QuotaPayload(
                planBadge: "Max",
                windows: [QuotaWindow(id: "5h", label: "5h", remainingPercent: 9)],
                fetchedAt: now
            ))
        )
        let snapB = AccountSnapshot(
            accountID: idB,
            provider: .codex,
            alias: "公司",
            source: .isolatedProfile(path: "/tmp/codex"),
            state: .loaded(QuotaPayload(
                planBadge: "Plus",
                windows: [QuotaWindow(id: "5h", label: "5h", remainingPercent: 82)],
                fetchedAt: now
            ))
        )

        #expect(QuotaDisplayMode.remaining.displayedPercent(fromRemaining: 9) == 9)
        #expect(QuotaDisplayMode.used.displayedPercent(fromRemaining: 9) == 91)
        #expect(QuotaDisplayMode.used.barFraction(fromRemaining: 9) == 0.91)

        #expect(
            MenuBarQuotaResolver.resolve(
                display: .off,
                snapshots: [snapA, snapB],
                displayMode: .remaining,
                lowThresholdPercent: 15,
                hideUnconfiguredAccounts: true
            ) == nil
        )

        let tightestRemaining = MenuBarQuotaResolver.resolve(
            display: .tightest,
            snapshots: [snapA, snapB],
            displayMode: .remaining,
            lowThresholdPercent: 15,
            hideUnconfiguredAccounts: true
        )
        #expect(tightestRemaining?.text == "9%")
        #expect(tightestRemaining?.isLow == true)

        let tightestUsed = MenuBarQuotaResolver.resolve(
            display: .tightest,
            snapshots: [snapA, snapB],
            displayMode: .used,
            lowThresholdPercent: 15,
            hideUnconfiguredAccounts: true
        )
        #expect(tightestUsed?.text == "91%")
        #expect(tightestUsed?.isLow == true)

        let specificAccount = MenuBarQuotaResolver.resolve(
            display: .account(idB),
            snapshots: [snapA, snapB],
            displayMode: .remaining,
            lowThresholdPercent: 15,
            hideUnconfiguredAccounts: true
        )
        #expect(specificAccount?.text == "82%")
        #expect(specificAccount?.isLow == false)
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

        struct FakeEnv: EnvironmentReading {
            func value(for key: String) -> String? { nil }
            func homeDirectoryPath() -> String { "/Users/wqq" }
        }
        let agyDefault = AccountIdentity(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!,
            provider: .antigravity,
            alias: "默认",
            source: .systemDefault,
            isDefaultActive: true
        )
        let defaultCmd = ProfileLoginCommand.command(
            for: agyDefault,
            agyPath: "/Users/wqq/.local/bin/agy",
            environment: FakeEnv()
        )
        #expect(defaultCmd == "HOME='/Users/wqq/Library/Application Support/Tide/profiles/antigravity-00000000' AGY_CLI_FORCE_FILE_TOKEN_STORAGE=1 '/Users/wqq/.local/bin/agy' login")

        let codexDefault = AccountIdentity(provider: .codex, alias: "主力", source: .systemDefault, isDefaultActive: true)
        #expect(ProfileLoginCommand.command(for: codexDefault) == nil)

        let codexAcc = AccountIdentity(
            provider: .codex,
            alias: "公司",
            source: .isolatedProfile(path: "/tmp/codex work")
        )
        #expect(ProfileLoginCommand.command(for: codexAcc) == "CODEX_HOME='/tmp/codex work' codex login")
    }
}
