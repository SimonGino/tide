import Foundation
import Testing
@testable import TideCore

private struct MQMockClock: ClockProviding {
    let fixed: Date
    func now() -> Date { fixed }
}

private struct MQMockEnv: EnvironmentReading {
    var vars: [String: String] = [:]
    func value(for key: String) -> String? { vars[key] }
    func homeDirectoryPath() -> String { "/Users/test" }
}

private final class MQMockFiles: FileAccessing, @unchecked Sendable {
    var files: [String: Data] = [:]
    var executables: Set<String> = []
    private(set) var writeCount = 0
    private(set) var reads: [String] = []

    func expandPath(_ path: String) -> String {
        path.replacingOccurrences(of: "~", with: "/Users/test")
    }
    func listDirectory(atPath path: String) -> [String] {
        let prefix = expandPath(path) + "/"
        return files.keys.filter { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) }
    }
    func fileExists(atPath path: String) -> Bool {
        files[expandPath(path)] != nil
    }
    func isExecutableFile(atPath path: String) -> Bool {
        executables.contains(expandPath(path))
    }
    func readData(atPath path: String) throws -> Data {
        reads.append(expandPath(path))
        guard let data = files[expandPath(path)] else {
            throw ProviderFailure(.unconfigured, "missing")
        }
        return data
    }
    func writeDataAtomically(_ data: Data, toPath path: String) throws {
        writeCount += 1
        files[expandPath(path)] = data
    }
}

private final class MQMockKeychain: KeychainAccessing, @unchecked Sendable {
    func readGenericPassword(service: String, account: String?, policy: KeychainReadPolicy) throws -> String? { nil }
    func writeAppOwnedSecret(service: String, account: String, value: String) throws {}
    func deleteAppOwnedSecret(service: String, account: String) throws {}
}

private struct MQMockHTTP: HTTPClient {
    let handler: @Sendable (HTTPRequest) throws -> HTTPResponse
    func send(_ request: HTTPRequest) async throws -> HTTPResponse { try handler(request) }
}

private struct MQMockRunner: ProcessRunning {
    let result: ProcessResult
    func run(
        executablePath: String,
        arguments: [String],
        environmentOverrides: [String: String],
        timeout: TimeInterval
    ) async throws -> ProcessResult {
        result
    }
}

@Suite("Magpie Quota Reader Tests")
struct MagpieQuotaReaderTests {
    private let now = FastRFC3339Parser.parse("2026-12-24T23:00:00+08:00")!
    private let routingPath = "/cache/routing/2026-12-24.jsonl"
    private let suspended = MagpieQuotaLookup.accountSuspended(message: "Claude 账号已暂停或受限，请前往 claude.ai/restricted 查看详情或申诉。")
    private let restriction = #"{"time":"2026-12-24T21:48:00+08:00","status":403,"tries":[{"fail":"restricted","rest":{"key":"claude@user@example.com"}}]}"#
    private let success = #"{"time":"2026-12-24T21:52:00+08:00","status":200,"order":[{"provider":"claude","who":"USER@example.com"}]}"#

    private func cache(read: String = "21:46:35", alert: Bool = true, other: Bool = false) -> MQMockFiles {
        let files = MQMockFiles()
        let second = other ? #", "claude/other":{"at":"2026-12-24T21:40:00+08:00","quota":{"provider":"claude","windows":[{"name":"5h","used":36}]}}"# : ""
        files.files["/cache/quotas.json"] = Data("""
        {"claude/ignored":{"at":"2026-12-24T22:46:00+08:00","quota":{
          "user":" User@example.com ","provider":"claude","readAt":"2026-12-24T\(read)+08:00",
          "windows":[{"name":"5 hours","used":0,"notReadSince":"2026-12-24T22:46:00+08:00"},
                     {"name":"7 days","used":25,"resetsAt":"2026-12-28T03:00:00+08:00"}]}}\(second)}
        """.utf8)
        if alert {
            files.files["/cache/signin-alerts.json"] = Data(#"{"claude|user@example.com|gone":{"at":"2026-12-24T21:50:57.099837+08:00"}}"#.utf8)
        }
        return files
    }

    private func lookup(_ files: MQMockFiles) -> MagpieQuotaLookup {
        MagpieQuotaReader(fileAccess: files, quotasPath: "/cache/quotas.json").lookupQuota(for: .claude, now: now)
    }

    @Test("Remote readAt wins over local rollover; both plain and compressed restrictions invalidate the quota", arguments: [false, true])
    func localRollover(compressed: Bool) async {
        let files = cache()
        if compressed {
            // gzip of restriction + newline
            files.files[routingPath + ".gz"] = Data(base64Encoded: "H4sIAAAAAAAC/xWLzQoCMRCD7z5Gru7K7FhEetqH8CYeSneEYovSH1BK393ZS0i+JB01JIEFE1/mhWc2N16suVqiI+2KCaW62gqsofOEmoOov3c8XYj6zFKU+SqbTvcA2/GSn1Y+urbJ2orkVb4ufaKc/DthjMc4/AEvl4NFewAAAA==")
        } else {
            files.files[routingPath] = Data(restriction.utf8)
        }
        #expect(lookup(files) == suspended)
        #expect(MagpieQuotaReader(fileAccess: files, quotasPath: "/cache/quotas.json").latestQuota(for: .claude, now: now) == nil)
        let provider = ClaudeProvider(fileAccess: files, keychain: MQMockKeychain(), environment: MQMockEnv(),
                                      clock: MQMockClock(fixed: now), magpieQuotasPath: "/cache/quotas.json")
        let snapshot = await provider.fetch(account: AccountIdentity(provider: .claude, alias: "主力", source: .systemDefault))
        #expect(snapshot.state == .accountSuspended(message: ClaudeUsageMapper.suspendedMessage, cached: nil))
        #expect(files.writeCount == 0)
    }

    @Test("Sign-in alert alone is an authentication failure; a restricted route alone is sufficient")
    func independentSignals() {
        let files = cache()
        #expect(lookup(files) == .authExpired(message: "Claude 登录已过期，请重新登录。"))
        files.files.removeValue(forKey: "/cache/signin-alerts.json")
        files.files[routingPath] = Data(restriction.utf8)
        #expect(lookup(files) == suspended)
        files.files[routingPath] = Data(success.replacingOccurrences(of: "200,", with: #"403,"error":"on hold: user@example.com","#).utf8)
        #expect(lookup(files) == suspended)
    }

    @Test("A newer quota fetch or a later completed success for that account heals a restriction")
    func selfHealing() {
        let refreshed = cache(read: "21:53:00")
        refreshed.files[routingPath] = Data(restriction.utf8)
        guard case .loaded = lookup(refreshed) else { Issue.record("Expected a new quota fetch to win"); return }
        let files = cache()
        for bad in [success.replacingOccurrences(of: "USER", with: "OTHER"),
                    success.replacingOccurrences(of: "200,", with: #"200,"done":false,"#),
                    success.replacingOccurrences(of: "200,", with: #"200,"error":"failed","#),
                    success.replacingOccurrences(of: "21:52:00", with: "21:49:00"),
                    success.replacingOccurrences(of: "21:52:00", with: "21:50:57.099837")] {
            files.files[routingPath] = Data("\(restriction)\n\(bad)".utf8)
            #expect(lookup(files) == suspended)
        }
        files.files[routingPath] = Data("\(restriction)\n\(success)".utf8)
        guard case .loaded(let payload) = lookup(files) else { Issue.record("Expected same-account recovery"); return }
        #expect(payload.accountEmail == nil)
        #expect(payload.fetchedAt == FastRFC3339Parser.parse("2026-12-24T21:46:35+08:00"))
    }

    @Test("The failed seat is invalidated, not the healthy fallback seat")
    func multipleAccounts() {
        let files = cache(other: true)
        files.files[routingPath] = Data("""
        {"time":"2026-12-24T21:55:00+08:00","status":200,"order":[{"id":"a","provider":"claude","who":"user@example.com"},{"id":"b","provider":"claude","who":"other"}],"tries":[{"id":"a","rest":{"by":"restricted"}},{"id":"b","status":200}]}
        """.utf8)
        guard case .loaded(let payload) = lookup(files) else { Issue.record("Expected healthy fallback"); return }
        #expect(payload.windows.map(\.remainingPercent) == [64])
    }

    @Test("Expiry warnings, unknown alert kinds and other providers do not invalidate a usable quota",
          arguments: ["claude|user@example.com|ends", "claude|user@example.com|warning", "codex|user@example.com|gone"])
    func ignoredAlert(key: String) {
        let files = cache(alert: false)
        files.files["/cache/signin-alerts.json"] = Data("""
        {"\(key)":{"at":"2026-12-24T22:00:00+08:00","until":"2026-12-28T22:00:00+08:00"}}
        """.utf8)
        guard case .loaded = lookup(files) else { Issue.record("Expected usable quota"); return }
        files.files["/cache/quotas.json"] = nil
        #expect(lookup(files) == .unavailable)
    }

    @Test("Only account restrictions in quota errors indicate suspension", arguments: ["feature disabled", "model restricted"])
    func nonAccountError(message: String) {
        let files = MQMockFiles()
        files.files["/cache/quotas.json"] = Data("""
        {"claude/user@example.com":{"at":"2026-12-24T22:00:00+08:00","error":"\(message)"}}
        """.utf8)
        #expect(lookup(files) == .unavailable)
    }

    @Test("A real restricted rest may omit at; an expired rest never overrides the quota")
    func restDeadline() {
        let files = cache(alert: false)
        let path = "/cache/rests.json"
        files.files[path] = Data("""
        {"claude@user@example.com":{"why":"restricted","by":"disabled","key":"claude@user@example.com",
          "status":403,"until":"2027-01-23T23:00:00+08:00"}}
        """.utf8)
        #expect(lookup(files) == suspended)
        for until in ["22:59:59", "23:00:00"] {
            files.files[path] = Data("""
            {"claude@user@example.com":{"why":"restricted","at":"2026-12-24T22:00:00+08:00",
              "until":"2026-12-24T\(until)+08:00"}}
            """.utf8)
            guard case .loaded = lookup(files) else { Issue.record("Expired rest blocked the quota"); return }
        }
    }

    @Test("Active account-specific restrictions override the cached quota; unrelated or expired rests do not")
    func activeRest() {
        let files = cache(alert: false)
        let rest = #"{"claude@user@example.com":{"why":"restricted","until":"2026-12-25T02:00:00+08:00"}}"#
        files.files["/cache/rests.json"] = Data(rest.utf8)
        #expect(lookup(files) == suspended)
        for ignored in [rest.replacingOccurrences(of: "user", with: "another"), rest.replacingOccurrences(of: "25T", with: "24T"),
                        rest.replacingOccurrences(of: #""why""#, with: #""at":"2026-12-24T21:30:00+08:00","why""#),
                        rest.replacingOccurrences(of: "claude", with: "codex")] {
            files.files["/cache/rests.json"] = Data(ignored.utf8)
            guard case .loaded = lookup(files) else { Issue.record("Unexpected rest match"); return }
        }
    }

    @Test("Routing filters raw lines before decoding and stops at the first resolved record")
    func rawFilterAndStop() {
        let files = cache(alert: false)
        let unrelated = success.replacingOccurrences(of: "USER", with: "other")
        let older = restriction.replacingOccurrences(of: "21:48:00", with: "21:20:00")
        files.files[routingPath] = Data([older, restriction, success, unrelated].joined(separator: "\n").utf8)
        let reader = MagpieRoutingReader(fileAccess: files, routingDirectory: "/cache/routing")
        var inspected = 0
        var visited: [Int] = []
        reader.forEachRecentRecord(on: "2026-12-24", shouldParseLine: { raw in
            inspected += 1
            return raw.range(of: Data("USER@".utf8)) != nil
        }) { line, _, stop in
            visited.append(line.number("status") ?? 0)
            stop = true
        }
        #expect(inspected == 2)
        #expect(visited == [200])
        // The real filter must match USER@ in a differently cased success before an older restriction.
        guard case .loaded = lookup(files) else { Issue.record("Expected same-account recovery"); return }
        files.files["/cache/routing/2026-12-23.jsonl"] = Data()
        files.files[routingPath] = Data([older, unrelated].joined(separator: "\n").utf8)
        guard case .loaded = lookup(files) else { Issue.record("Pre-cutoff signal was used"); return }
        #expect(!files.reads.contains("/cache/routing/2026-12-23.jsonl"))
    }

    @Test("A quota without an account key matches a case-insensitive provider keyword")
    func providerOnlyRoute() {
        let files = cache(alert: false)
        files.files["/cache/quotas.json"] = Data("""
        {"claude":{"at":"2026-12-24T21:46:35+08:00","quota":{"windows":[{"name":"5h","used":0}]}}}
        """.utf8)
        files.files[routingPath] = Data(restriction.replacingOccurrences(of: "claude", with: "ClAuDe").utf8)
        #expect(lookup(files) == suspended)
    }

    @Test("Only the most recent three relevant daily logs and non-secret sidecars are read")
    func readBudget() {
        let files = cache(alert: false)
        files.files["/cache/quotas.json"] = Data("""
        {"claude/user@example.com":{"at":"2026-12-20T21:46:35+08:00","quota":{
          "windows":[{"name":"7d","used":10,"resetsAt":"2026-12-26T21:46:35+08:00"}]}}}
        """.utf8)
        for day in 20...24 { files.files["/cache/routing/2026-12-\(day).jsonl"] = Data() }
        guard case .loaded = lookup(files) else { Issue.record("Expected fresh weekly quota"); return }
        #expect(files.reads.filter { $0.contains("/routing/") } == [24, 23, 22].map { "/cache/routing/2026-12-\($0).jsonl" })
        #expect(Set(files.reads.filter { !$0.contains("/routing/") }) == ["/cache/quotas.json", "/cache/signin-alerts.json", "/cache/rests.json"])
    }

    @Test("Fresh errors or alerts can identify an invalid account even with no usable quota")
    func missingQuota() {
        let files = cache()
        files.files["/cache/quotas.json"] = nil
        #expect(lookup(files) == .authExpired(message: "Claude 登录已过期，请重新登录。"))
        files.files[routingPath] = Data(restriction.utf8)
        #expect(lookup(files) == suspended)
        files.files.removeAll()
        let error = #"{"claude/user@example.com":{"at":"2026-12-24T21:40:00+08:00","error":"account_suspended user@example.com"}}"#
        files.files["/cache/quotas.json"] = Data(error.utf8)
        #expect(lookup(files) == suspended)
        files.files["/cache/quotas.json"] = Data(error.replacingOccurrences(of: "account_suspended", with: "401").utf8)
        #expect(lookup(files) == .authExpired(message: "Claude 登录已过期，请重新登录。"))
        files.files["/cache/quotas.json"] = nil
        files.files["/cache/signin-alerts.json"] = Data(#"{"claude|user|gone":{"at":"2026-12-24T23:05:01+08:00"},"claude|other|disabled":{"at":"2026-12-15T21:40:00+08:00"}}"#.utf8)
        #expect(lookup(files) == .unavailable)
    }

    @Test("A newer generic alert cannot obscure a restricted alert; stale or future signals are ignored")
    func multipleAlertsAndShifts() {
        let files = cache()
        files.files["/cache/signin-alerts.json"] = Data("""
        {"claude|user@example.com|gone":{"at":"2026-12-24T21:50:57+08:00"},
         "claude|user@example.com|disabled":{"at":"2026-12-24T21:48:57+08:00"}}
        """.utf8)
        #expect(lookup(files) == suspended)
        files.files["/cache/signin-alerts.json"] = nil
        files.files[routingPath] = Data(restriction.replacingOccurrences(of: "21:48:00", with: "21:46:30").utf8)
        #expect(lookup(files) == suspended)
        files.files[routingPath] = Data(restriction.replacingOccurrences(of: "21:48:00", with: "21:46:29").utf8)
        guard case .loaded = lookup(files) else { Issue.record("Out-of-tolerance restriction"); return }
    }

    @Test("A healthy quota never exposes account identifiers in its display fields")
    func displayPrivacy() throws {
        let files = MQMockFiles()
        files.files["/cache/quotas.json"] = Data("""
        {"claude/user@example.com":{"at":"2026-12-24T21:40:00+08:00","quota":{
           "plan":"user@example.com","windows":[{"name":"5h","used":42},{"name":"7d · user@example.com","used":10}]}}}
        """.utf8)
        guard case .loaded(let payload) = lookup(files) else { Issue.record("Expected anonymous quota"); return }
        #expect(payload.planBadge == nil)
        #expect(payload.windows.count == 1)
        #expect(!String(decoding: try JSONEncoder().encode(payload), as: UTF8.self).contains("@"))
    }

    @Test("MagpieQuotaReader picks newest active Claude snapshot and ignores stale/errored entries")
    func picksNewestFreshClaudeAndRejectsStale() {
        // 2026-12-15T10:45:30Z == 2026-12-15T18:45:30+08:00
        let now = FastRFC3339Parser.parse("2026-12-15T18:45:30+08:00")!
        let files = MQMockFiles()
        files.files["/Users/test/.config/magpie/quotas.json"] = Data("""
        {
          "claude/old@example.com": {
            "at": "2026-10-08T21:06:52.109868+08:00",
            "quota": {
              "provider": "claude",
              "plan": "max",
              "user": "old@example.com",
              "windows": [
                { "name": "5 hours", "used": 3, "resetsAt": "2026-10-09T01:29:00+08:00" },
                { "name": "7 days", "used": 8, "resetsAt": "2026-10-12T05:59:00+08:00" }
              ],
              "readAt": "2026-10-08T21:06:50.734791+08:00"
            }
          },
          "claude/errored@example.com": {
            "at": "2026-12-15T18:45:25+08:00",
            "error": "token expired",
            "quota": {
              "provider": "claude",
              "plan": "ultra",
              "windows": [
                { "name": "5 hours", "used": 1, "resetsAt": "2026-12-15T22:30:00+08:00" }
              ],
              "readAt": "2026-12-15T18:45:25+08:00"
            }
          },
          "claude/active@example.com": {
            "at": "2026-12-15T18:45:13.830642+08:00",
            "quota": {
              "provider": "claude",
              "plan": "pro",
              "user": "active@example.com",
              "windows": [
                { "name": "7 days · Sonnet", "used": 15, "resetsAt": "2026-12-16T04:00:00+08:00" },
                { "name": "7 days", "used": 68, "resetsAt": "2026-12-16T04:00:00+08:00" },
                { "name": "5 hours", "used": 27, "resetsAt": "2026-12-15T22:30:00+08:00" }
              ],
              "readAt": "2026-12-15T18:45:13.442712+08:00"
            }
          },
          "codex/stale@example.com": {
            "at": "2026-11-18T12:13:44.398296+08:00",
            "quota": {
              "provider": "codex",
              "plan": "free",
              "windows": [
                { "name": "30 days", "used": 28, "resetsAt": "2026-11-22T23:36:55+08:00", "resetSecs": 386592 }
              ],
              "readAt": "2026-11-18T12:13:44.398287+08:00"
            }
          }
        }
        """.utf8)

        let reader = MagpieQuotaReader(fileAccess: files)

        let claude = reader.latestQuota(for: .claude, now: now)
        #expect(claude != nil)
        #expect(claude?.planBadge == "Pro")
        #expect(claude?.sourceLabel == "Magpie")
        #expect(claude?.windows.map(\.label) == ["5h", "7d", "7d · Sonnet"])
        #expect(claude?.windows.map(\.remainingPercent) == [73, 32, 85])
        #expect(claude?.windows[0].resetsAt == FastRFC3339Parser.parse("2026-12-15T22:30:00+08:00"))

        // Stale codex entry (27 days old + past reset) must be rejected.
        let codex = reader.latestQuota(for: .codex, now: now)
        #expect(codex == nil)
        #expect(files.writeCount == 0)
    }

    @Test("MagpieQuotaReader keeps 2-day-old snapshot when a weekly window still resets in the future")
    func keepsActiveWeeklyWindowAcrossIdleDays() {
        let now = FastRFC3339Parser.parse("2026-12-15T18:00:00+08:00")!
        let files = MQMockFiles()
        files.files["/Users/test/.config/magpie/quotas.json"] = Data("""
        {
          "codex/work@example.com": {
            "at": "2026-12-13T10:00:00+08:00",
            "quota": {
              "provider": "codex",
              "plan": "plus",
              "windows": [
                { "name": "5 hours", "used": 10, "resetsAt": "2026-12-13T15:00:00+08:00" },
                { "name": "7 days", "used": 42, "resetsAt": "2026-12-18T10:00:00+08:00" }
              ],
              "readAt": "2026-12-13T10:00:00+08:00"
            }
          }
        }
        """.utf8)

        let reader = MagpieQuotaReader(fileAccess: files)
        let codex = reader.latestQuota(for: .codex, now: now)
        #expect(codex?.planBadge == "Plus")
        #expect(codex?.windows.map(\.label) == ["5h", "7d"])
        #expect(codex?.windows.map(\.remainingPercent) == [90, 58])
    }

    @Test("MagpieQuotaReader maps Antigravity agy-tui aside pool windows")
    func parsesAntigravityAsidePools() {
        let now = FastRFC3339Parser.parse("2026-12-15T10:00:00+08:00")!
        let files = MQMockFiles()
        files.files["/Users/test/.config/magpie/quotas.json"] = Data("""
        {
          "agy-tui/acct-1": {
            "at": "2026-12-15T09:30:00+08:00",
            "quota": {
              "provider": "agy-tui",
              "windows": [
                { "name": "Claude Opus 5.5", "used": 2.0, "pool": "Claude & GPT" },
                { "name": "7 days", "used": 24.5, "resetsAt": "2026-12-19T13:20:53Z", "pool": "Gemini", "aside": true },
                { "name": "5 hours", "used": 6.5, "resetsAt": "2026-12-15T14:00:00+08:00", "pool": "Gemini", "aside": true },
                { "name": "7 days", "used": 2.0, "resetsAt": "2026-12-19T13:20:53Z", "pool": "Claude & GPT", "aside": true },
                { "name": "5 hours", "used": 0, "pool": "Claude & GPT", "aside": true }
              ],
              "readAt": "2026-12-15T09:30:00+08:00"
            }
          }
        }
        """.utf8)

        let reader = MagpieQuotaReader(fileAccess: files)
        let agy = reader.latestQuota(for: .antigravity, now: now)
        #expect(agy != nil)
        #expect(agy?.sourceLabel == "Magpie")
        #expect(agy?.windows.map(\.label) == ["Gemini · 5h", "Gemini · 7d", "Claude · 5h", "Claude · 7d"])
        #expect(agy?.windows.map(\.remainingPercent) == [93.5, 75.5, 100.0, 98.0])
    }

    @Test("ClaudeProvider falls back to Magpie for systemDefault when local credentials are empty or expired, never for isolatedProfile")
    func claudeProviderMagpieFallback() async {
        let now = FastRFC3339Parser.parse("2026-12-15T18:45:30+08:00")!
        let files = MQMockFiles()
        // Mirrors real Magpie-held local file where accessToken is empty and expiresAt is 0.
        files.files["/Users/test/.claude/.credentials.json"] = Data("""
        {
          "claudeAiOauth": {
            "accessToken": "",
            "expiresAt": 0,
            "subscriptionType": "pro"
          }
        }
        """.utf8)
        files.files["/Users/test/.config/magpie/quotas.json"] = Data("""
        {
          "claude/user@example.com": {
            "at": "2026-12-15T18:45:13+08:00",
            "quota": {
              "provider": "claude",
              "plan": "pro",
              "windows": [
                { "name": "5 hours", "used": 27, "resetsAt": "2026-12-15T22:30:00+08:00" },
                { "name": "7 days", "used": 68, "resetsAt": "2026-12-16T04:00:00+08:00" }
              ],
              "readAt": "2026-12-15T18:45:13+08:00"
            }
          }
        }
        """.utf8)

        let http = MQMockHTTP { _ in
            Issue.record("HTTP should not be called when falling back from empty local token to Magpie cache")
            return HTTPResponse(statusCode: 500)
        }
        let provider = ClaudeProvider(
            http: http,
            processRunner: MQMockRunner(result: ProcessResult(exitCode: 0, stdout: "", stderr: "")),
            fileAccess: files,
            keychain: MQMockKeychain(),
            environment: MQMockEnv(),
            clock: MQMockClock(fixed: now),
            allowForeignKeychainRead: false
        )

        let defaultAcc = AccountIdentity(provider: .claude, alias: "主力", source: .systemDefault, isDefaultActive: true)
        let snap = await provider.fetch(account: defaultAcc)
        #expect(snap.planBadge == "Pro")
        #expect(snap.state.activePayload?.sourceLabel == "Magpie")
        #expect(snap.windows.map(\.remainingPercent) == [73, 32])

        // Isolated profile must NOT accidentally inherit Magpie's systemDefault quota.
        let isolatedAcc = AccountIdentity(provider: .claude, alias: "备用", source: .isolatedProfile(path: "/tmp/empty-claude"))
        let isolatedSnap = await provider.fetch(account: isolatedAcc)
        if case .unconfigured = isolatedSnap.state {
            // expected
        } else {
            Issue.record("Expected isolatedProfile without credentials to stay unconfigured, got \(isolatedSnap.state)")
        }

        // When native credentials ARE valid, native HTTP wins over Magpie.
        files.files["/Users/test/.claude/.credentials.json"] = Data("""
        {
          "claudeAiOauth": {
            "accessToken": "tok_native",
            "subscriptionType": "claude_max"
          }
        }
        """.utf8)
        let nativeHTTP = MQMockHTTP { _ in
            HTTPResponse(
                statusCode: 200,
                body: Data(#"{"five_hour":{"utilization":12},"seven_day":{"utilization":20}}"#.utf8)
            )
        }
        let nativeProvider = ClaudeProvider(
            http: nativeHTTP,
            processRunner: MQMockRunner(result: ProcessResult(exitCode: 0, stdout: "", stderr: "")),
            fileAccess: files,
            keychain: MQMockKeychain(),
            environment: MQMockEnv(),
            clock: MQMockClock(fixed: now),
            allowForeignKeychainRead: false
        )
        let nativeSnap = await nativeProvider.fetch(account: defaultAcc)
        #expect(nativeSnap.planBadge == "Max")
        #expect(nativeSnap.state.activePayload?.sourceLabel == nil)
        #expect(nativeSnap.windows.map(\.remainingPercent) == [88, 80])
        #expect(files.writeCount == 0)
    }

    @Test("CodexProvider falls back to fresh Magpie snapshot when auth.json is missing")
    func codexProviderMagpieFallback() async {
        let now = FastRFC3339Parser.parse("2026-12-15T18:45:30+08:00")!
        let files = MQMockFiles()
        files.files["/Users/test/.config/magpie/quotas.json"] = Data("""
        {
          "codex/user@example.com": {
            "at": "2026-12-15T18:40:00+08:00",
            "quota": {
              "provider": "codex",
              "plan": "prolite",
              "windows": [
                { "name": "5 hours", "used": 14, "resetsAt": "2026-12-15T22:00:00+08:00" },
                { "name": "7 days", "used": 33, "resetsAt": "2026-12-20T00:00:00+08:00" }
              ],
              "readAt": "2026-12-15T18:40:00+08:00"
            }
          }
        }
        """.utf8)

        let provider = CodexProvider(
            http: MQMockHTTP { _ in HTTPResponse(statusCode: 500) },
            fileAccess: files,
            keychain: MQMockKeychain(),
            environment: MQMockEnv(),
            clock: MQMockClock(fixed: now)
        )
        let account = AccountIdentity(provider: .codex, alias: "主力", source: .systemDefault, isDefaultActive: true)
        let snap = await provider.fetch(account: account)
        #expect(snap.planBadge == "Pro 100")
        #expect(snap.state.activePayload?.sourceLabel == "Magpie")
        #expect(snap.windows.map(\.remainingPercent) == [86, 67])
        #expect(files.writeCount == 0)
    }

    @Test("AntigravityProvider falls back to Magpie when agy CLI is unavailable")
    func antigravityProviderMagpieFallback() async {
        let now = FastRFC3339Parser.parse("2026-12-15T10:00:00+08:00")!
        let files = MQMockFiles()
        files.files["/Users/test/.config/magpie/quotas.json"] = Data("""
        {
          "agy-tui/acct-1": {
            "at": "2026-12-15T09:50:00+08:00",
            "quota": {
              "provider": "agy-tui",
              "windows": [
                { "name": "5 hours", "used": 10, "pool": "Gemini", "aside": true },
                { "name": "7 days", "used": 25, "pool": "Gemini", "aside": true }
              ],
              "readAt": "2026-12-15T09:50:00+08:00"
            }
          }
        }
        """.utf8)

        let provider = AntigravityProvider(
            processRunner: MQMockRunner(result: ProcessResult(exitCode: 1, stdout: "", stderr: "not found")),
            fileAccess: files,
            environment: MQMockEnv(),
            clock: MQMockClock(fixed: now)
        )
        let account = AccountIdentity(provider: .antigravity, alias: "默认", source: .systemDefault, isDefaultActive: true)
        let snap = await provider.fetch(account: account)
        #expect(snap.state.activePayload?.sourceLabel == "Magpie")
        #expect(snap.windows.map(\.label) == ["Gemini · 5h", "Gemini · 7d"])
        #expect(snap.windows.map(\.remainingPercent) == [90, 75])
    }

    @Test("QuotaPayload remains Codable-compatible with JSON omitting sourceLabel")
    func quotaPayloadBackwardCompatibleDecoding() throws {
        let legacyJSON = Data("""
        {
          "planBadge": "Pro",
          "windows": [
            { "id": "5h", "label": "5h", "remainingPercent": 80 }
          ],
          "fetchedAt": 1000
        }
        """.utf8)
        let decoded = try JSONDecoder().decode(QuotaPayload.self, from: legacyJSON)
        #expect(decoded.planBadge == "Pro")
        #expect(decoded.sourceLabel == nil)
        #expect(decoded.windows.count == 1)
    }
}
