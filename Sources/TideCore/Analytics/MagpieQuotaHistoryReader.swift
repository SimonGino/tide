import Foundation

public struct MagpieQuotaHistoryReader: Sendable {
    private let fileAccess: FileAccessing
    private let historyPath: String
    private static let providers: Set<String> = [
        "claude", "codex", "antigravity", "agy", "gemini", "openai", "anthropic", "speedbear",
        "openrouter", "deepseek", "qwen", "kimi", "minimax", "zhipu", "glm"
    ]

    public init(fileAccess: FileAccessing = LocalFileAccessor(), historyPath: String = "~/.config/magpie/quota-history.json") {
        self.fileAccess = fileAccess
        self.historyPath = historyPath
    }

    public func buildQuotaHistory(days: Int = 7, store: UsageHistoryStore, now: Date = Date()) async -> RemoteQuotaHistoryResponse {
        let days = min(max(days, 1), 90)
        let since = now.addingTimeInterval(-Double(days) * 86_400)
        var series: [QuotaHistorySeries] = []
        func append(id: String, provider: String, account: String, window: String, source: String, rows: [QuotaPointRow]) {
            let sorted = rows.filter { $0.recordedAt >= since && $0.recordedAt <= now && $0.remainingPercent.isFinite }
                .sorted { $0.recordedAt < $1.recordedAt }
            guard !sorted.isEmpty else { return }
            // Uniformly sample the full time series, always retaining both endpoints.
            let count = min(sorted.count, 240)
            let points = (0..<count).map { i in
                let row = sorted[i * (sorted.count - 1) / max(1, count - 1)]
                return QuotaHistoryPoint(id: "\(id)-\(row.recordedAt.timeIntervalSince1970)-\(i)", recordedAt: row.recordedAt,
                                         remainingPercent: min(100, max(0, row.remainingPercent)), resetsAt: row.resetsAt)
            }
            series.append(QuotaHistorySeries(id: id, provider: provider, accountLabel: account, windowLabel: window,
                                             source: source, points: points))
        }
        if let data = try? fileAccess.readData(atPath: historyPath),
           let root = try? JSONSerialization.jsonObject(with: data) as? LogObject {
            for (key, value) in root {
                guard let windows = value as? LogObject else { continue }
                let components = key.components(separatedBy: "|")
                let provider: String
                if components.count > 1 {
                    provider = MagpieLog.display(components.first) ?? "magpie"
                } else if key.contains("@") {
                    provider = "magpie"
                } else {
                    provider = Self.providers.contains(key.lowercased()) ? key : "unknown"
                }
                let raw = components.count > 1 ? components.dropFirst().joined(separator: "|") : key
                let account = AccountPrivacyMasker.maskEmailOrAccount(raw) ?? "默认"
                for (window, values) in windows {
                    guard let samples = values as? [LogObject] else { continue }
                    let rows = samples.compactMap { sample -> QuotaPointRow? in
                        guard let at = FastRFC3339Parser.parse(sample.string("at")), let left = sample["left"] as? Double else { return nil }
                        return QuotaPointRow(recordedAt: at, remainingPercent: left, resetsAt: FastRFC3339Parser.parse(sample.string("resetsAt")))
                    }
                    let id = AccountLabelSanitizer.sanitize(provider: provider, rawAccount: key + "|" + window)
                    append(id: "magpie-" + id, provider: provider, account: account, window: MagpieLog.display(window) ?? "默认",
                           source: "magpie", rows: rows)
                }
            }
        }
        let stored = await store.fetchAllQuotaPoints(since: since)
        for (key, group) in Dictionary(grouping: stored, by: \.seriesID) {
            guard let latest = group.last else { continue }
            append(id: "tide-" + key, provider: latest.provider, account: latest.accountLabel, window: latest.windowLabel,
                   source: "tide", rows: group.map(\.point))
        }
        series.sort { ($0.provider, $0.accountLabel, $0.windowLabel, $0.id) < ($1.provider, $1.accountLabel, $1.windowLabel, $1.id) }
        return RemoteQuotaHistoryResponse(generatedAt: now, days: days, series: series)
    }
}
