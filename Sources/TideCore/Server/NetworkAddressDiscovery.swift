import Darwin
import Foundation

/// Controls which network interfaces `LocalAPIServer` listens on.
public enum RemoteServerBindScope: String, Codable, Equatable, CaseIterable, Sendable {
    /// Listen on all interfaces (`0.0.0.0`), allowing direct LAN and mesh VPN (Tailscale / ZeroTier / WireGuard) access.
    case lanAndMesh = "all"
    /// Listen strictly on `127.0.0.1` (loopback only; external access requires a local reverse proxy or `tailscale serve`).
    case loopbackOnly = "loopback"

    public var displayHost: String {
        switch self {
        case .lanAndMesh:
            return "0.0.0.0"
        case .loopbackOnly:
            return "127.0.0.1"
        }
    }

    public var allowsRemoteInterfaces: Bool {
        self == .lanAndMesh
    }
}

public enum ReachableAddressKind: String, Equatable, Sendable {
    case meshVPN
    case lan
    case tailscaleHTTPS
    case loopback
}

public struct ReachableAddress: Identifiable, Equatable, Sendable {
    public var id: String { url }
    public let kind: ReachableAddressKind
    public let interfaceName: String
    public let host: String
    public let url: String
    public let label: String

    public init(
        kind: ReachableAddressKind,
        interfaceName: String,
        host: String,
        url: String,
        label: String
    ) {
        self.kind = kind
        self.interfaceName = interfaceName
        self.host = host
        self.url = url
        self.label = label
    }

    public var isRemoteReachable: Bool {
        kind != .loopback
    }
}

public struct RawNetworkInterface: Equatable, Sendable {
    public let name: String
    public let ipv4: String
    public let isLoopback: Bool
    public let isPointToPoint: Bool

    public init(name: String, ipv4: String, isLoopback: Bool = false, isPointToPoint: Bool = false) {
        self.name = name
        self.ipv4 = ipv4
        self.isLoopback = isLoopback
        self.isPointToPoint = isPointToPoint
    }
}

/// Discovers clean, phone-reachable IPv4 endpoints (LAN & mesh VPNs like Tailscale / ZeroTier / WireGuard)
/// while filtering out local VM bridges (`bridge100+`), fake-IP proxy TUNs (`198.18.0.0/15`), and link-local noise.
public enum NetworkAddressDiscovery {
    private static let ignoredInterfacePrefixes: [String] = [
        "lo", "bridge", "vmenet", "vmnet", "vboxnet", "docker",
        "awdl", "llw", "ap", "anpi", "gif", "stf", "pktap", "nan"
    ]

    private static let meshInterfacePrefixes: [String] = [
        "utun", "tailscale", "zt", "wg", "tun", "tap", "nebula"
    ]

    private static let lanInterfacePrefixes: [String] = [
        "en", "eth", "wlan", "bond", "feth"
    ]

    public static func currentIPv4Interfaces() -> [RawNetworkInterface] {
        var ifaddrPointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPointer) == 0, let firstAddr = ifaddrPointer else {
            return []
        }
        defer { freeifaddrs(ifaddrPointer) }

        var results: [RawNetworkInterface] = []
        var cursor: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let current = cursor {
            defer { cursor = current.pointee.ifa_next }

            let flags = Int32(current.pointee.ifa_flags)
            let isUp = (flags & IFF_UP) != 0
            let isRunning = (flags & IFF_RUNNING) != 0
            guard isUp && isRunning,
                  let addr = current.pointee.ifa_addr,
                  addr.pointee.sa_family == UInt8(AF_INET) else {
                continue
            }

            let name = String(cString: current.pointee.ifa_name)
            var sinAddr = addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
            var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            guard inet_ntop(AF_INET, &sinAddr, &buffer, socklen_t(INET_ADDRSTRLEN)) != nil else {
                continue
            }

            let ipBytes = buffer.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }
            let ip = String(decoding: ipBytes, as: UTF8.self)
            results.append(RawNetworkInterface(
                name: name,
                ipv4: ip,
                isLoopback: (flags & IFF_LOOPBACK) != 0,
                isPointToPoint: (flags & IFF_POINTOPOINT) != 0
            ))
        }
        return results
    }

    public static func discoverAddresses(
        port: Int,
        bindScope: RemoteServerBindScope,
        interfaces: [RawNetworkInterface]? = nil,
        tailscaleHost: String? = nil,
        tailscaleHTTPSPort: Int? = nil
    ) -> [ReachableAddress] {
        let safePort = max(1, min(65535, port))
        var results: [ReachableAddress] = []
        var seenHosts = Set<String>()

        if bindScope == .lanAndMesh {
            let rawInterfaces = interfaces ?? currentIPv4Interfaces()
            var meshEntries: [(priority: Int, item: ReachableAddress)] = []
            var lanEntries: [(priority: Int, item: ReachableAddress)] = []

            for iface in rawInterfaces {
                guard !iface.isLoopback else { continue }
                let lowerName = iface.name.lowercased()
                if ignoredInterfacePrefixes.contains(where: { lowerName.hasPrefix($0) }) {
                    continue
                }
                guard let octets = parseIPv4Octets(iface.ipv4) else { continue }
                let (a, b, _, d) = octets

                // Skip loopback, link-local, Clash/Surge/Sing-box fake-IP TUN (198.18.0.0/15), and network/broadcast host IDs.
                if a == 0 || a == 127 || (a == 169 && b == 254) || (a == 198 && (b == 18 || b == 19)) {
                    continue
                }
                if d == 0 || d == 255 {
                    continue
                }

                let isCGNAT = (a == 100 && (64...127).contains(b))
                let isRFC1918 = (a == 10)
                    || (a == 172 && (16...31).contains(b))
                    || (a == 192 && b == 168)

                if isCGNAT {
                    let label = (lowerName.hasPrefix("tailscale") || lowerName.hasPrefix("utun"))
                        ? "Tailscale / 组网"
                        : "虚拟组网"
                    let item = ReachableAddress(
                        kind: .meshVPN,
                        interfaceName: iface.name,
                        host: iface.ipv4,
                        url: "http://\(iface.ipv4):\(safePort)",
                        label: label
                    )
                    meshEntries.append((priority: 0, item: item))
                } else if meshInterfacePrefixes.contains(where: { lowerName.hasPrefix($0) }) {
                    guard isRFC1918 else { continue }
                    let item = ReachableAddress(
                        kind: .meshVPN,
                        interfaceName: iface.name,
                        host: iface.ipv4,
                        url: "http://\(iface.ipv4):\(safePort)",
                        label: "虚拟组网"
                    )
                    meshEntries.append((priority: 1, item: item))
                } else if lanInterfacePrefixes.contains(where: { lowerName.hasPrefix($0) }) {
                    let item = ReachableAddress(
                        kind: .lan,
                        interfaceName: iface.name,
                        host: iface.ipv4,
                        url: "http://\(iface.ipv4):\(safePort)",
                        label: "局域网"
                    )
                    let ifacePriority = numericSuffix(of: lowerName)
                    lanEntries.append((priority: ifacePriority, item: item))
                }
            }

            meshEntries.sort { lhs, rhs in
                if lhs.priority != rhs.priority { return lhs.priority < rhs.priority }
                return lhs.item.interfaceName < rhs.item.interfaceName
            }
            lanEntries.sort { lhs, rhs in
                if lhs.priority != rhs.priority { return lhs.priority < rhs.priority }
                return lhs.item.interfaceName < rhs.item.interfaceName
            }

            for entry in meshEntries where seenHosts.insert(entry.item.host).inserted {
                results.append(entry.item)
            }
            for entry in lanEntries where seenHosts.insert(entry.item.host).inserted {
                results.append(entry.item)
            }
        }

        if let rawTailscaleHost = tailscaleHost?.trimmingCharacters(in: CharacterSet(charactersIn: ". \n\r\t")),
           !rawTailscaleHost.isEmpty,
           parseIPv4Octets(rawTailscaleHost) == nil,
           let httpsPort = tailscaleHTTPSPort {
            let safeHTTPSPort = max(1, min(65535, httpsPort))
            if seenHosts.insert("https:\(rawTailscaleHost):\(safeHTTPSPort)").inserted {
                results.append(ReachableAddress(
                    kind: .tailscaleHTTPS,
                    interfaceName: "tailscale",
                    host: rawTailscaleHost,
                    url: "https://\(rawTailscaleHost):\(safeHTTPSPort)",
                    label: "Tailscale HTTPS"
                ))
            }
        }

        results.append(ReachableAddress(
            kind: .loopback,
            interfaceName: "lo0",
            host: "127.0.0.1",
            url: "http://127.0.0.1:\(safePort)",
            label: "本机"
        ))

        return results
    }

    public static func recommendedPairingURL(
        from addresses: [ReachableAddress],
        bindScope: RemoteServerBindScope
    ) -> String? {
        switch bindScope {
        case .lanAndMesh:
            if let mesh = addresses.first(where: { $0.kind == .meshVPN }) {
                return mesh.url
            }
            if let lan = addresses.first(where: { $0.kind == .lan }) {
                return lan.url
            }
            if let tsHTTPS = addresses.first(where: { $0.kind == .tailscaleHTTPS }) {
                return tsHTTPS.url
            }
            return nil
        case .loopbackOnly:
            return addresses.first(where: { $0.kind == .tailscaleHTTPS })?.url
        }
    }

    private static func parseIPv4Octets(_ ip: String) -> (UInt8, UInt8, UInt8, UInt8)? {
        let parts = ip.split(separator: ".")
        guard parts.count == 4 else { return nil }
        let values = parts.compactMap { UInt8($0) }
        guard values.count == 4 else { return nil }
        return (values[0], values[1], values[2], values[3])
    }

    private static func numericSuffix(of name: String) -> Int {
        let digits = name.reversed().prefix(while: { $0.isNumber }).reversed()
        return Int(String(digits)) ?? Int.max
    }
}
