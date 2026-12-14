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

    public init(
        processRunner: ProcessRunning = LocalProcessRunner(),
        fileAccess: FileAccessing = LocalFileAccessor(),
        environment: EnvironmentReading = ProcessEnvironmentReader(),
        clock: ClockProviding = SystemClock()
    ) {
        self.processRunner = processRunner
        self.fileAccess = fileAccess
        self.environment = environment
        self.clock = clock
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

    public func fetch(account: AccountIdentity) async -> AccountSnapshot {
        guard let cliPath = resolveCLIPath() else {
            return AccountSnapshot(
                accountID: account.id,
                provider: .antigravity,
                alias: account.alias,
                source: account.source,
                isActive: account.isDefaultActive,
                state: .unconfigured(hint: "未找到 agy CLI（需 v1.5.22+）")
            )
        }

        var envOverrides: [String: String] = [:]
        switch account.source {
        case .systemDefault:
            break
        case .isolatedProfile(let path):
            let expanded = fileAccess.expandPath(path)
            envOverrides["ANTIGRAVITY_CONFIG_DIR"] = expanded
            envOverrides["XDG_CONFIG_HOME"] = expanded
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

        do {
            let result = try await processRunner.run(
                executablePath: cliPath,
                arguments: ["usage", "--json"],
                environmentOverrides: envOverrides,
                timeout: 20.0
            )
            guard result.exitCode == 0 else {
                let errText = (result.stderr.isEmpty ? result.stdout : result.stderr)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if errText.localizedCaseInsensitiveContains("login")
                    || errText.localizedCaseInsensitiveContains("auth")
                    || errText.localizedCaseInsensitiveContains("sign in") {
                    return AccountSnapshot(
                        accountID: account.id,
                        provider: .antigravity,
                        alias: account.alias,
                        source: account.source,
                        isActive: account.isDefaultActive,
                        state: .authExpired(message: "请运行 agy 重新登录", cached: nil)
                    )
                }
                return AccountSnapshot(
                    accountID: account.id,
                    provider: .antigravity,
                    alias: account.alias,
                    source: account.source,
                    isActive: account.isDefaultActive,
                    state: .error(message: "agy usage 执行失败（exit \(result.exitCode)）", cached: nil)
                )
            }

            let payload = try AntigravityMapper.map(stdout: result.stdout, now: clock.now())
            return AccountSnapshot(
                accountID: account.id,
                provider: .antigravity,
                alias: account.alias,
                source: account.source,
                isActive: account.isDefaultActive,
                state: .loaded(payload)
            )
        } catch let failure as ProviderFailure {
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
}
