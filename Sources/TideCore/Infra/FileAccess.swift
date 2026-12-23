import Darwin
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

public struct FileMetadata: Equatable, Sendable {
    public let inode: UInt64
    public let size: UInt64
    public let modifiedAt: Date?

    public init(inode: UInt64, size: UInt64, modifiedAt: Date? = nil) {
        self.inode = inode
        self.size = size
        self.modifiedAt = modifiedAt
    }
}

public protocol FileAccessing: Sendable {
    func expandPath(_ path: String) -> String
    func listDirectory(atPath path: String) -> [String]
    func fileExists(atPath path: String) -> Bool
    func isExecutableFile(atPath path: String) -> Bool
    func readData(atPath path: String) throws -> Data
    func readRegularFile(named name: String, in directory: String, maxBytes: Int) -> Data?
    func writeDataAtomically(_ data: Data, toPath path: String) throws
    func fileMetadata(atPath path: String) -> FileMetadata?
    func readChunk(atPath path: String, offset: UInt64, maxBytes: Int) throws -> Data
    func readRegularChunk(atPath path: String, inode: UInt64, offset: UInt64, maxBytes: Int) throws -> Data
}

public extension FileAccessing {
    func listDirectory(atPath path: String) -> [String] { [] }

    // Fail closed when the accessor cannot guarantee a bounded, no-follow read.
    func readRegularFile(named name: String, in directory: String, maxBytes: Int) -> Data? { nil }

    func fileMetadata(atPath path: String) -> FileMetadata? {
        guard let data = try? readData(atPath: path) else { return nil }
        return FileMetadata(inode: 1, size: UInt64(data.count), modifiedAt: nil)
    }

    func readRegularChunk(atPath path: String, inode: UInt64, offset: UInt64, maxBytes: Int) throws -> Data {
        try readChunk(atPath: path, offset: offset, maxBytes: maxBytes)
    }

    func readChunk(atPath path: String, offset: UInt64, maxBytes: Int) throws -> Data {
        let data = try readData(atPath: path)
        let start = Int(min(offset, UInt64(data.count)))
        let end = min(data.count, start + max(0, maxBytes))
        return data.subdata(in: start..<end)
    }
}

public struct LocalFileAccessor: FileAccessing {
    public init() {}

    public func expandPath(_ path: String) -> String {
        NSString(string: path).expandingTildeInPath
    }

    public func listDirectory(atPath path: String) -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: expandPath(path)).sorted()) ?? []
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

    public func readRegularFile(named name: String, in directory: String, maxBytes: Int) -> Data? {
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.utf8.contains(0),
              maxBytes > 0, maxBytes < Int.max else { return nil }
        // Anchor the single-component lookup to the opened directory. Never resolve a symlink
        // or reopen the name after checking the type/size (including during a concurrent rename).
        let dir = open(expandPath(directory), O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard dir >= 0 else { return nil }
        defer { close(dir) }
        let fd = openat(dir, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, info.st_nlink == 1,
              info.st_size > 0, info.st_size <= maxBytes else { return nil }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        guard let data = try? handle.read(upToCount: maxBytes + 1), data.count == info.st_size else { return nil }
        return data
    }

    public func writeDataAtomically(_ data: Data, toPath path: String) throws {
        let expanded = expandPath(path)
        let url = URL(fileURLWithPath: expanded)
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    public func fileMetadata(atPath path: String) -> FileMetadata? {
        let expanded = expandPath(path)
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: expanded) else {
            return nil
        }
        let inode = (attrs[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0
        let size = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
        let modified = attrs[.modificationDate] as? Date
        return FileMetadata(inode: inode, size: size, modifiedAt: modified)
    }

    /// A discovered transcript can be replaced between stat and read. Never follow a
    /// link to another file, open a pipe for blocking I/O, or tail a different inode.
    public func readRegularChunk(atPath path: String, inode: UInt64, offset: UInt64, maxBytes: Int) throws -> Data {
        let fd = open(expandPath(path), O_RDONLY | O_NOFOLLOW_ANY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw CocoaError(.fileReadNoPermission) }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
              info.st_nlink == 1, info.st_ino == inode else { throw CocoaError(.fileReadUnknown) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        try handle.seek(toOffset: offset)
        return try handle.read(upToCount: maxBytes) ?? Data()
    }

    public func readChunk(atPath path: String, offset: UInt64, maxBytes: Int) throws -> Data {
        let expanded = expandPath(path)
        let handle = try FileHandle(forReadingFrom: URL(fileURLWithPath: expanded))
        defer { try? handle.close() }
        try handle.seek(toOffset: offset)
        return try handle.read(upToCount: max(0, maxBytes)) ?? Data()
    }
}
