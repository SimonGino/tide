import Darwin
import Dispatch
import Foundation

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
    func heatmapResponse(days: Int) async -> RemoteHeatmapResponse
    func billResponse(dateKey: String?, periodKind: BillPeriodKind) async -> RemoteBillResponse
    func ledgerResponse(period: LedgerPeriod, agent: String?, model: String?, provider: String?, statusFilter: LedgerStatusFilter, query: String?, limit: Int) async -> RemoteLedgerResponse
    func quotaHistoryResponse(days: Int) async -> RemoteQuotaHistoryResponse
    func recapResponse(year: Int?) async -> RemoteRecapResponse
    func contextOverviewResponse(date: String?) async -> RemoteContextOverviewResponse
    func routingResponse(date: String?, limit: Int, afterID: Int64?, afterSeq: Int64?, wait: Bool) async -> RemoteRoutingResponse
    func iconResponse(name: String) async -> (data: Data, contentType: String)?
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

        case "/api/v1/heatmap":
            guard request.method == "GET" else {
                return .error(statusCode: 405, code: "method_not_allowed", message: "Use GET for /api/v1/heatmap.")
            }
            let days: Int
            if let rawDays = request.queryItems["days"], let parsed = Int(rawDays) {
                days = min(max(parsed, 7), 371)
            } else {
                days = 90
            }
            let payload = await provider.heatmapResponse(days: days)
            return .json(payload)

        case "/api/v1/ledger", "/api/v1/quota-history", "/api/v1/recap", "/api/v1/context", "/api/v1/routing", "/api/v1/icon":
            guard request.method == "GET" else {
                return .error(statusCode: 405, code: "method_not_allowed", message: "Use GET for this endpoint.")
            }
            let q = request.queryItems
            let invalid = LocalHTTPResponse.error(statusCode: 400, code: "invalid_query", message: "Invalid query parameter.")
            switch request.path {
            case "/api/v1/icon":
                guard let name = q["name"], let file = MagpieIconReader.filename(name) else { return invalid }
                guard let icon = await provider.iconResponse(name: file) else {
                    return .error(statusCode: 404, code: "not_found", message: "Icon not found.")
                }
                return LocalHTTPResponse(statusCode: 200, headers: [
                    "Content-Type": icon.contentType, "Cache-Control": "private, max-age=86400",
                    "X-Content-Type-Options": "nosniff", "Content-Security-Policy": "default-src 'none'; sandbox"
                ], body: icon.data)
            case "/api/v1/ledger":
                guard let period = LedgerPeriod(rawValue: q["period"] ?? "today"),
                      let filter = LedgerStatusFilter(rawValue: q["filter"] ?? "all"),
                      let limit = Int(q["limit"] ?? "100") else { return invalid }
                return .json(await provider.ledgerResponse(
                    period: period, agent: q["agent"], model: q["model"], provider: q["provider"],
                    statusFilter: filter, query: q["q"], limit: min(max(limit, 1), 300)
                ))
            case "/api/v1/quota-history":
                guard let days = Int(q["days"] ?? "7") else { return invalid }
                return .json(await provider.quotaHistoryResponse(days: min(max(days, 1), 90)))
            case "/api/v1/recap":
                let year = q["year"].flatMap(Int.init)
                if q["year"] != nil && !(1000...9999).contains(year ?? 0) { return invalid }
                return .json(await provider.recapResponse(year: year))
            default:
                let date = q["date"]
                if let date, !MagpieLog.validDay(date) { return invalid }
                if request.path == "/api/v1/context" {
                    return .json(await provider.contextOverviewResponse(date: date))
                }
                let afterID = q["afterId"].flatMap(Int64.init)
                let afterSeq = q["afterSeq"].flatMap(Int64.init)
                let wait = q["wait"]?.lowercased() ?? "0"
                guard let limit = Int(q["limit"] ?? "80"), q["afterId"] == nil || (afterID ?? -1) >= 0,
                      q["afterSeq"] == nil || (afterSeq ?? -1) >= 0,
                      ["0", "1", "true", "false"].contains(wait) else { return invalid }
                return .json(await provider.routingResponse(
                    date: date, limit: min(max(limit, 1), 250), afterID: afterID,
                    afterSeq: afterSeq, wait: wait == "1" || wait == "true"
                ))
            }

        case "/api/v1/bill":
            guard request.method == "GET" else {
                return .error(statusCode: 405, code: "method_not_allowed", message: "Use GET for /api/v1/bill.")
            }
            let periodKind: BillPeriodKind
            if let rawPeriod = request.queryItems["period"], !rawPeriod.isEmpty {
                guard let parsed = BillPeriodKind(rawValue: rawPeriod.lowercased()) else {
                    return .error(statusCode: 400, code: "invalid_period", message: "Expected period in {daily, weekly}.")
                }
                periodKind = parsed
            } else {
                periodKind = .daily
            }
            let dateKey = request.queryItems["date"]?.trimmingCharacters(in: .whitespacesAndNewlines)
            let payload = await provider.billResponse(
                dateKey: (dateKey?.isEmpty == false) ? dateKey : nil,
                periodKind: periodKind
            )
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

/// Lightweight HTTP/1.1 server built on non-blocking POSIX TCP sockets + GCD `DispatchSource`.
/// Uses BSD sockets rather than `NWListener` so incoming connections over macOS `utun` VPN interfaces
/// (Tailscale, WireGuard, ZeroTier, EasyTier) work alongside LAN (`en*`) and loopback (`127.0.0.1`).
public actor LocalAPIServer {
    private let router: LocalAPIRouter
    private let queue = DispatchQueue(label: "com.tide.local-api-server", qos: .utility)
    private var acceptSource: DispatchSourceRead?
    private var activePort: UInt16?
    private var activeBindScope: RemoteServerBindScope?

    public init(router: LocalAPIRouter) {
        self.router = router
    }

    public var isRunning: Bool {
        acceptSource != nil && activePort != nil
    }

    public var boundPort: UInt16? {
        activePort
    }

    public var boundScope: RemoteServerBindScope? {
        activeBindScope
    }

    /// Starts listening on the configured `bindScope` and `<port>`. Pass `port: 0` to let the OS choose an ephemeral port.
    @discardableResult
    public func start(port: UInt16, bindScope: RemoteServerBindScope = .lanAndMesh) async throws -> UInt16 {
        stop()

        let (listenFD, resolvedPort) = try Self.createListeningSocket(port: port, bindScope: bindScope)

        let router = self.router
        let serverQueue = self.queue
        let source = DispatchSource.makeReadSource(fileDescriptor: listenFD, queue: serverQueue)

        source.setEventHandler {
            while true {
                var clientAddr = sockaddr_storage()
                var clientLen = socklen_t(MemoryLayout<sockaddr_storage>.size)
                let clientFD = withUnsafeMutablePointer(to: &clientAddr) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        Darwin.accept(listenFD, $0, &clientLen)
                    }
                }
                if clientFD < 0 {
                    if errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR {
                        break
                    }
                    break
                }
                Self.configureAcceptedSocket(clientFD)
                let handler = LocalAPIConnectionHandler(
                    fd: clientFD,
                    router: router,
                    queue: serverQueue
                )
                handler.start()
            }
        }

        source.setCancelHandler {
            Darwin.close(listenFD)
        }

        source.resume()

        self.acceptSource = source
        self.activePort = resolvedPort
        self.activeBindScope = bindScope
        return resolvedPort
    }

    public func stop() {
        acceptSource?.cancel()
        acceptSource = nil
        activePort = nil
        activeBindScope = nil
    }

    private static func createListeningSocket(
        port: UInt16,
        bindScope: RemoteServerBindScope
    ) throws -> (fd: Int32, resolvedPort: UInt16) {
        if bindScope == .lanAndMesh {
            if let dualStack = try? openDualStackIPv6Socket(port: port) {
                return dualStack
            }
            return try openIPv4Socket(port: port, address: INADDR_ANY)
        } else {
            return try openIPv4Socket(port: port, address: INADDR_LOOPBACK)
        }
    }

    private static func openDualStackIPv6Socket(port: UInt16) throws -> (fd: Int32, resolvedPort: UInt16) {
        let fd = Darwin.socket(AF_INET6, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw LocalAPIServerError.listenerFailed(posixErrorMessage("socket(AF_INET6)"))
        }

        configureListeningSocket(fd)
        var v6Only: Int32 = 0
        _ = setsockopt(fd, IPPROTO_IPV6, IPV6_V6ONLY, &v6Only, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in6()
        addr.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
        addr.sin6_family = sa_family_t(AF_INET6)
        addr.sin6_port = port.bigEndian
        addr.sin6_addr = in6addr_any

        let bindResult = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in6>.size))
            }
        }
        guard bindResult == 0 else {
            let msg = posixErrorMessage("bind([::]:\(port))")
            Darwin.close(fd)
            throw LocalAPIServerError.listenerFailed(msg)
        }

        guard Darwin.listen(fd, 64) == 0 else {
            let msg = posixErrorMessage("listen")
            Darwin.close(fd)
            throw LocalAPIServerError.listenerFailed(msg)
        }

        var boundAddr = sockaddr_in6()
        var boundLen = socklen_t(MemoryLayout<sockaddr_in6>.size)
        let nameResult = withUnsafeMutablePointer(to: &boundAddr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.getsockname(fd, $0, &boundLen)
            }
        }
        guard nameResult == 0 else {
            let msg = posixErrorMessage("getsockname")
            Darwin.close(fd)
            throw LocalAPIServerError.listenerFailed(msg)
        }

        return (fd, UInt16(bigEndian: boundAddr.sin6_port))
    }

    private static func openIPv4Socket(port: UInt16, address: in_addr_t) throws -> (fd: Int32, resolvedPort: UInt16) {
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw LocalAPIServerError.listenerFailed(posixErrorMessage("socket(AF_INET)"))
        }

        configureListeningSocket(fd)

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr = in_addr(s_addr: address.bigEndian)

        let bindResult = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindResult == 0 else {
            let hostStr = (address == INADDR_LOOPBACK) ? "127.0.0.1" : "0.0.0.0"
            let msg = posixErrorMessage("bind(\(hostStr):\(port))")
            Darwin.close(fd)
            throw LocalAPIServerError.listenerFailed(msg)
        }

        guard Darwin.listen(fd, 64) == 0 else {
            let msg = posixErrorMessage("listen")
            Darwin.close(fd)
            throw LocalAPIServerError.listenerFailed(msg)
        }

        var boundAddr = sockaddr_in()
        var boundLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameResult = withUnsafeMutablePointer(to: &boundAddr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.getsockname(fd, $0, &boundLen)
            }
        }
        guard nameResult == 0 else {
            let msg = posixErrorMessage("getsockname")
            Darwin.close(fd)
            throw LocalAPIServerError.listenerFailed(msg)
        }

        return (fd, UInt16(bigEndian: boundAddr.sin_port))
    }

    private static func configureListeningSocket(_ fd: Int32) {
        var yes: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))
        let flags = fcntl(fd, F_GETFL, 0)
        if flags >= 0 {
            _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        }
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
    }

    private static func configureAcceptedSocket(_ fd: Int32) {
        var yes: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))
        let flags = fcntl(fd, F_GETFL, 0)
        if flags >= 0 {
            _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        }
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
    }

    private static func posixErrorMessage(_ operation: String) -> String {
        let code = errno
        let text = String(cString: strerror(code))
        return "\(operation) 失败：\(text) (errno \(code))"
    }
}

private final class LocalAPIConnectionHandler: @unchecked Sendable {
    private var fd: Int32
    private let router: LocalAPIRouter
    private let queue: DispatchQueue
    private var readSource: DispatchSourceRead?
    private var writeSource: DispatchSourceWrite?
    private var activeSourceCount = 0
    private var buffer = Data()
    private var outboundPayload = Data()
    private var outboundOffset = 0
    private var isRequestHandled = false
    private var isClosing = false
    private var timeoutWorkItem: DispatchWorkItem?
    /// Retains self on `queue` until `finishAndClose()` has released all sources and closed `fd`.
    private var selfRetain: LocalAPIConnectionHandler?

    init(fd: Int32, router: LocalAPIRouter, queue: DispatchQueue) {
        self.fd = fd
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

        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        activeSourceCount += 1
        source.setEventHandler { [weak self] in
            self?.handleReadable()
        }
        source.setCancelHandler { [weak self] in
            self?.handleSourceCancelled()
        }
        readSource = source
        source.resume()
    }

    private func handleReadable() {
        guard !isClosing, !isRequestHandled, fd >= 0 else { return }

        var chunk = [UInt8](repeating: 0, count: 16 * 1024)
        var reachedEOF = false
        while true {
            let n = Darwin.read(fd, &chunk, chunk.count)
            if n > 0 {
                buffer.append(chunk, count: n)
                if buffer.count > LocalHTTPParser.maxRequestBytes {
                    break
                }
            } else if n == 0 {
                reachedEOF = true
                break
            } else {
                if errno == EAGAIN || errno == EWOULDBLOCK {
                    break
                }
                finishAndClose()
                return
            }
        }

        switch LocalHTTPParser.parse(buffer) {
        case .parsed(let request):
            isRequestHandled = true
            timeoutWorkItem?.cancel()
            timeoutWorkItem = nil
            cancelReadSource()

            let router = self.router
            Task { [weak self] in
                let response = await router.handle(request)
                guard let self else { return }
                self.queue.async {
                    self.beginSend(response)
                }
            }

        case .invalid(let statusCode, let message):
            isRequestHandled = true
            timeoutWorkItem?.cancel()
            timeoutWorkItem = nil
            cancelReadSource()
            beginSend(.error(statusCode: statusCode, code: "bad_request", message: message))

        case .incomplete:
            if reachedEOF {
                finishAndClose()
            }
        }
    }

    private func beginSend(_ response: LocalHTTPResponse) {
        guard !isClosing, fd >= 0 else { return }
        outboundPayload = response.serializeHTTP11()
        outboundOffset = 0
        flushOutbound()
    }

    private func flushOutbound() {
        guard !isClosing, fd >= 0 else { return }

        let total = outboundPayload.count
        while outboundOffset < total {
            let written: Int = outboundPayload.withUnsafeBytes { rawBuffer in
                guard let base = rawBuffer.baseAddress else { return -1 }
                return Darwin.write(fd, base.advanced(by: outboundOffset), total - outboundOffset)
            }
            if written > 0 {
                outboundOffset += written
            } else if written < 0 && (errno == EAGAIN || errno == EWOULDBLOCK) {
                armWriteSourceIfNeeded()
                return
            } else {
                finishAndClose()
                return
            }
        }

        finishAndClose()
    }

    private func armWriteSourceIfNeeded() {
        guard writeSource == nil, !isClosing, fd >= 0 else { return }
        let source = DispatchSource.makeWriteSource(fileDescriptor: fd, queue: queue)
        activeSourceCount += 1
        source.setEventHandler { [weak self] in
            self?.flushOutbound()
        }
        source.setCancelHandler { [weak self] in
            self?.handleSourceCancelled()
        }
        writeSource = source
        source.resume()
    }

    private func cancelReadSource() {
        if let source = readSource {
            readSource = nil
            source.cancel()
        }
    }

    private func cancelWriteSource() {
        if let source = writeSource {
            writeSource = nil
            source.cancel()
        }
    }

    private func finishAndClose() {
        guard !isClosing else { return }
        isClosing = true
        isRequestHandled = true
        timeoutWorkItem?.cancel()
        timeoutWorkItem = nil
        cancelReadSource()
        cancelWriteSource()
        closeIfReady()
    }

    private func handleSourceCancelled() {
        activeSourceCount = max(0, activeSourceCount - 1)
        closeIfReady()
    }

    private func closeIfReady() {
        guard isClosing, activeSourceCount == 0 else { return }
        if fd >= 0 {
            Darwin.close(fd)
            fd = -1
        }
        selfRetain = nil
    }
}
