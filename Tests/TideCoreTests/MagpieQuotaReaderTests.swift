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

    func expandPath(_ path: String) -> String {
        path.replacingOccurrences(of: "~", with: "/Users/test")
    }
    func fileExists(atPath path: String) -> Bool {
        files[expandPath(path)] != nil
    }
    func isExecutableFile(atPath path: String) -> Bool {
        executables.contains(expandPath(path))
    }
    func readData(atPath path: String) throws -> Data {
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
