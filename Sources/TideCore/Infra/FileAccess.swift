import Foundation

public protocol ClockProviding: Sendable {
    func now() -> Date
}

public struct SystemClock: ClockProviding {
    public init() {}
    public func now() -> Date { Date() }
}

public protocol EnvironmentReading: Sendable {
    func value(for key: String) -> String?
    func homeDirectoryPath() -> String
}

public struct ProcessEnvironmentReader: EnvironmentReading {
    public init() {}
    public func value(for key: String) -> String? {
        ProcessInfo.processInfo.environment[key]
    }
    public func homeDirectoryPath() -> String {
        FileManager.default.homeDirectoryForCurrentUser.path
    }
}

public protocol FileAccessing: Sendable {
    func expandPath(_ path: String) -> String
    func fileExists(atPath path: String) -> Bool
    func isExecutableFile(atPath path: String) -> Bool
    func readData(atPath path: String) throws -> Data
    func writeDataAtomically(_ data: Data, toPath path: String) throws
}

public struct LocalFileAccessor: FileAccessing {
    public init() {}

    public func expandPath(_ path: String) -> String {
        NSString(string: path).expandingTildeInPath
    }

    public func fileExists(atPath path: String) -> Bool {
        FileManager.default.fileExists(atPath: expandPath(path))
    }

    public func isExecutableFile(atPath path: String) -> Bool {
        FileManager.default.isExecutableFile(atPath: expandPath(path))
    }

    public func readData(atPath path: String) throws -> Data {
        let expanded = expandPath(path)
        return try Data(contentsOf: URL(fileURLWithPath: expanded))
    }

    public func writeDataAtomically(_ data: Data, toPath path: String) throws {
        let expanded = expandPath(path)
        let url = URL(fileURLWithPath: expanded)
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }
}
