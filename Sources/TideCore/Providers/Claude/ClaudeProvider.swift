import Foundation

public struct ClaudeOAuthCredentials: Codable, Equatable, Sendable {
    public let accessToken: String
    public let subscriptionType: String?
    public let rateLimitTier: String?
    public let expiresAtMs: Double?

    public init(
        accessToken: String,
        subscriptionType: String? = nil,
        rateLimitTier: String? = nil,
        expiresAtMs: Double? = nil
    ) {
        self.accessToken = accessToken
        self.subscriptionType = subscriptionType
        self.rateLimitTier = rateLimitTier
        self.expiresAtMs = expiresAtMs
    }

    public func isExpired(at now: Date) -> Bool {
        guard let expiresAtMs else { return false }
        return expiresAtMs <= now.timeIntervalSince1970 * 1_000.0
    }
}

private struct ClaudeCredentialsFile: Decodable {
    struct OAuthBlock: Decodable {
        let accessToken: String?
        let subscriptionType: String?
        let rateLimitTier: String?
        let expiresAt: Double?
    }
    let claudeAiOauth: OAuthBlock?
}

public struct ClaudeUsageMapper: Sendable {
    static let suspendedMessage = "Claude 账号已暂停或受限，请前往 claude.ai/restricted 查看详情或申诉。"

    public static func isAccountSuspendedMessage(_ text: String) -> Bool {
        let normalized = text.lowercased()
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: " has been ", with: " ")
            .replacingOccurrences(of: " is ", with: " ")
        return ["claude.ai/restricted", "can't use claude", "account on hold", "account suspended",
                "account disabled", "account banned", "account restricted", "organization disabled",
                "organization suspended", "organization restricted"].contains { normalized.contains($0) }
    }

    public static func map(
        response: HTTPResponse,
        credentials: ClaudeOAuthCredentials,
        now: Date
    ) throws -> QuotaPayload {
        if response.statusCode == 403, isAccountSuspendedMessage(String(decoding: response.body, as: UTF8.self)) {
            throw ProviderFailure(.accountSuspended, suspendedMessage)
        }
        if response.statusCode == 401 || response.statusCode == 403 {
            throw ProviderFailure(.authentication, "Claude 登录已过期，请运行 claude 重新登录或在设置中更新。")
        }
        if response.statusCode == 429 {
            throw ProviderFailure(
                .rateLimited,
                "Claude 额度接口触发限流。",
                retryAt: response.retryAfterDate(now: now)
            )
        }
        guard (200..<300).contains(response.statusCode) else {
            throw ProviderFailure(.transient, "Claude 请求失败（HTTP \(response.statusCode)）。")
        }

        let body = try ProviderParsing.jsonObject(from: response.body)
        var windows: [QuotaWindow] = []

        appendWindow(body["five_hour"], id: "5h", label: "5h", to: &windows)
        appendWindow(body["seven_day"], id: "7d", label: "7d", to: &windows)
        appendWindow(body["seven_day_sonnet"], id: "7d-sonnet", label: "7d · Sonnet", to: &windows)
        appendScopedWeeklyLimits(body["limits"], to: &windows)

        guard !windows.isEmpty else {
            throw ProviderFailure(.invalidResponse, "Claude 响应中未找到有效额度窗口。")
        }

        return QuotaPayload(
            planBadge: formatPlan(credentials),
            windows: windows,
            fetchedAt: now
        )
    }

    private static func appendWindow(
        _ raw: Any?,
        id: String,
        label: String,
        to windows: inout [QuotaWindow]
    ) {
        guard let obj = ProviderParsing.dict(raw),
              let used = ProviderParsing.double(obj["utilization"]) else {
            return
        }
        windows.append(QuotaWindow(
            id: id,
            label: label,
            remainingPercent: 100.0 - used,
            resetsAt: ProviderParsing.iso8601Date(obj["resets_at"])
        ))
    }

    private static func appendScopedWeeklyLimits(
        _ raw: Any?,
        to windows: inout [QuotaWindow]
    ) {
        guard let limits = raw as? [Any] else { return }
        for item in limits {
            guard let limit = ProviderParsing.dict(item),
                  ProviderParsing.string(limit["kind"]) == "weekly_scoped",
                  let scope = ProviderParsing.dict(limit["scope"]),
                  let model = ProviderParsing.dict(scope["model"]),
                  let displayName = ProviderParsing.string(model["display_name"]),
                  let used = ProviderParsing.double(limit["percent"]) else {
                continue
            }
            let normalizedID = "7d-\(displayName.lowercased())"
            if windows.contains(where: { $0.id == normalizedID }) {
                continue
            }
            windows.append(QuotaWindow(
                id: normalizedID,
                label: "7d · \(displayName)",
                remainingPercent: 100.0 - used,
                resetsAt: ProviderParsing.iso8601Date(limit["resets_at"])
            ))
        }
    }

    public static func formatPlan(_ credentials: ClaudeOAuthCredentials) -> String? {
        guard var raw = credentials.subscriptionType?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }
        if raw.lowercased().hasPrefix("claude_") {
            raw.removeFirst("claude_".count)
        }
        let base = ProviderParsing.titleCaseIdentifier(raw)
        let tier = credentials.rateLimitTier?.lowercased() ?? ""
        if base == "Ultra" || (base == "Max" && (tier.contains("ultra") || tier.contains("20x"))) {
            return "Ultra"
        }
        if base == "Max" {
            return "Max"
        }
        return base
    }

    /// Parses `cswap --list --json` (`schemaVersion == 1`) for a specific slot.
    public static func mapClaudeSwap(stdout: String, slot: String, now: Date) throws -> QuotaPayload {
        guard let data = stdout.data(using: .utf8) else {
            throw ProviderFailure(.invalidResponse, "claude-swap 输出不是有效 UTF-8。")
        }
        let root = try ProviderParsing.jsonObject(from: data)
        guard let version = ProviderParsing.double(root["schemaVersion"]), Int(version) == 1 else {
            throw ProviderFailure(.invalidResponse, "不支持的 claude-swap schemaVersion。")
        }
        guard let accounts = root["accounts"] as? [Any] else {
            throw ProviderFailure(.invalidResponse, "claude-swap 输出缺少 accounts 列表。")
        }
        for raw in accounts {
            guard let item = ProviderParsing.dict(raw) else { continue }
            let slotString = ProviderParsing.string(item["slot"])
                ?? ProviderParsing.double(item["slot"]).map { String(Int($0)) }
            let label = ProviderParsing.string(item["label"])
            guard slotString == slot || label == slot else { continue }

            var windows: [QuotaWindow] = []
            if let usage = ProviderParsing.dict(item["usage"]) {
                appendWindow(usage["five_hour"], id: "5h", label: "5h", to: &windows)
                appendWindow(usage["seven_day"], id: "7d", label: "7d", to: &windows)
                appendWindow(usage["seven_day_sonnet"], id: "7d-sonnet", label: "7d · Sonnet", to: &windows)
                appendScopedWeeklyLimits(usage["limits"], to: &windows)
            }
            guard !windows.isEmpty else {
                throw ProviderFailure(.invalidResponse, "claude-swap 槽位 \(slot) 未返回额度数据。")
            }
            return QuotaPayload(
                planBadge: ProviderParsing.string(item["plan"]),
                windows: windows,
                fetchedAt: now
            )
        }
        throw ProviderFailure(.unconfigured, "claude-swap 中未找到槽位 \(slot)。")
    }
}

public struct ClaudeProvider: QuotaProviderAdapter {
    public let providerID: ProviderID = .claude

    public static let usageURL = URL(string: "https://api.anthropic.com/api/oauth/usage")!
    public static let appKeychainService = SecurityKeychainAccessor.appServicePrefix + "claude"
    public static let foreignKeychainServices = ["Claude Code-credentials"]
    public static let userAgent = "claude-cli/2.1.346 (external, cli)"

    private let http: HTTPClient
    private let processRunner: ProcessRunning
    private let fileAccess: FileAccessing
    private let keychain: KeychainAccessing
    private let environment: EnvironmentReading
    private let clock: ClockProviding
    private let allowForeignKeychainRead: Bool
    private let magpieQuotasPath: String

    public init(
        http: HTTPClient = URLSessionHTTPClient(),
        processRunner: ProcessRunning = LocalProcessRunner(),
        fileAccess: FileAccessing = LocalFileAccessor(),
        keychain: KeychainAccessing = SecurityKeychainAccessor(),
        environment: EnvironmentReading = ProcessEnvironmentReader(),
        clock: ClockProviding = SystemClock(),
        allowForeignKeychainRead: Bool = false,
        magpieQuotasPath: String = MagpieQuotaReader.defaultQuotasPath
    ) {
        self.http = http
        self.processRunner = processRunner
        self.fileAccess = fileAccess
        self.keychain = keychain
        self.environment = environment
        self.clock = clock
        self.allowForeignKeychainRead = allowForeignKeychainRead
        self.magpieQuotasPath = magpieQuotasPath
    }

    public func loadCredentials(for source: AccountSource) -> ClaudeOAuthCredentials? {
        switch source {
        case .systemDefault:
            let envDir = environment.value(for: "CLAUDE_CONFIG_DIR")?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let dirs = [envDir, "~/.claude", "~/.config/claude"].compactMap { $0 }.filter { !$0.isEmpty }
            for dir in dirs {
                if let creds = readCredentialsFile(at: "\(dir)/.credentials.json") {
                    return creds
                }
            }
            if allowForeignKeychainRead {
                return readForeignKeychainNoUI()
            }
            return nil

        case .isolatedProfile(let path):
            let filePath = path.hasSuffix(".json") ? path : "\(path)/.credentials.json"
            return readCredentialsFile(at: filePath)

        case .appKeychain(let slotID):
            guard let raw = try? keychain.readGenericPassword(
                service: Self.appKeychainService,
                account: slotID,
                policy: .failClosedNoUI
            ),
                  let data = raw.data(using: .utf8),
                  let creds = try? JSONDecoder().decode(ClaudeOAuthCredentials.self, from: data),
                  !creds.accessToken.isEmpty else {
                return nil
            }
            return creds

        case .externalSwitcher:
            return nil
        }
    }

    private func readCredentialsFile(at path: String) -> ClaudeOAuthCredentials? {
        guard fileAccess.fileExists(atPath: path),
              let data = try? fileAccess.readData(atPath: path) else {
            return nil
        }
        return decodeCredentialsData(data)
    }

    private func readForeignKeychainNoUI() -> ClaudeOAuthCredentials? {
        for service in Self.foreignKeychainServices {
            guard let raw = try? keychain.readGenericPassword(
                service: service,
                account: nil,
                policy: .failClosedNoUI
            ),
                  let data = raw.data(using: .utf8),
                  let creds = decodeCredentialsData(data) else {
                continue
            }
            return creds
        }
        return nil
    }

    private func decodeCredentialsData(_ data: Data) -> ClaudeOAuthCredentials? {
        if let doc = try? JSONDecoder().decode(ClaudeCredentialsFile.self, from: data),
           let oauth = doc.claudeAiOauth,
           let token = oauth.accessToken?.trimmingCharacters(in: .whitespacesAndNewlines),
           !token.isEmpty {
            return ClaudeOAuthCredentials(
                accessToken: token,
                subscriptionType: oauth.subscriptionType,
                rateLimitTier: oauth.rateLimitTier,
                expiresAtMs: oauth.expiresAt
            )
        }
        if let direct = try? JSONDecoder().decode(ClaudeOAuthCredentials.self, from: data),
           !direct.accessToken.isEmpty {
            return direct
        }
        return nil
    }

    private func magpieFallbackSnapshot(for account: AccountIdentity, now: Date) -> AccountSnapshot? {
        guard account.source == .systemDefault else { return nil }
        let reader = MagpieQuotaReader(fileAccess: fileAccess, quotasPath: magpieQuotasPath)
        return reader.lookupQuota(for: .claude, now: now).snapshot(for: account)
    }

    public func fetch(account: AccountIdentity) async -> AccountSnapshot {
        if case .externalSwitcher(let tool, let slot) = account.source {
            return await fetchViaExternalSwitcher(account: account, tool: tool, slot: slot)
        }

        let now = clock.now()
        guard let credentials = loadCredentials(for: account.source) else {
            if let fallback = magpieFallbackSnapshot(for: account, now: now) {
                return fallback
            }
            let hint = allowForeignKeychainRead
                ? "未找到 Claude OAuth 凭证（请先登录 claude CLI 或在设置中添加账号）"
                : "未找到 Claude 本地凭证文件（可在设置中添加账号或开启 Keychain 读取）"
            return AccountSnapshot(
                accountID: account.id,
                provider: .claude,
                alias: account.alias,
                source: account.source,
                isActive: account.isDefaultActive,
                state: .unconfigured(hint: hint)
            )
        }

        if credentials.isExpired(at: now) {
            if let fallback = magpieFallbackSnapshot(for: account, now: now) {
                return fallback
            }
            return AccountSnapshot(
                accountID: account.id,
                provider: .claude,
                alias: account.alias,
                source: account.source,
                isActive: account.isDefaultActive,
                state: .authExpired(message: "Claude OAuth Token 已过期，请重新登录", cached: nil)
            )
        }

        do {
            let response = try await http.send(HTTPRequest(
                method: .get,
                url: Self.usageURL,
                headers: [
                    "Authorization": "Bearer \(credentials.accessToken)",
                    "Accept": "application/json",
                    "Content-Type": "application/json",
                    "anthropic-beta": "oauth-2025-04-20",
                    "User-Agent": Self.userAgent
                ],
                timeout: 8.0
            ))
            let payload = try ClaudeUsageMapper.map(response: response, credentials: credentials, now: now)
            return AccountSnapshot(
                accountID: account.id,
                provider: .claude,
                alias: account.alias,
                source: account.source,
                isActive: account.isDefaultActive,
                state: .loaded(payload)
            )
        } catch let failure as ProviderFailure {
            if failure.kind == .authentication,
               let fallback = magpieFallbackSnapshot(for: account, now: now) {
                return fallback
            }
            let state: AccountLoadState = switch failure.kind {
            case .accountSuspended:
                .accountSuspended(message: failure.message, cached: nil)
            case .authentication:
                .authExpired(message: failure.message, cached: nil)
            case .rateLimited:
                .rateLimited(retryAt: failure.retryAt, cached: nil)
            case .unconfigured:
                .unconfigured(hint: failure.message)
            case .transient, .invalidResponse:
                .error(message: failure.message, cached: nil)
            }
            return AccountSnapshot(
                accountID: account.id,
                provider: .claude,
                alias: account.alias,
                source: account.source,
                isActive: account.isDefaultActive,
                state: state
            )
        } catch {
            return AccountSnapshot(
                accountID: account.id,
                provider: .claude,
                alias: account.alias,
                source: account.source,
                isActive: account.isDefaultActive,
                state: .error(message: "Claude 网络连接失败", cached: nil)
            )
        }
    }

    private func fetchViaExternalSwitcher(
        account: AccountIdentity,
        tool: String,
        slot: String
    ) async -> AccountSnapshot {
        guard fileAccess.isExecutableFile(atPath: tool) else {
            return AccountSnapshot(
                accountID: account.id,
                provider: .claude,
                alias: account.alias,
                source: account.source,
                isActive: account.isDefaultActive,
                state: .unconfigured(hint: "未找到切号工具：\(tool)")
            )
        }
        do {
            let result = try await processRunner.run(
                executablePath: fileAccess.expandPath(tool),
                arguments: ["--list", "--json"],
                timeout: 8.0
            )
            guard result.exitCode == 0 else {
                return AccountSnapshot(
                    accountID: account.id,
                    provider: .claude,
                    alias: account.alias,
                    source: account.source,
                    isActive: account.isDefaultActive,
                    state: .error(message: "claude-swap 执行失败（exit \(result.exitCode)）", cached: nil)
                )
            }
            let payload = try ClaudeUsageMapper.mapClaudeSwap(stdout: result.stdout, slot: slot, now: clock.now())
            return AccountSnapshot(
                accountID: account.id,
                provider: .claude,
                alias: account.alias,
                source: account.source,
                isActive: account.isDefaultActive,
                state: .loaded(payload)
            )
        } catch let failure as ProviderFailure {
            return AccountSnapshot(
                accountID: account.id,
                provider: .claude,
                alias: account.alias,
                source: account.source,
                isActive: account.isDefaultActive,
                state: .error(message: failure.message, cached: nil)
            )
        } catch {
            return AccountSnapshot(
                accountID: account.id,
                provider: .claude,
                alias: account.alias,
                source: account.source,
                isActive: account.isDefaultActive,
                state: .error(message: error.localizedDescription, cached: nil)
            )
        }
    }
}
