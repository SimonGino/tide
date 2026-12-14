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
        #expect(agySpec?.autoOpenBrowserInApp == true)
        #expect(agySpec?.acceptsCodeInput == true)

        let claudeAcc = AccountIdentity(provider: .claude, alias: "备用", source: .isolatedProfile(path: "/tmp/claude-2"))
        let claudeSpec = CLILoginCommandSpec.resolve(for: claudeAcc, fileAccess: files, environment: env)
        #expect(claudeSpec?.arguments == ["auth", "login", "--claudeai"])
        #expect(claudeSpec?.environmentOverrides["CLAUDE_CONFIG_DIR"] == "/tmp/claude-2")
        #expect(claudeSpec?.acceptsCodeInput == true)

        let codexAcc = AccountIdentity(provider: .codex, alias: "公司", source: .isolatedProfile(path: "/tmp/codex-2"))
        let codexSpec = CLILoginCommandSpec.resolve(for: codexAcc, fileAccess: files, environment: env)
        #expect(codexSpec?.arguments == ["login"])
        #expect(codexSpec?.environmentOverrides["CODEX_HOME"] == "/tmp/codex-2")
        #expect(codexSpec?.usesPTY == true)
    }
}
