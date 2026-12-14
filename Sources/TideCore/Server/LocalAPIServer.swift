import Foundation
import Network

public struct LocalHTTPRequest: Equatable, Sendable {
    public let method: String
    public let path: String
    public let queryItems: [String: String]
    public let headers: [String: String]
    public let body: Data

    public init(
        method: String,
        path: String,
        queryItems: [String: String] = [:],
        headers: [String: String] = [:],
        body: Data = Data()
    ) {
        self.method = method.uppercased()
        self.path = path
        self.queryItems = queryItems
        self.headers = Dictionary(uniqueKeysWithValues: headers.map { ($0.key.lowercased(), $0.value) })
        self.body = body
    }

    public func header(_ name: String) -> String? {
        headers[name.lowercased()]
    }

    public var bearerToken: String? {
        guard let auth = header("authorization") else { return nil }
        let trimmed = auth.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = "bearer "
        guard trimmed.lowercased().hasPrefix(prefix) else { return nil }
        let token = String(trimmed.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        return token.isEmpty ? nil : token
    }
}

public struct LocalHTTPResponse: Equatable, Sendable {
    public let statusCode: Int
    public let reasonPhrase: String
    public let headers: [String: String]
    public let body: Data

    public init(
        statusCode: Int,
        reasonPhrase: String? = nil,
        headers: [String: String] = [:],
        body: Data = Data()
    ) {
        self.statusCode = statusCode
        self.reasonPhrase = reasonPhrase ?? Self.defaultReasonPhrase(for: statusCode)
        self.headers = headers
        self.body = body
    }

    public static func json<T: Encodable>(_ value: T, statusCode: Int = 200, extraHeaders: [String: String] = [:]) -> LocalHTTPResponse {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        do {
            let data = try encoder.encode(value)
            var headers = defaultSecurityHeaders()
            for (k, v) in extraHeaders {
                headers[k] = v
            }
            return LocalHTTPResponse(statusCode: statusCode, headers: headers, body: data)
        } catch {
            return .error(statusCode: 500, code: "encode_error", message: "Failed to encode response.")
        }
    }

    public static func error(
        statusCode: Int,
        code: String,
        message: String,
        extraHeaders: [String: String] = [:]
    ) -> LocalHTTPResponse {
        struct ErrorBody: Encodable {
            let error: String
            let message: String
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = (try? encoder.encode(ErrorBody(error: code, message: message))) ?? Data()
        var headers = defaultSecurityHeaders()
        for (k, v) in extraHeaders {
            headers[k] = v
        }
        return LocalHTTPResponse(statusCode: statusCode, headers: headers, body: data)
    }

    public func serializeHTTP11() -> Data {
        var head = "HTTP/1.1 \(statusCode) \(reasonPhrase)\r\n"
        var mergedHeaders = headers
        mergedHeaders["Content-Length"] = "\(body.count)"
        mergedHeaders["Connection"] = "close"
        for key in mergedHeaders.keys.sorted() {
            if let value = mergedHeaders[key] {
                head += "\(key): \(value)\r\n"
            }
        }
        head += "\r\n"
        var data = Data(head.utf8)
        data.append(body)
        return data
    }

    private static func defaultSecurityHeaders() -> [String: String] {
        [
            "Content-Type": "application/json; charset=utf-8",
            "Cache-Control": "no-store",
            "X-Content-Type-Options": "nosniff"
        ]
    }

    private static func defaultReasonPhrase(for statusCode: Int) -> String {
        switch statusCode {
        case 200: "OK"
        case 400: "Bad Request"
        case 401: "Unauthorized"
        case 404: "Not Found"
        case 405: "Method Not Allowed"
        case 413: "Payload Too Large"
        case 429: "Too Many Requests"
        case 500: "Internal Server Error"
        default: "Status \(statusCode)"
        }
    }
}

public enum LocalHTTPParseState: Equatable, Sendable {
    case incomplete
    case parsed(LocalHTTPRequest)
    case invalid(statusCode: Int, message: String)
}

public enum LocalHTTPParser {
    public static let maxRequestBytes = 64 * 1024
    private static let headerTerminator = Data([0x0D, 0x0A, 0x0D, 0x0A])

    public static func parse(_ buffer: Data) -> LocalHTTPParseState {
        if buffer.count > maxRequestBytes {
            return .invalid(statusCode: 413, message: "Request exceeds maximum allowed size.")
        }
        guard let sepRange = buffer.range(of: headerTerminator) else {
            return .incomplete
        }
        let headerData = buffer[..<sepRange.lowerBound]
        guard let headerString = String(data: headerData, encoding: .utf8) else {
            return .invalid(statusCode: 400, message: "Invalid UTF-8 request headers.")
        }

        let lines = headerString.components(separatedBy: "\r\n")
        guard let requestLine = lines.first, !requestLine.isEmpty else {
            return .invalid(statusCode: 400, message: "Missing HTTP request line.")
        }

        let parts = requestLine.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count >= 2 else {
            return .invalid(statusCode: 400, message: "Malformed HTTP request line.")
        }

        let method = String(parts[0]).uppercased()
        let rawTarget = String(parts[1])

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard !line.isEmpty, let colon = line.firstIndex(of: ":") else { continue }
            let key = String(line[..<colon]).trimmingCharacters(in: .whitespaces).lowercased()
            let value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            if !key.isEmpty {
                headers[key] = value
            }
        }

        let contentLength: Int
        if let rawLen = headers["content-length"] {
            guard let parsedLen = Int(rawLen), parsedLen >= 0 else {
                return .invalid(statusCode: 400, message: "Invalid Content-Length header.")
            }
            if parsedLen > maxRequestBytes {
                return .invalid(statusCode: 413, message: "Request body exceeds maximum allowed size.")
            }
            contentLength = parsedLen
        } else {
            contentLength = 0
        }

        let bodyStart = sepRange.upperBound
        let availableBodyBytes = buffer.count - bodyStart
        guard availableBodyBytes >= contentLength else {
            return .incomplete
        }

        let bodyEnd = bodyStart + contentLength
        let body = contentLength > 0 ? Data(buffer[bodyStart..<bodyEnd]) : Data()

        let (path, queryItems) = parseTarget(rawTarget)
        return .parsed(LocalHTTPRequest(
            method: method,
            path: path,
            queryItems: queryItems,
            headers: headers,
            body: body
        ))
    }

    private static func parseTarget(_ target: String) -> (path: String, queryItems: [String: String]) {
        guard let components = URLComponents(string: "http://127.0.0.1\(target.hasPrefix("/") ? target : "/\(target)")") else {
            return (target, [:])
        }
        let path = components.path.isEmpty ? "/" : components.path
        var query: [String: String] = [:]
        for item in components.queryItems ?? [] {
            query[item.name] = item.value ?? ""
        }
        return (path, query)
    }
}

/// Data provider backing the loopback remote API routes.
public protocol RemoteAPIDataProvider: Sendable {
    func healthResponse() async -> RemoteHealthResponse
    func overviewResponse() async -> RemoteOverviewResponse
    func analyticsResponse(range: AnalyticsRange, sessionLimit: Int) async -> RemoteAnalyticsResponse
    func triggerManualRefresh() async -> RemoteOverviewResponse
}

/// Pure, testable HTTP router handling Bearer auth, route dispatch, and remote refresh throttling.
public actor LocalAPIRouter {
    private let provider: RemoteAPIDataProvider
    private var bearerToken: String
    private let clock: ClockProviding
    private let refreshCooldownSeconds: TimeInterval
    private var lastRemoteRefreshAt: Date?

    public init(
        provider: RemoteAPIDataProvider,
        bearerToken: String,
        clock: ClockProviding = SystemClock(),
        refreshCooldownSeconds: TimeInterval = 30.0
    ) {
        self.provider = provider
        self.bearerToken = bearerToken
        self.clock = clock
        self.refreshCooldownSeconds = max(0, refreshCooldownSeconds)
    }

    public func updateBearerToken(_ newToken: String) {
        self.bearerToken = newToken
    }

    public func handle(_ request: LocalHTTPRequest) async -> LocalHTTPResponse {
        guard let supplied = request.bearerToken,
              RemoteAccessTokenStore.constantTimeEquals(supplied, bearerToken) else {
            return .error(
                statusCode: 401,
                code: "unauthorized",
                message: "Missing or invalid bearer token.",
                extraHeaders: ["WWW-Authenticate": "Bearer realm=\"Tide\""]
            )
        }

        switch request.path {
        case "/api/v1/health":
            guard request.method == "GET" else {
                return .error(statusCode: 405, code: "method_not_allowed", message: "Use GET for /api/v1/health.")
            }
            let payload = await provider.healthResponse()
            return .json(payload)

        case "/api/v1/overview":
            guard request.method == "GET" else {
                return .error(statusCode: 405, code: "method_not_allowed", message: "Use GET for /api/v1/overview.")
            }
            let payload = await provider.overviewResponse()
            return .json(payload)

        case "/api/v1/analytics":
            guard request.method == "GET" else {
                return .error(statusCode: 405, code: "method_not_allowed", message: "Use GET for /api/v1/analytics.")
            }
            let range: AnalyticsRange
            if let rawRange = request.queryItems["range"], !rawRange.isEmpty {
                guard let parsed = AnalyticsRange(rawValue: rawRange.lowercased()) else {
                    return .error(statusCode: 400, code: "invalid_range", message: "Expected range in {1d, 7d, 30d}.")
                }
                range = parsed
            } else {
                range = .day7
            }

            let sessionLimit: Int
            if let rawLimit = request.queryItems["sessionLimit"], let parsed = Int(rawLimit) {
                sessionLimit = min(max(parsed, 1), 50)
            } else {
                sessionLimit = 10
            }

            let payload = await provider.analyticsResponse(range: range, sessionLimit: sessionLimit)
            return .json(payload)

        case "/api/v1/refresh":
            guard request.method == "POST" else {
                return .error(statusCode: 405, code: "method_not_allowed", message: "Use POST for /api/v1/refresh.")
            }
            let now = clock.now()
            if refreshCooldownSeconds > 0, let last = lastRemoteRefreshAt {
                let elapsed = now.timeIntervalSince(last)
                if elapsed < refreshCooldownSeconds {
                    let retryAfter = max(1, Int(ceil(refreshCooldownSeconds - elapsed)))
                    return .error(
                        statusCode: 429,
                        code: "rate_limited",
                        message: "Refresh throttled. Retry in \(retryAfter)s.",
                        extraHeaders: ["Retry-After": "\(retryAfter)"]
                    )
                }
            }
            lastRemoteRefreshAt = now
            let payload = await provider.triggerManualRefresh()
            return .json(payload)

        default:
            return .error(statusCode: 404, code: "not_found", message: "Unknown endpoint.")
        }
    }
}

public enum LocalAPIServerError: LocalizedError, Equatable, Sendable {
    case invalidPort(UInt16)
    case listenerFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidPort(let port):
            return "无效端口：\(port)（需在 1024–65535 之间）"
        case .listenerFailed(let reason):
            return reason
        }
    }
}

/// Lightweight HTTP/1.1 server using `Network.framework` (`NWListener`).
/// Strictly binds to `127.0.0.1` so external exposure happens exclusively via `tailscale serve`.
public actor LocalAPIServer {
    private let router: LocalAPIRouter
    private let queue = DispatchQueue(label: "com.tide.local-api-server", qos: .utility)
    private var listener: NWListener?
    private var activePort: UInt16?

    public init(router: LocalAPIRouter) {
        self.router = router
    }

    public var isRunning: Bool {
        listener != nil && activePort != nil
    }

    public var boundPort: UInt16? {
        activePort
    }

    /// Starts listening strictly on `127.0.0.1:<port>`. Pass `port: 0` to let the OS choose an ephemeral port.
    @discardableResult
    public func start(port: UInt16) async throws -> UInt16 {
        stop()

        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        let nwPort: NWEndpoint.Port
        if port == 0 {
            nwPort = .any
        } else if let explicit = NWEndpoint.Port(rawValue: port) {
            nwPort = explicit
        } else {
            throw LocalAPIServerError.invalidPort(port)
        }
        params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: nwPort)

        let newListener: NWListener
        do {
            newListener = try NWListener(using: params)
        } catch {
            throw LocalAPIServerError.listenerFailed(error.localizedDescription)
        }

        let router = self.router
        let serverQueue = self.queue

        newListener.newConnectionHandler = { connection in
            let handler = LoopbackConnectionHandler(
                connection: connection,
                router: router,
                queue: serverQueue
            )
            handler.start()
        }

        let resolvedPort: UInt16 = try await withCheckedThrowingContinuation { continuation in
            let stateBox = StartupContinuationBox(continuation)
            newListener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    let actualPort = newListener.port?.rawValue ?? port
                    stateBox.resume(returning: actualPort)
                case .failed(let error):
                    newListener.cancel()
                    stateBox.resume(throwing: LocalAPIServerError.listenerFailed(error.localizedDescription))
                case .cancelled:
                    stateBox.resume(throwing: LocalAPIServerError.listenerFailed("Listener cancelled before becoming ready."))
                default:
                    break
                }
            }
            newListener.start(queue: serverQueue)
        }

        self.listener = newListener
        self.activePort = resolvedPort
        return resolvedPort
    }

    public func stop() {
        listener?.stateUpdateHandler = nil
        listener?.newConnectionHandler = nil
        listener?.cancel()
        listener = nil
        activePort = nil
    }
}

private final class StartupContinuationBox: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<UInt16, Error>?

    init(_ continuation: CheckedContinuation<UInt16, Error>) {
        self.continuation = continuation
    }

    func resume(returning value: UInt16) {
        lock.lock()
        let cont = continuation
        continuation = nil
        lock.unlock()
        cont?.resume(returning: value)
    }

    func resume(throwing error: Error) {
        lock.lock()
        let cont = continuation
        continuation = nil
        lock.unlock()
        cont?.resume(throwing: error)
    }
}

private final class LoopbackConnectionHandler: @unchecked Sendable {
    private let connection: NWConnection
    private let router: LocalAPIRouter
    private let queue: DispatchQueue
    private var buffer = Data()
    private var isCompleted = false
    private var timeoutWorkItem: DispatchWorkItem?
    /// Retains self on `queue` until `finishAndClose()` clears the cycle.
    private var selfRetain: LoopbackConnectionHandler?

    init(connection: NWConnection, router: LocalAPIRouter, queue: DispatchQueue) {
        self.connection = connection
        self.router = router
        self.queue = queue
    }

    func start() {
        selfRetain = self
        let timeout = DispatchWorkItem { [weak self] in
            self?.finishAndClose()
        }
        self.timeoutWorkItem = timeout
        queue.asyncAfter(deadline: .now() + 5.0, execute: timeout)

        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                self?.receiveNext()
            case .failed, .cancelled:
                self?.finishAndClose()
            default:
                break
            }
        }
        connection.start(queue: queue)
    }

    private func receiveNext() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16 * 1024) { [weak self] data, _, isComplete, error in
            guard let self, !self.isCompleted else { return }

            if let data, !data.isEmpty {
                self.buffer.append(data)
            }

            switch LocalHTTPParser.parse(self.buffer) {
            case .parsed(let request):
                self.timeoutWorkItem?.cancel()
                self.timeoutWorkItem = nil
                self.isCompleted = true
                let router = self.router
                Task { [weak self] in
                    let response = await router.handle(request)
                    guard let self else { return }
                    self.queue.async {
                        self.send(response)
                    }
                }

            case .invalid(let statusCode, let message):
                self.timeoutWorkItem?.cancel()
                self.timeoutWorkItem = nil
                self.isCompleted = true
                self.send(.error(statusCode: statusCode, code: "bad_request", message: message))

            case .incomplete:
                if error != nil || isComplete {
                    self.finishAndClose()
                } else {
                    self.receiveNext()
                }
            }
        }
    }

    private func send(_ response: LocalHTTPResponse) {
        let payload = response.serializeHTTP11()
        connection.send(
            content: payload,
            contentContext: .finalMessage,
            isComplete: true,
            completion: .contentProcessed { [weak self] _ in
                self?.finishAndClose()
            }
        )
    }

    private func finishAndClose() {
        timeoutWorkItem?.cancel()
        timeoutWorkItem = nil
        isCompleted = true
        connection.stateUpdateHandler = nil
        connection.cancel()
        selfRetain = nil
    }
}
