import Darwin
import Foundation

public struct IngestResult: Equatable, Sendable {
    public let sourceAvailable: Bool
    public let linesProcessed: Int
    public let totalIngestedRecords: Int
    public let didResetCursor: Bool

    public init(
        sourceAvailable: Bool,
        linesProcessed: Int,
        totalIngestedRecords: Int,
        didResetCursor: Bool
    ) {
        self.sourceAvailable = sourceAvailable
        self.linesProcessed = linesProcessed
        self.totalIngestedRecords = totalIngestedRecords
        self.didResetCursor = didResetCursor
    }
}

private struct MagpieUsageLine: Decodable {
    let t: String?
    let agent: String?
    let provider: String?
    let providerAccount: String?
    let model: String?
    let served: String?
    let req: String?
    let input: Int?
    let output: Int?
    let cacheRead: Int?
    let cacheWrite: Int?
    let cacheWrite1h: Int?
    let reasoning: Int?
    let ms: Int?
    let ttftMs: Int?
    let status: Int?
    let err: String?
    let rejected: Bool?
    let session: String?
    let nativeSession: String?
    let kind: String?
    let operation: String?
    let ep: String?

    enum CodingKeys: String, CodingKey {
        case t, agent, provider, providerAccount, model, served, req, reasoning, ms, status, err, rejected, session, kind, operation, ep
        case input = "in"
        case output = "out"
        case cacheRead = "cache_read"
        case cacheWrite = "cache_write"
        case cacheWrite1h = "cache_write_1h"
        case ttftMs = "ttft_ms"
        case nativeSession = "native_session"
    }
}

/// Strictly read-only incremental ingestor for `~/.config/magpie/usage.jsonl`.
/// Uses `inode + byteOffset` cursor tracking so only newly appended bytes are parsed on subsequent runs.
public struct MagpieUsageIngestor: Sendable {
    public static let defaultUsagePath = "~/.config/magpie/usage.jsonl"
    public static let defaultArchiveDirectory = "~/.config/magpie/usage-archive"

    private let fileAccess: FileAccessing
    private let clock: ClockProviding
    private let usagePath: String
    private let archiveDirectory: String
    private let chunkSizeBytes: Int

    public init(
        fileAccess: FileAccessing = LocalFileAccessor(),
        clock: ClockProviding = SystemClock(),
        usagePath: String = defaultUsagePath,
        archiveDirectory: String = defaultArchiveDirectory,
        chunkSizeBytes: Int = 4 * 1024 * 1024
    ) {
        self.fileAccess = fileAccess
        self.clock = clock
        self.usagePath = usagePath
        self.archiveDirectory = archiveDirectory
        self.chunkSizeBytes = max(64 * 1024, chunkSizeBytes)
    }

    public func ingestIncremental(
        into store: UsageHistoryStore,
        pricing: MagpiePricingCatalog,
        calendar: Calendar = .current
    ) async throws -> IngestResult {
        let resolvedPath = fileAccess.expandPath(usagePath)
        let resolvedArchiveDir = fileAccess.expandPath(archiveDirectory)
        let archivePaths: [String] = {
            // Only scan archives when using the real archive dir alongside usage.jsonl
            // (custom unit-test paths without archives naturally return []).
            let entries = fileAccess.listDirectory(atPath: resolvedArchiveDir)
                .filter { $0.hasSuffix(".jsonl.gz") && !$0.contains("/") && !$0.hasPrefix(".") }
                .sorted()
            return entries.map { resolvedArchiveDir + "/" + $0 }
        }()

        let hasLiveFile = fileAccess.fileExists(atPath: resolvedPath)
        let liveMeta = hasLiveFile ? fileAccess.fileMetadata(atPath: resolvedPath) : nil
        guard liveMeta != nil || !archivePaths.isEmpty else {
            return IngestResult(
                sourceAvailable: false,
                linesProcessed: 0,
                totalIngestedRecords: 0,
                didResetCursor: false
            )
        }

        // Check whether any archive is new/changed or usage.jsonl rotated/truncated.
        var didReset = false
        var startOffset: UInt64 = 0
        var runningTotalRecords = 0
        var archiveRecordsAlreadyIngested = 0
        var archivesNeedRebuild = false

        for archivePath in archivePaths {
            guard let aMeta = fileAccess.fileMetadata(atPath: archivePath) else { continue }
            if let existing = await store.cursor(forSourcePath: archivePath),
               existing.inode == aMeta.inode && existing.byteOffset == aMeta.size {
                archiveRecordsAlreadyIngested += existing.ingestedRecords
            } else {
                archivesNeedRebuild = true
            }
        }

        if let meta = liveMeta, let existing = await store.cursor(forSourcePath: resolvedPath) {
            if existing.inode == meta.inode && meta.size >= existing.byteOffset {
                startOffset = existing.byteOffset
                runningTotalRecords = existing.ingestedRecords
            } else {
                didReset = true
                startOffset = 0
                runningTotalRecords = 0
            }
        }

        if archivesNeedRebuild {
            didReset = true
            startOffset = 0
            runningTotalRecords = 0
        }

        let liveAlreadyUpToDate = liveMeta.map { startOffset >= $0.size } ?? true
        if !didReset && liveAlreadyUpToDate {
            return IngestResult(
                sourceAvailable: true,
                linesProcessed: 0,
                totalIngestedRecords: archiveRecordsAlreadyIngested + runningTotalRecords,
                didResetCursor: false
            )
        }

        let decoder = JSONDecoder()
        var totalLinesProcessed = 0
        var needsTableReset = didReset
        var archiveRunningTotal = archiveRecordsAlreadyIngested

        if didReset && !archivePaths.isEmpty {
            archiveRunningTotal = 0
            for archivePath in archivePaths {
                guard let aMeta = fileAccess.fileMetadata(atPath: archivePath),
                      let rawCompressed = try? fileAccess.readData(atPath: archivePath),
                      let decompressed = GzipDecompressor.decompress(rawCompressed, maxOutputBytes: 256 * 1024 * 1024) else {
                    continue
                }
                let count = try await ingestBuffer(
                    decompressed,
                    sourcePath: archivePath,
                    inode: aMeta.inode,
                    fileSize: aMeta.size,
                    decoder: decoder,
                    pricing: pricing,
                    calendar: calendar,
                    store: store,
                    needsTableReset: &needsTableReset
                )
                totalLinesProcessed += count
                archiveRunningTotal += count
            }
        }

        guard let meta = liveMeta else {
            return IngestResult(
                sourceAvailable: true,
                linesProcessed: totalLinesProcessed,
                totalIngestedRecords: archiveRunningTotal,
                didResetCursor: didReset
            )
        }

        var currentOffset = startOffset

        while currentOffset < meta.size {
            let remaining = meta.size - currentOffset
            let toRead = Int(min(UInt64(chunkSizeBytes), remaining))
            let chunk = try fileAccess.readChunk(atPath: resolvedPath, offset: currentOffset, maxBytes: toRead)
            guard !chunk.isEmpty else { break }

            // Only consume up to the last newline so partial lines currently being flushed are deferred.
            guard let lastNewline = chunk.lastIndex(of: 0x0A) else {
                // If we reached EOF and there's no trailing newline, wait unless chunk is huge.
                if currentOffset + UInt64(chunk.count) >= meta.size && chunk.count < chunkSizeBytes {
                    break
                }
                // Advance past a malformed oversized line without newline.
                currentOffset += UInt64(chunk.count)
                break
            }

            let consumableEnd = chunk.index(after: lastNewline)
            let consumableSlice = chunk[chunk.startIndex..<consumableEnd]

            var hourlyDeltas: [HourlyUsageDeltaKey: HourlyUsageDeltaValue] = [:]
            var sessionDeltas: [SessionDailyDeltaKey: SessionDailyDeltaValue] = [:]
            var sessionTopModelCost: [SessionDailyDeltaKey: (model: String, cost: Double)] = [:]
            var chunkLines = 0

            var lineStart = consumableSlice.startIndex
            while lineStart < consumableSlice.endIndex {
                let lineEnd = consumableSlice[lineStart...].firstIndex(of: 0x0A) ?? consumableSlice.endIndex
                let lineData = consumableSlice[lineStart..<lineEnd]
                lineStart = lineEnd < consumableSlice.endIndex ? consumableSlice.index(after: lineEnd) : consumableSlice.endIndex

                guard !lineData.isEmpty else { continue }
                guard let record = try? decoder.decode(MagpieUsageLine.self, from: Data(lineData)),
                      let timestamp = FastRFC3339Parser.parse(record.t) else {
                    continue
                }

                // Skip non-LLM utility records (MCP tool executions, web searches, health/model probes).
                if Self.isNonLLMRecord(record) {
                    continue
                }

                chunkLines += 1
                let provider = normalizedDimension(record.provider, fallback: "路由拦截")
                let agent = normalizedDimension(record.agent, fallback: "other")
                let accountLabel = AccountLabelSanitizer.sanitize(provider: provider, rawAccount: record.providerAccount)
                let rawModel = nonEmpty(record.served) ?? nonEmpty(record.model) ?? nonEmpty(record.req)
                let canonicalModel = rawModel == nil ? "未匹配模型" : ModelNormalizer.normalize(rawModel)

                let inTok = max(0, record.input ?? 0)
                let outTok = max(0, record.output ?? 0)
                let cacheReadTok = max(0, record.cacheRead ?? 0)
                let cacheWrite5m = max(0, record.cacheWrite ?? 0)
                let cacheWrite1h = max(0, record.cacheWrite1h ?? 0)
                let totalCacheWrite = cacheWrite5m + cacheWrite1h
                let reasoningTok = max(0, record.reasoning ?? 0)

                let isError = (record.status ?? 200) >= 400
                    || !(record.err?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
                    || (record.rejected == true)

                let priceSpec = pricing.price(forModel: rawModel, provider: provider)
                let costUSD = priceSpec?.costUSD(
                    input: inTok,
                    output: outTok,
                    cacheRead: cacheReadTok,
                    cacheWrite: cacheWrite5m,
                    cacheWrite1h: cacheWrite1h,
                    reasoning: reasoningTok
                ) ?? 0.0
                let cacheSavingsUSD = priceSpec?.cacheSavingsUSD(
                    input: inTok,
                    cacheRead: cacheReadTok,
                    cacheWrite: cacheWrite5m,
                    cacheWrite1h: cacheWrite1h
                ) ?? 0.0
                let totalTokens = inTok + max(outTok, reasoningTok) + cacheReadTok + totalCacheWrite
                let isPriced = (priceSpec != nil) || (isError && totalTokens == 0)

                let tsEpoch = timestamp.timeIntervalSince1970
                let hourEpoch = Int64(floor(tsEpoch / 3600.0)) * 3600

                let hourlyKey = HourlyUsageDeltaKey(
                    hourEpoch: hourEpoch,
                    provider: provider,
                    accountLabel: accountLabel,
                    agent: agent,
                    model: canonicalModel
                )
                var hVal = hourlyDeltas[hourlyKey] ?? HourlyUsageDeltaValue()
                hVal.calls += 1
                if isError { hVal.errorCalls += 1 }
                hVal.inputTokens += inTok
                hVal.outputTokens += outTok
                hVal.cacheReadTokens += cacheReadTok
                hVal.cacheWriteTokens += totalCacheWrite
                hVal.reasoningTokens += reasoningTok
                hVal.costUSD += costUSD
                hVal.cacheSavingsUSD += cacheSavingsUSD
                if isPriced { hVal.pricedCalls += 1 }
                if let ms = record.ms, ms >= 0 {
                    hVal.latencyMsSum += Int64(ms)
                    hVal.latencyCount += 1
                }
                if let ttft = record.ttftMs, ttft >= 0 {
                    hVal.ttftMsSum += Int64(ttft)
                    hVal.ttftCount += 1
                }
                hourlyDeltas[hourlyKey] = hVal

                if let sessionID = nonEmpty(record.session) ?? nonEmpty(record.nativeSession) {
                    let dayStart = calendar.startOfDay(for: timestamp)
                    let dayEpoch = Int64(dayStart.timeIntervalSince1970)
                    let sessionKey = SessionDailyDeltaKey(dayEpoch: dayEpoch, sessionID: sessionID)
                    var sVal = sessionDeltas[sessionKey] ?? SessionDailyDeltaValue(
                        agent: agent,
                        provider: provider,
                        primaryModel: canonicalModel,
                        startedAt: tsEpoch,
                        lastActivityAt: tsEpoch
                    )
                    sVal.startedAt = min(sVal.startedAt, tsEpoch)
                    sVal.lastActivityAt = max(sVal.lastActivityAt, tsEpoch)
                    sVal.calls += 1
                    if isError { sVal.errorCalls += 1 }
                    sVal.inputTokens += inTok
                    sVal.outputTokens += outTok
                    sVal.cacheReadTokens += cacheReadTok
                    sVal.cacheWriteTokens += totalCacheWrite
                    sVal.reasoningTokens += reasoningTok
                    sVal.costUSD += costUSD
                    sVal.cacheSavingsUSD += cacheSavingsUSD
                    if isPriced { sVal.pricedCalls += 1 }

                    let prevTop = sessionTopModelCost[sessionKey]
                    if prevTop == nil || costUSD >= prevTop!.cost {
                        sessionTopModelCost[sessionKey] = (canonicalModel, costUSD)
                        sVal.primaryModel = canonicalModel
                        sVal.provider = provider
                        sVal.agent = agent
                    }
                    sessionDeltas[sessionKey] = sVal
                }
            }

            currentOffset += UInt64(consumableSlice.count)
            totalLinesProcessed += chunkLines
            runningTotalRecords += chunkLines

            let nextCursor = IngestCursor(
                sourcePath: resolvedPath,
                inode: meta.inode,
                byteOffset: currentOffset,
                fileSize: meta.size,
                ingestedRecords: runningTotalRecords,
                updatedAt: clock.now()
            )

            try await store.applyUsageBatch(
                hourlyDeltas: hourlyDeltas,
                sessionDeltas: sessionDeltas,
                cursor: nextCursor,
                resetUsageTables: needsTableReset
            )
            needsTableReset = false
        }

        return IngestResult(
            sourceAvailable: true,
            linesProcessed: totalLinesProcessed,
            totalIngestedRecords: archiveRunningTotal + runningTotalRecords,
            didResetCursor: didReset
        )
    }

    private func ingestBuffer(
        _ buffer: Data,
        sourcePath: String,
        inode: UInt64,
        fileSize: UInt64,
        decoder: JSONDecoder,
        pricing: MagpiePricingCatalog,
        calendar: Calendar,
        store: UsageHistoryStore,
        needsTableReset: inout Bool
    ) async throws -> Int {
        var hourlyDeltas: [HourlyUsageDeltaKey: HourlyUsageDeltaValue] = [:]
        var sessionDeltas: [SessionDailyDeltaKey: SessionDailyDeltaValue] = [:]
        var sessionTopModelCost: [SessionDailyDeltaKey: (model: String, cost: Double)] = [:]
        var fileLines = 0

        var lineStart = buffer.startIndex
        while lineStart < buffer.endIndex {
            let lineEnd = buffer[lineStart...].firstIndex(of: 0x0A) ?? buffer.endIndex
            let lineData = buffer[lineStart..<lineEnd]
            lineStart = lineEnd < buffer.endIndex ? buffer.index(after: lineEnd) : buffer.endIndex

            guard !lineData.isEmpty else { continue }
            guard let record = try? decoder.decode(MagpieUsageLine.self, from: Data(lineData)),
                  let timestamp = FastRFC3339Parser.parse(record.t) else {
                continue
            }
            if Self.isNonLLMRecord(record) {
                continue
            }

            fileLines += 1
            let provider = normalizedDimension(record.provider, fallback: "路由拦截")
            let agent = normalizedDimension(record.agent, fallback: "other")
            let accountLabel = AccountLabelSanitizer.sanitize(provider: provider, rawAccount: record.providerAccount)
            let rawModel = nonEmpty(record.served) ?? nonEmpty(record.model) ?? nonEmpty(record.req)
            let canonicalModel = rawModel == nil ? "未匹配模型" : ModelNormalizer.normalize(rawModel)

            let inTok = max(0, record.input ?? 0)
            let outTok = max(0, record.output ?? 0)
            let cacheReadTok = max(0, record.cacheRead ?? 0)
            let cacheWrite5m = max(0, record.cacheWrite ?? 0)
            let cacheWrite1h = max(0, record.cacheWrite1h ?? 0)
            let totalCacheWrite = cacheWrite5m + cacheWrite1h
            let reasoningTok = max(0, record.reasoning ?? 0)

            let isError = (record.status ?? 200) >= 400
                || !(record.err?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
                || (record.rejected == true)

            let priceSpec = pricing.price(forModel: rawModel, provider: provider)
            let costUSD = priceSpec?.costUSD(
                input: inTok,
                output: outTok,
                cacheRead: cacheReadTok,
                cacheWrite: cacheWrite5m,
                cacheWrite1h: cacheWrite1h,
                reasoning: reasoningTok
            ) ?? 0.0
            let cacheSavingsUSD = priceSpec?.cacheSavingsUSD(
                input: inTok,
                cacheRead: cacheReadTok,
                cacheWrite: cacheWrite5m,
                cacheWrite1h: cacheWrite1h
            ) ?? 0.0
            let totalTokens = inTok + max(outTok, reasoningTok) + cacheReadTok + totalCacheWrite
            let isPriced = (priceSpec != nil) || (isError && totalTokens == 0)

            let tsEpoch = timestamp.timeIntervalSince1970
            let hourEpoch = Int64(floor(tsEpoch / 3600.0)) * 3600

            let hourlyKey = HourlyUsageDeltaKey(
                hourEpoch: hourEpoch,
                provider: provider,
                accountLabel: accountLabel,
                agent: agent,
                model: canonicalModel
            )
            var hVal = hourlyDeltas[hourlyKey] ?? HourlyUsageDeltaValue()
            hVal.calls += 1
            if isError { hVal.errorCalls += 1 }
            hVal.inputTokens += inTok
            hVal.outputTokens += outTok
            hVal.cacheReadTokens += cacheReadTok
            hVal.cacheWriteTokens += totalCacheWrite
            hVal.reasoningTokens += reasoningTok
            hVal.costUSD += costUSD
            hVal.cacheSavingsUSD += cacheSavingsUSD
            if isPriced { hVal.pricedCalls += 1 }
            if let ms = record.ms, ms >= 0 {
                hVal.latencyMsSum += Int64(ms)
                hVal.latencyCount += 1
            }
            if let ttft = record.ttftMs, ttft >= 0 {
                hVal.ttftMsSum += Int64(ttft)
                hVal.ttftCount += 1
            }
            hourlyDeltas[hourlyKey] = hVal

            if let sessionID = nonEmpty(record.session) ?? nonEmpty(record.nativeSession) {
                let dayStart = calendar.startOfDay(for: timestamp)
                let dayEpoch = Int64(dayStart.timeIntervalSince1970)
                let sessionKey = SessionDailyDeltaKey(dayEpoch: dayEpoch, sessionID: sessionID)
                var sVal = sessionDeltas[sessionKey] ?? SessionDailyDeltaValue(
                    agent: agent,
                    provider: provider,
                    primaryModel: canonicalModel,
                    startedAt: tsEpoch,
                    lastActivityAt: tsEpoch
                )
                sVal.startedAt = min(sVal.startedAt, tsEpoch)
                sVal.lastActivityAt = max(sVal.lastActivityAt, tsEpoch)
                sVal.calls += 1
                if isError { sVal.errorCalls += 1 }
                sVal.inputTokens += inTok
                sVal.outputTokens += outTok
                sVal.cacheReadTokens += cacheReadTok
                sVal.cacheWriteTokens += totalCacheWrite
                sVal.reasoningTokens += reasoningTok
                sVal.costUSD += costUSD
                sVal.cacheSavingsUSD += cacheSavingsUSD
                if isPriced { sVal.pricedCalls += 1 }

                let prevTop = sessionTopModelCost[sessionKey]
                if prevTop == nil || costUSD >= prevTop!.cost {
                    sessionTopModelCost[sessionKey] = (canonicalModel, costUSD)
                    sVal.primaryModel = canonicalModel
                    sVal.provider = provider
                    sVal.agent = agent
                }
                sessionDeltas[sessionKey] = sVal
            }
        }

        let archiveCursor = IngestCursor(
            sourcePath: sourcePath,
            inode: inode,
            byteOffset: fileSize,
            fileSize: fileSize,
            ingestedRecords: fileLines,
            updatedAt: clock.now()
        )
        try await store.applyUsageBatch(
            hourlyDeltas: hourlyDeltas,
            sessionDeltas: sessionDeltas,
            cursor: archiveCursor,
            resetUsageTables: needsTableReset
        )
        needsTableReset = false
        return fileLines
    }

    private func nonEmpty(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    private func normalizedDimension(_ raw: String?, fallback: String) -> String {
        nonEmpty(raw) ?? fallback
    }

    private static let nonLLMKinds: Set<String> = [
        "mcp", "web_search", "model_list", "provider_test", "api_detect"
    ]

    private static func isNonLLMRecord(_ record: MagpieUsageLine) -> Bool {
        if let op = record.operation?.lowercased(), op == "execute_tool" {
            return true
        }
        if let kind = record.kind?.lowercased(), nonLLMKinds.contains(kind) {
            return true
        }
        if let ep = record.ep?.lowercased(), ep.hasPrefix("/mcp/") {
            return true
        }
        return false
    }
}

/// Fast, zero-formatter RFC3339 timestamp parser (`YYYY-MM-DDTHH:MM:SS(.frac)(Z|+HH:MM|-HH:MM)`).
enum FastRFC3339Parser {
    static func parse(_ raw: String?) -> Date? {
        guard let raw else { return nil }
        let bytes = Array(raw.utf8)
        guard bytes.count >= 20 else { return nil }
        guard bytes[4] == 0x2D, bytes[7] == 0x2D, (bytes[10] == 0x54 || bytes[10] == 0x20),
              bytes[13] == 0x3A, bytes[16] == 0x3A else {
            return nil
        }

        guard let year = parseDigits(bytes, 0, 4),
              let month = parseDigits(bytes, 5, 2),
              let day = parseDigits(bytes, 8, 2),
              let hour = parseDigits(bytes, 11, 2),
              let minute = parseDigits(bytes, 14, 2),
              let second = parseDigits(bytes, 17, 2) else {
            return nil
        }

        var idx = 19
        var fractionalSeconds = 0.0
        if idx < bytes.count && bytes[idx] == 0x2E { // '.'
            idx += 1
            var scale = 0.1
            while idx < bytes.count && bytes[idx] >= 0x30 && bytes[idx] <= 0x39 {
                fractionalSeconds += Double(bytes[idx] - 0x30) * scale
                scale *= 0.1
                idx += 1
            }
        }

        var tzOffsetSeconds = 0
        if idx < bytes.count {
            let tzChar = bytes[idx]
            if tzChar == 0x5A || tzChar == 0x7A { // 'Z' or 'z'
                tzOffsetSeconds = 0
            } else if tzChar == 0x2B || tzChar == 0x2D { // '+' or '-'
                guard idx + 5 < bytes.count,
                      let tzH = parseDigits(bytes, idx + 1, 2) else {
                    return nil
                }
                let tzM: Int
                if bytes[idx + 3] == 0x3A { // "+08:00"
                    guard let m = parseDigits(bytes, idx + 4, 2) else { return nil }
                    tzM = m
                } else {
                    guard let m = parseDigits(bytes, idx + 3, 2) else { return nil }
                    tzM = m
                }
                let sign = tzChar == 0x2B ? 1 : -1
                tzOffsetSeconds = sign * (tzH * 3600 + tzM * 60)
            } else {
                return nil
            }
        }

        var tmVal = tm()
        tmVal.tm_year = Int32(year - 1900)
        tmVal.tm_mon = Int32(month - 1)
        tmVal.tm_mday = Int32(day)
        tmVal.tm_hour = Int32(hour)
        tmVal.tm_min = Int32(minute)
        tmVal.tm_sec = Int32(second)

        let utcSeconds = timegm(&tmVal)
        let epoch = Double(utcSeconds - tzOffsetSeconds) + fractionalSeconds
        return Date(timeIntervalSince1970: epoch)
    }

    private static func parseDigits(_ bytes: [UInt8], _ start: Int, _ count: Int) -> Int? {
        guard start + count <= bytes.count else { return nil }
        var value = 0
        for i in start..<(start + count) {
            let b = bytes[i]
            guard b >= 0x30 && b <= 0x39 else { return nil }
            value = value * 10 + Int(b - 0x30)
        }
        return value
    }
}
