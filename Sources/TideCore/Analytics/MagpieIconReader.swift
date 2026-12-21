import Foundation

public struct MagpieIconReader: Sendable {
    private let fileAccess: FileAccessing
    private let directory: String

    public init(fileAccess: FileAccessing = LocalFileAccessor(), iconsDirectory: String = "~/.config/magpie/icons") {
        self.fileAccess = fileAccess
        self.directory = iconsDirectory
    }

    static func filename(_ name: String) -> String? {
        let file = name.hasPrefix("file:") ? String(name.dropFirst(5)) : name
        guard file.utf8.count <= 255, !file.hasPrefix("."), !file.contains(".."),
              file.wholeMatch(of: #/[A-Za-z0-9._-]+\.(svg|png|ico|webp)/#) != nil else { return nil }
        return file
    }

    public func readIcon(name: String) -> (data: Data, contentType: String)? {
        guard let file = Self.filename(name),
              let data = fileAccess.readRegularFile(named: file, in: directory, maxBytes: 512 * 1024) else { return nil }
        switch file.split(separator: ".").last {
        case "svg": return (data, "image/svg+xml")
        case "png": return (data, "image/png")
        case "ico": return (data, "image/x-icon")
        case "webp": return (data, "image/webp")
        default: return nil
        }
    }
}
