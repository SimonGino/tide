import Foundation
import Testing
@testable import TideCore

private struct MockClock: ClockProviding {
    let fixed: Date
    func now() -> Date { fixed }
}

private struct MockEnv: EnvironmentReading {
    var vars: [String: String] = [:]
    var home: String = "/Users/test"
    func value(for key: String) -> String? { vars[key] }
    func homeDirectoryPath() -> String { home }
}

private final class MockFileAccess: FileAccessing, @unchecked Sendable {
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
            throw ProviderFailure(.unconfigured, "Missing mock file")
        }
        return data
    }
    func writeDataAtomically(_ data: Data, toPath path: String) throws {
        writeCount += 1
        files[expandPath(path)] = data
    }
}

private final class MockProcessRunner: ProcessRunning, @unchecked Sendable {
    var lastEnvOverrides: [String: String] = [:]
    var resultToReturn = ProcessResult(exitCode: 0, stdout: "", stderr: "")
    var scriptedResults: [ProcessResult] = []
    private(set) var callCount = 0

    func run(
        executablePath: String,
        arguments: [String],
        environmentOverrides: [String: String],
        timeout: TimeInterval
    ) async throws -> ProcessResult {
        callCount += 1
        lastEnvOverrides = environmentOverrides
        if !scriptedResults.isEmpty {
            return scriptedResults.removeFirst()
        }
        return resultToReturn
    }
}

private struct MockHTTPClient: HTTPClient {
    let handler: @Sendable (HTTPRequest) throws -> HTTPResponse
    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        try handler(request)
    }
}

private struct MockKeychain: KeychainAccessing {
    var secrets: [String: String] = [:]
    func readGenericPassword(service: String, account: String?, policy: KeychainReadPolicy) throws -> String? {
        secrets["\(service)::\(account ?? "")"]
    }
    func writeAppOwnedSecret(service: String, account: String, value: String) throws {}
    func deleteAppOwnedSecret(service: String, account: String) throws {}
}

@Suite("Antigravity & Codex Provider Tests")
struct AntigravityCodexTests {
    @Test("AntigravityMapper parses real agy usage --json buckets in 5h -> 7d order")
    func antigravityMapping() throws {
        let sample = """
        {
          "command": {
            "name": "usage",
            "data": {
              "groups": [
                {
                  "name": "Gemini Models",
                  "buckets": [
                    {
                      "id": "gemini-weekly",
                      "name": "Weekly Limit Remaining",
                      "window": "weekly",
                      "remaining_fraction": 0.94,
                      "reset_time": "2026-12-20T00:31:00Z"
                    },
                    {
                      "id": "gemini-5h",
                      "name": "Five Hour Limit Remaining",
                      "window": "5h",
                      "remaining_fraction": 0.89,
                      "reset_time": "2026-12-14T07:06:45Z"
                    }
                  ]
                },
                {
                  "name": "Claude and GPT models",
                  "buckets": [
                    {
                      "id": "3p-5h",
                      "name": "Five Hour Limit Remaining",
                      "window": "5h",
                      "remaining_fraction": 1
                    }
                  ]
                }
              ]
            }
          }
        }
        """
        let now = Date(timeIntervalSince1970: 1_797_220_000)
        let payload = try AntigravityMapper.map(stdout: sample, now: now)
        #expect(payload.windows.map(\.label) == ["Gemini · 5h", "Gemini · 7d", "Claude · 5h"])
        #expect(Int(payload.windows[0].remainingPercent.rounded()) == 89)
        #expect(Int(payload.windows[1].remainingPercent.rounded()) == 94)
        #expect(payload.windows[2].resetsAt == nil)
    }

    @Test("AntigravityProvider passes isolated profile directory to agy subprocess")
    func antigravityIsolatedProfile() async {
        let files = MockFileAccess()
        files.executables.insert("/Users/test/.local/bin/agy")
        let runner = MockProcessRunner()
        runner.resultToReturn = ProcessResult(
            exitCode: 0,
            stdout: #"{"command":{"data":{"groups":[{"name":"Gemini Models","buckets":[{"id":"g5","window":"5h","remaining_fraction":0.5}]}]}}}"#,
            stderr: ""
        )
        let provider = AntigravityProvider(
            processRunner: runner,
            fileAccess: files,
            environment: MockEnv(),
            clock: MockClock(fixed: Date(timeIntervalSince1970: 1_797_220_000))
        )
        let account = AccountIdentity(
            provider: .antigravity,
            alias: "副号",
            source: .isolatedProfile(path: "~/.config/tide-agy-alt")
        )
        let snapshot = await provider.fetch(account: account)
        #expect(runner.lastEnvOverrides["HOME"] == "/Users/test/.config/tide-agy-alt")
        #expect(runner.lastEnvOverrides["AGY_CLI_FORCE_FILE_TOKEN_STORAGE"] == "1")
        #expect(runner.lastEnvOverrides["AGY_CLI_DISABLE_AUTO_UPDATE"] == "true")
        #expect(runner.lastEnvOverrides["GEMINI_HOME"] == "")
        #expect(runner.lastEnvOverrides["ANTIGRAVITY_APP_DATA_DIR"] == "")
        #expect(runner.lastEnvOverrides["AGY_ACP_FORCE_FILE_STORAGE"] == "")
        #expect(snapshot.windows.count == 1)
        #expect(snapshot.tightestPercent == 50.0)
    }

    @Test("AntigravityProvider prefers Tide-managed isolated profile on systemDefault over ~/.gemini and Magpie")
    func antigravitySystemDefaultPrefersManagedIsolatedProfile() async {
        let accountID = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
        let managedHome = "/Users/test/Library/Application Support/Tide/profiles/antigravity-00000000"

        let files = MockFileAccess()
        files.executables.insert("/Users/test/.local/bin/agy")
        files.files["\(managedHome)/.gemini/antigravity-cli/antigravity-oauth-token-unified"] = Data("isolated-token".utf8)
        files.files["\(managedHome)/.gemini/antigravity-cli/cli.log"] = Data(
            "I1216 19:46:49.312749 1 server_oauth.go:382] applyAuthResult: email=isolated-primary@example.com, authMethod=consumer, quotaProject=\n".utf8
        )
        // Shared home has a different email (e.g. another tool refreshed Keychain) and must be ignored.
        files.files["/Users/test/.gemini/antigravity-cli/cli.log"] = Data(
            "I1216 19:46:49.312749 1 server_oauth.go:382] applyAuthResult: email=shared-other@example.com, authMethod=consumer, quotaProject=\n".utf8
        )

        let runner = MockProcessRunner()
        runner.resultToReturn = ProcessResult(
            exitCode: 0,
            stdout: #"{"command":{"data":{"groups":[{"name":"Gemini Models","buckets":[{"id":"g5","window":"5h","remaining_fraction":0.9}]}]}}}"#,
            stderr: ""
        )
        let provider = AntigravityProvider(
            processRunner: runner,
            fileAccess: files,
            environment: MockEnv(home: "/Users/test"),
            clock: MockClock(fixed: Date(timeIntervalSince1970: 1_797_220_000)),
            retryDelayNanoseconds: 0
        )
        let account = AccountIdentity(
            id: accountID,
            provider: .antigravity,
            alias: "默认",
            source: .systemDefault,
            isDefaultActive: true
        )
        let snapshot = await provider.fetch(account: account)

        #expect(runner.lastEnvOverrides["HOME"] == managedHome)
        #expect(runner.lastEnvOverrides["AGY_CLI_FORCE_FILE_TOKEN_STORAGE"] == "1")
        #expect(snapshot.state.activePayload?.accountEmail == "isolated-primary@example.com")

        // When auth expires in the managed profile, it must report authExpired and NOT fall back to Magpie.
        files.files["/Users/test/.config/magpie/quotas.json"] = Data("""
        {
          "agy-tui:other": {
            "at": "2026-12-14T00:00:00Z",
            "quota": {
              "provider": "agy-tui",
              "readAt": "2026-12-14T00:00:00Z",
              "windows": [{"name": "5h", "pool": "Gemini Models", "used": 10, "aside": true}]
            }
          }
        }
        """.utf8)
        runner.resultToReturn = ProcessResult(
            exitCode: 1,
            stdout: "",
            stderr: "Error: Please sign in to view account usage."
        )
        let expiredSnap = await provider.fetch(account: account)
        if case .authExpired(let msg, _) = expiredSnap.state {
            #expect(msg.contains("浏览器登录"))
        } else {
            Issue.record("Expected authExpired for managed isolated default account, got \(expiredSnap.state)")
        }
    }

    @Test("AntigravityProvider forces file token storage on systemDefault when default file token exists and extracts email")
    func antigravitySystemDefaultFileTokenIsolationAndEmail() async {
        let files = MockFileAccess()
        files.executables.insert("/Users/test/.local/bin/agy")
        files.files["/Users/test/.gemini/antigravity-cli/antigravity-oauth-token-unified"] = Data("token-present".utf8)
        files.files["/Users/test/.gemini/antigravity-cli/cli.log"] = Data("""
        I1216 00:47:49.330817 474 server_oauth.go:322] applyAuthResult: email=old@example.com, authMethod=consumer, quotaProject=
        I1216 01:11:26.151899 1 server_oauth.go:322] applyAuthResult: email=primary@example.com, authMethod=consumer, quotaProject=
        """.utf8)

        let runner = MockProcessRunner()
        runner.resultToReturn = ProcessResult(
            exitCode: 0,
            stdout: #"{"command":{"data":{"groups":[{"name":"Gemini Models","buckets":[{"id":"g5","window":"5h","remaining_fraction":0.75}]}]}}}"#,
            stderr: ""
        )
        let provider = AntigravityProvider(
            processRunner: runner,
            fileAccess: files,
            environment: MockEnv(home: "/Users/test"),
            clock: MockClock(fixed: Date(timeIntervalSince1970: 1_797_220_000))
        )
        let account = AccountIdentity(provider: .antigravity, alias: "默认", source: .systemDefault, isDefaultActive: true)
        let snapshot = await provider.fetch(account: account)

        #expect(runner.lastEnvOverrides["AGY_CLI_FORCE_FILE_TOKEN_STORAGE"] == "1")
        #expect(runner.lastEnvOverrides["HOME"] == nil)
        #expect(runner.lastEnvOverrides["GEMINI_HOME"] == "")
        #expect(runner.lastEnvOverrides["ANTIGRAVITY_APP_DATA_DIR"] == "")
        #expect(snapshot.state.activePayload?.accountEmail == "primary@example.com")
    }

    @Test("AntigravityProvider preserves Keychain discovery on systemDefault when no default file token exists")
    func antigravitySystemDefaultKeychainFallback() async {
        let files = MockFileAccess()
        files.executables.insert("/Users/test/.local/bin/agy")

        let runner = MockProcessRunner()
        runner.resultToReturn = ProcessResult(
            exitCode: 0,
            stdout: #"{"command":{"data":{"groups":[{"name":"Gemini Models","buckets":[{"id":"g5","window":"5h","remaining_fraction":0.8}]}]}}}"#,
            stderr: ""
        )
        let provider = AntigravityProvider(
            processRunner: runner,
            fileAccess: files,
            environment: MockEnv(home: "/Users/test"),
            clock: MockClock(fixed: Date(timeIntervalSince1970: 1_797_220_000))
        )
        let account = AccountIdentity(provider: .antigravity, alias: "默认", source: .systemDefault, isDefaultActive: true)
        _ = await provider.fetch(account: account)

        #expect(runner.lastEnvOverrides["AGY_CLI_FORCE_FILE_TOKEN_STORAGE"] == "")
        #expect(runner.lastEnvOverrides["GEMINI_HOME"] == "")
        #expect(runner.lastEnvOverrides["ANTIGRAVITY_APP_DATA_DIR"] == "")
    }

    @Test("AntigravityProvider classifies unsigned isolated profile as authExpired and unsigned default as unconfigured")
    func antigravityUnsignedClassification() async {
        let files = MockFileAccess()
        files.executables.insert("/Users/test/.local/bin/agy")
        let runner = MockProcessRunner()
        runner.resultToReturn = ProcessResult(
            exitCode: 1,
            stdout: "",
            stderr: "Error: Please sign in to view account usage. Launch the CLI without arguments to sign in."
        )
        let provider = AntigravityProvider(
            processRunner: runner,
            fileAccess: files,
            environment: MockEnv(),
            clock: MockClock(fixed: Date(timeIntervalSince1970: 1_797_220_000)),
            retryDelayNanoseconds: 0
        )

        let defaultAcc = AccountIdentity(provider: .antigravity, alias: "默认", source: .systemDefault, isDefaultActive: true)
        let defaultSnap = await provider.fetch(account: defaultAcc)
        if case .unconfigured = defaultSnap.state {
            // ok
        } else {
            Issue.record("Expected unconfigured for unsigned default agy, got \(defaultSnap.state)")
        }

        let isolatedAcc = AccountIdentity(provider: .antigravity, alias: "备用", source: .isolatedProfile(path: "/tmp/agy-alt"))
        let isolatedSnap = await provider.fetch(account: isolatedAcc)
        if case .authExpired(let msg, _) = isolatedSnap.state {
            #expect(msg.contains("浏览器登录"))
        } else {
            Issue.record("Expected authExpired for unsigned isolated agy, got \(isolatedSnap.state)")
        }
    }

    @Test("AntigravityProvider retries transient EOF once and succeeds on second attempt")
    func antigravityTransientEOFRetrySucceeds() async {
        let files = MockFileAccess()
        files.executables.insert("/Users/test/.local/bin/agy")
        let runner = MockProcessRunner()
        runner.scriptedResults = [
            ProcessResult(
                exitCode: 1,
                stdout: "",
                stderr: #"Error: Eligibility check failed: Post "https://daily-cloudcode-pa.googleapis.com/v1internal:loadCodeAssist": EOF"#
            ),
            ProcessResult(
                exitCode: 0,
                stdout: #"{"command":{"data":{"groups":[{"name":"Gemini Models","buckets":[{"id":"g5","window":"5h","remaining_fraction":0.85}]}]}}}"#,
                stderr: ""
            )
        ]
        let provider = AntigravityProvider(
            processRunner: runner,
            fileAccess: files,
            environment: MockEnv(),
            clock: MockClock(fixed: Date(timeIntervalSince1970: 1_797_220_000)),
            retryDelayNanoseconds: 0
        )
        let account = AccountIdentity(provider: .antigravity, alias: "默认", source: .systemDefault, isDefaultActive: true)
        let snapshot = await provider.fetch(account: account)

        #expect(runner.callCount == 2)
        #expect(snapshot.windows.count == 1)
        #expect(Int((snapshot.tightestPercent ?? 0).rounded()) == 85)
    }

    @Test("AntigravityProvider classifies persistent network EOF instead of opaque exit 1")
    func antigravityPersistentEOFMessage() async {
        let files = MockFileAccess()
        files.executables.insert("/Users/test/.local/bin/agy")
        let runner = MockProcessRunner()
        let eofResult = ProcessResult(
            exitCode: 1,
            stdout: "",
            stderr: #"Error: Eligibility check failed: Post "https://daily-cloudcode-pa.googleapis.com/v1internal:loadCodeAssist": EOF"#
        )
        runner.scriptedResults = [eofResult, eofResult]

        let provider = AntigravityProvider(
            processRunner: runner,
            fileAccess: files,
            environment: MockEnv(),
            clock: MockClock(fixed: Date(timeIntervalSince1970: 1_797_220_000)),
            retryDelayNanoseconds: 0
        )
        let account = AccountIdentity(provider: .antigravity, alias: "默认", source: .systemDefault, isDefaultActive: true)
        let snapshot = await provider.fetch(account: account)

        #expect(runner.callCount == 2)
        if case .error(let msg, _) = snapshot.state {
            #expect(msg.contains("EOF"))
            #expect(!msg.contains("exit 1"))
        } else {
            Issue.record("Expected error state, got \(snapshot.state)")
        }
    }

    @Test("AntigravityProvider respects ProxyMode system/custom/direct and differentiates transient errors")
    func antigravityProxyModesAndErrorDetails() async {
        let files = MockFileAccess()
        files.executables.insert("/Users/test/.local/bin/agy")
        let account = AccountIdentity(provider: .antigravity, alias: "默认", source: .systemDefault, isDefaultActive: true)
        let okResult = ProcessResult(
            exitCode: 0,
            stdout: #"{"command":{"data":{"groups":[{"name":"Gemini Models","buckets":[{"id":"g5","window":"5h","remaining_fraction":0.9}]}]}}}"#,
            stderr: ""
        )

        // .system mode injects macOS system proxy into agy subprocess
        let runnerSystem = MockProcessRunner()
        runnerSystem.resultToReturn = okResult
        let systemProvider = AntigravityProvider(
            processRunner: runnerSystem,
            fileAccess: files,
            environment: MockEnv(),
            clock: MockClock(fixed: Date(timeIntervalSince1970: 1_797_220_000)),
            retryDelayNanoseconds: 0,
            proxyMode: .system,
            proxyURL: "http://127.0.0.1:9999",
            systemProxyResolver: { "http://127.0.0.1:7890" }
        )
        _ = await systemProvider.fetch(account: account)
        #expect(runnerSystem.lastEnvOverrides["HTTPS_PROXY"] == "http://127.0.0.1:7890")

        // .direct mode explicitly clears proxy env vars
        let runnerDirect = MockProcessRunner()
        runnerDirect.resultToReturn = okResult
        let directProvider = AntigravityProvider(
            processRunner: runnerDirect,
            fileAccess: files,
            environment: MockEnv(),
            clock: MockClock(fixed: Date(timeIntervalSince1970: 1_797_220_000)),
            retryDelayNanoseconds: 0,
            proxyMode: .direct,
            proxyURL: "http://127.0.0.1:7890",
            systemProxyResolver: { "http://127.0.0.1:7890" }
        )
        _ = await directProvider.fetch(account: account)
        #expect(runnerDirect.lastEnvOverrides["HTTPS_PROXY"] == "")
        #expect(runnerDirect.lastEnvOverrides["HTTP_PROXY"] == "")

        // Differentiated transient network error messages
        if case .error(let timeoutMsg, _) = AntigravityProvider.classifyErrorState(exitCode: 1, output: "context deadline exceeded (Client.Timeout)") {
            #expect(timeoutMsg.contains("超时"))
        } else {
            Issue.record("Expected timeout error state")
        }
        if case .error(let tlsMsg, _) = AntigravityProvider.classifyErrorState(exitCode: 1, output: "net/http: TLS handshake timeout") {
            #expect(tlsMsg.contains("超时") || tlsMsg.contains("TLS"))
        } else {
            Issue.record("Expected TLS error state")
        }
        if case .error(let tlsOnlyMsg, _) = AntigravityProvider.classifyErrorState(exitCode: 1, output: "x509: certificate signed by unknown authority") {
            #expect(tlsOnlyMsg.contains("TLS"))
        } else {
            Issue.record("Expected x509 TLS error state")
        }
        if case .error(let unavailableMsg, _) = AntigravityProvider.classifyErrorState(exitCode: 1, output: "HTTP 503 Service Unavailable") {
            #expect(unavailableMsg.contains("暂不可用"))
        } else {
            Issue.record("Expected 503 unavailable error state")
        }
    }

    @Test("CodexUsageMapper parses 5h/7d/30d windows and never mutates auth.json")
    func codexReadOnlyAndMapping() async throws {
        let now = Date(timeIntervalSince1970: 1_797_220_000)
        let files = MockFileAccess()
        files.files["/Users/test/.codex/auth.json"] = Data(#"{"tokens":{"access_token":"tok_abc","account_id":"acct_123"}}"#.utf8)

        let body = Data("""
        {
          "plan_type": "plus",
          "rate_limit": {
            "primary_window": { "used_percent": 7, "limit_window_seconds": 18000, "reset_after_seconds": 7860 },
            "secondary_window": { "used_percent": 17, "limit_window_seconds": 604800, "reset_after_seconds": 565200 }
          }
        }
        """.utf8)

        let http = MockHTTPClient { req in
            #expect(req.headers["Authorization"] == "Bearer tok_abc")
            #expect(req.headers["ChatGPT-Account-Id"] == "acct_123")
            return HTTPResponse(statusCode: 200, body: body)
        }
        let provider = CodexProvider(
            http: http,
            fileAccess: files,
            keychain: MockKeychain(),
            environment: MockEnv(),
            clock: MockClock(fixed: now)
        )
        let account = AccountIdentity(provider: .codex, alias: "主力", source: .systemDefault, isDefaultActive: true)
        let snap = await provider.fetch(account: account)

        #expect(files.writeCount == 0)
        #expect(snap.planBadge == "Plus")
        #expect(snap.windows.map(\.label) == ["5h", "7d"])
        #expect(snap.windows[0].remainingPercent == 93)
        #expect(snap.windows[1].remainingPercent == 83)
    }

    @Test("CodexUsageMapper maps HTTP 429 Retry-After to rateLimited state")
    func codexRateLimited() async {
        let now = Date(timeIntervalSince1970: 1_797_220_000)
        let keychain = MockKeychain(secrets: [
            "\(CodexProvider.appKeychainService)::work": #"{"accessToken":"tok_work","accountID":"acct_work"}"#
        ])
        let http = MockHTTPClient { _ in
            HTTPResponse(statusCode: 429, headers: ["Retry-After": "120"])
        }
        let provider = CodexProvider(
            http: http,
            fileAccess: MockFileAccess(),
            keychain: keychain,
            environment: MockEnv(),
            clock: MockClock(fixed: now)
        )
        let account = AccountIdentity(provider: .codex, alias: "公司", source: .appKeychain(slotID: "work"))
        let snap = await provider.fetch(account: account)

        if case .rateLimited(let retryAt, _) = snap.state {
            #expect(retryAt == now.addingTimeInterval(120))
        } else {
            Issue.record("Expected rateLimited state, got \(snap.state)")
        }
    }
}
