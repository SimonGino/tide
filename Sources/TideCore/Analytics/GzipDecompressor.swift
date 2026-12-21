import Foundation
import zlib

public enum GzipDecompressor {
    /// Decode gzip members (including the CRC and length trailer) with a hard output cap.
    public static func decompress(_ data: Data, maxOutputBytes: Int = 64 * 1024 * 1024) -> Data? {
        guard !data.isEmpty, data.count <= UInt32.max, maxOutputBytes >= 0 else { return nil }
        var stream = z_stream()
        guard inflateInit2_(&stream, MAX_WBITS + 16, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
            return nil
        }
        defer { inflateEnd(&stream) }
        return data.withUnsafeBytes { bytes -> Data? in
            stream.next_in = UnsafeMutablePointer(mutating: bytes.bindMemory(to: Bytef.self).baseAddress)
            stream.avail_in = uInt(bytes.count)
            var output = Data()
            var buffer = [UInt8](repeating: 0, count: 32 * 1024)
            while true {
                let result = buffer.withUnsafeMutableBufferPointer { chunk in
                    stream.next_out = chunk.baseAddress
                    stream.avail_out = uInt(chunk.count)
                    return inflate(&stream, Z_NO_FLUSH)
                }
                let produced = buffer.count - Int(stream.avail_out)
                guard produced <= maxOutputBytes - output.count else { return nil }
                output.append(contentsOf: buffer.prefix(produced))
                if result == Z_STREAM_END {
                    if stream.avail_in == 0 { return output }
                    guard inflateReset(&stream) == Z_OK else { return nil }
                } else if result != Z_OK {
                    return nil
                }
            }
        }
    }
}
