import Foundation

/// Read-only Magpie Web client. The gateway returns deltas by sequence, not by route ID.
public actor MagpieLiveTraceClient {
    private let httpClient: HTTPClient
    private let clock: ClockProviding
    private let baseURL: URL?
    private let key: String?
    private var unavailableUntil: Date?
    private var pool: [Int64: RoutingRecord] = [:]
    private var sequence: Int64?

    public init(
        httpClient: HTTPClient = URLSessionHTTPClient(proxyMode: .direct, proxyURL: nil),
        environment: EnvironmentReading = ProcessEnvironmentReader(), clock: ClockProviding = SystemClock()
    ) {
        self.httpClient = httpClient
        self.clock = clock
        let raw = environment.value(for: "TIDE_MAGPIE_WEB_URL") ?? "http://127.0.0.1:3426"
        if let url = URL(string: raw), ["http", "https"].contains(url.scheme?.lowercased()),
           url.host != nil, url.user == nil, url.password == nil, url.query == nil, url.fragment == nil {
            self.baseURL = url
        } else {
            self.baseURL = nil
        }
        self.key = environment.value(for: "TIDE_MAGPIE_WEB_KEY")
    }

    public func fetchTrace(
        afterSeq: Int64? = nil, wait: Bool = false, pricing: MagpiePricingCatalog = .init()
    ) async -> RemoteRoutingResponse? {
        guard let baseURL, !Task.isCancelled, (unavailableUntil ?? .distantPast) <= clock.now() else { return nil }
        let after = max(0, afterSeq ?? 0)
        var query = [URLQueryItem(name: "after", value: String(after))]
        if wait { query.append(URLQueryItem(name: "wait", value: "1")) }
        let url = baseURL.appending(path: "api/gateway/trace").appending(queryItems: query)
        var headers = ["Accept": "application/json", "Cache-Control": "no-cache"]
        if let key, !key.isEmpty { headers["X-Magpie-Key"] = key }
        let request = HTTPRequest(url: url, headers: headers, timeout: wait ? 25 : 1.5, allowsRedirects: false)
        let startingSequence = sequence
        do {
            let response = try await httpClient.send(request)
            guard !Task.isCancelled else { return nil }
            let now = clock.now()
            guard response.statusCode == 200,
                  let trace = try JSONSerialization.jsonObject(with: response.body) as? LogObject,
                  trace["seq"] is Int64 || trace["routes"] is [LogObject] else {
                let retry = response.statusCode == 429 ? response.retryAfterDate(now: now) : nil
                unavailableUntil = max(now.addingTimeInterval(15), retry ?? .distantPast)
                return nil
            }
            unavailableUntil = nil
            let seq = trace["seq"] as? Int64
            // Several devices may poll concurrently. A delayed older response must not undo a completion.
            let stale = startingSequence != sequence && (seq ?? 0) < (sequence ?? 0)
            if !stale {
                if after == 0 || (seq ?? 0) < (sequence ?? 0) { pool.removeAll(keepingCapacity: true) }
                sequence = seq
                for line in trace["routes"] as? [LogObject] ?? [] {
                    if let row = MagpieRoutingReader.parseRecord(line, pricing: pricing, fallbackTime: now) {
                        pool[row.id] = row
                    }
                }
                if let ids = trace["ids"] as? [Int64] {
                    let retained = Set(ids)
                    pool = pool.filter { $0.value.isPending || retained.contains($0.key) }
                }
            }
            let rows = pool.values.sorted(by: RoutingRecord.liveOrder)
            for row in rows.dropFirst(250) { pool.removeValue(forKey: row.id) }
            let totals = stale ? nil : trace["totals"] as? LogObject
            let stats = RoutingStageStats(
                totalCount: totals?.number("requests") ?? rows.count,
                reroutedCount: totals?.number("rerouted") ?? rows.count(where: \.isRerouted),
                errorCount: totals?.number("errors") ?? rows.count(where: \.isError)
            )
            return RemoteRoutingResponse(
                generatedAt: now, selectedDate: MagpieLog.dayKey(now, calendar: .current), isToday: true,
                availableDates: [], latestID: rows.map(\.id).max() ?? 0, stats: stats,
                routes: Array(rows.prefix(250)), fxRateCNY: pricing.fxRateCNY,
                liveSource: "trace", traceSeq: sequence, gatewayAddress: baseURL.absoluteString
            )
        } catch {
            if !Task.isCancelled, !(error is CancellationError), (error as? URLError)?.code != .cancelled {
                unavailableUntil = clock.now().addingTimeInterval(15)
            }
            return nil
        }
    }
}
