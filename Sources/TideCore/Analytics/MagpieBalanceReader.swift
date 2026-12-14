import Foundation

/// Strictly read-only reader for Magpie's non-secret balance & subscription hold files:
/// - `~/.config/magpie/balance-history.json`
/// - `~/.config/magpie/quotas.json` (balance fields only)
/// - `~/.config/magpie/window-holds.json` (sanitized window equivalent value)
/// Never reads credential files (`logins.json`, `caller-keys.json`, `plugin-auth.json`).
public struct MagpieBalanceReader: Sendable {
    public static let defaultBalanceHistoryPath = "~/.config/magpie/balance-history.json"
    public static let defaultQuotasPath = "~/.config/magpie/quotas.json"
    public static let defaultWindowHoldsPath = "~/.config/magpie/window-holds.json"

    private let fileAccess: FileAccessing
    private let balanceHistoryPath: String
    private let quotasPath: String
    private let windowHoldsPath: String

    public init(
        fileAccess: FileAccessing = LocalFileAccessor(),
        balanceHistoryPath: String = defaultBalanceHistoryPath,
        quotasPath: String = defaultQuotasPath,
        windowHoldsPath: String = defaultWindowHoldsPath
    ) {
        self.fileAccess = fileAccess
        self.balanceHistoryPath = balanceHistoryPath
        self.quotasPath = quotasPath
        self.windowHoldsPath = windowHoldsPath
    }

    public func readBalances(
        dailyProviderSpendUSD: [String: Double] = [:],
        avg7dProviderSpendUSD: [String: Double] = [:],
        fxRateCNY: Double? = nil
    ) -> [BalanceAccountSnapshot] {
        var byProvider: [String: (currency: String, balance: Double, updatedAt: Date?)] = [:]

        // 1. Parse balance-history.json (format: { "provider|...": [{ "at": ISO, "amount": Double }] })
        if fileAccess.fileExists(atPath: balanceHistoryPath),
           let data = try? fileAccess.readData(atPath: balanceHistoryPath),
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            for (rawKey, rawValue) in root {
                guard let points = rawValue as? [[String: Any]], !points.isEmpty else { continue }
                let provider = sanitizeProviderKey(rawKey)
                guard !provider.isEmpty else { continue }

                let sorted = points.compactMap { point -> (date: Date?, amount: Double)? in
                    guard let amount = parseDouble(point["amount"]) else { return nil }
                    let date = FastRFC3339Parser.parse(point["at"] as? String)
                    return (date, amount)
                }.sorted { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }

                guard let latest = sorted.last else { continue }
                let currency = inferCurrency(provider: provider, rawBalanceText: nil)
                byProvider[provider] = (currency, latest.amount, latest.date)
            }
        }

        // 2. Overlay quotas.json balance entries if newer (format: { "...": { "at": ISO, "quota": { "provider": "...", "balance": "$12.3" } } })
        if fileAccess.fileExists(atPath: quotasPath),
           let data = try? fileAccess.readData(atPath: quotasPath),
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            for (_, rawEntry) in root {
                guard let entry = rawEntry as? [String: Any],
                      let quota = entry["quota"] as? [String: Any],
                      let rawBalance = quota["balance"] as? String,
                      let parsedAmount = parseCurrencyAmount(rawBalance) else {
                    continue
                }
                let rawProvider = (quota["provider"] as? String) ?? (quota["name"] as? String) ?? ""
                let provider = sanitizeProviderKey(rawProvider)
                guard !provider.isEmpty else { continue }

                let updatedAt = FastRFC3339Parser.parse((quota["readAt"] as? String) ?? (entry["at"] as? String))
                let currency = inferCurrency(provider: provider, rawBalanceText: rawBalance)

                if let existing = byProvider[provider] {
                    if let newDate = updatedAt, let oldDate = existing.updatedAt, newDate > oldDate {
                        byProvider[provider] = (currency, parsedAmount, newDate)
                    }
                } else {
                    byProvider[provider] = (currency, parsedAmount, updatedAt)
                }
            }
        }

        return byProvider.keys.sorted().map { provider in
            let entry = byProvider[provider]!
            let scale = (entry.currency == "CNY") ? (fxRateCNY ?? 7.0) : 1.0
            let todaySpend = dailyProviderSpendUSD[provider].map { $0 * scale }
            let avg7dSpend = avg7dProviderSpendUSD[provider].map { $0 * scale }
            let runwayDays: Double?
            if entry.balance > 0, let avg = avg7dSpend, avg > 0.01 {
                runwayDays = entry.balance / avg
            } else {
                runwayDays = nil
            }
            return BalanceAccountSnapshot(
                id: provider,
                provider: provider,
                currency: entry.currency,
                balance: entry.balance,
                todaySpend: todaySpend,
                avgDailySpend7d: avg7dSpend,
                estimatedRunwayDays: runwayDays,
                updatedAt: entry.updatedAt
            )
        }
    }

    /// Reads sanitized subscription equivalent-value summaries from `~/.config/magpie/window-holds.json`.
    public func readSubscriptionWindowValues() -> [SubscriptionValueSummary] {
        guard fileAccess.fileExists(atPath: windowHoldsPath),
              let data = try? fileAccess.readData(atPath: windowHoldsPath),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return []
        }

        var results: [SubscriptionValueSummary] = []
        for (rawKey, rawValue) in root {
            guard let entry = rawValue as? [String: Any],
                  let holds = entry["holds"] as? [String: Any],
                  let routed = holds["routed"] as? [String: Any] else {
                continue
            }

            let routedCost = parseDouble(routed["cost"]) ?? 0
            let holdCost = parseDouble(holds["cost"]) ?? routedCost
            let calls = parseInt(routed["calls"]) ?? 0
            let usedPercent = parseDouble(holds["used"])

            guard holdCost > 0 || calls > 0 else { continue }

            let (provider, accountLabel, windowLabel) = parseSanitizedHoldKey(rawKey)
            let id = "\(provider):\(accountLabel):\(windowLabel)"
            results.append(SubscriptionValueSummary(
                id: id,
                provider: provider,
                accountLabel: accountLabel,
                windowLabel: windowLabel,
                equivalentCostUSD: max(holdCost, routedCost),
                calls: calls,
                usedPercent: usedPercent
            ))
        }

        return results.sorted { $0.equivalentCostUSD > $1.equivalentCostUSD }
    }

    private func sanitizeProviderKey(_ raw: String) -> String {
        let base = raw.split(separator: "|", maxSplits: 1).first.map(String.init) ?? raw
        let cleaned = base.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.contains("@") || cleaned.lowercased().contains("key") {
            return ""
        }
        return cleaned
    }

    private func parseSanitizedHoldKey(_ rawKey: String) -> (provider: String, accountLabel: String, windowLabel: String) {
        let parts = rawKey.split(separator: "\u{0000}", omittingEmptySubsequences: false).map(String.init)
        if parts.count >= 3 {
            let provider = parts[0].trimmingCharacters(in: .whitespacesAndNewlines)
            let account = AccountLabelSanitizer.sanitize(provider: provider, rawAccount: parts[1])
            let window = compactWindowLabel(parts[2])
            return (provider.isEmpty ? "subscription" : provider, account, window)
        }
        if parts.count == 2 {
            // Format like "claude\user@example.com\05 hours" or "user@example.com\07 days"
            let first = parts[0]
            let window = compactWindowLabel(parts[1])
            if let backslash = first.firstIndex(of: "\\") {
                let provider = String(first[..<backslash])
                let rawAcct = String(first[first.index(after: backslash)...])
                return (provider, AccountLabelSanitizer.sanitize(provider: provider, rawAccount: rawAcct), window)
            }
            return ("claude", AccountLabelSanitizer.sanitize(provider: "claude", rawAccount: first), window)
        }
        return ("subscription", "默认", "7d")
    }

    private func compactWindowLabel(_ raw: String) -> String {
        let lower = raw.lowercased()
        if lower.contains("7 day") || lower.contains("weekly") { return "7d" }
        if lower.contains("5 hour") { return "5h" }
        if lower.contains("30 day") || lower.contains("month") { return "30d" }
        return raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func inferCurrency(provider: String, rawBalanceText: String?) -> String {
        if let text = rawBalanceText {
            if text.contains("¥") || text.contains("￥") || text.uppercased().contains("CNY") {
                return "CNY"
            }
            if text.contains("$") || text.uppercased().contains("USD") {
                return "USD"
            }
        }
        let lower = provider.lowercased()
        if lower.hasSuffix("-cn") || lower == "ziying" || lower.contains("paratera") {
            return "CNY"
        }
        return "USD"
    }

    private func parseCurrencyAmount(_ raw: String) -> Double? {
        let filtered = raw.filter { $0.isNumber || $0 == "." || $0 == "-" }
        return Double(filtered)
    }

    private func parseDouble(_ raw: Any?) -> Double? {
        if let d = raw as? Double { return d }
        if let i = raw as? Int { return Double(i) }
        if let n = raw as? NSNumber { return n.doubleValue }
        if let s = raw as? String { return Double(s) }
        return nil
    }

    private func parseInt(_ raw: Any?) -> Int? {
        if let i = raw as? Int { return i }
        if let n = raw as? NSNumber { return n.intValue }
        if let s = raw as? String { return Int(s) }
        return nil
    }
}
