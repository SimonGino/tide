import Foundation
import Testing
@testable import TideCore

@Suite("CLI Browser Login Parser & Spec Tests")
struct CLILoginTests {
    @Test("Extracts Antigravity Google OAuth URL from agy login --no-browser output")
    func parseAntigravityURL() {
        let output = """
        Open this URL in a browser to sign in with Google:

          https://accounts.google.com/o/oauth2/auth?access_type=offline&client_id=884354919052-demo&response_type=code&state=abc123

        Paste the authorization code (or full callback URL) and press Enter:
        """
        let url = CLILoginOutputParser.extractAuthURL(from: output)
        #expect(url?.host == "accounts.google.com")
        #expect(url?.absoluteString.contains("state=abc123") == true)
    }

    @Test("Extracts Claude OAuth URL from claude auth login output")
    func parseClaudeURL() {
        let output = """
        Opening browser to sign in…
        If the browser didn't open, visit:
        https://claude.ai/oauth/authorize?z-06lUMWiFWgfpw0lIaHmKsdGgf4DEJZh4tkP7FRBwh-g
        Paste code here if prompted >
        """
        let url = CLILoginOutputParser.extractAuthURL(from: output)
        #expect(url?.host == "claude.ai")
        #expect(url?.path == "/oauth/authorize")
    }

    @Test("Strips ANSI escape codes and extracts Codex device URL and code")
    func parseCodexDeviceAuth() {
        let output = """
        1. Open this link in your browser and sign in to your account
           \u{001B}[94mhttps://auth.openai.com/codex/device\u{001B}[0m

        2. Enter this one-time code \u{001B}[90m(expires in 15 minutes)\u{001B}[0m
           \u{001B}[94m0WIT-344KZ\u{001B}[0m
        """
        let url = CLILoginOutputParser.extractAuthURL(from: output)
        let code = CLILoginOutputParser.extractDeviceCode(from: output)
        #expect(url?.absoluteString == "https://auth.openai.com/codex/device")
        #expect(code == "0WIT-344KZ")
    }

    @Test("Resolves isolated CLI login specs for Antigravity, Claude, and Codex")
    func resolveLoginSpecs() {
        final class FakeFiles: FileAccessing, @unchecked Sendable {
            let bins: Set<String> = [
                "/Users/test/.local/bin/agy",
                "/Users/test/.local/bin/claude",
                "/Users/test/.local/bin/codex"
            ]
            func expandPath(_ path: String) -> String { path.replacingOccurrences(of: "~", with: "/Users/test") }
            func fileExists(atPath path: String) -> Bool { bins.contains(expandPath(path)) }
            func isExecutableFile(atPath path: String) -> Bool { bins.contains(expandPath(path)) }
            func readData(atPath path: String) throws -> Data { Data() }
            func writeDataAtomically(_ data: Data, toPath path: String) throws {}
        }
        struct FakeEnv: EnvironmentReading {
            func value(for key: String) -> String? { nil }
            func homeDirectoryPath() -> String { "/Users/test" }
        }

        let files = FakeFiles()
        let env = FakeEnv()

        let agyAcc = AccountIdentity(provider: .antigravity, alias: "备用", source: .isolatedProfile(path: "/tmp/agy-2"))
        let agySpec = CLILoginCommandSpec.resolve(for: agyAcc, fileAccess: files, environment: env)
        #expect(agySpec?.arguments == ["login", "--no-browser"])
        #expect(agySpec?.environmentOverrides["HOME"] == "/tmp/agy-2")
        #expect(agySpec?.environmentOverrides["AGY_CLI_FORCE_FILE_TOKEN_STORAGE"] == "1")
        #expect(agySpec?.environmentOverrides["GEMINI_HOME"] == "")
        #expect(agySpec?.environmentOverrides["ANTIGRAVITY_APP_DATA_DIR"] == "")
        #expect(agySpec?.environmentOverrides["AGY_ACP_FORCE_FILE_STORAGE"] == "")
        #expect(agySpec?.autoOpenBrowserInApp == true)
        #expect(agySpec?.acceptsCodeInput == true)

        let agyDefaultID = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
        let agyDefaultAcc = AccountIdentity(id: agyDefaultID, provider: .antigravity, alias: "默认", source: .systemDefault, isDefaultActive: true)
        let agyDefaultSpec = CLILoginCommandSpec.resolve(for: agyDefaultAcc, fileAccess: files, environment: env)
        let expectedManagedHome = "/Users/test/Library/Application Support/Tide/profiles/antigravity-00000000"
        #expect(agyDefaultSpec?.arguments == ["login", "--no-browser"])
        #expect(agyDefaultSpec?.environmentOverrides["HOME"] == expectedManagedHome)
        #expect(agyDefaultSpec?.workingDirectory == expectedManagedHome)
        #expect(agyDefaultSpec?.environmentOverrides["AGY_CLI_FORCE_FILE_TOKEN_STORAGE"] == "1")
        #expect(agyDefaultSpec?.environmentOverrides["GEMINI_HOME"] == "")
        #expect(agyDefaultSpec?.environmentOverrides["ANTIGRAVITY_APP_DATA_DIR"] == "")

        let claudeAcc = AccountIdentity(provider: .claude, alias: "备用", source: .isolatedProfile(path: "/tmp/claude-2"))
        let claudeSpec = CLILoginCommandSpec.resolve(for: claudeAcc, fileAccess: files, environment: env)
        #expect(claudeSpec?.arguments == ["auth", "login", "--claudeai"])
        #expect(claudeSpec?.environmentOverrides["CLAUDE_CONFIG_DIR"] == "/tmp/claude-2")
        #expect(claudeSpec?.acceptsCodeInput == true)

        let codexAcc = AccountIdentity(provider: .codex, alias: "公司", source: .isolatedProfile(path: "/tmp/codex-2"))
        let codexSpec = CLILoginCommandSpec.resolve(
            for: codexAcc,
            proxyURL: "127.0.0.1:7890",
            fileAccess: files,
            environment: env
        )
        #expect(codexSpec?.arguments == ["login"])
        #expect(codexSpec?.environmentOverrides["CODEX_HOME"] == "/tmp/codex-2")
        #expect(codexSpec?.environmentOverrides["HTTPS_PROXY"] == "http://127.0.0.1:7890")
        #expect(codexSpec?.usesPTY == true)
    }

    @Test("summarizeFailure ignores URL text, classifies state mismatch/invalid_grant/EOF, and redacts query strings")
    func summarizeFailureDiagnostics() {
        // Random OAuth URL containing 'eof' must NOT trigger false network EOF message when real error is state mismatch.
        let stateMismatchOut = """
        Open this URL in a browser to sign in with Google:
          https://accounts.google.com/o/oauth2/auth?state=abcEOF123&code_challenge=xyz
        Paste the authorization code (or full callback URL) and press Enter:
        Error: oauth callback state mismatch
        """
        let msg1 = CLILoginSession.summarizeFailure(exitCode: 1, output: stateMismatchOut)
        #expect(msg1.contains("回调链接与本次会话不匹配"))
        #expect(msg1.contains("oauth callback state mismatch"))
        #expect(!msg1.contains("abcEOF123"))

        let invalidGrantOut = """
        Error: token exchange failed: oauth2: "invalid_grant" "Malformed auth code."
        """
        let msg2 = CLILoginSession.summarizeFailure(exitCode: 1, output: invalidGrantOut)
        #expect(msg2.contains("验证码无效或已过期"))
        #expect(msg2.contains("invalid_grant"))

        let networkEOFOut = """
        Error: Post "https://oauth2.googleapis.com/token?code=secret123": EOF
        """
        let msg3 = CLILoginSession.summarizeFailure(exitCode: 1, output: networkEOFOut)
        #expect(msg3.contains("网络"))
        #expect(msg3.contains("http://127.0.0.1:7890"))
        #expect(!msg3.contains("secret123"))
    }

    @Test("ProxyConfiguration normalizes host:port and builds environment overrides")
    func proxyNormalization() {
        #expect(ProxyConfiguration.normalizedURLString("  ") == nil)
        #expect(ProxyConfiguration.normalizedURLString("127.0.0.1:7890") == "http://127.0.0.1:7890")
        #expect(ProxyConfiguration.normalizedURLString("socks5://127.0.0.1:7891") == "socks5://127.0.0.1:7891")
        let env = ProxyConfiguration.environmentOverrides(for: "127.0.0.1:7890")
        #expect(env["HTTPS_PROXY"] == "http://127.0.0.1:7890")
        #expect(env["HTTP_PROXY"] == "http://127.0.0.1:7890")

        let sysEnv = ProxyConfiguration.environmentOverrides(
            mode: .system,
            customProxyURL: "127.0.0.1:9999",
            systemProxyResolver: { "http://127.0.0.1:7890" }
        )
        #expect(sysEnv["HTTPS_PROXY"] == "http://127.0.0.1:7890")

        let directEnv = ProxyConfiguration.environmentOverrides(
            mode: .direct,
            customProxyURL: "127.0.0.1:7890",
            systemProxyResolver: { "http://127.0.0.1:7890" }
        )
        #expect(directEnv["HTTPS_PROXY"] == "")
        #expect(directEnv["ALL_PROXY"] == "")
    }
}
