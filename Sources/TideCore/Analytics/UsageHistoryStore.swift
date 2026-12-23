import Foundation
import SQLite3

public struct IngestCursor: Equatable, Sendable {
    public let sourcePath: String
    public let inode: UInt64
    public let byteOffset: UInt64
    public let fileSize: UInt64
    public let ingestedRecords: Int
    public let updatedAt: Date
    public let lastSeenModel: String?

    public init(
        sourcePath: String,
        inode: UInt64,
        byteOffset: UInt64,
        fileSize: UInt64,
        ingestedRecords: Int,
        updatedAt: Date,
        lastSeenModel: String? = nil
    ) {
        self.sourcePath = sourcePath
        self.inode = inode
        self.byteOffset = byteOffset
        self.fileSize = fileSize
        self.ingestedRecords = ingestedRecords
        self.updatedAt = updatedAt
        self.lastSeenModel = lastSeenModel
    }
}

public struct HourlyUsageDeltaKey: Hashable, Sendable {
    public let hourEpoch: Int64
    public let provider: String
    public let accountLabel: String
    public let agent: String
    public let model: String
    // Keep local transcript contributions separable if an individual log is replaced.
    let transcriptSession: String

    public init(
        hourEpoch: Int64,
        provider: String,
        accountLabel: String,
        agent: String,
        model: String,
        transcriptSession: String = ""
    ) {
        self.transcriptSession = transcriptSession
        self.hourEpoch = hourEpoch
        self.provider = provider
        self.accountLabel = accountLabel
        self.agent = agent
        self.model = model
    }
}

public struct HourlyUsageDeltaValue: Equatable, Sendable {
    public var calls: Int = 0
    public var errorCalls: Int = 0
    public var inputTokens: Int = 0
    public var outputTokens: Int = 0
    public var cacheReadTokens: Int = 0
    public var cacheWriteTokens: Int = 0
    public var reasoningTokens: Int = 0
    public var costUSD: Double = 0
    public var cacheSavingsUSD: Double = 0
    public var pricedCalls: Int = 0
    public var latencyMsSum: Int64 = 0
    public var latencyCount: Int = 0
    public var ttftMsSum: Int64 = 0
    public var ttftCount: Int = 0

    public init() {}
}

public struct SessionDailyDeltaKey: Hashable, Sendable {
    public let dayEpoch: Int64
    public let sessionID: String

    public init(dayEpoch: Int64, sessionID: String) {
        self.dayEpoch = dayEpoch
        self.sessionID = sessionID
    }
}

public struct SessionDailyDeltaValue: Equatable, Sendable {
    public var agent: String
    public var provider: String
    public var primaryModel: String
    public var startedAt: TimeInterval
    public var lastActivityAt: TimeInterval
    public var calls: Int = 0
    public var errorCalls: Int = 0
    public var inputTokens: Int = 0
    public var outputTokens: Int = 0
    public var cacheReadTokens: Int = 0
    public var cacheWriteTokens: Int = 0
    public var reasoningTokens: Int = 0
    public var costUSD: Double = 0
    public var cacheSavingsUSD: Double = 0
    public var pricedCalls: Int = 0

    public init(
        agent: String,
        provider: String,
        primaryModel: String,
        startedAt: TimeInterval,
        lastActivityAt: TimeInterval
    ) {
        self.agent = agent
        self.provider = provider
        self.primaryModel = primaryModel
        self.startedAt = startedAt
        self.lastActivityAt = lastActivityAt
    }
}

public struct HourlyUsageRow: Equatable, Sendable {
    public let hourEpoch: Int64
    public let provider: String
    public let accountLabel: String
    public let agent: String
    public let model: String
    public let totals: UsageTotals
    public let latencyMsSum: Int64
    public let latencyCount: Int
    public let ttftMsSum: Int64
    public let ttftCount: Int
}

public struct QuotaSnapshotPoint: Equatable, Sendable {
    public let seriesID: String
    public let provider: String
    public let accountLabel: String
    public let windowLabel: String
    public let point: QuotaPointRow
}

public struct QuotaPointRow: Equatable, Sendable {
    public let recordedAt: Date
    public let remainingPercent: Double
    public let resetsAt: Date?
}

public enum UsageHistoryStoreError: Error, Equatable, Sendable {
    case openFailed(String)
    case sqlFailed(String)
}

struct StaleIngestCursor: Error {}

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

private final class SQLiteHandle: @unchecked Sendable {
    let pointer: OpaquePointer

    init(_ pointer: OpaquePointer) {
        self.pointer = pointer
    }

    deinit {
        sqlite3_close(pointer)
    }
}

/// Actor-isolated SQLite persistence layer for pre-aggregated usage metrics, session rankings,
/// ingestion cursors, and Tide quota snapshot time-series.
public actor UsageHistoryStore {
    public static func defaultDatabasePath() -> String {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return support.appendingPathComponent("Tide/analytics.sqlite").path
    }

    private let dbPath: String
    private let handle: SQLiteHandle
    private var db: OpaquePointer? { handle.pointer }

    public init(databasePath: String? = nil) throws {
        let resolvedPath = databasePath ?? Self.defaultDatabasePath()
        self.dbPath = resolvedPath

        let openedPointer: OpaquePointer
        if resolvedPath != ":memory:" {
            let expanded = NSString(string: resolvedPath).expandingTildeInPath
            let dir = URL(fileURLWithPath: expanded).deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var rawHandle: OpaquePointer?
            let flags = SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX
            guard sqlite3_open_v2(expanded, &rawHandle, flags, nil) == SQLITE_OK, let rawHandle else {
                let msg = rawHandle.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "Unknown SQLite open error"
                if let rawHandle { sqlite3_close(rawHandle) }
                throw UsageHistoryStoreError.openFailed(msg)
            }
            openedPointer = rawHandle
        } else {
            var rawHandle: OpaquePointer?
            let flags = SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_MEMORY | SQLITE_OPEN_FULLMUTEX
            guard sqlite3_open_v2(":memory:", &rawHandle, flags, nil) == SQLITE_OK, let rawHandle else {
                let msg = rawHandle.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "Unknown SQLite memory open error"
                if let rawHandle { sqlite3_close(rawHandle) }
                throw UsageHistoryStoreError.openFailed(msg)
            }
            openedPointer = rawHandle
        }

        sqlite3_busy_timeout(openedPointer, 5_000)
        self.handle = SQLiteHandle(openedPointer)
        try Self.initializeSchema(db: openedPointer)
    }

    private static func initializeSchema(db: OpaquePointer) throws {
        // Two first opens can both hold a read lock while switching to WAL. SQLite
        // skips the busy handler for that lock upgrade, so release and retry the PRAGMA.
        let deadline = ContinuousClock.now + .seconds(5)
        while true {
            do {
                try execSQL(db: db, sql: "PRAGMA journal_mode=WAL;")
                break
            } catch {
                guard sqlite3_errcode(db) == SQLITE_BUSY, ContinuousClock.now < deadline else { throw error }
                sqlite3_sleep(20)
            }
        }
        try execSQL(db: db, sql: "PRAGMA synchronous=NORMAL;")
        try execSQL(db: db, sql: "BEGIN IMMEDIATE;")
        do {
            try migrateSchema(db: db)
            try execSQL(db: db, sql: "COMMIT;")
        } catch {
            try? execSQL(db: db, sql: "ROLLBACK;")
            throw error
        }
    }

    private static func migrateSchema(db: OpaquePointer) throws {
        let supportedVersion = 4
        // An older binary can restamp a v4 database as v3. Inspect the actual columns
        // under the write lock, including the case where only one table needs upgrading.
        func pragma(_ sql: String, column: Int32) throws -> [String] {
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw UsageHistoryStoreError.sqlFailed(String(cString: sqlite3_errmsg(db)))
            }
            defer { sqlite3_finalize(stmt) }
            var values: [String] = []
            while true {
                switch sqlite3_step(stmt) {
                case SQLITE_ROW: values.append(String(cString: sqlite3_column_text(stmt, column)))
                case SQLITE_DONE: return values
                default: throw UsageHistoryStoreError.sqlFailed(String(cString: sqlite3_errmsg(db)))
                }
            }
        }
        guard let currentVersion = try pragma("PRAGMA user_version", column: 0).first.flatMap(Int.init) else {
            throw UsageHistoryStoreError.openFailed("Cannot read analytics database schema version")
        }
        guard currentVersion <= supportedVersion else {
            throw UsageHistoryStoreError.openFailed("Unsupported analytics database schema version \(currentVersion) (maximum \(supportedVersion))")
        }

        var hourlyColumns = try pragma("PRAGMA table_info(hourly_usage)", column: 1)
        if currentVersion < 3 && !hourlyColumns.contains("cache_savings_usd") {
            // Pre-v3 aggregates must be replayed to calculate cache savings. Keep quotas.
            try execSQL(db: db, sql: """
                DROP TABLE IF EXISTS hourly_usage;
                DROP TABLE IF EXISTS session_daily_usage;
                DROP TABLE IF EXISTS ingest_cursors;
                """)
            hourlyColumns = []
        }
        let cursorColumns = try pragma("PRAGMA table_info(ingest_cursors)", column: 1)
        if !cursorColumns.isEmpty && !cursorColumns.contains("last_seen_model") {
            try execSQL(db: db, sql: "ALTER TABLE ingest_cursors ADD COLUMN last_seen_model TEXT;")
        }
        let rebuildHourly = !hourlyColumns.isEmpty && !hourlyColumns.contains("transcript_session")
        if rebuildHourly {
            try execSQL(db: db, sql: "ALTER TABLE hourly_usage RENAME TO hourly_usage_v3;")
        }

        let statements = """
        CREATE TABLE IF NOT EXISTS ingest_cursors (
            source_path TEXT PRIMARY KEY,
            inode INTEGER NOT NULL,
            byte_offset INTEGER NOT NULL,
            file_size INTEGER NOT NULL,
            ingested_records INTEGER NOT NULL DEFAULT 0,
            updated_at REAL NOT NULL,
            last_seen_model TEXT
        );

        CREATE TABLE IF NOT EXISTS hourly_usage (
            hour_epoch INTEGER NOT NULL,
            provider TEXT NOT NULL,
            account_label TEXT NOT NULL,
            agent TEXT NOT NULL,
            model TEXT NOT NULL,
            calls INTEGER NOT NULL DEFAULT 0,
            error_calls INTEGER NOT NULL DEFAULT 0,
            input_tokens INTEGER NOT NULL DEFAULT 0,
            output_tokens INTEGER NOT NULL DEFAULT 0,
            cache_read_tokens INTEGER NOT NULL DEFAULT 0,
            cache_write_tokens INTEGER NOT NULL DEFAULT 0,
            reasoning_tokens INTEGER NOT NULL DEFAULT 0,
            cost_usd REAL NOT NULL DEFAULT 0,
            cache_savings_usd REAL NOT NULL DEFAULT 0,
            priced_calls INTEGER NOT NULL DEFAULT 0,
            latency_ms_sum INTEGER NOT NULL DEFAULT 0,
            latency_count INTEGER NOT NULL DEFAULT 0,
            ttft_ms_sum INTEGER NOT NULL DEFAULT 0,
            ttft_count INTEGER NOT NULL DEFAULT 0,
            transcript_session TEXT NOT NULL DEFAULT '',
            PRIMARY KEY (hour_epoch, provider, account_label, agent, model, transcript_session)
        );
        \(rebuildHourly ? """
        INSERT INTO hourly_usage SELECT *, '' FROM hourly_usage_v3;
        DROP TABLE hourly_usage_v3;
        """ : "")
        CREATE INDEX IF NOT EXISTS idx_hourly_transcript ON hourly_usage(transcript_session) WHERE transcript_session <> '';
        CREATE INDEX IF NOT EXISTS idx_hourly_usage_epoch ON hourly_usage(hour_epoch);

        CREATE TABLE IF NOT EXISTS session_daily_usage (
            day_epoch INTEGER NOT NULL,
            session_id TEXT NOT NULL,
            agent TEXT NOT NULL,
            provider TEXT NOT NULL,
            primary_model TEXT NOT NULL,
            started_at REAL NOT NULL,
            last_activity_at REAL NOT NULL,
            calls INTEGER NOT NULL DEFAULT 0,
            error_calls INTEGER NOT NULL DEFAULT 0,
            input_tokens INTEGER NOT NULL DEFAULT 0,
            output_tokens INTEGER NOT NULL DEFAULT 0,
            cache_read_tokens INTEGER NOT NULL DEFAULT 0,
            cache_write_tokens INTEGER NOT NULL DEFAULT 0,
            reasoning_tokens INTEGER NOT NULL DEFAULT 0,
            cost_usd REAL NOT NULL DEFAULT 0,
            cache_savings_usd REAL NOT NULL DEFAULT 0,
            priced_calls INTEGER NOT NULL DEFAULT 0,
            PRIMARY KEY (day_epoch, session_id)
        );
        CREATE INDEX IF NOT EXISTS idx_session_daily_day ON session_daily_usage(day_epoch);

        CREATE TABLE IF NOT EXISTS quota_snapshots (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            recorded_at REAL NOT NULL,
            account_id TEXT NOT NULL,
            provider TEXT NOT NULL,
            alias TEXT NOT NULL,
            window_id TEXT NOT NULL,
            window_label TEXT NOT NULL,
            remaining_percent REAL NOT NULL,
            resets_at REAL
        );
        CREATE INDEX IF NOT EXISTS idx_quota_snapshots_lookup ON quota_snapshots(account_id, window_id, recorded_at);
        PRAGMA user_version = \(supportedVersion);
        """

        try execSQL(db: db, sql: statements)
    }

    private static func execSQL(db: OpaquePointer, sql: String) throws {
        var errMsg: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, sql, nil, nil, &errMsg)
        if rc != SQLITE_OK {
            let text = errMsg.map { String(cString: $0) } ?? String(cString: sqlite3_errmsg(db))
            if let errMsg { sqlite3_free(errMsg) }
            throw UsageHistoryStoreError.sqlFailed(text)
        }
    }

    // MARK: - Cursor & Ingestion

    public func cursor(forSourcePath sourcePath: String) -> IngestCursor? {
        try? loadCursors(sourcePath: sourcePath)[sourcePath]
    }

    public func allCursors() -> [String: IngestCursor] {
        (try? loadCursors(sourcePath: nil)) ?? [:]
    }

    private func loadCursors(sourcePath: String?) throws -> [String: IngestCursor] {
        guard let db else { return [:] }
        let sql = "SELECT source_path, inode, byte_offset, file_size, ingested_records, updated_at, last_seen_model FROM ingest_cursors"
            + (sourcePath == nil ? "" : " WHERE source_path = ?")
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw UsageHistoryStoreError.sqlFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        if let sourcePath { bindText(stmt, index: 1, value: sourcePath) }
        var result: [String: IngestCursor] = [:]
        while true {
            let status = sqlite3_step(stmt)
            if status == SQLITE_DONE { return result }
            guard status == SQLITE_ROW else {
                throw UsageHistoryStoreError.sqlFailed(String(cString: sqlite3_errmsg(db)))
            }
            let key = columnText(stmt, index: 0)
            result[key] = IngestCursor(
                sourcePath: key,
                inode: UInt64(bitPattern: sqlite3_column_int64(stmt, 1)),
                byteOffset: UInt64(max(0, sqlite3_column_int64(stmt, 2))),
                fileSize: UInt64(max(0, sqlite3_column_int64(stmt, 3))),
                ingestedRecords: Int(sqlite3_column_int64(stmt, 4)),
                updatedAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 5)),
                lastSeenModel: sqlite3_column_text(stmt, 6).map { String(cString: $0) }
            )
        }
    }

    public func applyUsageBatch(
        hourlyDeltas: [HourlyUsageDeltaKey: HourlyUsageDeltaValue],
        sessionDeltas: [SessionDailyDeltaKey: SessionDailyDeltaValue],
        cursor: IngestCursor,
        resetUsageTables: Bool = false
    ) throws {
        try applyUsageBatch(hourlyDeltas: hourlyDeltas, sessionDeltas: sessionDeltas,
                            cursors: [cursor], resetUsageTables: resetUsageTables)
    }

    public func applyUsageBatch(
        hourlyDeltas: [HourlyUsageDeltaKey: HourlyUsageDeltaValue],
        sessionDeltas: [SessionDailyDeltaKey: SessionDailyDeltaValue],
        cursors: [IngestCursor],
        resetUsageTables: Bool = false,
        replacingTranscriptSessions: [String] = [],
        expectedCursors: [String: IngestCursor]? = nil
    ) throws {
        guard let db else { return }

        try Self.execSQL(db: db, sql: "BEGIN IMMEDIATE;")
        do {
            if let expectedCursors {
                // A peer may have ingested the same bytes during the scan. Validate all
                // touched paths (including absent cursors) before any deletes or upserts.
                let current = try loadCursors(sourcePath: nil)
                for cursor in cursors where current[cursor.sourcePath] != expectedCursors[cursor.sourcePath] {
                    throw StaleIngestCursor()
                }
            }
            if resetUsageTables {
                // Rotation replays Magpie only; local transcripts may no longer exist.
                try Self.execSQL(db: db, sql: """
                    DELETE FROM hourly_usage WHERE transcript_session = '';
                    DELETE FROM session_daily_usage WHERE session_id NOT LIKE 'agy:%';
                    DELETE FROM ingest_cursors WHERE source_path NOT LIKE 'agy:%';
                    """)
            }

            for session in replacingTranscriptSessions where session.hasPrefix("agy:") {
                for sql in ["DELETE FROM hourly_usage WHERE transcript_session = ? AND transcript_session <> '';",
                            "DELETE FROM session_daily_usage WHERE session_id = ?;"] {
                    var stmt: OpaquePointer?
                    guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                        throw UsageHistoryStoreError.sqlFailed(String(cString: sqlite3_errmsg(db)))
                    }
                    defer { sqlite3_finalize(stmt) }
                    bindText(stmt, index: 1, value: session)
                    guard sqlite3_step(stmt) == SQLITE_DONE else {
                        throw UsageHistoryStoreError.sqlFailed(String(cString: sqlite3_errmsg(db)))
                    }
                }
            }

            if !hourlyDeltas.isEmpty {
                let hourlySQL = """
                INSERT INTO hourly_usage (
                    hour_epoch, provider, account_label, agent, model,
                    calls, error_calls, input_tokens, output_tokens,
                    cache_read_tokens, cache_write_tokens, reasoning_tokens,
                    cost_usd, cache_savings_usd, priced_calls, latency_ms_sum, latency_count, ttft_ms_sum, ttft_count, transcript_session
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(hour_epoch, provider, account_label, agent, model, transcript_session) DO UPDATE SET
                    calls = calls + excluded.calls,
                    error_calls = error_calls + excluded.error_calls,
                    input_tokens = input_tokens + excluded.input_tokens,
                    output_tokens = output_tokens + excluded.output_tokens,
                    cache_read_tokens = cache_read_tokens + excluded.cache_read_tokens,
                    cache_write_tokens = cache_write_tokens + excluded.cache_write_tokens,
                    reasoning_tokens = reasoning_tokens + excluded.reasoning_tokens,
                    cost_usd = cost_usd + excluded.cost_usd,
                    cache_savings_usd = cache_savings_usd + excluded.cache_savings_usd,
                    priced_calls = priced_calls + excluded.priced_calls,
                    latency_ms_sum = latency_ms_sum + excluded.latency_ms_sum,
                    latency_count = latency_count + excluded.latency_count,
                    ttft_ms_sum = ttft_ms_sum + excluded.ttft_ms_sum,
                    ttft_count = ttft_count + excluded.ttft_count;
                """
                var stmt: OpaquePointer?
                guard sqlite3_prepare_v2(db, hourlySQL, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                    throw UsageHistoryStoreError.sqlFailed(String(cString: sqlite3_errmsg(db)))
                }
                defer { sqlite3_finalize(stmt) }

                for (key, val) in hourlyDeltas {
                    sqlite3_reset(stmt)
                    sqlite3_clear_bindings(stmt)
                    sqlite3_bind_int64(stmt, 1, key.hourEpoch)
                    bindText(stmt, index: 2, value: key.provider)
                    bindText(stmt, index: 3, value: key.accountLabel)
                    bindText(stmt, index: 4, value: key.agent)
                    bindText(stmt, index: 5, value: key.model)
                    sqlite3_bind_int64(stmt, 6, Int64(val.calls))
                    sqlite3_bind_int64(stmt, 7, Int64(val.errorCalls))
                    sqlite3_bind_int64(stmt, 8, Int64(val.inputTokens))
                    sqlite3_bind_int64(stmt, 9, Int64(val.outputTokens))
                    sqlite3_bind_int64(stmt, 10, Int64(val.cacheReadTokens))
                    sqlite3_bind_int64(stmt, 11, Int64(val.cacheWriteTokens))
                    sqlite3_bind_int64(stmt, 12, Int64(val.reasoningTokens))
                    sqlite3_bind_double(stmt, 13, val.costUSD)
                    sqlite3_bind_double(stmt, 14, val.cacheSavingsUSD)
                    sqlite3_bind_int64(stmt, 15, Int64(val.pricedCalls))
                    sqlite3_bind_int64(stmt, 16, val.latencyMsSum)
                    sqlite3_bind_int64(stmt, 17, Int64(val.latencyCount))
                    sqlite3_bind_int64(stmt, 18, val.ttftMsSum)
                    sqlite3_bind_int64(stmt, 19, Int64(val.ttftCount))
                    bindText(stmt, index: 20, value: key.transcriptSession)

                    if sqlite3_step(stmt) != SQLITE_DONE {
                        throw UsageHistoryStoreError.sqlFailed(String(cString: sqlite3_errmsg(db)))
                    }
                }
            }

            if !sessionDeltas.isEmpty {
                let sessionSQL = """
                INSERT INTO session_daily_usage (
                    day_epoch, session_id, agent, provider, primary_model,
                    started_at, last_activity_at,
                    calls, error_calls, input_tokens, output_tokens,
                    cache_read_tokens, cache_write_tokens, reasoning_tokens,
                    cost_usd, cache_savings_usd, priced_calls
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(day_epoch, session_id) DO UPDATE SET
                    agent = CASE WHEN excluded.calls >= calls THEN excluded.agent ELSE agent END,
                    provider = CASE WHEN excluded.cost_usd >= cost_usd THEN excluded.provider ELSE provider END,
                    primary_model = CASE WHEN excluded.cost_usd >= cost_usd THEN excluded.primary_model ELSE primary_model END,
                    started_at = MIN(started_at, excluded.started_at),
                    last_activity_at = MAX(last_activity_at, excluded.last_activity_at),
                    calls = calls + excluded.calls,
                    error_calls = error_calls + excluded.error_calls,
                    input_tokens = input_tokens + excluded.input_tokens,
                    output_tokens = output_tokens + excluded.output_tokens,
                    cache_read_tokens = cache_read_tokens + excluded.cache_read_tokens,
                    cache_write_tokens = cache_write_tokens + excluded.cache_write_tokens,
                    reasoning_tokens = reasoning_tokens + excluded.reasoning_tokens,
                    cost_usd = cost_usd + excluded.cost_usd,
                    cache_savings_usd = cache_savings_usd + excluded.cache_savings_usd,
                    priced_calls = priced_calls + excluded.priced_calls;
                """
                var stmt: OpaquePointer?
                guard sqlite3_prepare_v2(db, sessionSQL, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                    throw UsageHistoryStoreError.sqlFailed(String(cString: sqlite3_errmsg(db)))
                }
                defer { sqlite3_finalize(stmt) }

                for (key, val) in sessionDeltas {
                    sqlite3_reset(stmt)
                    sqlite3_clear_bindings(stmt)
                    sqlite3_bind_int64(stmt, 1, key.dayEpoch)
                    bindText(stmt, index: 2, value: key.sessionID)
                    bindText(stmt, index: 3, value: val.agent)
                    bindText(stmt, index: 4, value: val.provider)
                    bindText(stmt, index: 5, value: val.primaryModel)
                    sqlite3_bind_double(stmt, 6, val.startedAt)
                    sqlite3_bind_double(stmt, 7, val.lastActivityAt)
                    sqlite3_bind_int64(stmt, 8, Int64(val.calls))
                    sqlite3_bind_int64(stmt, 9, Int64(val.errorCalls))
                    sqlite3_bind_int64(stmt, 10, Int64(val.inputTokens))
                    sqlite3_bind_int64(stmt, 11, Int64(val.outputTokens))
                    sqlite3_bind_int64(stmt, 12, Int64(val.cacheReadTokens))
                    sqlite3_bind_int64(stmt, 13, Int64(val.cacheWriteTokens))
                    sqlite3_bind_int64(stmt, 14, Int64(val.reasoningTokens))
                    sqlite3_bind_double(stmt, 15, val.costUSD)
                    sqlite3_bind_double(stmt, 16, val.cacheSavingsUSD)
                    sqlite3_bind_int64(stmt, 17, Int64(val.pricedCalls))

                    if sqlite3_step(stmt) != SQLITE_DONE {
                        throw UsageHistoryStoreError.sqlFailed(String(cString: sqlite3_errmsg(db)))
                    }
                }
            }

            let cursorSQL = """
            INSERT INTO ingest_cursors (source_path, inode, byte_offset, file_size, ingested_records, updated_at, last_seen_model)
            VALUES (?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(source_path) DO UPDATE SET
                inode = excluded.inode,
                byte_offset = excluded.byte_offset,
                file_size = excluded.file_size,
                ingested_records = excluded.ingested_records,
                updated_at = excluded.updated_at,
                last_seen_model = excluded.last_seen_model;
            """
            var cursorStmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, cursorSQL, -1, &cursorStmt, nil) == SQLITE_OK, let cursorStmt else {
                throw UsageHistoryStoreError.sqlFailed(String(cString: sqlite3_errmsg(db)))
            }
            defer { sqlite3_finalize(cursorStmt) }

            for cursor in cursors {
                sqlite3_reset(cursorStmt)
                sqlite3_clear_bindings(cursorStmt)
                bindText(cursorStmt, index: 1, value: cursor.sourcePath)
                sqlite3_bind_int64(cursorStmt, 2, Int64(bitPattern: cursor.inode))
                sqlite3_bind_int64(cursorStmt, 3, Int64(bitPattern: cursor.byteOffset))
                sqlite3_bind_int64(cursorStmt, 4, Int64(bitPattern: cursor.fileSize))
                sqlite3_bind_int64(cursorStmt, 5, Int64(cursor.ingestedRecords))
                sqlite3_bind_double(cursorStmt, 6, cursor.updatedAt.timeIntervalSince1970)
                if let model = cursor.lastSeenModel { bindText(cursorStmt, index: 7, value: model) }
                if sqlite3_step(cursorStmt) != SQLITE_DONE {
                    throw UsageHistoryStoreError.sqlFailed(String(cString: sqlite3_errmsg(db)))
                }
            }

            try Self.execSQL(db: db, sql: "COMMIT;")
        } catch {
            try? Self.execSQL(db: db, sql: "ROLLBACK;")
            throw error
        }
    }

    // MARK: - Queries

    public func fetchAvailableYears(calendar: Calendar = .current) -> [Int] {
        guard let db else { return [] }
        var stmt: OpaquePointer?
        let sql = "SELECT DISTINCT hour_epoch FROM hourly_usage WHERE calls > 0;"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return [] }
        defer { sqlite3_finalize(stmt) }
        var years = Set<Int>()
        while sqlite3_step(stmt) == SQLITE_ROW {
            let date = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 0))
            years.insert(calendar.component(.year, from: date))
        }
        return years.sorted(by: >)
    }

    public func fetchHourlyRows(from startEpoch: Int64, to endEpoch: Int64) -> [HourlyUsageRow] {
        guard let db else { return [] }
        let sql = """
        SELECT hour_epoch, provider, account_label, agent, model,
               SUM(calls), SUM(error_calls), SUM(input_tokens), SUM(output_tokens),
               SUM(cache_read_tokens), SUM(cache_write_tokens), SUM(reasoning_tokens),
               SUM(cost_usd), SUM(cache_savings_usd), SUM(priced_calls),
               SUM(latency_ms_sum), SUM(latency_count), SUM(ttft_ms_sum), SUM(ttft_count)
        FROM hourly_usage
        WHERE hour_epoch >= ? AND hour_epoch < ?
        GROUP BY hour_epoch, provider, account_label, agent, model
        ORDER BY hour_epoch ASC;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return []
        }
        defer { sqlite3_finalize(stmt) }

        sqlite3_bind_int64(stmt, 1, startEpoch)
        sqlite3_bind_int64(stmt, 2, endEpoch)

        var rows: [HourlyUsageRow] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let totals = UsageTotals(
                calls: Int(sqlite3_column_int64(stmt, 5)),
                errorCalls: Int(sqlite3_column_int64(stmt, 6)),
                inputTokens: Int(sqlite3_column_int64(stmt, 7)),
                outputTokens: Int(sqlite3_column_int64(stmt, 8)),
                cacheReadTokens: Int(sqlite3_column_int64(stmt, 9)),
                cacheWriteTokens: Int(sqlite3_column_int64(stmt, 10)),
                reasoningTokens: Int(sqlite3_column_int64(stmt, 11)),
                costUSD: sqlite3_column_double(stmt, 12),
                cacheSavingsUSD: sqlite3_column_double(stmt, 13),
                pricedCalls: Int(sqlite3_column_int64(stmt, 14))
            )
            rows.append(HourlyUsageRow(
                hourEpoch: sqlite3_column_int64(stmt, 0),
                provider: columnText(stmt, index: 1),
                accountLabel: columnText(stmt, index: 2),
                agent: columnText(stmt, index: 3),
                model: columnText(stmt, index: 4),
                totals: totals,
                latencyMsSum: sqlite3_column_int64(stmt, 15),
                latencyCount: Int(sqlite3_column_int64(stmt, 16)),
                ttftMsSum: sqlite3_column_int64(stmt, 17),
                ttftCount: Int(sqlite3_column_int64(stmt, 18))
            ))
        }
        return rows
    }

    public func fetchTopSessions(fromDayEpoch startDayEpoch: Int64, toDayEpoch endDayEpoch: Int64, limit: Int = 10) -> [SessionUsageRank] {
        guard let db else { return [] }
        let sql = """
        SELECT session_id,
               MAX(agent),
               MAX(provider),
               MAX(primary_model),
               MIN(started_at),
               MAX(last_activity_at),
               SUM(calls),
               SUM(error_calls),
               SUM(input_tokens),
               SUM(output_tokens),
               SUM(cache_read_tokens),
               SUM(cache_write_tokens),
               SUM(reasoning_tokens),
               SUM(cost_usd),
               SUM(cache_savings_usd),
               SUM(priced_calls)
        FROM session_daily_usage
        WHERE day_epoch >= ? AND day_epoch < ?
        GROUP BY session_id
        ORDER BY SUM(cost_usd) DESC, SUM(calls) DESC
        LIMIT ?;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return []
        }
        defer { sqlite3_finalize(stmt) }

        sqlite3_bind_int64(stmt, 1, startDayEpoch)
        sqlite3_bind_int64(stmt, 2, endDayEpoch)
        sqlite3_bind_int64(stmt, 3, Int64(max(1, limit)))

        var results: [SessionUsageRank] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let started = sqlite3_column_double(stmt, 4)
            let last = sqlite3_column_double(stmt, 5)
            let totals = UsageTotals(
                calls: Int(sqlite3_column_int64(stmt, 6)),
                errorCalls: Int(sqlite3_column_int64(stmt, 7)),
                inputTokens: Int(sqlite3_column_int64(stmt, 8)),
                outputTokens: Int(sqlite3_column_int64(stmt, 9)),
                cacheReadTokens: Int(sqlite3_column_int64(stmt, 10)),
                cacheWriteTokens: Int(sqlite3_column_int64(stmt, 11)),
                reasoningTokens: Int(sqlite3_column_int64(stmt, 12)),
                costUSD: sqlite3_column_double(stmt, 13),
                cacheSavingsUSD: sqlite3_column_double(stmt, 14),
                pricedCalls: Int(sqlite3_column_int64(stmt, 15))
            )
            results.append(SessionUsageRank(
                sessionID: columnText(stmt, index: 0),
                agent: columnText(stmt, index: 1),
                provider: columnText(stmt, index: 2),
                primaryModel: columnText(stmt, index: 3),
                startedAt: Date(timeIntervalSince1970: started),
                lastActivityAt: Date(timeIntervalSince1970: last),
                durationSeconds: max(0, Int((last - started).rounded())),
                totals: totals
            ))
        }
        return results
    }

    // MARK: - Quota Snapshots & Delta Calculation

    public func recordQuotaSnapshots(_ snapshots: [AccountSnapshot], at timestamp: Date = Date()) throws {
        guard let db else { return }
        let ts = timestamp.timeIntervalSince1970
        var pointsToInsert: [(AccountSnapshot, QuotaWindow)] = []

        for snapshot in snapshots {
            guard case .loaded(let payload) = snapshot.state else { continue }
            for window in payload.windows {
                let latest = latestQuotaPoint(accountID: snapshot.accountID, windowID: window.id)
                let shouldInsert: Bool
                if let latest {
                    let pctChanged = abs(latest.remainingPercent - window.remainingPercent) >= 0.05
                    let resetChanged: Bool = {
                        switch (latest.resetsAt, window.resetsAt) {
                        case (nil, nil): return false
                        case (let a?, let b?): return abs(a.timeIntervalSince(b)) > 60
                        default: return true
                        }
                    }()
                    let agedOut = timestamp.timeIntervalSince(latest.recordedAt) >= 30 * 60
                    shouldInsert = pctChanged || resetChanged || agedOut
                } else {
                    shouldInsert = true
                }
                if shouldInsert {
                    pointsToInsert.append((snapshot, window))
                }
            }
        }

        guard !pointsToInsert.isEmpty else { return }

        try Self.execSQL(db: db, sql: "BEGIN IMMEDIATE;")
        do {
            let insertSQL = """
            INSERT INTO quota_snapshots (
                recorded_at, account_id, provider, alias,
                window_id, window_label, remaining_percent, resets_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?);
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, insertSQL, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw UsageHistoryStoreError.sqlFailed(String(cString: sqlite3_errmsg(db)))
            }
            defer { sqlite3_finalize(stmt) }

            for (snapshot, window) in pointsToInsert {
                sqlite3_reset(stmt)
                sqlite3_clear_bindings(stmt)
                sqlite3_bind_double(stmt, 1, ts)
                bindText(stmt, index: 2, value: snapshot.accountID.uuidString)
                bindText(stmt, index: 3, value: snapshot.provider.rawValue)
                bindText(stmt, index: 4, value: snapshot.alias)
                bindText(stmt, index: 5, value: window.id)
                bindText(stmt, index: 6, value: window.label)
                sqlite3_bind_double(stmt, 7, window.remainingPercent)
                if let resetsAt = window.resetsAt {
                    sqlite3_bind_double(stmt, 8, resetsAt.timeIntervalSince1970)
                } else {
                    sqlite3_bind_null(stmt, 8)
                }
                if sqlite3_step(stmt) != SQLITE_DONE {
                    throw UsageHistoryStoreError.sqlFailed(String(cString: sqlite3_errmsg(db)))
                }
            }
            try Self.execSQL(db: db, sql: "COMMIT;")
        } catch {
            try? Self.execSQL(db: db, sql: "ROLLBACK;")
            throw error
        }
    }

    public func fetchAllQuotaPoints(since: Date) -> [QuotaSnapshotPoint] {
        guard let db else { return [] }
        let sql = """
        SELECT account_id, provider, alias, window_id, window_label, recorded_at, remaining_percent, resets_at
        FROM quota_snapshots WHERE recorded_at >= ? ORDER BY recorded_at ASC;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return [] }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_double(stmt, 1, since.timeIntervalSince1970)
        var rows: [QuotaSnapshotPoint] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let provider = columnText(stmt, index: 1)
            let key = columnText(stmt, index: 0) + "|" + columnText(stmt, index: 3)
            rows.append(QuotaSnapshotPoint(
                seriesID: AccountLabelSanitizer.sanitize(provider: provider, rawAccount: key), provider: provider,
                accountLabel: AccountPrivacyMasker.maskEmailOrAccount(columnText(stmt, index: 2)) ?? "默认",
                windowLabel: MagpieLog.display(columnText(stmt, index: 4)) ?? "默认",
                point: QuotaPointRow(
                    recordedAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 5)),
                    remainingPercent: sqlite3_column_double(stmt, 6),
                    resetsAt: sqlite3_column_type(stmt, 7) == SQLITE_NULL ? nil
                        : Date(timeIntervalSince1970: sqlite3_column_double(stmt, 7))
                )
            ))
        }
        return rows
    }

    public func quotaPoints(accountID: UUID, windowID: String, since: Date) -> [QuotaPointRow] {
        guard let db else { return [] }
        let sql = """
        SELECT recorded_at, remaining_percent, resets_at
        FROM quota_snapshots
        WHERE account_id = ? AND window_id = ? AND recorded_at >= ?
        ORDER BY recorded_at ASC;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return []
        }
        defer { sqlite3_finalize(stmt) }

        bindText(stmt, index: 1, value: accountID.uuidString)
        bindText(stmt, index: 2, value: windowID)
        sqlite3_bind_double(stmt, 3, since.timeIntervalSince1970)

        var rows: [QuotaPointRow] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let recordedAt = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 0))
            let remaining = sqlite3_column_double(stmt, 1)
            let resetsAt: Date? = sqlite3_column_type(stmt, 2) == SQLITE_NULL
                ? nil
                : Date(timeIntervalSince1970: sqlite3_column_double(stmt, 2))
            rows.append(QuotaPointRow(recordedAt: recordedAt, remainingPercent: remaining, resetsAt: resetsAt))
        }
        return rows
    }

    public func computeWindowDeltas(
        for snapshots: [AccountSnapshot],
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [QuotaWindowDelta] {
        let startOfDay = calendar.startOfDay(for: now)
        var deltas: [QuotaWindowDelta] = []

        for snapshot in snapshots {
            for window in snapshot.windows {
                var series: [QuotaPointRow] = []
                if let baseline = latestQuotaPoint(accountID: snapshot.accountID, windowID: window.id, before: startOfDay) {
                    series.append(baseline)
                }
                series.append(contentsOf: quotaPoints(accountID: snapshot.accountID, windowID: window.id, since: startOfDay))

                // Include the live snapshot point if it's newer than stored history.
                let livePoint = QuotaPointRow(
                    recordedAt: snapshot.state.activePayload?.fetchedAt ?? now,
                    remainingPercent: window.remainingPercent,
                    resetsAt: window.resetsAt
                )
                if let last = series.last {
                    if livePoint.recordedAt > last.recordedAt || abs(livePoint.remainingPercent - last.remainingPercent) >= 0.05 {
                        series.append(livePoint)
                    }
                } else {
                    series.append(livePoint)
                }

                let todayConsumed = Self.calculateResetAwareConsumption(points: series, dayStart: startOfDay)
                let (burnRate, etaMinutes, willExhaust) = Self.estimateBurnRateAndExhaustion(
                    points: series,
                    currentRemaining: window.remainingPercent,
                    resetsAt: window.resetsAt,
                    now: now
                )

                deltas.append(QuotaWindowDelta(
                    accountID: snapshot.accountID,
                    windowID: window.id,
                    todayConsumedPercent: todayConsumed,
                    burnRatePerHour: burnRate,
                    estimatedMinutesToExhaustion: etaMinutes,
                    willExhaustBeforeReset: willExhaust
                ))
            }
        }
        return deltas
    }

    /// Computes reset-aware cumulative percentage consumed since `dayStart`.
    static func calculateResetAwareConsumption(points: [QuotaPointRow], dayStart: Date) -> Double {
        guard points.count >= 2 else { return 0 }
        var totalConsumed = 0.0
        for idx in 1..<points.count {
            let prev = points[idx - 1]
            let curr = points[idx]
            guard curr.recordedAt >= dayStart else { continue }

            let resetDetected: Bool = {
                if let prevReset = prev.resetsAt, let currReset = curr.resetsAt,
                   currReset.timeIntervalSince(prevReset) > 300 {
                    return true
                }
                if curr.remainingPercent > prev.remainingPercent + 2.0 {
                    return true
                }
                return false
            }()

            if resetDetected {
                // New quota cycle started: count whatever has already been consumed from 100%.
                let consumedInNewCycle = max(0.0, 100.0 - curr.remainingPercent)
                totalConsumed += consumedInNewCycle
            } else if curr.remainingPercent < prev.remainingPercent {
                totalConsumed += (prev.remainingPercent - curr.remainingPercent)
            }
        }
        return totalConsumed
    }

    /// Estimates recent burn rate (% per hour) over the last 2 hours without crossing a quota reset.
    static func estimateBurnRateAndExhaustion(
        points: [QuotaPointRow],
        currentRemaining: Double,
        resetsAt: Date?,
        now: Date
    ) -> (burnRatePerHour: Double?, etaMinutes: Int?, willExhaustBeforeReset: Bool) {
        let lookbackStart = now.addingTimeInterval(-2 * 3600)
        let recent = points.filter { $0.recordedAt >= lookbackStart }
        guard recent.count >= 2 else { return (nil, nil, false) }

        // Walk backward from the latest point until hitting a reset boundary.
        var segmentStartIndex = recent.count - 1
        for i in stride(from: recent.count - 1, through: 1, by: -1) {
            let prev = recent[i - 1]
            let curr = recent[i]
            let crossedReset: Bool = {
                if let pr = prev.resetsAt, let cr = curr.resetsAt, cr.timeIntervalSince(pr) > 300 {
                    return true
                }
                return curr.remainingPercent > prev.remainingPercent + 2.0
            }()
            if crossedReset {
                break
            }
            segmentStartIndex = i - 1
        }

        let startPoint = recent[segmentStartIndex]
        let endPoint = recent[recent.count - 1]
        let elapsedSeconds = endPoint.recordedAt.timeIntervalSince(startPoint.recordedAt)
        let drop = startPoint.remainingPercent - endPoint.remainingPercent

        // Require at least 10 minutes of span and 1.0% drop to avoid noisy projections.
        guard elapsedSeconds >= 600, drop >= 1.0 else {
            return (nil, nil, false)
        }

        let ratePerHour = drop / (elapsedSeconds / 3600.0)
        guard ratePerHour > 0.01 else {
            return (nil, nil, false)
        }

        let clampedRemaining = max(0.0, currentRemaining)
        let etaMinutes = Int(((clampedRemaining / ratePerHour) * 60.0).rounded())
        let willExhaust: Bool
        if let resetsAt, clampedRemaining > 0 {
            let projectedHit = now.addingTimeInterval(Double(etaMinutes) * 60.0)
            willExhaust = projectedHit < resetsAt
        } else {
            willExhaust = false
        }

        return (ratePerHour, etaMinutes, willExhaust)
    }

    private func latestQuotaPoint(accountID: UUID, windowID: String, before cutoff: Date? = nil) -> QuotaPointRow? {
        guard let db else { return nil }
        let sql: String
        if cutoff != nil {
            sql = """
            SELECT recorded_at, remaining_percent, resets_at
            FROM quota_snapshots
            WHERE account_id = ? AND window_id = ? AND recorded_at < ?
            ORDER BY recorded_at DESC
            LIMIT 1;
            """
        } else {
            sql = """
            SELECT recorded_at, remaining_percent, resets_at
            FROM quota_snapshots
            WHERE account_id = ? AND window_id = ?
            ORDER BY recorded_at DESC
            LIMIT 1;
            """
        }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return nil
        }
        defer { sqlite3_finalize(stmt) }

        bindText(stmt, index: 1, value: accountID.uuidString)
        bindText(stmt, index: 2, value: windowID)
        if let cutoff {
            sqlite3_bind_double(stmt, 3, cutoff.timeIntervalSince1970)
        }

        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        let recordedAt = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 0))
        let remaining = sqlite3_column_double(stmt, 1)
        let resetsAt: Date? = sqlite3_column_type(stmt, 2) == SQLITE_NULL
            ? nil
            : Date(timeIntervalSince1970: sqlite3_column_double(stmt, 2))
        return QuotaPointRow(recordedAt: recordedAt, remainingPercent: remaining, resetsAt: resetsAt)
    }

    // MARK: - SQLite Helpers

    private func bindText(_ stmt: OpaquePointer, index: Int32, value: String) {
        sqlite3_bind_text(stmt, index, value, -1, sqliteTransient)
    }

    private func columnText(_ stmt: OpaquePointer, index: Int32) -> String {
        guard let cStr = sqlite3_column_text(stmt, index) else { return "" }
        return String(cString: cStr)
    }
}
