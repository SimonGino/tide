@_exported import TideModels
import Foundation

public enum ProfileLoginCommand {
    public static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    public static func command(
        for account: AccountIdentity,
        agyPath: String = "agy",
        proxyMode: ProxyMode = .custom,
        proxyURL: String? = nil,
        systemProxyResolver: () -> String? = ProxyConfiguration.systemProxyURL,
        environment: EnvironmentReading = ProcessEnvironmentReader(),
        fileAccess: FileAccessing = LocalFileAccessor()
    ) -> String? {
        let proxyPrefix: String
        if let normalized = ProxyConfiguration.effectiveProxyURL(
            mode: proxyMode,
            customProxyURL: proxyURL,
            systemProxyResolver: systemProxyResolver
        ) {
            let q = shellQuote(normalized)
            proxyPrefix = "HTTPS_PROXY=\(q) HTTP_PROXY=\(q) "
        } else {
            proxyPrefix = ""
        }

        switch account.source {
        case .systemDefault:
            guard account.provider == .antigravity else { return nil }
            let managedPath = AntigravityProvider.managedProfilePath(
                for: account.id,
                environment: environment,
                fileAccess: fileAccess
            )
            let quotedPath = shellQuote(managedPath)
            let quotedBin = shellQuote(agyPath)
            return "\(proxyPrefix)HOME=\(quotedPath) AGY_CLI_FORCE_FILE_TOKEN_STORAGE=1 \(quotedBin) login"
        case .isolatedProfile(let path):
            let expanded = NSString(string: path).expandingTildeInPath
            let quotedPath = shellQuote(expanded)
            switch account.provider {
            case .antigravity:
                let quotedBin = shellQuote(agyPath)
                return "\(proxyPrefix)HOME=\(quotedPath) AGY_CLI_FORCE_FILE_TOKEN_STORAGE=1 \(quotedBin) login"
            case .claude:
                return "\(proxyPrefix)CLAUDE_CONFIG_DIR=\(quotedPath) claude"
            case .codex:
                return "\(proxyPrefix)CODEX_HOME=\(quotedPath) codex login"
            }
        case .appKeychain, .externalSwitcher:
            return nil
        }
    }
}

public protocol QuotaProviderAdapter: Sendable {
    var providerID: ProviderID { get }
    func fetch(account: AccountIdentity) async -> AccountSnapshot
}
