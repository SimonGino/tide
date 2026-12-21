import Foundation
import TideModels

public enum TideAPIError: LocalizedError, Equatable, Sendable {
    case missingConfiguration
    case invalidURL
    case unauthorized
    case rateLimited(retryAfterSeconds: Int?)
    case offline(String)
    case serverError(statusCode: Int, message: String)
    case decodingFailed

    public var errorDescription: String? {
        switch self {
        case .missingConfiguration:
            return "请先在「设置」中配置 Mac 服务地址与配对 Token。"
        case .invalidURL:
            return "服务器地址格式无效。"
        case .unauthorized:
            return "配对 Token 无效或已被重置，请重新复制。"
        case .rateLimited(let seconds):
            if let seconds {
                return "刷新过于频繁，请 \(seconds) 秒后重试。"
            }
            return "刷新过于频繁，请稍后重试。"
        case .offline:
            return "无法连接到 Mac（请确认 Mac 未休眠，且处于同一局域网或已开启 Tailscale 等组网）。"
        case .serverError(let code, let message):
            return message.isEmpty ? "服务异常（HTTP \(code)）。" : "\(message)（HTTP \(code)）"
        case .decodingFailed:
            return "响应数据解析失败，请确认 Mac 端 Tide 版本一致。"
        }
    }

    public var isConnectionFailure: Bool {
        if case .offline = self { return true }
        return false
    }
}

public typealias TidePairingConfig = RemotePairingPayload

public struct TideAPIClient: Sendable {
    private let config: TidePairingConfig
    private let session: URLSession
    private let timeout: TimeInterval

    public init(
        config: TidePairingConfig,
        session: URLSession = .shared,
        timeout: TimeInterval = 12.0
    ) {
        self.config = config
        self.session = session
        self.timeout = timeout
    }

    public func fetchHealth() async throws -> RemoteHealthResponse {
        try await request(path: "/api/v1/health", method: "GET")
    }

    public func fetchOverview() async throws -> RemoteOverviewResponse {
        try await request(path: "/api/v1/overview", method: "GET")
    }

    public func fetchAnalytics(range: AnalyticsRange, sessionLimit: Int = 10) async throws -> RemoteAnalyticsResponse {
        try await request(
            path: "/api/v1/analytics",
            method: "GET",
            queryItems: [
                URLQueryItem(name: "range", value: range.rawValue),
                URLQueryItem(name: "sessionLimit", value: "\(sessionLimit)")
            ]
        )
    }

    public func fetchHeatmap(days: Int = 90) async throws -> RemoteHeatmapResponse {
        try await request(
            path: "/api/v1/heatmap",
            method: "GET",
            queryItems: [URLQueryItem(name: "days", value: "\(days)")]
        )
    }

    public func fetchBill(dateKey: String? = nil, period: BillPeriodKind = .daily) async throws -> RemoteBillResponse {
        var items = [URLQueryItem(name: "period", value: period.rawValue)]
        if let dateKey, !dateKey.isEmpty {
            items.append(URLQueryItem(name: "date", value: dateKey))
        }
        return try await request(path: "/api/v1/bill", method: "GET", queryItems: items)
    }

    public func fetchLedger(
        period: LedgerPeriod = .today, agent: String? = nil, model: String? = nil, provider: String? = nil,
        statusFilter: LedgerStatusFilter = .all, query: String? = nil, limit: Int = 100
    ) async throws -> RemoteLedgerResponse {
        let items = [
            URLQueryItem(name: "period", value: period.rawValue), URLQueryItem(name: "agent", value: agent),
            URLQueryItem(name: "model", value: model), URLQueryItem(name: "provider", value: provider),
            URLQueryItem(name: "filter", value: statusFilter.rawValue), URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "limit", value: String(limit))
        ]
        return try await request(path: "/api/v1/ledger", method: "GET", queryItems: items.filter { $0.value?.isEmpty == false })
    }

    public func fetchQuotaHistory(days: Int = 7) async throws -> RemoteQuotaHistoryResponse {
        try await request(path: "/api/v1/quota-history", method: "GET", queryItems: [URLQueryItem(name: "days", value: String(days))])
    }

    public func fetchRecap(year: Int? = nil) async throws -> RemoteRecapResponse {
        let items = year.map { [URLQueryItem(name: "year", value: String($0))] } ?? []
        return try await request(path: "/api/v1/recap", method: "GET", queryItems: items)
    }

    public func fetchContextOverview(date: String? = nil) async throws -> RemoteContextOverviewResponse {
        let items = date.map { [URLQueryItem(name: "date", value: $0)] } ?? []
        return try await request(path: "/api/v1/context", method: "GET", queryItems: items)
    }

    public func fetchRouting(
        date: String? = nil, limit: Int = 80, afterID: Int64? = nil, afterSeq: Int64? = nil, wait: Bool = false
    ) async throws -> RemoteRoutingResponse {
        var items = [URLQueryItem(name: "limit", value: String(limit))]
        if let date { items.append(URLQueryItem(name: "date", value: date)) }
        if let afterID { items.append(URLQueryItem(name: "afterId", value: String(afterID))) }
        if let afterSeq { items.append(URLQueryItem(name: "afterSeq", value: String(afterSeq))) }
        if wait { items.append(URLQueryItem(name: "wait", value: "1")) }
        return try await request(path: "/api/v1/routing", method: "GET", queryItems: items, timeout: wait ? 30 : timeout)
    }

    public func fetchIconData(name: String) async throws -> Data {
        try await requestData(path: "/api/v1/icon", method: "GET", queryItems: [URLQueryItem(name: "name", value: name)],
                              timeout: timeout, accept: "image/*")
    }

    public func triggerRefresh() async throws -> RemoteOverviewResponse {
        try await request(path: "/api/v1/refresh", method: "POST")
    }

    private func request<T: Decodable>(
        path: String,
        method: String,
        queryItems: [URLQueryItem] = [],
        timeout: TimeInterval? = nil
    ) async throws -> T {
        let data = try await requestData(path: path, method: method, queryItems: queryItems,
                                         timeout: timeout ?? self.timeout, accept: "application/json")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw TideAPIError.decodingFailed
        }
    }

    private func requestData(
        path: String, method: String, queryItems: [URLQueryItem], timeout: TimeInterval, accept: String
    ) async throws -> Data {
        guard config.isValid else {
            throw TideAPIError.missingConfiguration
        }
        guard var components = URLComponents(string: config.baseURL + path) else {
            throw TideAPIError.invalidURL
        }
        if !queryItems.isEmpty {
            components.queryItems = queryItems
        }
        guard let url = components.url else {
            throw TideAPIError.invalidURL
        }

        var urlRequest = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        urlRequest.httpMethod = method
        urlRequest.setValue("Bearer \(config.token)", forHTTPHeaderField: "Authorization")
        urlRequest.setValue(accept, forHTTPHeaderField: "Accept")

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: urlRequest)
        } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled {
                throw CancellationError()
            }
            throw TideAPIError.offline(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw TideAPIError.offline("Non-HTTP response")
        }

        switch http.statusCode {
        case 200..<300:
            return data
        case 401:
            throw TideAPIError.unauthorized
        case 429:
            let retryAfter = http.value(forHTTPHeaderField: "Retry-After").flatMap(Int.init)
            throw TideAPIError.rateLimited(retryAfterSeconds: retryAfter)
        default:
            let message = parseErrorMessage(from: data) ?? ""
            throw TideAPIError.serverError(statusCode: http.statusCode, message: message)
        }
    }

    private func parseErrorMessage(from data: Data) -> String? {
        struct APIErrorPayload: Decodable {
            let message: String?
        }
        return try? JSONDecoder().decode(APIErrorPayload.self, from: data).message
    }
}
