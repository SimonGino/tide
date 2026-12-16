import Foundation

public struct CodexCredentials: Codable, Equatable, Sendable {
    public let accessToken: String
    public let accountID: String?

    public init(accessToken: String, accountID: String? = nil) {
        self.accessToken = accessToken
        self.accountID = accountID
    }
}

private struct CodexAuthDocument: Decodable {
    struct Tokens: Decodable {
        let accessToken: String?
        let accountID: String?

        enum CodingKeys: String, CodingKey {
            case accessToken = "access_token"
            case accountID = "account_id"
        }
    }

    let tokens: Tokens?
}

public struct CodexUsageMapper: Sendable {
    public static func map(response: HTTPResponse, now: Date) throws -> QuotaPayload {
        if response.statusCode == 401 || response.statusCode == 403 {
            throw ProviderFailure(.authentication, "Codex 登录已过期，请运行 codex 重新登录。")
        }
        if response.statusCode == 429 {
            throw ProviderFailure(
                .rateLimited,
                "Codex 接口触发频率限制。",
                retryAt: response.retryAfterDate(now: now)
            )
        }
        guard (200..<300).contains(response.statusCode) else {
            throw ProviderFailure(.transient, "Codex 请求失败（HTTP \(response.statusCode)）。")
        }

        let body = try ProviderParsing.jsonObject(from: response.body)
        var windows: [QuotaWindow] = []

        if let rateLimit = ProviderParsing.dict(body["rate_limit"]) {
            let candidates: [(key: String, headerName: String, fallbackLabel: String, fallbackRank: Int)] = [
                ("primary_window", "x-codex-primary-used-percent", "5h", 0),
                ("secondary_window", "x-codex-secondary-used-percent", "7d", 1),
                ("tertiary_window", "x-codex-tertiary-used-percent", "30d", 2)
            ]

            var parsed: [(rank: Int, window: QuotaWindow)] = []
            for item in candidates {
                let winObj = ProviderParsing.dict(rateLimit[item.key])
                let headerUsed = ProviderParsing.double(response.header(item.headerName))
                let used = ProviderParsing.double(winObj?["used_percent"]) ?? headerUsed
                guard let used else { continue }

                let (id, label, rank) = classifyWindow(
                    limitSeconds: ProviderParsing.double(winObj?["limit_window_seconds"]),
                    fallbackLabel: item.fallbackLabel,
                    fallbackRank: item.fallbackRank
                )
                let resetDate = parseResetDate(winObj, now: now)
                let remaining = 100.0 - used
                parsed.append((
                    rank: rank,
                    window: QuotaWindow(
                        id: id,
                        label: label,
                        remainingPercent: remaining,
                        resetsAt: resetDate
                    )
                ))
            }
            parsed.sort { $0.rank < $1.rank }
            windows.append(contentsOf: parsed.map(\.window))
        }

        guard !windows.isEmpty else {
            throw ProviderFailure(.invalidResponse, "Codex 响应中未找到有效额度窗口。")
        }

        return QuotaPayload(
            planBadge: formatPlan(ProviderParsing.string(body["plan_type"])),
            windows: windows,
            fetchedAt: now
        )
    }

    private static func classifyWindow(
        limitSeconds: Double?,
        fallbackLabel: String,
        fallbackRank: Int
    ) -> (id: String, label: String, rank: Int) {
        guard let seconds = limitSeconds else {
            return (fallbackLabel, fallbackLabel, fallbackRank)
        }
        let rounded = Int(seconds.rounded())
        switch rounded {
        case 17_000...19_000:
            return ("5h", "5h", 0)
        case 590_000...620_000:
            return ("7d", "7d", 1)
        case 2_400_000...2_700_000:
            return ("30d", "30d", 2)
        default:
            return (fallbackLabel, fallbackLabel, fallbackRank)
        }
    }

    private static func parseResetDate(_ winObj: [String: Any]?, now: Date) -> Date? {
        guard let winObj else { return nil }
        if let epoch = ProviderParsing.double(winObj["reset_at"]), epoch > 1_000_000_000 {
            return Date(timeIntervalSince1970: epoch)
        }
        if let iso = ProviderParsing.iso8601Date(winObj["reset_at"]) {
            return iso
        }
        if let afterSeconds = ProviderParsing.double(winObj["reset_after_seconds"]), afterSeconds >= 0 {
            return now.addingTimeInterval(afterSeconds)
        }
        return nil
    }

    static func formatPlan(_ raw: String?) -> String? {
        guard let raw else { return nil }
        switch raw.lowercased() {
        case "prolite": return "Pro 100"
        case "pro": return "Pro"
        case "promax": return "Pro 500"
        case "plus": return "Plus"
        case "self_serve_business_prolite": return "Business"
        default: return ProviderParsing.titleCaseIdentifier(raw)
        }
    }
}

public struct CodexProvider: QuotaProviderAdapter {
    public let providerID: ProviderID = .codex

    public static let usageURL = URL(string: "https://chatgpt.com/backend-api/wham/usage")!
    public static let appKeychainService = SecurityKeychainAccessor.appServicePrefix + "codex"

    private let http: HTTPClient
    private let fileAccess: FileAccessing
    private let keychain: KeychainAccessing
    private let environment: EnvironmentReading
    private let clock: ClockProviding
    private let magpieQuotasPath: String

    public init(
        http: HTTPClient = URLSessionHTTPClient(),
        fileAccess: FileAccessing = LocalFileAccessor(),
        keychain: KeychainAccessing = SecurityKeychainAccessor(),
        environment: EnvironmentReading = ProcessEnvironmentReader(),
        clock: ClockProviding = SystemClock(),
        magpieQuotasPath: String = MagpieQuotaReader.defaultQuotasPath
    ) {
        self.http = http
        self.fileAccess = fileAccess
        self.keychain = keychain
        self.environment = environment
        self.clock = clock
        self.magpieQuotasPath = magpieQuotasPath
    }

    public func loadCredentials(for source: AccountSource) -> CodexCredentials? {
        switch source {
        case .systemDefault:
            let codexHome = environment.value(for: "CODEX_HOME")?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let baseDir = (codexHome?.isEmpty == false) ? codexHome! : "~/.codex"
            return readAuthFile(at: "\(baseDir)/auth.json")
        case .isolatedProfile(let path):
            let trimmed = path.hasSuffix("/auth.json") ? path : "\(path)/auth.json"
            return readAuthFile(at: trimmed)
        case .appKeychain(let slotID):
            guard let raw = try? keychain.readGenericPassword(
                service: Self.appKeychainService,
                account: slotID,
                policy: .failClosedNoUI
            ),
                  let data = raw.data(using: .utf8),
                  let creds = try? JSONDecoder().decode(CodexCredentials.self, from: data),
                  !creds.accessToken.isEmpty else {
                return nil
            }
            return creds
        case .externalSwitcher:
            return nil
        }
    }

    /// Strictly read-only read of Codex CLI `auth.json` (never writes or mutates the file).
    private func readAuthFile(at path: String) -> CodexCredentials? {
        guard fileAccess.fileExists(atPath: path),
              let data = try? fileAccess.readData(atPath: path),
              let doc = try? JSONDecoder().decode(CodexAuthDocument.self, from: data),
              let token = doc.tokens?.accessToken?.trimmingCharacters(in: .whitespacesAndNewlines),
              !token.isEmpty else {
            return nil
        }
        return CodexCredentials(
            accessToken: token,
            accountID: doc.tokens?.accountID?.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    private func magpieFallbackSnapshot(for account: AccountIdentity, now: Date) -> AccountSnapshot? {
        guard account.source == .systemDefault else { return nil }
        let reader = MagpieQuotaReader(fileAccess: fileAccess, quotasPath: magpieQuotasPath)
        guard let payload = reader.latestQuota(for: .codex, now: now) else { return nil }
        return AccountSnapshot(
            accountID: account.id,
            provider: .codex,
            alias: account.alias,
            source: account.source,
            isActive: account.isDefaultActive,
            state: .loaded(payload)
        )
    }

    public func fetch(account: AccountIdentity) async -> AccountSnapshot {
        let now = clock.now()
        guard let credentials = loadCredentials(for: account.source) else {
            if let fallback = magpieFallbackSnapshot(for: account, now: now) {
                return fallback
            }
            return AccountSnapshot(
                accountID: account.id,
                provider: .codex,
                alias: account.alias,
                source: account.source,
                isActive: account.isDefaultActive,
                state: .unconfigured(hint: "未找到 Codex 登录凭证（请先登录 codex CLI 或在设置中添加账号）")
            )
        }

        var headers = [
            "Authorization": "Bearer \(credentials.accessToken)",
            "Accept": "application/json",
            "User-Agent": "Tide/0.1"
        ]
        if let accountID = credentials.accountID, !accountID.isEmpty {
            headers["ChatGPT-Account-Id"] = accountID
        }

        do {
            let response = try await http.send(HTTPRequest(
                method: .get,
                url: Self.usageURL,
                headers: headers,
                timeout: 8.0
            ))
            let payload = try CodexUsageMapper.map(response: response, now: clock.now())
            return AccountSnapshot(
                accountID: account.id,
                provider: .codex,
                alias: account.alias,
                source: account.source,
                isActive: account.isDefaultActive,
                state: .loaded(payload)
            )
        } catch let failure as ProviderFailure {
            if failure.kind == .authentication,
               let fallback = magpieFallbackSnapshot(for: account, now: clock.now()) {
                return fallback
            }
            let state: AccountLoadState = switch failure.kind {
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
                provider: .codex,
                alias: account.alias,
                source: account.source,
                isActive: account.isDefaultActive,
                state: state
            )
        } catch {
            return AccountSnapshot(
                accountID: account.id,
                provider: .codex,
                alias: account.alias,
                source: account.source,
                isActive: account.isDefaultActive,
                state: .error(message: "Codex 网络连接失败", cached: nil)
            )
        }
    }
}
