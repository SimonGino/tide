import Darwin
import Foundation

public enum HTTPMethod: String, Sendable {
    case get = "GET"
    case post = "POST"
}

public struct HTTPRequest: Sendable {
    public let method: HTTPMethod
    public let url: URL
    public let headers: [String: String]
    public let body: Data?
    public let timeout: TimeInterval
    public let allowsRedirects: Bool

    public init(
        method: HTTPMethod = .get,
        url: URL,
        headers: [String: String] = [:],
        body: Data? = nil,
        timeout: TimeInterval = 8.0,
        allowsRedirects: Bool = true
    ) {
        self.method = method
        self.url = url
        self.headers = headers
        self.body = body
        self.timeout = timeout
        self.allowsRedirects = allowsRedirects
    }
}

public struct HTTPResponse: Sendable {
    public let statusCode: Int
    public let headers: [String: String]
    public let body: Data

    public init(statusCode: Int, headers: [String: String] = [:], body: Data = Data()) {
        self.statusCode = statusCode
        self.headers = headers
        self.body = body
    }

    public func header(_ name: String) -> String? {
        let target = name.lowercased()
        for (k, v) in headers where k.lowercased() == target {
            return v
        }
        return nil
    }

    public func retryAfterDate(now: Date) -> Date? {
        guard let raw = header("retry-after")?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }
        if let seconds = Double(raw), seconds >= 0 {
            return now.addingTimeInterval(seconds)
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE',' dd MMM yyyy HH':'mm':'ss zzz"
        return formatter.date(from: raw)
    }
}

public protocol HTTPClient: Sendable {
    func send(_ request: HTTPRequest) async throws -> HTTPResponse
}

public enum ProxyMode: String, Codable, CaseIterable, Identifiable, Sendable {
    /// Follow macOS system proxy settings for both URLSession and CLI subprocesses.
    case system
    /// Use an explicit user-configured proxy URL (`http://` or `socks5://`).
    case custom
    /// Bypass system proxy and connect directly.
    case direct

    public var id: Self { self }
}

public enum ProxyConfiguration {
    public static func normalizedURLString(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.contains("://") {
            return trimmed
        }
        return "http://\(trimmed)"
    }

    public static func effectiveProxyURL(
        mode: ProxyMode,
        customProxyURL: String?,
        systemProxyResolver: () -> String? = systemProxyURL
    ) -> String? {
        switch mode {
        case .system:
            return normalizedURLString(systemProxyResolver())
        case .custom:
            return normalizedURLString(customProxyURL)
        case .direct:
            return nil
        }
    }

    public static func environmentOverrides(for rawProxy: String?) -> [String: String] {
        guard let urlStr = normalizedURLString(rawProxy),
              let url = URL(string: urlStr),
              url.host != nil else {
            return [:]
        }
        return [
            "HTTP_PROXY": urlStr,
            "HTTPS_PROXY": urlStr,
            "ALL_PROXY": urlStr,
            "http_proxy": urlStr,
            "https_proxy": urlStr,
            "all_proxy": urlStr
        ]
    }

    public static func environmentOverrides(
        mode: ProxyMode,
        customProxyURL: String?,
        systemProxyResolver: () -> String? = systemProxyURL
    ) -> [String: String] {
        switch mode {
        case .direct:
            return [
                "HTTP_PROXY": "",
                "HTTPS_PROXY": "",
                "ALL_PROXY": "",
                "http_proxy": "",
                "https_proxy": "",
                "all_proxy": ""
            ]
        case .system:
            return environmentOverrides(for: systemProxyResolver())
        case .custom:
            return environmentOverrides(for: customProxyURL)
        }
    }

    public static func makeSession(
        mode: ProxyMode = .custom,
        proxyURL rawProxy: String?
    ) -> URLSession {
        switch mode {
        case .system:
            return .shared
        case .direct:
            let config = URLSessionConfiguration.ephemeral
            config.connectionProxyDictionary = [
                kCFNetworkProxiesHTTPEnable as String: false,
                kCFNetworkProxiesHTTPSEnable as String: false,
                kCFNetworkProxiesSOCKSEnable as String: false,
                kCFNetworkProxiesProxyAutoConfigEnable as String: false
            ]
            return URLSession(configuration: config)
        case .custom:
            guard let urlStr = normalizedURLString(rawProxy),
                  let url = URL(string: urlStr),
                  let host = url.host,
                  let port = url.port else {
                return .shared
            }
            let config = URLSessionConfiguration.ephemeral
            let scheme = (url.scheme ?? "http").lowercased()
            if scheme.hasPrefix("socks") {
                config.connectionProxyDictionary = [
                    kCFNetworkProxiesSOCKSEnable as String: true,
                    kCFNetworkProxiesSOCKSProxy as String: host,
                    kCFNetworkProxiesSOCKSPort as String: port
                ]
            } else {
                config.connectionProxyDictionary = [
                    kCFNetworkProxiesHTTPEnable as String: true,
                    kCFNetworkProxiesHTTPProxy as String: host,
                    kCFNetworkProxiesHTTPPort as String: port,
                    kCFNetworkProxiesHTTPSEnable as String: true,
                    kCFNetworkProxiesHTTPSProxy as String: host,
                    kCFNetworkProxiesHTTPSPort as String: port
                ]
            }
            return URLSession(configuration: config)
        }
    }

    /// Reads explicitly enabled macOS system proxy settings (never probes loopback ports).
    public static func systemProxyURL() -> String? {
        guard let settings = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any] else {
            return nil
        }
        if let httpsEnabled = settings[kCFNetworkProxiesHTTPSEnable as String] as? Int,
           httpsEnabled == 1,
           let host = settings[kCFNetworkProxiesHTTPSProxy as String] as? String,
           let port = settings[kCFNetworkProxiesHTTPSPort as String] as? Int,
           !host.isEmpty, port > 0 {
            return "http://\(host):\(port)"
        }
        if let httpEnabled = settings[kCFNetworkProxiesHTTPEnable as String] as? Int,
           httpEnabled == 1,
           let host = settings[kCFNetworkProxiesHTTPProxy as String] as? String,
           let port = settings[kCFNetworkProxiesHTTPPort as String] as? Int,
           !host.isEmpty, port > 0 {
            return "http://\(host):\(port)"
        }
        if let socksEnabled = settings[kCFNetworkProxiesSOCKSEnable as String] as? Int,
           socksEnabled == 1,
           let host = settings[kCFNetworkProxiesSOCKSProxy as String] as? String,
           let port = settings[kCFNetworkProxiesSOCKSPort as String] as? Int,
           !host.isEmpty, port > 0 {
            return "socks5://\(host):\(port)"
        }
        return nil
    }

    /// Detects an active macOS system proxy or a locally listening proxy port (e.g. FlClash/Clash on 127.0.0.1:7890).
    public static func detectLocalProxyURL() -> String? {
        if let system = systemProxyURL() {
            return system
        }

        let commonPorts: [UInt16] = [7890, 7897, 6152, 1087, 10808, 10809]
        for port in commonPorts where isLoopbackPortOpen(port) {
            return "http://127.0.0.1:\(port)"
        }
        return nil
    }

    private static func isLoopbackPortOpen(_ port: UInt16) -> Bool {
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { Darwin.close(fd) }

        let flags = Darwin.fcntl(fd, F_GETFL, 0)
        _ = Darwin.fcntl(fd, F_SETFL, flags | O_NONBLOCK)

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

        let connectResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.connect(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if connectResult == 0 {
            return true
        }
        guard errno == EINPROGRESS else { return false }

        var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
        guard Darwin.poll(&pfd, 1, 80) > 0, (pfd.revents & Int16(POLLOUT)) != 0 else {
            return false
        }
        var sockErr: Int32 = 0
        var len = socklen_t(MemoryLayout<Int32>.size)
        guard Darwin.getsockopt(fd, SOL_SOCKET, SO_ERROR, &sockErr, &len) == 0 else {
            return false
        }
        return sockErr == 0
    }
}

private final class RejectRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

public struct URLSessionHTTPClient: HTTPClient {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public init(proxyMode: ProxyMode = .custom, proxyURL: String?) {
        self.session = ProxyConfiguration.makeSession(mode: proxyMode, proxyURL: proxyURL)
    }

    public func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        var urlRequest = URLRequest(url: request.url)
        urlRequest.httpMethod = request.method.rawValue
        urlRequest.timeoutInterval = request.timeout
        urlRequest.httpBody = request.body
        for (k, v) in request.headers {
            urlRequest.setValue(v, forHTTPHeaderField: k)
        }

        let (data, response) = try await session.data(
            for: urlRequest, delegate: request.allowsRedirects ? nil : RejectRedirects()
        )
        guard let http = response as? HTTPURLResponse else {
            throw ProviderFailure(.invalidResponse, "Non-HTTP response received.")
        }
        var mappedHeaders: [String: String] = [:]
        for (k, v) in http.allHeaderFields {
            if let key = k as? String, let val = v as? String {
                mappedHeaders[key] = val
            }
        }
        return HTTPResponse(statusCode: http.statusCode, headers: mappedHeaders, body: data)
    }
}
