import Foundation

/// Dynamic only at the log boundary. Never forward raw dictionaries, prompts or error text.
typealias LogObject = [String: Any]

extension Dictionary where Key == String, Value == Any {
    func string(_ key: String) -> String? {
        guard let value = (self[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty else { return nil }
        return value
    }

    func label(_ key: String) -> String? { MagpieLog.display(string(key)) }

    func number(_ key: String) -> Int? {
        guard let value = self[key] as? Int, (0...Int(Int32.max)).contains(value) else { return nil }
        return value
    }

    func flag(_ key: String) -> Bool { self[key] as? Bool == true }
}

enum MagpieLog {
    static func display(_ value: String?) -> String? {
        guard let value, !value.isEmpty else { return nil }
        let lower = value.lowercased()
        if value.contains("@") || lower.hasPrefix("acct_") || lower.contains("sk-") || lower.contains("bearer ")
            || lower.hasPrefix("eyj") || lower.hasPrefix("ghp_") || lower.hasPrefix("github_pat_") {
            return AccountPrivacyMasker.maskEmailOrAccount(value)
        }
        return value
    }

    static func forEachLine(_ data: Data, minUTCDatePrefix: String? = nil, _ visit: (Int, LogObject) -> Void) {
        let minPrefixBytes = minUTCDatePrefix.map { Array($0.utf8) }
        var offset = data.startIndex
        while offset < data.endIndex {
            let end = data[offset...].firstIndex(of: 10) ?? data.endIndex
            if end > offset {
                let slice = data[offset..<end]
                if let minBytes = minPrefixBytes, shouldSkipLine(slice, minDateBytes: minBytes) {
                    offset = end + 1
                    continue
                }
                if let object = try? JSONSerialization.jsonObject(with: slice) as? LogObject {
                    visit(offset, object)
                }
            }
            offset = end + 1
        }
    }

    private static let timestampKeyBytes: [UInt8] = [0x22, 0x74, 0x22, 0x3A, 0x22] // "t":"

    private static func shouldSkipLine(_ slice: Data, minDateBytes: [UInt8]) -> Bool {
        guard minDateBytes.count == 10 else { return false }
        guard let keyRange = slice.range(of: Data(timestampKeyBytes)) else { return false }
        let dateStart = keyRange.upperBound
        let dateEnd = dateStart + 10
        guard dateEnd <= slice.endIndex else { return false }
        // Verify YYYY-MM-DD shape before comparing lexicographically.
        guard slice[dateStart + 4] == 0x2D, slice[dateStart + 7] == 0x2D else { return false }
        for i in 0..<10 {
            let a = slice[dateStart + i]
            let b = minDateBytes[i]
            if a < b { return true }
            if a > b { return false }
        }
        return false
    }

    static func read(_ path: String, via files: FileAccessing, maxOutputBytes: Int = 256 * 1024 * 1024) -> Data? {
        guard let data = try? files.readData(atPath: path) else { return nil }
        return path.hasSuffix(".gz") ? GzipDecompressor.decompress(data, maxOutputBytes: maxOutputBytes) : data
    }

    static func dayKey(_ date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func validDay(_ key: String) -> Bool {
        guard key.utf8.count == 10, key.wholeMatch(of: #/[0-9]{4}-[0-9]{2}-[0-9]{2}/#) != nil,
              let date = FastRFC3339Parser.parse(key + "T00:00:00Z") else { return false }
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = .gmt
        return dayKey(date, calendar: utc) == key
    }

    static func mismatch(_ model: String?, _ served: String?) -> Bool {
        guard let model, let served else { return false }
        return ModelNormalizer.normalize(model) != ModelNormalizer.normalize(served)
    }

    static func speed(output: Int, flow: Int?, duration: Int?, ttft: Int?) -> Double? {
        let elapsed = (flow ?? 0) > 0 ? (flow ?? 0) : (duration ?? 0) - (ttft ?? 0)
        guard output > 0, elapsed > 0 else { return nil }
        return Double(output) * 1000 / Double(elapsed)
    }

    static func totals(
        _ item: LogObject, model: String?, provider: String?, pricing: MagpiePricingCatalog,
        outputFallback: Int = 0, reasoningFallback: Int = 0
    ) -> UsageTotals {
        let input = item.number("in") ?? item.number("input") ?? 0
        let output = item.number("out") ?? item.number("output") ?? outputFallback
        let read = item.number("cache_read") ?? 0
        let write = item.number("cache_write") ?? 0
        let hour = item.number("cache_write_1h") ?? 0
        let reasoning = item.number("reasoning") ?? reasoningFallback
        let spec = pricing.price(forModel: model, provider: provider)
        return UsageTotals(
            calls: 1, inputTokens: input, outputTokens: output, cacheReadTokens: read,
            cacheWriteTokens: write + hour, reasoningTokens: reasoning,
            costUSD: spec?.costUSD(input: input, output: output, cacheRead: read, cacheWrite: write,
                                   cacheWrite1h: hour, reasoning: reasoning) ?? 0,
            cacheSavingsUSD: spec?.cacheSavingsUSD(input: input, cacheRead: read, cacheWrite: write,
                                                   cacheWrite1h: hour) ?? 0
        )
    }
}
