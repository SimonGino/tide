import Foundation

public enum AntigravityTranscriptRoot: Equatable, Sendable {
    case directBrain(String)
    case t3Providers(String)
    case orcaSessions(String)
}

/// Decode only billing fields. In particular, never persist prompts, error text or profile paths.
private struct TranscriptStep: Decodable {
    let created_at: String?
    let source, type, status, error, model: String?
    let input_tokens, output_tokens, cache_read_tokens, cache_write_tokens, reasoning_tokens: Int32?
}

struct TranscriptUsage {
    static let agent = "agy"
    static let provider = "agy-tui"
    static let account = "默认"
    let timestamp: Date
    let model: String
    let effort: String?
    let totals: UsageTotals
}

public struct AntigravityTranscriptIngestor: Sendable {
    public static let defaultRoots: [AntigravityTranscriptRoot] = [
        .directBrain("~/.gemini/antigravity-cli/brain"),
        .directBrain("~/.gemini/antigravity/brain"),
        .t3Providers("~/.t3/userdata/providers/antigravity"),
        .orcaSessions("~/Library/Application Support/orca/agy-sessions")
    ]

    private let fileAccess: FileAccessing
    private let clock: ClockProviding
    let roots: [AntigravityTranscriptRoot]
    private let chunkSizeBytes: Int

    public init(
        fileAccess: FileAccessing = LocalFileAccessor(), clock: ClockProviding = SystemClock(),
        roots: [AntigravityTranscriptRoot] = defaultRoots, chunkSizeBytes: Int = 1024 * 1024
    ) {
        self.fileAccess = fileAccess
        self.clock = clock
        self.roots = roots
        self.chunkSizeBytes = max(1, chunkSizeBytes)
    }

    private static func safeIdentifier(_ name: String) -> Bool {
        !name.isEmpty && name.utf8.count <= 128 && !name.hasPrefix(".") &&
            name.utf8.allSatisfy { byte in
                switch byte {
                case 48...57, 65...90, 97...122, 45, 46, 95: true // ASCII letters, numbers, - . _
                default: false
                }
            } && MagpieLog.display(name) == name
    }

    public func discoverTranscriptFiles() -> [(sessionID: String, path: String)] {
        func entries(_ root: String) -> [String] {
            fileAccess.listDirectory(atPath: root).filter {
                !$0.isEmpty && !$0.hasPrefix(".") && !$0.contains("/") && !$0.utf8.contains(0)
            }.sorted()
        }
        var files: [(sessionID: String, path: String)] = []
        var seen = Set<String>()
        for root in roots {
            let brains: [String]
            switch root {
            case .directBrain(let path): brains = [fileAccess.expandPath(path)]
            case .t3Providers(let path):
                let base = fileAccess.expandPath(path)
                brains = entries(base).map { "\(base)/\($0)/antigravity-acp/brain" }
            case .orcaSessions(let path):
                let base = fileAccess.expandPath(path)
                brains = entries(base).map { "\(base)/\($0)/brain" }
            }
            for brain in brains {
                for id in entries(brain) where !seen.contains(id) && Self.safeIdentifier(id) {
                    let logs = "\(brain)/\(id)/.system_generated/logs"
                    let compact = logs + "/transcript.jsonl"
                    let full = logs + "/transcript_full.jsonl"
                    guard let path = [compact, full].first(where: { fileAccess.fileExists(atPath: $0) }) else { continue }
                    seen.insert(id)
                    files.append((id, path))
                }
            }
        }
        return files
    }

    public func ingestIncremental(
        into store: UsageHistoryStore, pricing: MagpiePricingCatalog, calendar: Calendar = .current
    ) async throws -> IngestResult {
        do {
            return try await ingestPass(into: store, pricing: pricing, calendar: calendar)
        } catch is StaleIngestCursor {
            // Retry once from the winning writer's cursors, never replay stale deltas.
            return try await ingestPass(into: store, pricing: pricing, calendar: calendar)
        }
    }

    private func ingestPass(
        into store: UsageHistoryStore, pricing: MagpiePricingCatalog, calendar: Calendar
    ) async throws -> IngestResult {
        let files = discoverTranscriptFiles()
        let existing = await store.allCursors()
        var updates: [IngestCursor] = []
        var replacements: [String] = []
        var batch = TranscriptBatch()
        var total = 0, processed = 0
        for file in files {
            guard let meta = fileAccess.fileMetadata(atPath: file.path) else { continue }
            // One stable, path-free key even when a session moves between hosts or log formats.
            let session = "agy:" + file.sessionID
            let previous = existing[session]
            let cursor = previous.flatMap { $0.inode == meta.inode && $0.byteOffset <= meta.size ? $0 : nil }
            if let cursor, cursor.byteOffset == meta.size {
                total += cursor.ingestedRecords
                continue
            }
            let start = cursor?.byteOffset ?? 0
            var lastModel = cursor?.lastSeenModel
            var count = 0
            let end = scan(path: file.path, metadata: meta, from: start, lastModel: &lastModel, pricing: pricing) { _, usage in
                batch.add(usage, session: session, calendar: calendar)
                count += 1
            }
            // On a read failure retain the old cursor; never discard history for an unreadable file.
            if end == start && meta.size > start {
                total += previous?.ingestedRecords ?? 0
                continue
            }
            if previous != nil && cursor == nil { replacements.append(session) }
            let records = (cursor?.ingestedRecords ?? 0) + count
            processed += count
            total += records
            updates.append(IngestCursor(sourcePath: session, inode: meta.inode, byteOffset: end,
                                        fileSize: meta.size, ingestedRecords: records, updatedAt: clock.now(),
                                        lastSeenModel: lastModel))
        }
        if !updates.isEmpty {
            try await store.applyUsageBatch(hourlyDeltas: batch.hourly, sessionDeltas: batch.daily,
                                            cursors: updates, replacingTranscriptSessions: replacements,
                                            expectedCursors: existing)
        }
        return IngestResult(sourceAvailable: !files.isEmpty, linesProcessed: processed,
                            totalIngestedRecords: total, didResetCursor: false)
    }

    /// Stream complete records, including lines spanning chunks. Return the byte after the
    /// last newline only, so an in-progress write is retried on the next pass.
    @discardableResult
    func scan(path: String, metadata: FileMetadata, from start: UInt64, lastModel: inout String?,
              pricing: MagpiePricingCatalog, visit: (UInt64, TranscriptUsage) -> Void) -> UInt64 {
        let decoder = JSONDecoder()
        var offset = start, lineStart = start
        var pending = Data()
        let maxLine = 32 * 1024 * 1024
        while offset < metadata.size {
            let didRead = autoreleasepool {
                let size = Int(min(UInt64(chunkSizeBytes), metadata.size - offset))
                guard let chunk = try? fileAccess.readRegularChunk(atPath: path, inode: metadata.inode,
                                                                  offset: offset, maxBytes: size), !chunk.isEmpty else { return false }
                var index = chunk.startIndex
                while index < chunk.endIndex {
                    let end = chunk[index...].firstIndex(of: 10) ?? chunk.endIndex
                    let next = offset + UInt64(end - chunk.startIndex)
                    if next - lineStart <= maxLine {
                        if end == chunk.endIndex || !pending.isEmpty { pending.append(chunk[index..<end]) }
                        if end < chunk.endIndex, next > lineStart,
                           let step = try? decoder.decode(TranscriptStep.self, from: pending.isEmpty ? chunk[index..<end] : pending),
                           let usage = Self.usage(step, lastModel: &lastModel, pricing: pricing) {
                            visit(lineStart, usage)
                        }
                    }
                    guard end < chunk.endIndex else { break }
                    pending.removeAll(keepingCapacity: true)
                    index = end + 1
                    lineStart = next + 1
                }
                offset += UInt64(chunk.count)
                return true
            }
            if !didRead { break }
        }
        return lineStart
    }

    private static func usage(_ step: TranscriptStep, lastModel: inout String?, pricing: MagpiePricingCatalog) -> TranscriptUsage? {
        guard let time = FastRFC3339Parser.parse(step.created_at) else { return nil }
        let error = step.status?.uppercased() == "ERROR" || !(step.error?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let input = max(0, Int(step.input_tokens ?? 0)), output = max(0, Int(step.output_tokens ?? 0))
        let read = max(0, Int(step.cache_read_tokens ?? 0)), write = max(0, Int(step.cache_write_tokens ?? 0))
        let reasoning = max(0, Int(step.reasoning_tokens ?? 0))
        let hasTokens = input + output + read + write + reasoning > 0
        // MODEL also emits GENERIC tool failures, which are not failed model requests.
        let failedPlanner = error && step.source?.uppercased() == "MODEL" && step.type?.uppercased() == "PLANNER_RESPONSE"
        guard hasTokens || failedPlanner else { return nil }

        var effort: String?
        if let raw = step.model?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            let parts = ModelNormalizer.stripTrailingEffortSuffix(raw)
            // Keep the raw suffix-free ID for pricing, but never persist a local path or account.
            let identifier = safeIdentifier(parts.model) ? parts.model : ModelNormalizer.normalize(parts.model)
            lastModel = safeIdentifier(identifier) ? identifier : nil
            effort = parts.effort
        }
        let model = lastModel.map(ModelNormalizer.normalize) ?? "未匹配模型"
        let price = pricing.price(forModel: lastModel, provider: TranscriptUsage.provider)
        let totals = UsageTotals(
            calls: 1, errorCalls: error ? 1 : 0, inputTokens: input, outputTokens: output,
            cacheReadTokens: read, cacheWriteTokens: write, reasoningTokens: reasoning,
            costUSD: price?.costUSD(input: input, output: output, cacheRead: read, cacheWrite: write, reasoning: reasoning) ?? 0,
            cacheSavingsUSD: price?.cacheSavingsUSD(input: input, cacheRead: read, cacheWrite: write) ?? 0,
            pricedCalls: price != nil || !hasTokens ? 1 : 0
        )
        return TranscriptUsage(timestamp: time, model: model, effort: effort, totals: totals)
    }
}

private struct TranscriptBatch {
    var hourly: [HourlyUsageDeltaKey: HourlyUsageDeltaValue] = [:]
    var daily: [SessionDailyDeltaKey: SessionDailyDeltaValue] = [:]
    private var topCost: [SessionDailyDeltaKey: Double] = [:]

    mutating func add(_ usage: TranscriptUsage, session: String, calendar: Calendar) {
        let epoch = usage.timestamp.timeIntervalSince1970
        let h = HourlyUsageDeltaKey(hourEpoch: Int64(floor(epoch / 3600)) * 3600, provider: TranscriptUsage.provider,
                                    accountLabel: TranscriptUsage.account, agent: TranscriptUsage.agent,
                                    model: usage.model, transcriptSession: session)
        let day = Int64(calendar.startOfDay(for: usage.timestamp).timeIntervalSince1970)
        let d = SessionDailyDeltaKey(dayEpoch: day, sessionID: session)
        var hour = hourly[h] ?? HourlyUsageDeltaValue()
        var rank = daily[d] ?? SessionDailyDeltaValue(agent: TranscriptUsage.agent, provider: TranscriptUsage.provider,
                                                    primaryModel: usage.model, startedAt: epoch, lastActivityAt: epoch)
        rank.startedAt = min(rank.startedAt, epoch)
        rank.lastActivityAt = max(rank.lastActivityAt, epoch)
        let totals = usage.totals
        if totals.costUSD >= topCost[d, default: 0] {
            topCost[d] = totals.costUSD
            rank.primaryModel = usage.model
        }
        hour.calls += 1
        rank.calls += 1
        hour.errorCalls += totals.errorCalls
        rank.errorCalls += totals.errorCalls
        hour.inputTokens += totals.inputTokens
        rank.inputTokens += totals.inputTokens
        hour.outputTokens += totals.outputTokens
        rank.outputTokens += totals.outputTokens
        hour.cacheReadTokens += totals.cacheReadTokens
        rank.cacheReadTokens += totals.cacheReadTokens
        hour.cacheWriteTokens += totals.cacheWriteTokens
        rank.cacheWriteTokens += totals.cacheWriteTokens
        hour.reasoningTokens += totals.reasoningTokens
        rank.reasoningTokens += totals.reasoningTokens
        hour.costUSD += totals.costUSD
        rank.costUSD += totals.costUSD
        hour.cacheSavingsUSD += totals.cacheSavingsUSD
        rank.cacheSavingsUSD += totals.cacheSavingsUSD
        hour.pricedCalls += totals.pricedCalls
        rank.pricedCalls += totals.pricedCalls
        hourly[h] = hour
        daily[d] = rank
    }
}
