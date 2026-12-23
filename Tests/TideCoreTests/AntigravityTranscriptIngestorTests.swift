import Foundation
import SQLite3
import Testing
@testable import TideCore

private struct TranscriptClock: ClockProviding {
    func now() -> Date { FastRFC3339Parser.parse("2026-12-04T10:35:00Z")! }
}

private final class TranscriptFiles: FileAccessing, @unchecked Sendable {
    private let lock = NSLock()
    private var files: [String: (data: Data, metadata: FileMetadata)] = [:]
    private var reads: [String: [UInt64]] = [:]
    private var unreadable = Set<String>()

    func put(_ path: String, _ text: String, inode: UInt64 = 1, modified: Date? = nil, readable: Bool = true) {
        let data = Data(text.utf8)
        lock.withLock {
            files[path] = (data, FileMetadata(inode: inode, size: UInt64(data.count), modifiedAt: modified))
            if !readable { unreadable.insert(path) }
        }
    }
    func remove(_ path: String) {
        lock.withLock { files[path] = nil }
    }
    func offsets(_ path: String) -> [UInt64] { lock.withLock { reads[path] ?? [] } }
    func listDirectory(atPath path: String) -> [String] {
        let prefix = path + "/"
        return lock.withLock {
            let names = files.keys.filter { $0.hasPrefix(prefix) }.compactMap { $0.dropFirst(prefix.count).split(separator: "/").first.map(String.init) }
            return Set(names).sorted() + [".", "..", "../escape", "nested/fake"]
        }
    }
    func expandPath(_ path: String) -> String { path }
    func isExecutableFile(atPath path: String) -> Bool { false }
    func fileExists(atPath path: String) -> Bool { lock.withLock { files[path] != nil } }
    func fileMetadata(atPath path: String) -> FileMetadata? { lock.withLock { files[path]?.metadata } }
    func readChunk(atPath path: String, offset: UInt64, maxBytes: Int) throws -> Data {
        try lock.withLock {
            reads[path, default: []].append(offset)
            guard let file = files[path], !unreadable.contains(path) else { throw CocoaError(.fileReadNoPermission) }
            return Data(file.data.dropFirst(Int(offset)).prefix(maxBytes))
        }
    }
    func readData(atPath path: String) throws -> Data { try readChunk(atPath: path, offset: 0, maxBytes: .max) }
    func writeDataAtomically(_ data: Data, toPath path: String) throws { Issue.record("Unexpected write") }
}

private let direct = "/private/brain"
private let roots: [AntigravityTranscriptRoot] = [.directBrain(direct), .t3Providers("/t3"), .orcaSessions("/orca")]
private func log(_ id: String, brain: String = direct, full: Bool = false) -> String {
    "\(brain)/\(id)/.system_generated/logs/transcript\(full ? "_full" : "").jsonl"
}
private let turn = #"{"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-12-04T10:15:00Z","model":"gemini-4-neon-xhigh","input_tokens":1000,"cache_read_tokens":2000,"output_tokens":300,"cache_write_tokens":50,"reasoning_tokens":400}"# + "\n"
private let checkpoint = #"{"source":"SYSTEM","type":"CHECKPOINT","created_at":"2026-12-04T10:20:00Z","input_tokens":1000}"# + "\n"
private let errorTurn = #"{"source":"MODEL","status":"ERROR","created_at":"2026-12-04T10:25:00Z","error":"private@example.org /private/brain sk-sensitive","output_tokens":50}"# + "\n"
private let magpie = #"{"t":"2026-12-04T10:14:00Z","agent":"pi","provider":"google","model":"gemini-4-neon","in":1000,"session":"pi-test"}"# + "\n"
private let catalog = #"{"reseller":{"models":{"gemini-4-hydrogen":{"cost":{"input":99}}}},"google":{"models":{"gemini-4-neon":{"cost":{"input":3,"output":15,"cache_read":0.15}}}},"google-vertex":{"models":{"gemini-4-hydrogen":{"cost":{"input":1.5,"output":7.5,"cache_read":0.075}}}},"anthropic":{"models":{"claude-opus-5.5":{"cost":{"input":4,"output":20}}}}}"#
private func prices(_ files: TranscriptFiles) -> MagpiePricingCatalog {
    files.put(MagpiePricingCatalog.defaultModelsPath, catalog)
    return MagpiePricingCatalog.load(fileAccess: files)
}

private struct AnalyticsDatabaseFixture {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    var path: String { directory.appendingPathComponent("analytics.sqlite").path }
    func remove() { try? FileManager.default.removeItem(at: directory) }

    func schemaVersion(after sql: String = "") throws -> Int32 {
        var handle: OpaquePointer?
        let rc = sqlite3_open(path, &handle)
        defer { sqlite3_close(handle) }
        guard rc == SQLITE_OK, let handle else { throw UsageHistoryStoreError.openFailed("test database") }
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK,
              sqlite3_prepare_v2(handle, "PRAGMA user_version", -1, &statement, nil) == SQLITE_OK,
              sqlite3_step(statement) == SQLITE_ROW else {
            throw UsageHistoryStoreError.sqlFailed(String(cString: sqlite3_errmsg(handle)))
        }
        return sqlite3_column_int(statement, 0)
    }
}

@Suite("Local Antigravity transcript usage")
struct AntigravityTranscriptIngestorTests {
    @Test("A v4 database restamped by an older binary retains transcript ownership, cursors and quotas")
    func restampedDatabase() async throws {
        let database = AnalyticsDatabaseFixture()
        defer { database.remove() }
        let files = TranscriptFiles(), store = try UsageHistoryStore(databasePath: database.path)
        files.put(log("kept"), turn)
        let agy = AntigravityTranscriptIngestor(fileAccess: files, roots: roots)
        _ = try await agy.ingestIncremental(into: store, pricing: prices(files))
        let rows = await store.fetchHourlyRows(from: 0, to: .max)
        let cursors = await store.allCursors()
        #expect(rows.count == 1 && cursors["agy:kept"]?.lastSeenModel == "gemini-4-neon")
        let version = try database.schemaVersion(after: """
            INSERT INTO quota_snapshots(recorded_at, account_id, provider, alias, window_id, window_label, remaining_percent)
            VALUES(42, 'account', 'codex', 'test', 'week', 'weekly', 73);
            PRAGMA user_version = 3;
            """)
        #expect(version == 3)
        let reopened = try UsageHistoryStore(databasePath: database.path)
        #expect(try database.schemaVersion() == 4)
        #expect(await reopened.fetchHourlyRows(from: 0, to: .max) == rows)
        #expect(await reopened.allCursors() == cursors)
        let quotas = await reopened.fetchAllQuotaPoints(since: .distantPast)
        #expect(quotas.map { $0.point.remainingPercent } == [73])
        files.put(log("kept"), checkpoint, inode: 2)
        _ = try await agy.ingestIncremental(into: reopened, pricing: prices(files))
        #expect(await reopened.fetchHourlyRows(from: 0, to: .max).count == 1)
    }

    @Test("A v3 Magpie database migrates its aggregates and cursors before transcript ingestion")
    func legacyDatabase() async throws {
        let database = AnalyticsDatabaseFixture()
        defer { database.remove() }
        let files = TranscriptFiles(), store = try UsageHistoryStore(databasePath: database.path)
        let pricing = prices(files), reader = MagpieUsageIngestor(fileAccess: files)
        files.put(MagpieUsageIngestor.defaultUsagePath, magpie)
        _ = try await reader.ingestIncremental(into: store, pricing: pricing)
        let rows = await store.fetchHourlyRows(from: 0, to: .max)
        let cursors = await store.allCursors()
        #expect(rows.count == 1 && cursors.count == 1)
        let version = try database.schemaVersion(after: """
            ALTER TABLE ingest_cursors DROP COLUMN last_seen_model;
            CREATE TABLE old_hourly AS SELECT * FROM hourly_usage;
            ALTER TABLE old_hourly DROP COLUMN transcript_session;
            DROP TABLE hourly_usage;
            ALTER TABLE old_hourly RENAME TO hourly_usage;
            PRAGMA user_version = 3;
            """)
        #expect(version == 3)
        let reopened = try UsageHistoryStore(databasePath: database.path)
        #expect(try database.schemaVersion() == 4)
        #expect(await reopened.fetchHourlyRows(from: 0, to: .max) == rows)
        #expect(await reopened.allCursors() == cursors)
        files.put(MagpieUsageIngestor.defaultUsagePath, magpie + magpie)
        _ = try await reader.ingestIncremental(into: reopened, pricing: pricing)
        let updated = await reopened.fetchHourlyRows(from: 0, to: .max)
        #expect(updated.count == 1 && updated.first?.totals.calls == 2)
    }

    @Test("A stale writer cannot apply a transcript delta after another connection advances the cursor")
    func staleBatch() async throws {
        let database = AnalyticsDatabaseFixture()
        defer { database.remove() }
        let writer = try UsageHistoryStore(databasePath: database.path)
        let peer = try UsageHistoryStore(databasePath: database.path)
        let files = TranscriptFiles(), pricing = prices(files)
        let agy = AntigravityTranscriptIngestor(fileAccess: files, roots: roots)
        let key = HourlyUsageDeltaKey(hourEpoch: 0, provider: "agy-tui", accountLabel: "默认", agent: "agy",
                                      model: "gemini-4-neon", transcriptSession: "agy:a")
        var delta = HourlyUsageDeltaValue()
        delta.calls = 1
        for count in 1...2 {
            let snapshot = await peer.allCursors()
            files.put(log("a"), String(repeating: turn, count: count))
            _ = try await agy.ingestIncremental(into: writer, pricing: pricing)
            let committed = await writer.cursor(forSourcePath: "agy:a")
            let update = try #require(committed)
            #expect(update.ingestedRecords == count)
            do {
                try await peer.applyUsageBatch(hourlyDeltas: [key: delta], sessionDeltas: [:],
                                              cursors: [update], expectedCursors: snapshot)
                Issue.record("Stale batch was accepted")
            } catch is StaleIngestCursor {}
            let rows = await peer.fetchHourlyRows(from: 0, to: .max)
            #expect(rows.reduce(0) { $0 + $1.totals.calls } == count)
            #expect(await peer.cursor(forSourcePath: "agy:a") == update)
        }
    }

    @Test("Future schema versions are rejected without restamping")
    func newerDatabase() throws {
        let database = AnalyticsDatabaseFixture()
        defer { database.remove() }
        _ = try UsageHistoryStore(databasePath: database.path)
        #expect(try database.schemaVersion(after: "PRAGMA user_version = 99;") == 99)
        do {
            _ = try UsageHistoryStore(databasePath: database.path)
            Issue.record("Opened a newer schema")
        } catch UsageHistoryStoreError.openFailed(let message) {
            #expect(message.contains("Unsupported analytics database schema version 99"))
        }
        #expect(try database.schemaVersion() == 99)
    }

    @Test("Bounded discovery chooses one log across CLI, T3 profiles and Orca, without reading hidden or foreign data")
    func discovery() async throws {
        let files = TranscriptFiles(), store = try UsageHistoryStore(databasePath: ":memory:")
        let t3 = "/t3/private@example.org/antigravity-acp/brain", orca = "/orca/hash/brain"
        let accepted = [log("a"), log("b", brain: t3, full: true), log("c", brain: orca)]
        let skipped = [log("a", full: true), log("a", brain: t3), log(".hidden"), log("nested/fake"),
                       log("private@example.org"), log("sk-sensitive"), log("d", brain: "/orca/.hidden/brain"),
                       direct + "/a/.system_generated/logs/other.jsonl"]
        for file in accepted + skipped { files.put(file, turn) }
        let reader = AntigravityTranscriptIngestor(fileAccess: files, roots: roots)
        #expect(reader.discoverTranscriptFiles().map(\.path) == accepted)
        let result = try await reader.ingestIncremental(into: store, pricing: prices(files))
        #expect(result == IngestResult(sourceAvailable: true, linesProcessed: 3, totalIngestedRecords: 3, didResetCursor: false))
        let again = try await reader.ingestIncremental(into: store, pricing: prices(files))
        #expect(again.linesProcessed == 0 && again.totalIngestedRecords == 3)
        #expect(accepted.allSatisfy { files.offsets($0) == [0] })
        #expect(skipped.allSatisfy { files.offsets($0).isEmpty })
        let cursors = await store.allCursors()
        #expect(Set(cursors.keys) == ["agy:a", "agy:b", "agy:c"])
        #expect(cursors.values.allSatisfy { $0.lastSeenModel == "gemini-4-neon" })
    }

    @Test("Missing, unreadable and incomplete logs cannot block other sessions or expose raw model paths")
    func isolatedSources() async throws {
        let files = TranscriptFiles(), store = try UsageHistoryStore(databasePath: ":memory:")
        let reader = AntigravityTranscriptIngestor(fileAccess: files, roots: roots)
        let pricing = prices(files)
        let absent = try await reader.ingestIncremental(into: store, pricing: pricing)
        #expect(!absent.sourceAvailable && absent.totalIngestedRecords == 0)
        files.put(log("empty"), "")
        files.put(log("empty", full: true), turn)
        files.put(log("bad"), turn, readable: false)
        files.put(log("partial"), String(turn.dropLast()))
        files.put(log("ok"), turn.replacingOccurrences(of: "gemini-4-neon-xhigh", with: "/private/brain/gemini-4-neon-high"))
        let result = try await reader.ingestIncremental(into: store, pricing: pricing)
        #expect(result.sourceAvailable && result.totalIngestedRecords == 1)
        #expect(files.offsets(log("empty", full: true)).isEmpty)
        let cursors = await store.allCursors()
        #expect(cursors["agy:ok"]?.lastSeenModel == "gemini-4-neon")
        let rows = await store.fetchHourlyRows(from: 0, to: .max)
        #expect(rows.count == 1 && rows.first?.model == "gemini-4-neon")
    }

    @Test("Effort belongs to the ledger, not the model or pricing key")
    func pricing() throws {
        let files = TranscriptFiles(), pricing = prices(files)
        for effort in ["xhigh", "high", "medium", "low", "minimal", "none"] {
            let parts = ModelNormalizer.stripTrailingEffortSuffix("gemini-4-neon-" + effort.uppercased())
            #expect(parts.model == "gemini-4-neon" && parts.effort == effort)
        }
        #expect(ModelNormalizer.stripTrailingEffortSuffix("-high").effort == nil)
        #expect(ModelNormalizer.stripTrailingEffortSuffix("qwen-max").model == "qwen-max")
        #expect(ModelNormalizer.normalize("qwen-max") == "qwen-max")
        #expect(ModelNormalizer.lookupCandidates(for: "gemini-4-hydrogen-tiered").last == "gemini-4-hydrogen")
        for (id, model, cost, savings) in [("a", "gemini-4-neon-high", 0.0093, 0.0057),
                                          ("b", "gemini-4-hydrogen-tiered-high", 0.00465, 0.00285),
                                          ("c", "claude-opus-5-5-high", 0.012, 0.008)] {
            files.put(log(id), turn.replacingOccurrences(of: "gemini-4-neon-xhigh", with: model))
            let ledger = MagpieLedgerReader(fileAccess: files, antigravityRoots: roots).buildLedger(
                period: .all, query: "agy:" + id, pricing: pricing, now: TranscriptClock().now())
            let row = try #require(ledger.rows.first)
            #expect(row.model == String(model.dropLast(5)) && row.effort == "high")
            #expect(row.costUSD == cost && row.cacheSavingsUSD == savings)
            #expect(row.inputTokens == 1000 && row.reasoningTokens == 400 && row.cacheWriteTokens == 50)
        }
    }

    @Test("Partial writes across chunks and separate passes retain the last model, count only billable steps and MODEL errors")
    func tail() async throws {
        let files = TranscriptFiles(), store = try UsageHistoryStore(databasePath: ":memory:")
        let pricing = prices(files), path = log("tail")
        let reader = AntigravityTranscriptIngestor(fileAccess: files, roots: roots, chunkSizeBytes: 17)
        let ignored = """
        {"source":"USER","created_at":"2026-12-04T10:20:00Z"}
        {"source":"TOOL","status":"ERROR","created_at":"2026-12-04T10:20:00Z"}
        {"source":"MODEL","input_tokens":500,"created_at":"invalid"}
        invalid

        """
        let head = turn + ignored
        files.put(path, head + checkpoint.dropLast())
        let first = try await reader.ingestIncremental(into: store, pricing: pricing)
        #expect(first.linesProcessed == 1)
        let cursor = await store.cursor(forSourcePath: "agy:tail")
        #expect(cursor?.byteOffset == UInt64(head.utf8.count))
        let readCount = files.offsets(path).count
        let canceled = turn.replacingOccurrences(of: "DONE", with: "CANCELED")
        let zeroError = #"{"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","error":"stream failed","created_at":"2026-12-04T10:28:00Z"}"# + "\n"
        files.put(path, head + checkpoint + errorTurn + canceled + zeroError)
        let second = try await reader.ingestIncremental(into: store, pricing: pricing)
        #expect(files.offsets(path)[readCount] == UInt64(head.utf8.count))
        #expect(second.linesProcessed == 4 && second.totalIngestedRecords == 5)
        let rows = await store.fetchHourlyRows(from: 0, to: .max)
        #expect(rows.count == 1)
        let row = try #require(rows.first)
        #expect(row.provider == "agy-tui" && row.agent == "agy" && row.accountLabel == "默认")
        #expect(row.model == "gemini-4-neon" && row.totals.pricedCalls == 5)
        #expect(row.totals.calls == 5 && row.totals.errorCalls == 2)
        #expect(row.totals.inputTokens == 3000 && row.totals.outputTokens == 650)
        #expect(abs(row.totals.costUSD - 0.02235) < 1e-10 && row.totals.cacheSavingsUSD == 0.0114)
        let sessions = await store.fetchTopSessions(fromDayEpoch: 0, toDayEpoch: .max)
        #expect(sessions.first?.sessionID == "agy:tail" && sessions.first?.totals == row.totals)
    }

    @Test("Replacement and truncation reprice only the affected transcript, leaving other hourly contributions intact")
    func replacement() async throws {
        let files = TranscriptFiles(), store = try UsageHistoryStore(databasePath: ":memory:")
        let reader = AntigravityTranscriptIngestor(fileAccess: files, roots: roots)
        let pricing = prices(files)
        files.put(log("b"), turn)
        for (inode, content, count) in [(1, turn, 2), (2, turn + checkpoint, 3), (2, checkpoint, 2)] {
            files.put(log("a"), content, inode: UInt64(inode))
            let result = try await reader.ingestIncremental(into: store, pricing: pricing)
            #expect(result.totalIngestedRecords == count && !result.didResetCursor)
            let rows = await store.fetchHourlyRows(from: 0, to: .max)
            #expect(rows.reduce(0) { $0 + $1.totals.calls } == count)
            let sessions = await store.fetchTopSessions(fromDayEpoch: 0, toDayEpoch: .max)
            #expect(sessions.reduce(0) { $0 + $1.totals.calls } == count)
        }
        let rows = await store.fetchHourlyRows(from: 0, to: .max)
        #expect(rows.contains { $0.model == "未匹配模型" && $0.totals.pricedCalls == 0 })
        #expect(files.offsets(log("b")) == [0])
    }

    @Test("Tool failures are not model calls; planner failures and any token usage count in both views")
    func modelErrors() async throws {
        let files = TranscriptFiles(), store = try UsageHistoryStore(databasePath: ":memory:")
        let pricing = prices(files)
        files.put(log("errors"), """
        {"source":"MODEL","type":"GENERIC","status":"ERROR","error":"file does not exist","created_at":"2026-12-04T10:15:00Z"}
        {"source":"MODEL","status":"ERROR","created_at":"2026-12-04T10:16:00Z"}
        {"source":"TOOL","type":"PLANNER_RESPONSE","status":"ERROR","created_at":"2026-12-04T10:17:00Z"}
        {"source":"MODEL","type":"PLANNER_RESPONSE","status":"ERROR","created_at":"2026-12-04T10:18:00Z"}
        {"source":"SYSTEM","type":"GENERIC","reasoning_tokens":5,"created_at":"2026-12-04T10:19:00Z"}

        """)
        let agy = AntigravityTranscriptIngestor(fileAccess: files, roots: roots)
        let result = try await agy.ingestIncremental(into: store, pricing: pricing)
        #expect(result.linesProcessed == 2)
        let hourly = await store.fetchHourlyRows(from: 0, to: .max)
        let totals = try #require(hourly.first?.totals)
        #expect(totals.calls == 2 && totals.errorCalls == 1 && totals.reasoningTokens == 5)
        let ledger = MagpieLedgerReader(fileAccess: files, antigravityRoots: roots).buildLedger(
            period: .all, pricing: pricing, now: TranscriptClock().now())
        #expect(ledger.totalMatched == 2 && ledger.kpis.errorCalls == 1)
        #expect(ledger.rows.filter(\.isError).map(\.timestamp) == [FastRFC3339Parser.parse("2026-12-04T10:18:00Z")!])
    }

    @Test("Magpie rotation preserves historical usage of deleted transcripts and does not rescan retained logs")
    func rotation() async throws {
        let files = TranscriptFiles(), store = try UsageHistoryStore(databasePath: ":memory:")
        let pricing = prices(files), now = TranscriptClock().now()
        let agy = AntigravityTranscriptIngestor(fileAccess: files, roots: roots)
        let reader = MagpieUsageIngestor(fileAccess: files)
        let engine = AnalyticsQueryEngine(store: store, balanceReader: .init(fileAccess: files))
        files.put(log("a"), turn)
        files.put(log("b"), turn)
        for inode: UInt64 in [1, 2] {
            files.put(MagpieUsageIngestor.defaultUsagePath, magpie, inode: inode)
            let result = try await reader.ingestIncremental(into: store, pricing: pricing)
            #expect(result.didResetCursor == (inode == 2))
            let local = try await agy.ingestIncremental(into: store, pricing: pricing)
            #expect(local.linesProcessed == (inode == 1 ? 2 : 0))
            let cursors = await store.allCursors()
            #expect(cursors.count == 3 && cursors["agy:a"]?.ingestedRecords == 1)
            #expect(cursors[MagpieUsageIngestor.defaultUsagePath]?.inode == inode)
            let sessions = await store.fetchTopSessions(fromDayEpoch: 0, toDayEpoch: .max)
            #expect(sessions.first { $0.sessionID == "agy:a" }?.totals.calls == 1)
            #expect(sessions.reduce(0) { $0 + $1.totals.calls } == 3)
            #expect(files.offsets(log("b")) == [0])
            files.remove(log("a"))
            let bill = await engine.buildBill(fxRateCNY: nil, now: now)
            let report = await engine.buildAnalytics(range: .day1, fxRateCNY: nil, now: now)
            #expect(bill.totals.calls == 3 && report.totals == bill.totals)
            #expect(Set(bill.topAgents.map(\.name)) == ["pi", "agy"])
            #expect(report.byAgent.first { $0.name == "agy" }?.totals.calls == 2)
        }
    }

    @Test("Ledger shares normalized pricing, filters, ordering, bounded rows and privacy rules across both sources")
    func ledger() throws {
        let files = TranscriptFiles(), pricing = prices(files), now = TranscriptClock().now()
        files.put(MagpieUsageIngestor.defaultUsagePath, magpie)
        files.put(log("a"), turn + checkpoint + errorTurn + turn.dropLast())
        files.put(log("old"), turn.replacingOccurrences(of: "12-04", with: "12-01"), modified: now.addingTimeInterval(-172800))
        let ledger = MagpieLedgerReader(fileAccess: files, antigravityRoots: roots)
        let today = ledger.buildLedger(period: .last24h, limit: 2, pricing: pricing, now: now)
        #expect(files.offsets(log("old")).isEmpty)
        #expect(today.rows.count == 2 && today.totalMatched == 4 && today.kpis.errorCalls == 1)
        #expect(today.rows.first?.isError == true && today.rows.last?.costUSD == 0.003)
        #expect(today.filters.agents == ["agy", "pi"] && today.filters.providers == ["agy-tui", "google"])
        let filtered = ledger.buildLedger(period: .all, agent: "agy", model: "gemini-4-neon", provider: "agy-tui",
                                          statusFilter: .errors, query: "AGY:A", pricing: pricing, now: now)
        #expect(filtered.totalMatched == 1 && filtered.rows.first?.status == 500)
        #expect(filtered.rows.first?.id == "agy:a:\(turn.utf8.count + checkpoint.utf8.count)")
        #expect(filtered.rows.first?.sessionID == "agy:a" && filtered.rows.first?.accountLabel == "默认")
        #expect(ledger.buildLedger(period: .all, agent: "agy", query: "xhigh", now: now).totalMatched == 2)
        #expect(ledger.buildLedger(period: .all, agent: "agy", statusFilter: .fast, now: now).rows.isEmpty)
        #expect(ledger.buildLedger(period: .all, agent: "agy", statusFilter: .mismatch, now: now).rows.isEmpty)
        #expect(ledger.buildLedger(period: .all, provider: "google", now: now).totalMatched == 1)
        #expect(ledger.buildLedger(period: .all, model: "other", now: now).rows.isEmpty)
        files.put(log("0"), turn)
        let reordered = ledger.buildLedger(period: .all, agent: "agy", statusFilter: .errors, now: now)
        #expect(reordered.rows.first?.id == filtered.rows.first?.id)
        let encoded = String(decoding: try JSONEncoder().encode(today), as: UTF8.self)
        #expect(!encoded.contains("private") && !encoded.contains("@") && !encoded.contains("sk-sensitive"))
    }

    @Test("Remote endpoints share both sources and still serve Antigravity when Magpie throws")
    func remote() async throws {
        for source in ["readable", "unreadable", "missing"] {
            let readable = source == "readable"
            let files = TranscriptFiles(), store = try UsageHistoryStore(databasePath: ":memory:")
            files.put(MagpiePricingCatalog.defaultModelsPath, catalog)
            if source != "missing" { files.put(MagpieUsageIngestor.defaultUsagePath, magpie, readable: readable) }
            files.put(log("s"), turn)
            let service = TideRemoteService(store: store, ingestor: .init(fileAccess: files),
                                            antigravityIngestor: .init(fileAccess: files, roots: roots),
                                            balanceReader: .init(fileAccess: files), fileAccess: files, clock: TranscriptClock(),
                                            fetchCurrentSnapshots: { [] }, performManualRefresh: { [] })
            let count = readable ? 2 : 1
            let bill = await service.billResponse(dateKey: nil, periodKind: .daily)
            let report = await service.analyticsResponse(range: .day1, sessionLimit: 10)
            #expect(bill.totals.calls == count && bill.topAgents.first?.name == "agy")
            #expect(report.byAgent.first?.name == "agy" && report.totals == bill.totals)
            #expect(await service.overviewResponse().hero.todayCalls == count)
            #expect(await service.heatmapResponse(days: 7).days.last?.topAgent == "agy")
            #expect(await service.recapResponse(year: 2026).totalCalls == count)
            let health = await service.healthResponse()
            #expect(health.magpieAvailable == readable)
            #expect(health.magpieIngestedRecords == (readable ? 1 : 0))
            #expect(await service.ledgerResponse(agent: "agy").totalMatched == 1)
        }
    }
}
