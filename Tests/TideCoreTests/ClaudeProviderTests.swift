import Foundation
import Testing
@testable import TideCore

private struct ClaudeMockClock: ClockProviding {
    let fixed: Date
    func now() -> Date { fixed }
}

private struct ClaudeMockEnv: EnvironmentReading {
    var vars: [String: String] = [:]
    func value(for key: String) -> String? { vars[key] }
    func homeDirectoryPath() -> String { "/Users/test" }
}

private final class ClaudeMockFiles: FileAccessing, @unchecked Sendable {
    var files: [String: Data] = [:]
    var executables: Set<String> = []
    func expandPath(_ path: String) -> String { path.replacingOccurrences(of: "~", with: "/Users/test") }
    func fileExists(atPath path: String) -> Bool { files[expandPath(path)] != nil }
    func isExecutableFile(atPath path: String) -> Bool { executables.contains(expandPath(path)) }
    func readData(atPath path: String) throws -> Data {
        guard let d = files[expandPath(path)] else { throw ProviderFailure(.unconfigured, "missing") }
        return d
    }
    func writeDataAtomically(_ data: Data, toPath path: String) throws { files[expandPath(path)] = data }
}

private final class ClaudeMockKeychain: KeychainAccessing, @unchecked Sendable {
    var secrets: [String: String]
    private(set) var lastPolicy: KeychainReadPolicy?
    init(secrets: [String: String] = [:]) { self.secrets = secrets }
    func readGenericPassword(service: String, account: String?, policy: KeychainReadPolicy) throws -> String? {
        lastPolicy = policy
        return secrets["\(service)::\(account ?? "")"]
    }
    func writeAppOwnedSecret(service: String, account: String, value: String) throws {}
    func deleteAppOwnedSecret(service: String, account: String) throws {}
}

private struct ClaudeMockHTTP: HTTPClient {
    let handler: @Sendable (HTTPRequest) throws -> HTTPResponse
    func send(_ request: HTTPRequest) async throws -> HTTPResponse { try handler(request) }
}

private struct ClaudeMockRunner: ProcessRunning {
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

@Suite("Claude Provider Tests")
struct ClaudeProviderTests {
    @Test("ClaudeUsageMapper parses 5h, 7d, and 7d Fable scoped weekly limits")
    func claudeWindowParsing() throws {
        let now = Date(timeIntervalSince1970: 1_797_220_000)
        let json = Data("""
        {
          "five_hour": { "utilization": 91.0, "resets_at": "2026-12-14T07:00:00Z" },
          "seven_day": { "utilization": 93.0, "resets_at": "2026-12-16T20:00:00Z" },
          "limits": [
            {
              "kind": "weekly_scoped",
              "scope": { "model": { "display_name": "Fable" } },
              "percent": 39.0,
              "resets_at": "2026-12-16T20:00:00Z"
            }
          ]
        }
        """.utf8)
        let creds = ClaudeOAuthCredentials(accessToken: "sk-ant-oat", subscriptionType: "claude_max", rateLimitTier: "default_5x")
        let payload = try ClaudeUsageMapper.map(response: HTTPResponse(statusCode: 200, body: json), credentials: creds, now: now)

        #expect(payload.planBadge == "Max")
        #expect(payload.windows.map(\.label) == ["5h", "7d", "7d · Fable"])
        #expect(payload.windows[0].remainingPercent == 9.0)
        #expect(payload.windows[1].remainingPercent == 7.0)
        #expect(payload.windows[2].remainingPercent == 61.0)
    }

    @Test("ClaudeProvider enforces failClosedNoUI on Keychain reads and supports isolated profiles")
    func claudeKeychainPolicyAndProfile() async {
        let now = Date(timeIntervalSince1970: 1_797_220_000)
        let keychain = ClaudeMockKeychain(secrets: [
            "Claude Code-credentials::": #"{"claudeAiOauth":{"accessToken":"tok_kc","subscriptionType":"max","rateLimitTier":"20x"}}"#
        ])
        let http = ClaudeMockHTTP { req in
            #expect(req.headers["anthropic-beta"] == "oauth-2025-04-20")
            #expect(req.headers["Authorization"] == "Bearer tok_kc")
            return HTTPResponse(
                statusCode: 200,
                body: Data(#"{"five_hour":{"utilization":10},"seven_day":{"utilization":20}}"#.utf8)
            )
        }

        // Disabled by default -> returns unconfigured without touching foreign Keychain
        let defaultProvider = ClaudeProvider(
            http: http,
            processRunner: ClaudeMockRunner(result: ProcessResult(exitCode: 0, stdout: "", stderr: "")),
            fileAccess: ClaudeMockFiles(),
            keychain: keychain,
            environment: ClaudeMockEnv(),
            clock: ClaudeMockClock(fixed: now),
            allowForeignKeychainRead: false
        )
        let acc = AccountIdentity(provider: .claude, alias: "主力", source: .systemDefault, isDefaultActive: true)
        let unconfiguredSnap = await defaultProvider.fetch(account: acc)
        if case .unconfigured = unconfiguredSnap.state {
            #expect(keychain.lastPolicy == nil)
        } else {
            Issue.record("Expected unconfigured when foreign keychain disabled")
        }

        // Enabled opt-in -> uses failClosedNoUI
        let optInProvider = ClaudeProvider(
            http: http,
            processRunner: ClaudeMockRunner(result: ProcessResult(exitCode: 0, stdout: "", stderr: "")),
            fileAccess: ClaudeMockFiles(),
            keychain: keychain,
            environment: ClaudeMockEnv(),
            clock: ClaudeMockClock(fixed: now),
            allowForeignKeychainRead: true
        )
        let loadedSnap = await optInProvider.fetch(account: acc)
        #expect(keychain.lastPolicy == .failClosedNoUI)
        #expect(loadedSnap.planBadge == "Ultra")
        #expect(loadedSnap.tightestPercent == 80.0)
    }

    @Test("ClaudeUsageMapper validates claude-swap schemaVersion == 1")
    func claudeSwapParsing() throws {
        let now = Date(timeIntervalSince1970: 1_797_220_000)
        let okJSON = """
        {
          "schemaVersion": 1,
          "accounts": [
            {
              "slot": 2,
              "label": "alt",
              "plan": "Max",
              "usage": {
                "five_hour": { "utilization": 8 },
                "seven_day": { "utilization": 22 }
              }
            }
          ]
        }
        """
        let payload = try ClaudeUsageMapper.mapClaudeSwap(stdout: okJSON, slot: "2", now: now)
        #expect(payload.planBadge == "Max")
        #expect(payload.windows.map(\.remainingPercent) == [92, 78])

        let badVersion = #"{"schemaVersion": 2, "accounts": []}"#
        #expect(throws: ProviderFailure.self) {
            _ = try ClaudeUsageMapper.mapClaudeSwap(stdout: badVersion, slot: "2", now: now)
        }
    }
}
