import Foundation
import TideCore

public enum TideVersion {
    public static let current = "0.1.0-dev"
}

@main
struct TideCLIMain {
    static func main() async {
        let args = Array(CommandLine.arguments.dropFirst())
        if args.contains("--version") || args.contains("-v") {
            print("tide-cli \(TideVersion.current)")
            return
        }
        if args.contains("--help") || args.contains("-h") {
            printUsage()
            return
        }

        let jsonMode = args.contains("--json")
        var filterProvider: ProviderID?
        if let idx = args.firstIndex(of: "--provider"), idx + 1 < args.count {
            let raw = args[idx + 1].lowercased()
            guard let parsed = ProviderID(rawValue: raw) else {
                fputs("Unknown provider: \(raw). Expected one of: claude, antigravity, codex.\n", stderr)
                Foundation.exit(2)
            }
            filterProvider = parsed
        }

        let store = AccountStore()
        let prefs = await store.load()
        let targetAccounts = prefs.accounts.filter { account in
            guard account.isEnabled else { return false }
            if let filterProvider {
                return account.provider == filterProvider
            }
            return true
        }

        let registry = ProviderRegistry.live(
            allowClaudeKeychainRead: prefs.allowClaudeKeychainRead,
            proxyMode: prefs.proxyMode,
            proxyURL: prefs.proxyURL
        )
        let snapshots = await registry.fetchAll(accounts: targetAccounts)

        if jsonMode {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            if let data = try? encoder.encode(snapshots),
               let text = String(data: data, encoding: .utf8) {
                print(text)
            }
            return
        }

        let now = Date()
        for snap in snapshots {
            let plan = snap.planBadge.map { " (\($0))" } ?? ""
            print("[\(snap.provider.displayName)] \(snap.alias)\(plan)")
            switch snap.state {
            case .loaded(let payload):
                for win in payload.windows {
                    let reset = QuotaFormatter.resetCountdown(from: now, to: win.resetsAt) ?? "-"
                    print("  \(win.label.padding(toLength: 14, withPad: " ", startingAt: 0)) \(QuotaFormatter.percentString(win.remainingPercent).padding(toLength: 6, withPad: " ", startingAt: 0)) reset: \(reset)")
                }
            case .unconfigured(let hint):
                print("  unconfigured: \(hint)")
            case .authExpired(let message, _):
                print("  auth_expired: \(message)")
            case .rateLimited(let retryAt, _):
                let wait = QuotaFormatter.resetCountdown(from: now, to: retryAt) ?? "later"
                print("  rate_limited: retry in \(wait)")
            case .error(let message, _):
                print("  error: \(message)")
            case .idle, .loading:
                print("  pending")
            }
        }
    }

    private static func printUsage() {
        print("""
        tide-cli \(TideVersion.current)
        Usage:
          tide-cli [--all] [--provider <claude|antigravity|codex>] [--json]
          tide-cli --version
          tide-cli --help
        """)
    }
}
