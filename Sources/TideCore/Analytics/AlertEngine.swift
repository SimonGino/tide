import Foundation

/// Evaluates quota, exhaustion, daily budget, and channel error-rate alerts with deduplication
/// and recovery hysteresis so mobile notifications never spam.
public actor AlertEngine {
    private var notifiedLowQuotaKeys: [String: Date?] = [:]
    private var notifiedExhaustionKeys: [String: Date?] = [:]
    private var notifiedBudgetDayKey: String?
    private var notifiedErrorRateHourKeys: Set<String> = []

    public init() {}

    public func evaluate(
        config: WebhookAlertConfig,
        snapshots: [AccountSnapshot],
        deltas: [QuotaWindowDelta],
        todayCostUSD: Double,
        recentChannelHealth: [ChannelHealthItem],
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [AlertEvent] {
        guard config.isEnabled else {
            return []
        }

        var events: [AlertEvent] = []
        let recoveryThreshold = config.lowQuotaThresholdPercent + 5.0
        let deltaLookup = Dictionary(uniqueKeysWithValues: deltas.map { ("\($0.accountID.uuidString):\($0.windowID)", $0) })

        // 1. Low Quota & Predicted Exhaustion alerts
        for snapshot in snapshots {
            let alias = snapshot.alias.isEmpty ? "默认" : snapshot.alias
            for window in snapshot.windows {
                let key = "\(snapshot.accountID.uuidString):\(window.id)"

                if window.remainingPercent <= config.lowQuotaThresholdPercent {
                    let alreadySent = notifiedLowQuotaKeys.index(forKey: key) != nil
                        && notifiedLowQuotaKeys[key] == window.resetsAt
                    if !alreadySent {
                        notifiedLowQuotaKeys[key] = window.resetsAt
                        let countdown = QuotaFormatter.resetCountdown(from: now, to: window.resetsAt)
                        let body = countdown.map {
                            "\(window.label) 仅剩 \(QuotaFormatter.percentString(window.remainingPercent))，预计 \($0) 后重置。"
                        } ?? "\(window.label) 仅剩 \(QuotaFormatter.percentString(window.remainingPercent))。"
                        events.append(AlertEvent(
                            kind: .lowQuota,
                            title: "\(snapshot.provider.displayName)（\(alias)）额度紧张",
                            body: body,
                            triggeredAt: now,
                            dedupeKey: "low:\(key)"
                        ))
                    }
                } else if window.remainingPercent >= recoveryThreshold {
                    notifiedLowQuotaKeys.removeValue(forKey: key)
                }

                if let delta = deltaLookup[key], delta.willExhaustBeforeReset,
                   let eta = delta.estimatedMinutesToExhaustion {
                    let alreadySent = notifiedExhaustionKeys.index(forKey: key) != nil
                        && notifiedExhaustionKeys[key] == window.resetsAt
                    if !alreadySent {
                        notifiedExhaustionKeys[key] = window.resetsAt
                        let etaText = QuotaFormatter.durationString(seconds: eta * 60)
                        events.append(AlertEvent(
                            kind: .predictedExhaustion,
                            title: "\(snapshot.provider.displayName)（\(alias)）预计提前触顶",
                            body: "\(window.label) 当前剩余 \(QuotaFormatter.percentString(window.remainingPercent))，按近期速率约 \(etaText) 后耗尽。",
                            triggeredAt: now,
                            dedupeKey: "exhaust:\(key)"
                        ))
                    }
                } else if window.remainingPercent >= recoveryThreshold {
                    notifiedExhaustionKeys.removeValue(forKey: key)
                }
            }
        }

        // 2. Daily spend budget alert (once per local calendar day)
        if let budget = config.dailyBudgetUSD, budget > 0, todayCostUSD >= budget {
            let dayKey = Self.dayKey(for: now, calendar: calendar)
            if notifiedBudgetDayKey != dayKey {
                notifiedBudgetDayKey = dayKey
                events.append(AlertEvent(
                    kind: .dailyBudgetExceeded,
                    title: "今日 AI 消耗超过预算",
                    body: "今日估算等价消耗 \(QuotaFormatter.currencyString(usd: todayCostUSD))，已超过设定阈值 \(QuotaFormatter.currencyString(usd: budget))。",
                    triggeredAt: now,
                    dedupeKey: "budget:\(dayKey)"
                ))
            }
        }

        // 3. High channel error-rate alert (deduplicated per provider + hour bucket)
        let hourBucket = Int64(floor(now.timeIntervalSince1970 / 3600.0))
        for channel in recentChannelHealth {
            guard channel.calls >= config.errorRateMinCalls else { continue }
            let errorPct = channel.errorRate * 100.0
            if errorPct >= config.errorRateThresholdPercent {
                let dedupeKey = "err:\(channel.provider):\(hourBucket)"
                if !notifiedErrorRateHourKeys.contains(dedupeKey) {
                    notifiedErrorRateHourKeys.insert(dedupeKey)
                    events.append(AlertEvent(
                        kind: .highErrorRate,
                        title: "渠道 \(channel.provider) 错误率飙升",
                        body: "近期 \(channel.calls) 次请求失败 \(channel.errorCalls) 次（错误率 \(QuotaFormatter.percentString(errorPct))）。",
                        triggeredAt: now,
                        dedupeKey: dedupeKey
                    ))
                }
            }
        }

        // Prune stale hour keys from earlier hours.
        let currentSuffix = ":\(hourBucket)"
        notifiedErrorRateHourKeys = notifiedErrorRateHourKeys.filter { $0.hasSuffix(currentSuffix) }

        return events
    }

    private static func dayKey(for date: Date, calendar: Calendar) -> String {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", comps.year ?? 0, comps.month ?? 0, comps.day ?? 0)
    }
}

public enum WebhookDeliveryError: Error, Equatable, Sendable {
    case invalidURL
    case httpStatus(Int)
}

/// Sends `AlertEvent` notifications to Bark, ntfy, or a generic JSON webhook via `HTTPClient`.
public struct WebhookAlertSender: Sendable {
    private let http: HTTPClient

    public init(http: HTTPClient = URLSessionHTTPClient()) {
        self.http = http
    }

    public func send(_ event: AlertEvent, config: WebhookAlertConfig) async throws {
        let trimmed = config.endpointURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let url = URL(string: trimmed), url.scheme != nil, url.host != nil else {
            throw WebhookDeliveryError.invalidURL
        }

        let request: HTTPRequest
        switch config.provider {
        case .bark:
            let payload: [String: String] = [
                "title": event.title,
                "body": event.body,
                "group": "Tide"
            ]
            let body = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
            request = HTTPRequest(
                method: .post,
                url: url,
                headers: ["Content-Type": "application/json; charset=utf-8"],
                body: body,
                timeout: 8.0
            )

        case .ntfy:
            request = HTTPRequest(
                method: .post,
                url: url,
                headers: [
                    "Title": event.title,
                    "Tags": "ocean",
                    "Content-Type": "text/plain; charset=utf-8"
                ],
                body: Data(event.body.utf8),
                timeout: 8.0
            )

        case .genericJSON:
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.sortedKeys]
            let body = try encoder.encode(event)
            request = HTTPRequest(
                method: .post,
                url: url,
                headers: ["Content-Type": "application/json; charset=utf-8"],
                body: body,
                timeout: 8.0
            )
        }

        let response = try await http.send(request)
        guard (200..<300).contains(response.statusCode) else {
            throw WebhookDeliveryError.httpStatus(response.statusCode)
        }
    }
}
