import Foundation

/// Strictly read-only reader for Magpie's non-secret quota cache (`~/.config/magpie/quotas.json`).
/// Never reads credential files (`logins.json`, `caller-keys.json`, `plugin-auth.json`)
/// and never surfaces PII fields (`user`, emails, or raw cache keys).
public struct MagpieQuotaReader: Sendable {
    public static let defaultQuotasPath = "~/.config/magpie/quotas.json"
    public static let sourceLabel = "Magpie"
    /// Entries updated within this window are always considered active.
    public static let defaultMaxRecentAge: TimeInterval = 24 * 60 * 60
    /// Entries older than `maxRecentAge` remain eligible up to this age only if at least one window still resets in the future.
    public static let defaultMaxActiveWindowAge: TimeInterval = 7 * 24 * 60 * 60

    private let fileAccess: FileAccessing
    private let quotasPath: String
    private let maxRecentAge: TimeInterval
    private let maxActiveWindowAge: TimeInterval

    public init(
        fileAccess: FileAccessing = LocalFileAccessor(),
        quotasPath: String = defaultQuotasPath,
        maxRecentAge: TimeInterval = defaultMaxRecentAge,
        maxActiveWindowAge: TimeInterval = defaultMaxActiveWindowAge
    ) {
        self.fileAccess = fileAccess
        self.quotasPath = quotasPath
        self.maxRecentAge = maxRecentAge
        self.maxActiveWindowAge = maxActiveWindowAge
    }

    /// Returns the most recently updated active quota snapshot for `provider`, or `nil` if unavailable or stale.
    public func latestQuota(for provider: ProviderID, now: Date) -> QuotaPayload? {
        guard fileAccess.fileExists(atPath: quotasPath),
              let data = try? fileAccess.readData(atPath: quotasPath),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        var best: (observedAt: Date, payload: QuotaPayload)?
        for (_, rawEntry) in root {
            guard let entry = ProviderParsing.dict(rawEntry) else { continue }

            // Skip entries whose last Magpie refresh errored out.
            if let errorText = ProviderParsing.string(entry["error"]), !errorText.isEmpty {
                continue
            }

            guard let quota = ProviderParsing.dict(entry["quota"]),
                  let rawProvider = ProviderParsing.string(quota["provider"]),
                  matchesProvider(rawProvider, target: provider) else {
                continue
            }

            guard let observedAt = parseDate(quota["readAt"]) ?? parseDate(entry["at"]) else {
                continue
            }

            let windows = parseWindows(
                from: quota["windows"],
                provider: provider,
                observedAt: observedAt
            )
            guard !windows.isEmpty else { continue }
            guard isFresh(observedAt: observedAt, windows: windows, now: now) else { continue }

            let payload = QuotaPayload(
                planBadge: formatPlan(ProviderParsing.string(quota["plan"]), provider: provider),
                windows: windows,
                fetchedAt: min(observedAt, now),
                sourceLabel: Self.sourceLabel
            )

            if let currentBest = best {
                if observedAt > currentBest.observedAt {
                    best = (observedAt, payload)
                }
            } else {
                best = (observedAt, payload)
            }
        }

        return best?.payload
    }

    private func matchesProvider(_ rawProvider: String, target: ProviderID) -> Bool {
        let lower = rawProvider.lowercased()
        switch target {
        case .claude:
            return lower == "claude"
        case .codex:
            return lower == "codex"
        case .antigravity:
            return lower == "agy-tui" || lower == "antigravity"
        }
    }

    private func isFresh(observedAt: Date, windows: [QuotaWindow], now: Date) -> Bool {
        let age = now.timeIntervalSince(observedAt)
        // Reject wildly future-dated timestamps (beyond 5 min clock skew).
        guard age >= -300 else { return false }
        if age <= maxRecentAge {
            return true
        }
        if age <= maxActiveWindowAge {
            return windows.contains { window in
                guard let resetsAt = window.resetsAt else { return false }
                return resetsAt > now
            }
        }
        return false
    }

    private func parseWindows(
        from raw: Any?,
        provider: ProviderID,
        observedAt: Date
    ) -> [QuotaWindow] {
        guard let items = raw as? [Any] else { return [] }
        let dicts = items.compactMap(ProviderParsing.dict)
        guard !dicts.isEmpty else { return [] }

        switch provider {
        case .claude:
            return parseClaudeWindows(dicts, observedAt: observedAt)
        case .codex:
            return parseCodexWindows(dicts, observedAt: observedAt)
        case .antigravity:
            return parseAntigravityWindows(dicts, observedAt: observedAt)
        }
    }

    private func parseClaudeWindows(_ items: [[String: Any]], observedAt: Date) -> [QuotaWindow] {
        var parsed: [(rank: Int, window: QuotaWindow)] = []
        var seenIDs: Set<String> = []

        for item in items {
            guard let rawName = ProviderParsing.string(item["name"]),
                  let used = ProviderParsing.double(item["used"]) else {
                continue
            }
            let (id, label, rank) = classifyStandardWindow(rawName)
            guard seenIDs.insert(id).inserted else { continue }
            parsed.append((
                rank: rank,
                window: QuotaWindow(
                    id: id,
                    label: label,
                    remainingPercent: 100.0 - used,
                    resetsAt: parseWindowReset(item, observedAt: observedAt)
                )
            ))
        }

        parsed.sort { lhs, rhs in
            if lhs.rank != rhs.rank { return lhs.rank < rhs.rank }
            return lhs.window.label < rhs.window.label
        }
        return parsed.map(\.window)
    }

    private func parseCodexWindows(_ items: [[String: Any]], observedAt: Date) -> [QuotaWindow] {
        var parsed: [(rank: Int, window: QuotaWindow)] = []
        var seenIDs: Set<String> = []

        for item in items {
            guard let rawName = ProviderParsing.string(item["name"]),
                  let used = ProviderParsing.double(item["used"]) else {
                continue
            }
            let (id, label, rank) = classifyStandardWindow(rawName)
            guard seenIDs.insert(id).inserted else { continue }
            parsed.append((
                rank: rank,
                window: QuotaWindow(
                    id: id,
                    label: label,
                    remainingPercent: 100.0 - used,
                    resetsAt: parseWindowReset(item, observedAt: observedAt)
                )
            ))
        }

        parsed.sort { lhs, rhs in
            if lhs.rank != rhs.rank { return lhs.rank < rhs.rank }
            return lhs.window.label < rhs.window.label
        }
        return parsed.map(\.window)
    }

    private func parseAntigravityWindows(_ items: [[String: Any]], observedAt: Date) -> [QuotaWindow] {
        let asideItems = items.filter { ($0["aside"] as? Bool) == true }
        let selected = asideItems.isEmpty ? items : asideItems

        var parsed: [(poolRank: Int, winRank: Int, window: QuotaWindow)] = []
        var seenIDs: Set<String> = []

        for item in selected {
            guard let rawName = ProviderParsing.string(item["name"]),
                  let used = ProviderParsing.double(item["used"]) else {
                continue
            }
            let poolPrefix = shortAntigravityPoolLabel(ProviderParsing.string(item["pool"]))
            let (winID, winLabel, winRank) = classifyStandardWindow(rawName)
            let label = poolPrefix.isEmpty ? winLabel : "\(poolPrefix) · \(winLabel)"
            let id = poolPrefix.isEmpty ? winID : "\(poolPrefix.lowercased())-\(winID)"
            guard seenIDs.insert(id).inserted else { continue }

            parsed.append((
                poolRank: antigravityPoolRank(poolPrefix),
                winRank: winRank,
                window: QuotaWindow(
                    id: id,
                    label: label,
                    remainingPercent: 100.0 - used,
                    resetsAt: parseWindowReset(item, observedAt: observedAt)
                )
            ))
        }

        parsed.sort { lhs, rhs in
            if lhs.poolRank != rhs.poolRank { return lhs.poolRank < rhs.poolRank }
            if lhs.winRank != rhs.winRank { return lhs.winRank < rhs.winRank }
            return lhs.window.label < rhs.window.label
        }
        return parsed.map(\.window)
    }

    private func classifyStandardWindow(_ rawName: String) -> (id: String, label: String, rank: Int) {
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()

        if lower == "5 hours" || lower == "5 hour" || lower == "5h" {
            return ("5h", "5h", 0)
        }
        if lower == "7 days" || lower == "7 day" || lower == "7d" || lower == "weekly" {
            return ("7d", "7d", 1)
        }
        if let separatorRange = trimmed.range(of: "·") {
            let prefix = trimmed[..<separatorRange.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let suffix = trimmed[separatorRange.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
            if (prefix == "7 days" || prefix == "7d" || prefix == "weekly"), !suffix.isEmpty {
                return ("7d-\(suffix.lowercased())", "7d · \(suffix)", 2)
            }
        }
        if lower == "30 days" || lower == "30 day" || lower == "30d" || lower == "monthly" {
            return ("30d", "30d", 3)
        }
        return (lower.replacingOccurrences(of: " ", with: "-"), trimmed, 4)
    }

    private func shortAntigravityPoolLabel(_ rawPool: String?) -> String {
        guard let rawPool else { return "" }
        let lower = rawPool.lowercased()
        if lower.contains("gemini") { return "Gemini" }
        if lower.contains("claude") { return "Claude" }
        if lower.contains("argon") { return "Argon" }
        return rawPool
            .replacingOccurrences(of: " Models", with: "")
            .replacingOccurrences(of: " models", with: "")
    }

    private func antigravityPoolRank(_ prefix: String) -> Int {
        switch prefix {
        case "Gemini": return 0
        case "Claude": return 1
        case "Argon": return 2
        default: return 3
        }
    }

    private func formatPlan(_ raw: String?, provider: ProviderID) -> String? {
        guard let raw, !raw.isEmpty else { return nil }
        switch provider {
        case .claude:
            return ClaudeUsageMapper.formatPlan(
                ClaudeOAuthCredentials(accessToken: "", subscriptionType: raw)
            )
        case .codex:
            return CodexUsageMapper.formatPlan(raw)
        case .antigravity:
            return ProviderParsing.titleCaseIdentifier(raw)
        }
    }

    private func parseWindowReset(_ item: [String: Any], observedAt: Date) -> Date? {
        if let iso = parseDate(item["resetsAt"]) ?? parseDate(item["resets_at"]) {
            return iso
        }
        if let secs = ProviderParsing.double(item["resetSecs"]), secs >= 0 {
            return observedAt.addingTimeInterval(secs)
        }
        return nil
    }

    private func parseDate(_ raw: Any?) -> Date? {
        guard let str = ProviderParsing.string(raw) else { return nil }
        return FastRFC3339Parser.parse(str) ?? ProviderParsing.iso8601Date(str)
    }
}
