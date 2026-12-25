import Foundation

public enum MagpieQuotaLookup: Equatable, Sendable {
    case loaded(QuotaPayload)
    case accountSuspended(message: String)
    case authExpired(message: String)
    case unavailable

    func snapshot(for account: AccountIdentity) -> AccountSnapshot? {
        let state: AccountLoadState
        switch self {
        case .loaded(let payload): state = .loaded(payload)
        case .accountSuspended(let message): state = .accountSuspended(message: message, cached: nil)
        case .authExpired(let message): state = .authExpired(message: message, cached: nil)
        case .unavailable: return nil
        }
        return AccountSnapshot(accountID: account.id, provider: account.provider, alias: account.alias,
                               source: account.source, isActive: account.isDefaultActive, state: state)
    }
}

/// Strictly read-only reader for Magpie's non-secret quota and status files.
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

    private struct Candidate {
        let account: String
        let readAt: Date
        let payload: QuotaPayload
    }

    public func latestQuota(for provider: ProviderID, now: Date) -> QuotaPayload? {
        guard case .loaded(let payload) = lookupQuota(for: provider, now: now) else { return nil }
        return payload
    }

    public func lookupQuota(for provider: ProviderID, now: Date) -> MagpieQuotaLookup {
        var candidates: [Candidate] = []
        var errors: [String] = []
        for (key, rawEntry) in readObject(quotasPath) {
            guard let entry = rawEntry as? LogObject else { continue }
            let quota = entry["quota"] as? LogObject ?? [:]
            let parts = key.components(separatedBy: "/")
            let name = quota.string("provider") ?? entry.string("provider") ?? parts[0]
            guard matchesProvider(name, target: provider) else { continue }
            // Magpie rolls windows locally, advancing entry.at without a remote fetch.
            guard let readAt = parseDate(quota["readAt"]) ?? parseDate(entry["at"]) else { continue }
            if let error = entry.string("error") {
                if recent(readAt, now: now) { errors.append(error.lowercased()) }
                continue
            }
            let account = normalized(quota.string("user") ?? parts.dropFirst().joined(separator: "/"))
            let windows = parseWindows(from: quota["windows"], provider: provider, observedAt: readAt)
            guard !windows.isEmpty, isFresh(observedAt: readAt, windows: windows, now: now) else { continue }
            let payload = QuotaPayload(planBadge: formatPlan(safeLabel(quota.string("plan")), provider: provider),
                                       windows: windows, fetchedAt: min(readAt, now), sourceLabel: Self.sourceLabel)
            candidates.append(Candidate(account: account, readAt: readAt, payload: payload))
        }

        let suspended = MagpieQuotaLookup.accountSuspended(message: provider == .claude
            ? ClaudeUsageMapper.suspendedMessage : "\(provider.displayName) 账号已暂停或受限，请前往服务商网站查看详情。")
        let expired = MagpieQuotaLookup.authExpired(message: "\(provider.displayName) 登录已过期，请重新登录。")
        if candidates.isEmpty {
            if errors.contains(where: ClaudeUsageMapper.isAccountSuspendedMessage) { return suspended }
            if errors.contains(where: { text in
                ["auth", "expired", "401", "revoked", "signed out", "signed_out"].contains { text.contains($0) }
            }) { return expired }
        }

        let alerts = signInAlerts(provider, now: now)
        let accounts = candidates.isEmpty ? Set(alerts.keys) : Set(candidates.map(\.account))
        guard !accounts.isEmpty else { return .unavailable }
        let from = candidates.map(\.readAt).min() ?? alerts.values.map(\.at).min() ?? now
        let routes = routingSignals(provider, accounts: accounts, since: from, now: now, alerts: alerts)
        let rests = restrictions(provider, now: now)

        func invalidation(_ account: String, after readAt: Date?) -> MagpieQuotaLookup? {
            let fetched = readAt ?? .distantPast
            let alert = alerts[account].flatMap { $0.at > fetched ? $0 : nil }
            let route = routes[account] ?? RouteSignals()
            let floor = min(readAt?.addingTimeInterval(-5) ?? .distantFuture,
                            alert?.at.addingTimeInterval(-15 * 60) ?? .distantFuture)
            let routeRestriction = route.restrictedAt >= floor ? route.restrictedAt : .distantPast
            let rest = rests.filter { $0.account == nil || $0.account == account || account.isEmpty }
                .filter { ($0.at ?? .distantFuture) > fetched }
                .map { $0.at ?? now }.max() ?? .distantPast
            let alertRestriction = alert?.restrictedAt.flatMap { $0 > fetched ? $0 : nil } ?? .distantPast
            let restrictedAt = max(rest, routeRestriction, alertRestriction)
            let latest = max(restrictedAt, alert?.at ?? .distantPast)
            // A success between a restriction and the subsequent sign-in alert is not recovery.
            guard latest != .distantPast, route.successAt <= latest else { return nil }
            return restrictedAt != .distantPast ? suspended : expired
        }

        if candidates.isEmpty {
            let failures = accounts.compactMap { invalidation($0, after: nil) }
            return failures.contains(suspended) ? suspended : failures.first ?? .unavailable
        }
        var failure = expired
        for candidate in candidates.sorted(by: { $0.readAt > $1.readAt }) {
            guard let reason = invalidation(candidate.account, after: candidate.readAt) else { return .loaded(candidate.payload) }
            if reason == suspended { failure = suspended }
        }
        return failure
    }

    private func readObject(_ path: String) -> LogObject {
        guard let data = try? fileAccess.readData(atPath: path),
              let object = try? JSONSerialization.jsonObject(with: data) as? LogObject else { return [:] }
        return object
    }

    private func sibling(_ name: String) -> String {
        ((quotasPath as NSString).deletingLastPathComponent as NSString).appendingPathComponent(name)
    }

    private func normalized(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private func recent(_ at: Date, now: Date) -> Bool {
        let age = now.timeIntervalSince(at)
        return age >= -300 && age <= maxActiveWindowAge
    }

    // Display fields must not reintroduce a private account label or credential from the cache.
    private func safeLabel(_ value: String?) -> String? {
        guard let value, !value.contains("@"), MagpieLog.display(value) == value else { return nil }
        let lower = value.lowercased()
        return ["authorization", "cookie", "bearer ", "token="].contains(where: lower.contains) ? nil : value
    }

    private func restrictionText(_ text: String) -> Bool {
        let lower = text.lowercased()
        return ["on hold", "restricted", "suspended", "disabled", "banned", "can't use claude"].contains { lower.contains($0) }
    }

    private struct Alert {
        let at: Date
        let restrictedAt: Date?
    }

    private func signInAlerts(_ provider: ProviderID, now: Date) -> [String: Alert] {
        let restrictedKinds: Set<String> = ["restricted", "suspended", "banned", "disabled"]
        let expiredKinds: Set<String> = ["gone", "expired", "revoked", "signed_out"]
        var result: [String: Alert] = [:]
        for (key, value) in readObject(sibling("signin-alerts.json")) {
            let parts = key.components(separatedBy: "|")
            guard parts.count == 3, matchesProvider(parts[0], target: provider),
                  let item = value as? LogObject, let at = parseDate(item["at"]), recent(at, now: now) else { continue }
            let kind = normalized(parts[2])
            let restricted = restrictedKinds.contains(kind)
            guard restricted || expiredKinds.contains(kind) else { continue } // "ends" is only a warning.
            let account = normalized(parts[1])
            let previous = result[account]
            let restrictedAt = restricted ? max(previous?.restrictedAt ?? .distantPast, at) : previous?.restrictedAt
            result[account] = Alert(at: max(previous?.at ?? .distantPast, at), restrictedAt: restrictedAt)
        }
        return result
    }

    private func restricted(_ item: LogObject) -> Bool {
        if ["fail", "why", "by"].contains(where: { item.string($0)?.lowercased() == "restricted" }) { return true }
        return item.number("status") == 403 && restrictionText(item.string("error") ?? "")
    }

    private struct Rest {
        let account: String?
        let at: Date?
    }

    // Split only the first @; the account itself is often an email address.
    private func restOwner(_ key: String) -> (provider: String, account: String?) {
        guard let split = key.firstIndex(of: "@") else { return (normalized(key), nil) }
        let account = normalized(String(key[key.index(after: split)...]))
        return (normalized(String(key[..<split])), account.isEmpty ? nil : account)
    }

    private func restrictions(_ provider: ProviderID, now: Date) -> [Rest] {
        guard let data = try? fileAccess.readData(atPath: sibling("rests.json")),
              let root = try? JSONSerialization.jsonObject(with: data) else { return [] }
        let rows: [(String, LogObject)]
        if let list = root as? [LogObject] { rows = list.map { ("", $0) } }
        else if let map = root as? LogObject, restricted(map) { rows = [("", map)] }
        else { rows = (root as? LogObject ?? [:]).compactMap { key, value in (value as? LogObject).map { (key, $0) } } }
        return rows.compactMap { key, item in
            guard restricted(item) else { return nil }
            let owner = restOwner(item.string("key") ?? key)
            guard matchesProvider(item.string("provider") ?? owner.provider, target: provider),
                  owner.account == nil || matchesProvider(owner.provider, target: provider) else { return nil }
            let at = parseDate(item["at"]) ?? parseDate(item["since"])
            if let at, at > now.addingTimeInterval(300) { return nil }
            if let until = parseDate(item["until"]), until <= now { return nil }
            let account = item.string("who") ?? item.string("user") ?? item.string("account")
            return Rest(account: owner.account ?? account.map(normalized), at: at)
        }
    }

    // Search raw UTF-8 without decoding whole log lines. Anchor on '@' for email addresses;
    // otherwise check each ASCII case of the first byte. Only compare within the slice.
    private struct RouteNeedle {
        let bytes: [UInt8]
        let anchor: Int

        init(_ normalized: String) {
            bytes = Array(normalized.utf8)
            anchor = bytes.firstIndex(of: 64) ?? 0
        }

        func matches(_ line: Data.SubSequence) -> Bool {
            guard !bytes.isEmpty, line.count >= bytes.count else { return false }
            return line.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { return false }
                let limit = raw.count - bytes.count + 1
                func contains(_ byte: UInt8) -> Bool {
                    var offset = 0
                    while offset < limit, let hit = memchr(base + offset + anchor, Int32(byte), limit - offset) {
                        let start = UnsafeRawPointer(hit) - anchor
                        if bytes.indices.allSatisfy({ i in
                            let b = start.load(fromByteOffset: i, as: UInt8.self)
                            return (65...90).contains(b) ? b + 32 == bytes[i] : b == bytes[i]
                        }) { return true }
                        offset = start - base + 1
                    }
                    return false
                }
                let byte = bytes[anchor]
                return contains(byte) || ((97...122).contains(byte) && contains(byte - 32))
            }
        }
    }

    private struct RouteSignals {
        var restrictedAt = Date.distantPast
        var successAt = Date.distantPast
    }

    private func routingSignals(_ provider: ProviderID, accounts: Set<String>, since: Date,
                                now: Date, alerts: [String: Alert]) -> [String: RouteSignals] {
        let reader = MagpieRoutingReader(fileAccess: fileAccess, routingDirectory: sibling("routing"))
        let calendar = Calendar(identifier: .gregorian)
        let earliestDay = MagpieLog.dayKey(since.addingTimeInterval(-86_400), calendar: calendar)
        var signals: [String: RouteSignals] = [:]
        let latestDay = MagpieLog.dayKey(now.addingTimeInterval(300), calendar: calendar)
        let cutoff = since.addingTimeInterval(-900)
        let stopBefore = cutoff.addingTimeInterval(-60)
        let cutoffDay = MagpieLog.dayKey(cutoff, calendar: calendar)
        let keywords = provider == .antigravity ? ["agy", "antigravity"] : [provider.rawValue]
        let providerNeedles = keywords.map(RouteNeedle.init)
        var unresolved = Dictionary(uniqueKeysWithValues: accounts.map { ($0, RouteNeedle($0)) })
        for day in reader.availableDates().lazy.filter({ $0 >= earliestDay && $0 <= latestDay }).prefix(3) {
            var reachedCutoff = false
            reader.forEachRecentRecord(on: day, shouldParseLine: { raw in
                if unresolved[""] != nil { return providerNeedles.contains { $0.matches(raw) } }
                return unresolved.values.contains { $0.matches(raw) }
            }) { line, time, stop in
                if time < stopBefore {
                    reachedCutoff = true
                    stop = true
                    return
                }
                guard time >= cutoff, time <= now.addingTimeInterval(300) else { return }
                collect(line, at: time, provider: provider, accounts: accounts, into: &signals)
                // A pre-alert success still needs earlier restriction evidence, including across midnight.
                for key in unresolved.keys {
                    guard let signal = signals[key] else { continue }
                    if signal.restrictedAt != .distantPast || signal.successAt > (alerts[key]?.at ?? .distantPast) {
                        unresolved.removeValue(forKey: key)
                    }
                }
                stop = unresolved.isEmpty
            }
            if unresolved.isEmpty || (reachedCutoff && day <= cutoffDay) { break }
        }
        return signals
    }

    private func collect(_ line: LogObject, at time: Date, provider: ProviderID, accounts: Set<String>,
                         into signals: inout [String: RouteSignals]) {
        let order = line["order"] as? [LogObject] ?? []
        let tries = line["tries"] as? [LogObject] ?? []
        let candidates = order.filter { matchesProvider($0.string("provider") ?? "", target: provider) }
        // Never attribute a fallback seat's success to every candidate in the routing order.
        for (index, attempt) in (tries.isEmpty ? [line] : tries).enumerated() {
            let last = tries.isEmpty || index == tries.count - 1
            let rest = attempt["rest"] as? LogObject ?? [:]
            let owner = rest.string("key").map(restOwner)
            let seat = attempt.string("id").flatMap { id in order.first { $0.string("id") == id } }
            let name = owner?.provider ?? attempt.string("provider") ?? seat?.string("provider") ?? (last ? line.string("provider") : nil)
            if let name, !matchesProvider(name, target: provider) { continue }
            guard name != nil || !candidates.isEmpty else { continue }
            let single = candidates.count == 1 ? candidates.first?.string("who") : nil
            let who = owner?.account ?? seat?.string("who") ?? attempt.string("who") ?? single
            let account = who.map(normalized) ?? ""
            guard accounts.contains(account) || accounts.contains("") else { continue }
            let status = attempt.number("status") ?? (last ? line.number("status") : nil)
            let error = attempt.string("error") ?? (last ? line.string("error") : nil)
            let failed = restricted(attempt) || restricted(rest) || (status == 403 && restrictionText(error ?? rest.string("error") ?? ""))
            let healthy = last && (200..<300).contains(line.number("status") ?? status ?? 0)
                && (200..<300).contains(status ?? 0) && error == nil && !attempt.flag("fail")
                && attempt.string("fail") == nil && attempt["done"] as? Bool != false && line["done"] as? Bool != false
            guard failed || healthy else { continue }
            for key in accounts where key == account || key.isEmpty {
                if failed { signals[key, default: RouteSignals()].restrictedAt = max(signals[key]?.restrictedAt ?? .distantPast, time) }
                else { signals[key, default: RouteSignals()].successAt = max(signals[key]?.successAt ?? .distantPast, time) }
            }
        }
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
        let dicts = items.compactMap(ProviderParsing.dict).filter { item in
            safeLabel(item.string("name")) != nil && (item.string("pool") == nil || safeLabel(item.string("pool")) != nil)
        }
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
