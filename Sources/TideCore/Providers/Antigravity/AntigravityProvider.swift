import Foundation

public struct AntigravityMapper: Sendable {
    public static func map(stdout: String, now: Date) throws -> QuotaPayload {
        guard let data = stdout.data(using: .utf8) else {
            throw ProviderFailure(.invalidResponse, "Antigravity CLI output was not valid UTF-8.")
        }
        let root = try ProviderParsing.jsonObject(from: data)
        let command = ProviderParsing.dict(root["command"])
        let payloadData = ProviderParsing.dict(command?["data"]) ?? root
        guard let groups = payloadData["groups"] as? [Any] else {
            throw ProviderFailure(.invalidResponse, "Antigravity CLI response missing quota groups.")
        }

        var windows: [QuotaWindow] = []
        for rawGroup in groups {
            guard let group = ProviderParsing.dict(rawGroup),
                  let groupName = ProviderParsing.string(group["name"]),
                  let rawBuckets = group["buckets"] as? [Any] else {
                continue
            }
            let prefix = shortGroupLabel(groupName)
            var groupWindows: [(sortRank: Int, window: QuotaWindow)] = []

            for rawBucket in rawBuckets {
                guard let bucket = ProviderParsing.dict(rawBucket),
                      let fraction = ProviderParsing.double(bucket["remaining_fraction"]) else {
                    continue
                }
                let bucketID = ProviderParsing.string(bucket["id"]) ?? UUID().uuidString
                let rawWindow = ProviderParsing.string(bucket["window"])?.lowercased() ?? ""
                let (windowSuffix, rank) = windowLabelAndRank(rawWindow: rawWindow, bucketName: ProviderParsing.string(bucket["name"]))
                let label = prefix.isEmpty ? windowSuffix : "\(prefix) · \(windowSuffix)"
                let resetDate = ProviderParsing.iso8601Date(bucket["reset_time"])

                groupWindows.append((
                    sortRank: rank,
                    window: QuotaWindow(
                        id: bucketID,
                        label: label,
                        remainingPercent: fraction * 100.0,
                        resetsAt: resetDate
                    )
                ))
            }

            groupWindows.sort { $0.sortRank < $1.sortRank }
            windows.append(contentsOf: groupWindows.map(\.window))
        }

        guard !windows.isEmpty else {
            throw ProviderFailure(.invalidResponse, "Antigravity CLI returned no quota buckets.")
        }

        let planBadge = inferPlanBadge(from: root)
        return QuotaPayload(planBadge: planBadge, windows: windows, fetchedAt: now)
    }

    public static func map(stdout: String, now: Date, accountEmail: String?) throws -> QuotaPayload {
        let base = try map(stdout: stdout, now: now)
        return QuotaPayload(
            planBadge: base.planBadge,
            windows: base.windows,
            fetchedAt: base.fetchedAt,
            sourceLabel: base.sourceLabel,
            accountEmail: accountEmail
        )
    }

    private static func shortGroupLabel(_ name: String) -> String {
        let lower = name.lowercased()
        if lower.contains("gemini") { return "Gemini" }
        if lower.contains("claude") { return "Claude" }
        if lower.contains("argon") { return "Argon" }
        return name.replacingOccurrences(of: " Models", with: "")
            .replacingOccurrences(of: " models", with: "")
    }

    private static func windowLabelAndRank(rawWindow: String, bucketName: String?) -> (String, Int) {
        if rawWindow == "5h" || rawWindow.contains("5") {
            return ("5h", 0)
        }
        if rawWindow == "weekly" || rawWindow == "7d" || rawWindow.contains("week") {
            return ("7d", 1)
        }
        if rawWindow == "monthly" || rawWindow == "30d" || rawWindow.contains("month") {
            return ("30d", 2)
        }
        if let bucketName {
            return (bucketName, 3)
        }
        return (rawWindow.isEmpty ? "Quota" : rawWindow, 3)
    }

    private static func inferPlanBadge(from root: [String: Any]) -> String? {
        if let tier = ProviderParsing.string(root["tier"]) ?? ProviderParsing.string(root["plan"]) {
            return tier
        }
        return nil
    }
}

public struct AntigravityProvider: QuotaProviderAdapter {
    public let providerID: ProviderID = .antigravity

    private let processRunner: ProcessRunning
    private let fileAccess: FileAccessing
    private let environment: EnvironmentReading
    private let clock: ClockProviding
    private let retryDelayNanoseconds: UInt64
    private let proxyMode: ProxyMode
    private let proxyURL: String?
    private let systemProxyResolver: @Sendable () -> String?
    private let magpieQuotasPath: String

    public init(
        processRunner: ProcessRunning = LocalProcessRunner(),
        fileAccess: FileAccessing = LocalFileAccessor(),
        environment: EnvironmentReading = ProcessEnvironmentReader(),
        clock: ClockProviding = SystemClock(),
        retryDelayNanoseconds: UInt64 = 400_000_000,
        proxyMode: ProxyMode = .system,
        proxyURL: String? = nil,
        systemProxyResolver: @escaping @Sendable () -> String? = ProxyConfiguration.systemProxyURL,
        magpieQuotasPath: String = MagpieQuotaReader.defaultQuotasPath
    ) {
        self.processRunner = processRunner
        self.fileAccess = fileAccess
        self.environment = environment
        self.clock = clock
        self.retryDelayNanoseconds = retryDelayNanoseconds
        self.proxyMode = proxyMode
        self.proxyURL = proxyURL
        self.systemProxyResolver = systemProxyResolver
        self.magpieQuotasPath = magpieQuotasPath
    }

    public func resolveCLIPath() -> String? {
        if let override = environment.value(for: "ANTIGRAVITY_CLI_PATH")?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !override.isEmpty {
            return fileAccess.isExecutableFile(atPath: override) ? fileAccess.expandPath(override) : nil
        }

        let candidates = [
            "~/.local/bin/agy",
            "/opt/homebrew/bin/agy",
            "/usr/local/bin/agy"
        ]
        for path in candidates where fileAccess.isExecutableFile(atPath: path) {
            return fileAccess.expandPath(path)
        }
        return nil
    }

    /// Returns the Tide-owned isolated HOME directory used when a `.systemDefault` Antigravity
    /// account is logged in through Tide.
    ///
    /// Keeping Tide's file token out of `~/.gemini/antigravity-cli` prevents external `agy` callers
    /// (such as terminal `agy` or Orca running in Keychain mode) from deleting
    /// `~/.gemini/antigravity-cli/antigravity-oauth-token-unified` on token refresh.
    public static func managedProfilePath(
        for accountID: UUID,
        environment: EnvironmentReading = ProcessEnvironmentReader(),
        fileAccess: FileAccessing = LocalFileAccessor()
    ) -> String {
        let home = fileAccess.expandPath(environment.homeDirectoryPath())
        let shortID = String(accountID.uuidString.prefix(8))
        return (home as NSString)
            .appendingPathComponent("Library/Application Support/Tide/profiles/antigravity-\(shortID)")
    }

    /// Checks whether a Tide-managed isolated profile already holds a file token for `accountID`.
    public static func hasManagedFileToken(
        for accountID: UUID,
        environment: EnvironmentReading = ProcessEnvironmentReader(),
        fileAccess: FileAccessing = LocalFileAccessor()
    ) -> Bool {
        hasFileToken(
            inHome: managedProfilePath(for: accountID, environment: environment, fileAccess: fileAccess),
            fileAccess: fileAccess
        )
    }

    /// Checks whether a file-based `agy` OAuth token exists under `<home>/.gemini/antigravity-cli`.
    /// When present, `AGY_CLI_FORCE_FILE_TOKEN_STORAGE=1` must be passed so `agy` 1.5.16+ reads the
    /// file token instead of falling back to the shared macOS Keychain.
    public static func hasFileToken(
        inHome homePath: String,
        fileAccess: FileAccessing = LocalFileAccessor()
    ) -> Bool {
        let cliDir = (fileAccess.expandPath(homePath) as NSString)
            .appendingPathComponent(".gemini/antigravity-cli")
        let candidates = [
            (cliDir as NSString).appendingPathComponent("antigravity-oauth-token-unified"),
            (cliDir as NSString).appendingPathComponent("antigravity-oauth-token")
        ]
        return candidates.contains { fileAccess.fileExists(atPath: $0) }
    }

    /// Environment overrides that prevent inherited IDE/harness Antigravity variables from leaking
    /// into Tide's `agy` subprocesses.
    public static let scrubbedInheritedEnvironmentKeys: [String] = [
        "GEMINI_HOME",
        "ANTIGRAVITY_APP_DATA_DIR",
        "AGY_ACP_FORCE_FILE_STORAGE"
    ]

    static func parseLoggedInEmail(fromLogText text: String) -> String? {
        let marker = "applyAuthResult: email="
        for rawLine in text.split(whereSeparator: \.isNewline).reversed() {
            guard let range = rawLine.range(of: marker) else { continue }
            let tail = rawLine[range.upperBound...]
            let emailPart = tail.split(separator: ",", maxSplits: 1, omittingEmptySubsequences: false).first
                ?? tail
            let candidate = emailPart.trimmingCharacters(in: .whitespacesAndNewlines)
            if candidate.contains("@"),
               !candidate.isEmpty,
               candidate.rangeOfCharacter(from: .whitespacesAndNewlines) == nil {
                return candidate
            }
        }
        return nil
    }

    private func readLoggedInEmail(inHome homePath: String) -> String? {
        let logPath = (fileAccess.expandPath(homePath) as NSString)
            .appendingPathComponent(".gemini/antigravity-cli/cli.log")
        guard fileAccess.fileExists(atPath: logPath),
              let data = try? fileAccess.readData(atPath: logPath),
              let text = String(data: data, encoding: .utf8) else {
            return nil
        }
        return Self.parseLoggedInEmail(fromLogText: text)
    }

    private func magpieFallbackSnapshot(for account: AccountIdentity, now: Date) -> AccountSnapshot? {
        guard account.source == .systemDefault,
              !Self.hasManagedFileToken(for: account.id, environment: environment, fileAccess: fileAccess) else {
            return nil
        }
        let reader = MagpieQuotaReader(fileAccess: fileAccess, quotasPath: magpieQuotasPath)
        guard let payload = reader.latestQuota(for: .antigravity, now: now) else { return nil }
        return AccountSnapshot(
            accountID: account.id,
            provider: .antigravity,
            alias: account.alias,
            source: account.source,
            isActive: account.isDefaultActive,
            state: .loaded(payload)
        )
    }

    public func fetch(account: AccountIdentity) async -> AccountSnapshot {
        guard let cliPath = resolveCLIPath() else {
            if let fallback = magpieFallbackSnapshot(for: account, now: clock.now()) {
                return fallback
            }
            return AccountSnapshot(
                accountID: account.id,
                provider: .antigravity,
                alias: account.alias,
                source: account.source,
                isActive: account.isDefaultActive,
                state: .unconfigured(hint: "未找到 agy CLI（需 v1.5.22+）")
            )
        }

        var envOverrides = ProxyConfiguration.environmentOverrides(
            mode: proxyMode,
            customProxyURL: proxyURL,
            systemProxyResolver: systemProxyResolver
        )
        for key in Self.scrubbedInheritedEnvironmentKeys {
            envOverrides[key] = ""
        }
        envOverrides["AGY_CLI_DISABLE_AUTO_UPDATE"] = "true"
        let effectiveHome: String
        let effectiveErrorSource: AccountSource
        switch account.source {
        case .systemDefault:
            let managedHome = Self.managedProfilePath(
                for: account.id,
                environment: environment,
                fileAccess: fileAccess
            )
            if Self.hasFileToken(inHome: managedHome, fileAccess: fileAccess) {
                effectiveHome = managedHome
                effectiveErrorSource = .isolatedProfile(path: managedHome)
                envOverrides["HOME"] = managedHome
                envOverrides["AGY_CLI_FORCE_FILE_TOKEN_STORAGE"] = "1"
            } else {
                effectiveHome = fileAccess.expandPath(environment.homeDirectoryPath())
                effectiveErrorSource = .systemDefault
                envOverrides["AGY_CLI_FORCE_FILE_TOKEN_STORAGE"] = Self.hasFileToken(
                    inHome: effectiveHome,
                    fileAccess: fileAccess
                ) ? "1" : ""
            }
        case .isolatedProfile(let path):
            let expanded = fileAccess.expandPath(path)
            effectiveHome = expanded
            effectiveErrorSource = account.source
            // agy stores profile data in $HOME/.gemini/antigravity-cli and falls back to shared Keychain
            // unless AGY_CLI_FORCE_FILE_TOKEN_STORAGE=1 is set.
            envOverrides["HOME"] = expanded
            envOverrides["AGY_CLI_FORCE_FILE_TOKEN_STORAGE"] = "1"
        case .appKeychain, .externalSwitcher:
            return AccountSnapshot(
                accountID: account.id,
                provider: .antigravity,
                alias: account.alias,
                source: account.source,
                isActive: account.isDefaultActive,
                state: .unconfigured(hint: "Antigravity 账号需通过默认或独立 agy 目录登录")
            )
        }

        let maxAttempts = 2
        for attempt in 1...maxAttempts {
            do {
                let result = try await processRunner.run(
                    executablePath: cliPath,
                    arguments: ["usage", "--json"],
                    environmentOverrides: envOverrides,
                    timeout: 25.0
                )
                if result.exitCode == 0 {
                    let email = readLoggedInEmail(inHome: effectiveHome)
                    let payload = try AntigravityMapper.map(stdout: result.stdout, now: clock.now(), accountEmail: email)
                    return AccountSnapshot(
                        accountID: account.id,
                        provider: .antigravity,
                        alias: account.alias,
                        source: account.source,
                        isActive: account.isDefaultActive,
                        state: .loaded(payload)
                    )
                }

                let errText = (result.stderr.isEmpty ? result.stdout : result.stderr)
                    .trimmingCharacters(in: .whitespacesAndNewlines)

                if attempt < maxAttempts && Self.isTransientNetworkError(errText) {
                    if retryDelayNanoseconds > 0 {
                        try? await Task.sleep(nanoseconds: retryDelayNanoseconds)
                    }
                    continue
                }

                let classified = Self.classifyErrorState(
                    exitCode: result.exitCode,
                    output: errText,
                    source: effectiveErrorSource
                )
                if case .unconfigured = classified,
                   let fallback = magpieFallbackSnapshot(for: account, now: clock.now()) {
                    return fallback
                }
                if case .authExpired = classified,
                   let fallback = magpieFallbackSnapshot(for: account, now: clock.now()) {
                    return fallback
                }

                return AccountSnapshot(
                    accountID: account.id,
                    provider: .antigravity,
                    alias: account.alias,
                    source: account.source,
                    isActive: account.isDefaultActive,
                    state: classified
                )
            } catch let failure as ProviderFailure {
                if attempt < maxAttempts && failure.kind == .transient {
                    if retryDelayNanoseconds > 0 {
                        try? await Task.sleep(nanoseconds: retryDelayNanoseconds)
                    }
                    continue
                }
                return AccountSnapshot(
                    accountID: account.id,
                    provider: .antigravity,
                    alias: account.alias,
                    source: account.source,
                    isActive: account.isDefaultActive,
                    state: .error(message: failure.message, cached: nil)
                )
            } catch {
                return AccountSnapshot(
                    accountID: account.id,
                    provider: .antigravity,
                    alias: account.alias,
                    source: account.source,
                    isActive: account.isDefaultActive,
                    state: .error(message: error.localizedDescription, cached: nil)
                )
            }
        }

        return AccountSnapshot(
            accountID: account.id,
            provider: .antigravity,
            alias: account.alias,
            source: account.source,
            isActive: account.isDefaultActive,
            state: .error(message: "Antigravity 额度查询失败", cached: nil)
        )
    }

    static func isTransientNetworkError(_ output: String) -> Bool {
        let lower = output.lowercased()
        let markers = [
            "eof",
            "connection reset",
            "connection refused",
            "broken pipe",
            "timeout",
            "timed out",
            "deadline exceeded",
            "tls handshake",
            "tls:",
            "x509",
            "dial tcp",
            "no such host",
            "network is unreachable",
            "temporary failure",
            "502",
            "503",
            "504"
        ]
        return markers.contains { lower.contains($0) }
    }

    static func transientNetworkMessage(for output: String) -> String {
        let lower = output.lowercased()
        if lower.contains("timeout") || lower.contains("timed out") || lower.contains("deadline exceeded") {
            return "Antigravity 请求超时，请重试"
        }
        if lower.contains("tls handshake") || lower.contains("tls:") || lower.contains("x509") {
            return "Antigravity TLS 握手失败，请检查网络或代理"
        }
        if lower.contains("502") || lower.contains("503") || lower.contains("504") {
            return "Antigravity 服务暂不可用，请稍后重试"
        }
        if lower.contains("eof") || lower.contains("connection reset") || lower.contains("broken pipe") {
            return "Antigravity 网络连接中断（EOF），请重试"
        }
        return "Antigravity 网络连接失败，请检查网络或代理"
    }

    static func classifyErrorState(
        exitCode: Int32,
        output: String,
        source: AccountSource = .systemDefault
    ) -> AccountLoadState {
        let lower = output.lowercased()
        if lower.contains("login")
            || lower.contains("unauthenticated")
            || lower.contains("sign in")
            || lower.contains("not signed in")
            || lower.contains("not authenticated")
            || lower.contains("api key") {
            if case .isolatedProfile = source {
                return .authExpired(message: "该独立账号尚未登录，请在设置中点击「浏览器登录」", cached: nil)
            }
            return .unconfigured(hint: "尚未登录 agy CLI（运行 agy login 完成登录）")
        }
        if lower.contains("429")
            || lower.contains("rate limit")
            || lower.contains("too many requests") {
            return .rateLimited(retryAt: nil, cached: nil)
        }
        if lower.contains("unknown command") || lower.contains("flag provided but not defined") {
            return .error(message: "请升级 agy CLI 至 v1.5.22 及以上", cached: nil)
        }
        if isTransientNetworkError(output) {
            return .error(message: transientNetworkMessage(for: output), cached: nil)
        }
        return .error(message: "agy usage 执行失败（exit \(exitCode)）", cached: nil)
    }
}
