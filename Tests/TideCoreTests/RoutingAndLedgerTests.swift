import Foundation
import Testing
@testable import TideCore

private final class ObservabilityFakeFiles: FileAccessing, @unchecked Sendable {
    private let lock = NSLock()
    private var files: [String: Data] = [:]
    private var reads: [String: Int] = [:]
    func readCount(_ path: String) -> Int { lock.withLock { reads[expandPath(path), default: 0] } }
    private var directories: [String: [String]] = [:]

    func setFile(_ path: String, _ data: Data) {
        lock.lock(); defer { lock.unlock() }
        files[expandPath(path)] = data
    }

    func setDirectory(_ path: String, entries: [String]) {
        lock.lock(); defer { lock.unlock() }
        directories[expandPath(path)] = entries
    }

    func expandPath(_ path: String) -> String { NSString(string: path).expandingTildeInPath }
    func fileExists(atPath path: String) -> Bool { lock.withLock { files[expandPath(path)] != nil } }
    func isExecutableFile(atPath path: String) -> Bool { false }
    func readData(atPath path: String) throws -> Data {
        try lock.withLock {
            guard let data = files[expandPath(path)] else {
                throw NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoSuchFileError)
            }
            reads[expandPath(path), default: 0] += 1
            return data
        }
    }
    func writeDataAtomically(_ data: Data, toPath path: String) throws { Issue.record("Unexpected write") }
    func listDirectory(atPath path: String) -> [String] { lock.withLock { directories[expandPath(path)] ?? [] } }
}

private struct ObservabilityClock: ClockProviding {
    let date: Date
    func now() -> Date { date }
}

private func iso(_ value: String) -> Date {
    FastRFC3339Parser.parse(value)!
}

private struct TraceEnvironment: EnvironmentReading {
    var values: [String: String] = [:]
    func value(for key: String) -> String? { values[key] }
    func homeDirectoryPath() -> String { "/unused" }
}

private actor TraceHTTP: HTTPClient {
    private(set) var requests: [HTTPRequest] = []
    var replies: [HTTPResponse]
    init(_ replies: [HTTPResponse]) { self.replies = replies }
    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        requests.append(request)
        guard !replies.isEmpty else { throw URLError(.cannotConnectToHost) }
        return replies.removeFirst()
    }
}

private final class TraceClock: ClockProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var date = iso("2026-12-19T10:00:00Z")
    func now() -> Date { lock.withLock { date } }
    func advance(_ seconds: Double) { lock.withLock { date.addTimeInterval(seconds) } }
}

private let tracePending = #"""
{"id":41,"time":"2026-12-19T10:00:00.003Z","agent":"pi","provider":"codex","done":false,
 "sessionTitle":"Pair alice@example.com with bob@work.org","moved":{"to":"privateSeat","why":"timeout"},
 "order":[{"id":"secret-seat-1","name":"Seat","who":"alice@example.com","provider":"codex","icon":"file:abc.ico",
 "fast":true,"fallback":true,"rest":{"why":"rate limit","status":429},"used":37,"due":"2026-12-21T01:00:00Z",
 "lateTps":21.5,"context":128000,"aside":true,"why":"speed","balance":"$10","amount":10,"limit":20,"unit":"USD"},
 {"id":"secret-seat-2","accountLabel":"internalAlias","rest":true}],"tries":[{"id":"secret-seat-1","ms":93}],
 "masked":{"key":"hidden-mask-value","n":2,"distinct":1,"kinds":{"EMAIL":2}},
 "prompt":{"tokens":800,"parts":[{"kind":"skills","tokens":200,"items":[{"name":"hidden-tool"}]},
 {"kind":"hidden-kind","tokens":600}]}}
"""#

private let traceCompleted = #"""
{"id":42,"time":"2026-12-19T10:01:00Z","done":true,"provider":"codex","model":"gpt-5.2","millis":1350,
 "status":200,"moved":{"to":"bob@work.org","why":"retry"},"order":[{"id":"a","provider":"other"},
 {"id":"b","icon":"file:final.png","ultra":true,"provider":"codex","who":"bob@work.org"}],
 "tries":[{"id":"a","error":"hidden-failure","ms":90},{"id":"b","status":200,"ms":1260,"wire":"gpt-5.2"}],
 "usage":[{"input":1000,"output":200,"cache_read":300,"cache_write":100}]}
"""#

private func traceReply(_ seq: Int, _ rows: [String]) -> HTTPResponse {
    let json = #"{"seq":\#(seq),"routes":[\#(rows.joined(separator: ","))]}"#
    return HTTPResponse(statusCode: 200, body: Data(json.utf8))
}

private let ledgerJSONL = """
{"t":"2026-12-19T10:00:00Z","agent":"codex","provider":"codex","providerAccount":"alice@example.com","model":"gpt-5.2","served":"gpt-5.2","req":"gpt-5.2","in":1000,"out":500,"cache_read":2000,"cache_write":100,"reasoning":100,"ms":2000,"ttft_ms":400,"flow_ms":1500,"status":200,"session":"session-1","route_id":11,"tier_served":"priority","request_type":"agent","stop":"end_turn"}
{"t":"2026-12-19T11:00:00Z","agent":"claude","provider":"claude","providerAccount":"bob@example.org","model":"claude/opus-5.5","served":"opus-5.5","req":"opus-5.5","in":100,"out":50,"cache_read":0,"cache_write":0,"ms":1000,"ttft_ms":200,"status":500,"upstream_status":502,"err":"secret upstream failure","session":"session-2"}
{"t":"2026-12-19T12:00:00Z","agent":"claude","provider":"claude","providerAccount":"bob@example.org","model":"opus-5.5","served":"sonnet-5.5","req":"opus-5.5","in":50,"out":25,"cache_read":50,"cache_write":0,"ms":1000,"ttft_ms":100,"status":200,"tier_served":"fast"}
{"t":"2026-12-18T10:00:00Z","agent":"codex","provider":"codex","providerAccount":"alice@example.com","model":"gpt-5.2","served":"gpt-5.2","in":10,"out":10,"status":200}
{"t":"2026-12-19T13:00:00Z","agent":"codex","provider":"codex","kind":"mcp","model":"tool"}
"""

private let routingJSONL = """
{"id":101,"time":"2026-12-19T10:00:00Z","agent":"codex","session":"sess-a","folder":"/Users/private/project","model":"gpt-5.2","served":"gpt-5.2","provider":"codex","group":{"id":"grp-1","ref":"auto","name":"Primary","routing":"auto","affinity":"session","auto":true,"members":["seat-a","seat-b"]},"affinity":{"mode":"sticky","turn":2,"within":true,"last":"seat-a","kept":true,"why":"same_session","cacheRead":100,"cacheWrite":50},"order":[{"id":"seat-a","provider":"codex","name":"Codex Public","who":"alice@example.com","accountId":"account-secret-101","kind":"oauth","plan":"pro","model":"gpt-5.2","used":42,"usedWindow":"5h","weekLow":false,"renews":["2026-12-20T00:00:00Z"]},{"id":"seat-b","provider":"speedbear","name":"SpeedBear","who":"speedbear","accountId":"account-secret-102","kind":"api","used":80}],"tries":[{"id":"seat-a","model":"gpt-5.2","served":"gpt-5.2","effort":"high","start":"2026-12-19T10:00:00Z","done":true,"status":200,"ms":1200,"ttft":250,"firstText":300,"firstReasoning":100,"flow":900}],"usage":[{"provider":"codex","model":"gpt-5.2","in":1000,"out":500,"cache_read":2000,"cache_write":100,"reasoning":100}],"prompt":{"window":128000,"tokens":10000,"turns":4,"parts":[{"kind":"system","tokens":1000},{"kind":"tools","tokens":2000},{"kind":"chat","tokens":7000}]},"masked":{"n":2,"distinct":2,"key":"secret-mask-key-xyz","kinds":{"EMAIL":1,"SECRET":1}},"done":true,"status":200,"ms":1200,"ttft":250,"flow":900}
{"id":102,"time":"2026-12-19T10:01:00Z","agent":"claude","model":"opus-5.5","served":"sonnet-5.5","provider":"claude","order":[{"id":"seat-c","provider":"claude","name":"Claude","who":"bob@example.org","accountId":"account-secret-103"}],"tries":[{"id":"seat-c","model":"opus-5.5","status":500,"error":"secret-upstream-token","fail":true,"done":true},{"id":"seat-c","model":"sonnet-5.5","served":"sonnet-5.5","status":200,"done":true}],"usage":[{"provider":"claude","model":"sonnet-5.5","in":100,"out":50}],"prompt":{"window":128000,"tokens":5000,"turns":2,"parts":[{"kind":"system","tokens":500},{"kind":"tools","tokens":500},{"kind":"chat","tokens":4000}]},"done":true,"status":200,"ms":2000}
{"id":103,"time":"2026-12-19T10:02:00Z","agent":"codex","provider":"codex","order":[],"tries":[],"usage":[],"done":true,"status":502,"error":"super-secret-error-body"}
"""

private let quotaJSON = """
{
  "Claude|alice@example.com": {
    "5h": [
      {"at":"2026-12-17T00:00:00Z","left":90,"resetsAt":"2026-12-17T05:00:00Z"},
      {"at":"2026-12-19T00:00:00Z","left":40,"resetsAt":"2026-12-19T05:00:00Z"}
    ],
    "7d": [{"at":"2026-12-18T00:00:00Z","left":70}]
  },
  "Codex|speedbear": {
    "5h": [{"at":"2026-12-19T01:00:00Z","left":80}]
  }
}
"""

@Suite("Usage Ledger, Routing & Observability Readers")
struct RoutingAndLedgerTests {
    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }

    @Test("AccountPrivacyMasker masks emails and keys while preserving public provider labels")
    func privacyMasker() {
        #expect(AccountPrivacyMasker.maskEmailOrAccount("alice@example.com") == "ali***@***.com")
        #expect(AccountPrivacyMasker.maskEmailOrAccount("bob.me@example.org") == "bob***@***.org")
        #expect(AccountPrivacyMasker.maskEmailOrAccount("sk-proj-123456789f2a") == "sk-***9f2a")
        #expect(AccountPrivacyMasker.maskEmailOrAccount("acct_123456") == "acct_***")
        #expect(AccountPrivacyMasker.maskEmailOrAccount("speedbear") == "speedbear")
        #expect(AccountPrivacyMasker.maskEmailOrAccount("主力") == "主*")
        #expect(AccountPrivacyMasker.maskEmailOrAccount("x") == "*")
        #expect(AccountPrivacyMasker.maskEmailOrAccount(nil) == nil)
        #expect(AccountPrivacyMasker.strictHide("alice@example.com") == "已隐藏账号")
        #expect(AccountPrivacyMasker.strictHide(nil) == "已隐藏账号")
    }

    @Test("GzipDecompressor decodes gzip data and rejects corrupt input or oversized output")
    func gzipDecompressor() {
        let compressed = Data(base64Encoded: "H4sIACmpJmsAA6tWykxRsjLUUSrJzE1VslIyMjAy0zU00jW0DDE0sDIAoSglHaXE9NS8EqB0cn5KaoVSLVc1WJsRLm2G6NpyEktTUoH6AAoN1rhvAAAA")!
        let decoded = GzipDecompressor.decompress(compressed)
        let expected = Data("""
        {"id":1,"time":"2026-12-19T10:00:00Z","agent":"codex"}
        {"id":2,"time":"2026-12-19T10:01:00Z","agent":"claude"}

        """.utf8)
        #expect(decoded == expected)
        #expect(GzipDecompressor.decompress(compressed + compressed) == expected + expected)
        #expect(GzipDecompressor.decompress(compressed, maxOutputBytes: expected.count) == expected)
        #expect(GzipDecompressor.decompress(Data("not gzip".utf8)) == nil)
        #expect(GzipDecompressor.decompress(Data()) == nil)
        #expect(GzipDecompressor.decompress(compressed, maxOutputBytes: 10) == nil)
        #expect(GzipDecompressor.decompress(compressed.dropLast(4)) == nil)
    }

    @Test("MagpieLedgerReader computes KPIs, prices, filters, mismatch, and masks accounts")
    func ledgerReader() throws {
        let files = ObservabilityFakeFiles()
        files.setFile("~/.config/magpie/usage.jsonl", Data(ledgerJSONL.utf8))
        files.setDirectory("~/.config/magpie/usage-archive", entries: ["unrelated.txt"])
        let pricing = MagpiePricingCatalog(customOverrides: [
            "gpt-5.2": ModelPriceSpec(inputPerMillion: 10, outputPerMillion: 20, cacheReadPerMillion: 1, cacheWritePerMillion: 2),
            "opus-5.5": ModelPriceSpec(inputPerMillion: 100, outputPerMillion: 100),
            "sonnet-5.5": ModelPriceSpec(inputPerMillion: 10, outputPerMillion: 20)
        ])
        let reader = MagpieLedgerReader(fileAccess: files)
        let now = iso("2026-12-19T15:00:00Z")
        let today = reader.buildLedger(period: .today, pricing: pricing, now: now, calendar: utc)
        #expect(today.rows.count == 3)
        #expect(today.rows.first?.servedModel == "sonnet-5.5")
        #expect(today.rows.map(\.timestamp) == today.rows.map(\.timestamp).sorted(by: >))
        #expect(today.kpis.totalCalls == 3)
        #expect(today.kpis.errorCalls == 1)
        #expect(today.kpis.servedMismatchCount == 1)
        #expect(today.kpis.fastCalls == 2)
        #expect(today.kpis.totalTokens == 1000 + 500 + 2000 + 100 + 100 + 50 + 50 + 25 + 50)
        #expect(today.kpis.cacheSavingsUSD > 0)
        #expect(today.kpis.avgTTFTMs == 700.0 / 3.0)
        #expect(abs(today.kpis.totalCostUSD - 0.0382) < 0.000001)
        #expect(today.rows.map(\.accountLabel).contains("ali***@***.com"))
        #expect(today.rows.first { $0.agent == "claude" && $0.isModelMismatch }?.isFast == true)
        #expect(today.filters.agents == ["claude", "codex"])
        #expect(reader.buildLedger(period: .today, statusFilter: .errors, pricing: pricing, now: now, calendar: utc).rows.count == 1)
        #expect(reader.buildLedger(period: .today, statusFilter: .mismatch, pricing: pricing, now: now, calendar: utc).rows.count == 1)
        #expect(reader.buildLedger(period: .today, statusFilter: .fast, pricing: pricing, now: now, calendar: utc).rows.count == 2)
        #expect(reader.buildLedger(period: .today, agent: "claude", pricing: pricing, now: now, calendar: utc).rows.count == 2)
        #expect(reader.buildLedger(period: .today, query: "ali***", pricing: pricing, now: now, calendar: utc).rows.count == 1)
        #expect(reader.buildLedger(period: .today, limit: 1, pricing: pricing, now: now, calendar: utc).rows.count == 1)
        #expect(reader.buildLedger(period: .today, limit: 1, pricing: pricing, now: now, calendar: utc).totalMatched == 3)
        #expect(reader.buildLedger(period: .last24h, pricing: pricing, now: now, calendar: utc).rows.count == 3)
        #expect(reader.buildLedger(period: .day7, pricing: pricing, now: now, calendar: utc).rows.count == 4)
        #expect(reader.buildLedger(period: .all, pricing: pricing, now: now, calendar: utc).rows.count == 4)
        let json = String(decoding: try JSONEncoder().encode(today), as: UTF8.self)
        #expect(!json.contains("alice@example.com"))
        #expect(!json.contains("bob@example.org"))
        #expect(!json.contains("secret upstream failure"))
    }

    @Test("MagpieRoutingReader parses plain and gzipped logs, masks at source, strips secrets, and supports afterID")
    func routingReader() throws {
        let files = ObservabilityFakeFiles()
        let gz = Data(base64Encoded: "H4sIACmpJmsAA6tWykxRsjLUUSrJzE1VslIyMjAy0zU00jW0DDE0sDIAoSglHaXE9NS8EqB0cn5KaoVSLVc1WJsRLm2G6NpyEktTUoH6AAoN1rhvAAAA")!
        files.setFile("~/.config/magpie/routing/2026-12-19.jsonl", Data(routingJSONL.utf8))
        files.setFile("~/.config/magpie/routing/2026-12-18.jsonl.gz", gz)
        files.setDirectory("~/.config/magpie/routing", entries: ["2026-12-18.jsonl.gz", "2026-12-19.jsonl", "notes.txt", "bad-date.jsonl"])
        let pricing = MagpiePricingCatalog(customOverrides: [
            "gpt-5.2": ModelPriceSpec(inputPerMillion: 10, outputPerMillion: 20, cacheReadPerMillion: 1, cacheWritePerMillion: 2)
        ])
        let reader = MagpieRoutingReader(fileAccess: files)
        let now = iso("2026-12-19T15:00:00Z")
        #expect(reader.availableDates() == ["2026-12-19", "2026-12-18"])
        let response = reader.buildRouting(date: "2026-12-19", pricing: pricing, now: now, calendar: utc)
        #expect(response.isToday)
        #expect(response.selectedDate == "2026-12-19")
        #expect(response.latestID == 103)
        #expect(response.stats.totalCount == 3)
        #expect(response.stats.reroutedCount == 1)
        #expect(response.stats.errorCount == 1)
        #expect(response.routes.map(\.id) == [103, 102, 101])
        let route = response.routes.first { $0.id == 101 }!
        #expect(route.candidates.count == 2)
        #expect(route.candidates[0].accountLabel == "ali***@***.com")
        #expect(route.candidates[1].accountLabel == "speedbear")
        #expect(route.candidates[0].renewsAt != nil)
        #expect(route.attempts.first?.startedAt != nil)
        #expect(route.group?.members == ["seat-0", "seat-1"])
        #expect(route.prompt?.parts.count == 3)
        #expect(route.masked?.count == 2 && route.masked?.distinctCount == 2)
        #expect(route.costUSD > 0)
        #expect(route.tokensPerSecond != nil)
        let rerouted = response.routes.first { $0.id == 102 }!
        #expect(rerouted.isRerouted)
        #expect(rerouted.attempts[0].error == "上游请求失败")
        #expect(rerouted.isModelMismatch)
        let encoded = String(decoding: try JSONEncoder().encode(response), as: UTF8.self)
        for secret in ["alice@example.com", "bob@example.org", "account-secret-101", "account-secret-102",
                       "account-secret-103", "secret-mask-key-xyz", "secret-upstream-token", "super-secret-error-body"] {
            #expect(!encoded.contains(secret))
        }
        #expect(encoded.contains("ali***@***.com"))
        let incremental = reader.buildRouting(date: "2026-12-19", afterID: 101, pricing: pricing, now: now, calendar: utc)
        #expect(incremental.routes.map(\.id) == [103, 102])
        #expect(incremental.latestID == 103)
        #expect(incremental.stats.totalCount == 3)
        let limited = reader.buildRouting(date: "2026-12-19", limit: 1, pricing: pricing, now: now, calendar: utc)
        #expect(limited.routes.map(\.id) == [103])
        #expect(limited.stats.totalCount == 3)
        let archive = reader.buildRouting(date: "2026-12-18", pricing: pricing, now: now, calendar: utc)
        #expect(archive.routes.map(\.id) == [2, 1])
        #expect(!archive.isToday)
        let invalidDate = reader.buildRouting(date: "not-a-date", pricing: pricing, now: now, calendar: utc)
        #expect(invalidDate.selectedDate == "2026-12-19")
    }

    @Test("Routing prompts preserve all seven Magpie parts and merge the largest items per kind")
    func routingPromptItems() throws {
        let kinds = ["system", "tools", "skills", "memory", "files", "results", "chat"]
        var parts: [LogObject] = kinds.map { ["kind": $0, "tokens": 100, "items": [["name": $0, "tokens": 100]]] }
        let tools: [LogObject] = (1...18).map { ["name": "tool-\($0)", "tokens": $0, "tag": "mcp", "n": 3] }
        parts.append(["kind": "TOOLS", "tokens": 171, "items": tools])
        let line: LogObject = [
            "id": Int64(12), "time": "2026-12-19T12:00:00Z",
            "prompt": ["window": 128000, "turns": 6, "counted": true, "held": false, "parts": parts] as LogObject
        ]
        let prompt = try #require(MagpieRoutingReader.parseRecord(line, pricing: .init())?.prompt)
        #expect(prompt.window == 128000 && prompt.tokens == 871 && prompt.turns == 6)
        #expect(prompt.counted == true && prompt.held == false)
        #expect(prompt.parts.map(\.kind) == kinds.sorted())
        #expect(prompt.parts.allSatisfy { $0.items.first?.name == $0.kind })
        let merged = try #require(prompt.parts.first { $0.kind == "tools" })
        #expect(merged.tokens == 271 && merged.share == 271.0 / 871)
        #expect(merged.items.map(\.tokens) == [100] + Array((4...18).reversed()))
        let tool = try #require(merged.items.dropFirst().first)
        #expect(tool == ContextPromptItem(id: "tools-18-tool-18", name: "tool-18", tag: "mcp", tokens: 18, count: 3))
        let encoded = try JSONEncoder().encode(prompt)
        #expect(try JSONDecoder().decode(RoutingPromptSummary.self, from: encoded) == prompt)
    }

    @Test("Prompt item names and IDs stay inside the route privacy boundary")
    func routingPromptItemPrivacy() throws {
        let raw = #"""
        {"id":13,"time":"2026-12-19T12:00:00Z","order":[{"accountId":"private-id","who":"privateAlias"}],
         "masked":{"key":"private-key"},"prompt":{"parts":[{"kind":"files","tokens":150,"items":[
          {"name":"/Users/alice/secret/App.swift","tokens":30,"tag":"read","n":1},
          {"name":"/Users/alice/main.swift","tokens":29,"tag":"hidden-tag"},
          {"name":"C:\\Users\\alice\\Notes.txt","tokens":28}, {"name":"~/docs/src/File.swift","tokens":27},
          {"name":"alice@example.com","tokens":9}, {"name":"privateAlias report","tokens":8},
          {"name":"sk-hidden","tokens":7}, {"name":"acct_hidden","tokens":6}, {"name":"Bearer hidden","tokens":5},
          {"name":"ghp_hidden","tokens":4}, {"name":"github_pat_hidden","tokens":3}, {"name":"~/src/eyJhidden","tokens":2},
          {"name":"/private-id/src/drop.swift","tokens":10}, {"name":"private-key entry","tokens":10},
          {"name":"hidden-tool"}, {"name":"hidden-zero","tokens":0}, {"name":"hidden-flag","tokens":true},
          {"name":"hidden-fraction","tokens":1.5}, {"name":" ","tokens":1}, {"name":"/Users/alice","tokens":1}
         ]}]}}
        """#
        let line = try #require(JSONSerialization.jsonObject(with: Data(raw.utf8)) as? LogObject)
        let prompt = try #require(MagpieRoutingReader.parseRecord(line, pricing: .init())?.prompt)
        let items = try #require(prompt.parts.first?.items)
        #expect(items.count == 12)
        #expect(items.prefix(4).map(\.name) == ["secret/App.swift", "main.swift", "Notes.txt", "src/File.swift"])
        #expect(items.first?.tag == "read" && items.first?.count == nil)
        #expect(items.dropFirst().allSatisfy { $0.tag == nil })
        #expect(items.dropFirst(4).allSatisfy { $0.name.contains("***") })
        let json = String(decoding: try JSONEncoder().encode(prompt), as: UTF8.self)
        for secret in ["Users", "alice", "example.com", "private", "hidden", "drop.swift"] {
            #expect(!json.contains(secret))
        }
    }

    @Test("Legacy routing summaries and standalone context shares decode without item metadata")
    func legacyPromptDecoding() throws {
        let part = #"{"id":"history","kind":"history","tokens":42,"share":1}"#
        let raw = #"{"window":200000,"tokens":42,"parts":[\#(part)]}"#
        let decoder = JSONDecoder()
        let share = try decoder.decode(ContextPartShare.self, from: Data(part.utf8))
        let prompt = try decoder.decode(RoutingPromptSummary.self, from: Data(raw.utf8))
        #expect(share.items.isEmpty)
        #expect(prompt.parts == [share])
        #expect(prompt.counted == nil && prompt.held == nil && prompt.turns == nil)
    }

    @Test("MagpieRoutingReader builds per-agent context overview with System, Tools, and History")
    func contextOverview() {
        let files = ObservabilityFakeFiles()
        files.setFile("~/.config/magpie/routing/2026-12-19.jsonl", Data(routingJSONL.utf8))
        files.setDirectory("~/.config/magpie/routing", entries: ["2026-12-19.jsonl"])
        let reader = MagpieRoutingReader(fileAccess: files)
        let overview = reader.buildContextOverview(date: "2026-12-19", now: iso("2026-12-19T23:00:00Z"))
        #expect(overview.date == "2026-12-19")
        #expect(overview.totalSamples == 2)
        #expect(overview.agents.count == 2)
        let codex = overview.agents.first { $0.agent == "codex" }!
        #expect(codex.sampleCount == 1)
        #expect(codex.avgPromptTokens == 10000)
        #expect(codex.maxPromptTokens == 10000)
        #expect(codex.windowSize == 128000)
        #expect(codex.avgFillRatio > 0.07 && codex.avgFillRatio < 0.08)
        #expect(codex.avgTurns == 4)
        #expect(codex.parts.map(\.kind) == ["System", "Tools & MCP", "History"])
        #expect(codex.parts.map(\.tokens) == [1000, 2000, 7000])
        #expect(abs(codex.parts.reduce(0.0) { $0 + $1.share } - 1.0) < 0.0001)
        let claude = overview.agents.first { $0.agent == "claude" }!
        #expect(claude.parts.map(\.tokens) == [500, 500, 4000])
    }

    @Test("MagpieQuotaHistoryReader parses JSON, masks accounts, merges SQLite snapshots, and filters days")
    func quotaHistoryReader() async throws {
        let files = ObservabilityFakeFiles()
        files.setFile("~/.config/magpie/quota-history.json", Data(quotaJSON.utf8))
        let store = try UsageHistoryStore(databasePath: ":memory:")
        let now = iso("2026-12-19T12:00:00Z")
        let accountID = UUID()
        func snapshot(left: Double, at: Date) -> AccountSnapshot {
            AccountSnapshot(accountID: accountID, provider: .antigravity, alias: "ops@example.com", source: .systemDefault,
                            state: .loaded(QuotaPayload(planBadge: "Pro",
                                windows: [QuotaWindow(id: "5h", label: "5h", remainingPercent: left, resetsAt: nil)], fetchedAt: at)))
        }
        try await store.recordQuotaSnapshots([snapshot(left: 90, at: now.addingTimeInterval(-7200))], at: now.addingTimeInterval(-7200))
        try await store.recordQuotaSnapshots([snapshot(left: 50, at: now.addingTimeInterval(-600))], at: now.addingTimeInterval(-600))
        let reader = MagpieQuotaHistoryReader(fileAccess: files)
        let history = await reader.buildQuotaHistory(days: 3, store: store, now: now)
        #expect(history.days == 3)
        #expect(history.series.count == 4)
        let claude5h = history.series.first { $0.source == "magpie" && $0.windowLabel == "5h" && $0.provider == "Claude" }!
        #expect(claude5h.accountLabel == "ali***@***.com")
        #expect(claude5h.points.map(\.remainingPercent) == [90, 40])
        #expect(claude5h.points[0].resetsAt != nil)
        let claude7d = history.series.first { $0.source == "magpie" && $0.windowLabel == "7d" }!
        #expect(claude7d.points.count == 1)
        let speedbear = history.series.first { $0.provider == "Codex" }!
        #expect(speedbear.accountLabel == "speedbear")
        let tide = history.series.first { $0.source == "tide" }!
        #expect(tide.accountLabel == "ops***@***.com")
        #expect(tide.points.map(\.remainingPercent) == [90, 50])
        #expect(tide.points.map(\.recordedAt) == tide.points.map(\.recordedAt).sorted())
        let encoded = String(decoding: try JSONEncoder().encode(history), as: UTF8.self)
        #expect(!encoded.contains("alice@example.com"))
        #expect(!encoded.contains("ops@example.com"))
        let oneDay = await reader.buildQuotaHistory(days: 1, store: store, now: now)
        #expect(oneDay.series.first { $0.provider == "Claude" && $0.windowLabel == "7d" } == nil)
        let clamped = await reader.buildQuotaHistory(days: 999, store: store, now: now)
        #expect(clamped.days == 90)
    }

    @Test("AnalyticsQueryEngine.buildRecap computes yearly totals, rankings, busiest day, and years")
    func yearlyRecap() async throws {
        let store = try UsageHistoryStore(databasePath: ":memory:")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = iso("2026-12-19T23:00:00Z")
        func epoch(_ string: String) -> Int64 { Int64(calendar.startOfDay(for: iso(string)).timeIntervalSince1970) }
        var batch: [HourlyUsageDeltaKey: HourlyUsageDeltaValue] = [:]
        func add(_ hour: String, provider: String, account: String, agent: String, model: String, calls: Int, tokens: Int, cost: Double) {
            var value = HourlyUsageDeltaValue()
            value.calls = calls
            value.inputTokens = tokens
            value.outputTokens = tokens
            value.costUSD = cost
            value.pricedCalls = calls
            batch[HourlyUsageDeltaKey(hourEpoch: epoch(hour), provider: provider, accountLabel: account, agent: agent, model: model)] = value
        }
        add("2025-12-31T00:00:00Z", provider: "codex", account: "默认", agent: "codex", model: "old-model", calls: 1, tokens: 10, cost: 0.1)
        add("2026-01-02T00:00:00Z", provider: "codex", account: "默认", agent: "codex", model: "gpt-5.2", calls: 2, tokens: 100, cost: 1.0)
        add("2026-03-04T00:00:00Z", provider: "claude", account: "默认", agent: "claude", model: "gpt-5.2", calls: 5, tokens: 300, cost: 2.5)
        add("2026-03-04T05:00:00Z", provider: "claude", account: "默认", agent: "claude", model: "opus-5.5", calls: 1, tokens: 50, cost: 0.5)
        let cursor = IngestCursor(sourcePath: "test", inode: 1, byteOffset: 0, fileSize: 0, ingestedRecords: 4, updatedAt: now)
        try await store.applyUsageBatch(hourlyDeltas: batch, sessionDeltas: [:], cursor: cursor)
        let engine = AnalyticsQueryEngine(store: store, balanceReader: MagpieBalanceReader(), clock: ObservabilityClock(date: now))
        let recap = await engine.buildRecap(year: 2026, fxRateCNY: 7.2, now: now, calendar: calendar)
        #expect(recap.year == 2026)
        #expect(recap.availableYears == [2026, 2025])
        #expect(recap.totalCalls == 8)
        #expect(recap.totalTokens == 900)
        #expect(recap.inputTokens == 450)
        #expect(recap.outputTokens == 450)
        #expect(recap.costUSD == 4.0)
        #expect(recap.activeDays == 2)
        #expect(recap.fromDate == "2026-01-02")
        #expect(recap.toDate == "2026-03-04")
        #expect(recap.busiestDay?.dateKey == "2026-03-04")
        #expect(recap.busiestDay?.calls == 6)
        #expect(recap.busiestDay?.totalTokens == 700)
        #expect(recap.topModels.first?.name == "gpt-5.2")
        #expect(recap.topModels.first?.calls == 7)
        #expect(recap.topModels.first?.shareOfTokens == 400.0 / 450.0)
        #expect(recap.topAgents.first?.name == "claude")
        #expect(recap.topProviders.first?.name == "claude")
        #expect(recap.fxRateCNY == 7.2)
        let defaultYear = await engine.buildRecap(year: nil, fxRateCNY: nil, now: now, calendar: calendar)
        #expect(defaultYear.year == 2026)
        let missing = await engine.buildRecap(year: 2020, fxRateCNY: nil, now: now, calendar: calendar)
        #expect(missing.totalCalls == 0)
        #expect(missing.busiestDay == nil)
        #expect(missing.fromDate == nil)
        #expect(missing.availableYears == [2026, 2025])
    }

    @Test("Remote overview removes identity data from the hero, every cached payload, source and error")
    func overviewPrivacy() async throws {
        let files = ObservabilityFakeFiles()
        let store = try UsageHistoryStore(databasePath: ":memory:")
        let engine = AnalyticsQueryEngine(store: store, balanceReader: MagpieBalanceReader(fileAccess: files))
        let email = "alice@example.com", path = "/Users/alice/.profile"
        let payload = QuotaPayload(planBadge: "Pro", windows: [.init(id: "5h", label: "5h", remainingPercent: 10)],
                                   fetchedAt: Date(), sourceLabel: path, accountEmail: email)
        let states: [AccountLoadState] = [
            .loaded(payload), .loading(cached: payload), .error(message: path, cached: payload),
            .authExpired(message: email, cached: payload), .rateLimited(retryAt: nil, cached: payload),
            .unconfigured(hint: path), .accountSuspended(message: email, cached: payload), .idle
        ]
        let sources: [AccountSource] = [.isolatedProfile(path: path), .externalSwitcher(tool: path, slot: email),
                                        .appKeychain(slotID: email)]
        let snapshots = states.enumerated().map { index, state in
            AccountSnapshot(accountID: UUID(), provider: .codex, alias: index == states.count - 1 ? "主力" : email,
                            source: sources[index % sources.count], state: state)
        }
        let result = await engine.buildOverview(snapshots: snapshots, fxRateCNY: nil, hostName: "test")
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        let json = String(decoding: try encoder.encode(result), as: UTF8.self)
        #expect(!json.contains("@"))
        #expect(!json.contains("/Users/"))
        #expect(!json.contains("alice"))
        #expect(result.hero.tightestAccountAlias == result.snapshots.first?.alias)
        #expect(result.snapshots.last?.alias == "主力")
        #expect(result.snapshots.dropLast().last?.state == .error(message: "账号已暂停或受限，请在 Mac 上查看详情。", cached: nil))
        #expect(!json.contains("accountSuspended"))
        #expect(result.snapshots.compactMap { $0.state.activePayload }.count == 5)
        #expect(snapshots.first?.state.activePayload?.accountEmail == email)
    }

    @Test("Routing anonymizes unknown references, bounds percentages and keeps the last revision per ID")
    func routingPrivacyAndDuplicates() throws {
        let files = ObservabilityFakeFiles()
        let raw = """
        {"id":7,"time":"2026-12-19T11:01:00Z","status":500,"prompt":{"tokens":2}}
        {"id":7,"time":"2026-12-19T11:02:00Z","status":200,"agent":"privateAgent",
        "order":[{"id":"primary","used":1e100},{"used":-4}],"group":{"members":["privateSeat"]},
        "affinity":{"last":"privateSeat"},"tries":[{"id":"privateSeat"},{"id":"privateAttempt"}],
        "prompt":{"tokens":12,"parts":[{"kind":"privateKind","tokens":12}]}}
        """.replacingOccurrences(of: ",\n", with: ",")
        files.setFile("~/.config/magpie/routing/2026-12-19.jsonl", Data(raw.utf8))
        let reader = MagpieRoutingReader(fileAccess: files)
        let response = reader.buildRouting(date: "2026-12-19")
        let route = try #require(response.routes.first)
        #expect(response.routes.count == 1)
        #expect(response.stats == RoutingStageStats(totalCount: 1, reroutedCount: 1, errorCount: 0))
        #expect(route.group?.members.first == route.attempts.first?.candidateID)
        #expect(route.affinity?.last == route.attempts.first?.candidateID)
        #expect(route.attempts.map(\.candidateID) == ["seat-2", "seat-3"])
        #expect(route.prompt?.parts.first?.kind == "other")
        #expect(route.candidates.compactMap(\.usedPercent) == [100, 0])
        #expect(QuotaFormatter.percentString(.greatestFiniteMagnitude) == "100%")
        #expect(QuotaFormatter.percentString(-.greatestFiniteMagnitude) == "0%")
        #expect(QuotaFormatter.percentString(.infinity) == "--")
        let context = reader.buildContextOverview(date: "2026-12-19")
        #expect(context.totalSamples == 1)
        #expect(context.agents.first?.agent == "other")
        #expect(!String(decoding: try JSONEncoder().encode(response), as: UTF8.self).contains("private"))
    }

    @Test("Incremental routing preserves server statistics, prefers fresh rows and resets on rollover")
    func routingMerge() throws {
        let files = ObservabilityFakeFiles()
        let path = "~/.config/magpie/routing/2026-12-19.jsonl"
        files.setFile(path, Data(routingJSONL.utf8))
        let reader = MagpieRoutingReader(fileAccess: files)
        let now = iso("2026-12-19T15:00:00Z")
        let previous = reader.buildRouting(date: "2026-12-19", now: now, calendar: utc)
        let corrected = routingJSONL.replacingOccurrences(of: "502", with: "503")
        files.setFile(path, Data(corrected.utf8))
        let fresh = reader.buildRouting(date: "2026-12-19", limit: 1, now: now, calendar: utc)
        let merged = fresh.mergingIncrement(from: previous, limit: 2)
        #expect(merged.routes.map(\.id) == [103, 102])
        #expect(merged.routes.first?.status == 503)
        #expect(merged.stats.totalCount == 3)
        let reset = reader.buildRouting(date: "2026-12-20", now: now, calendar: utc)
        #expect(reset.mergingIncrement(from: merged, limit: 2) == reset)
        files.setFile(path, Data((routingJSONL.split(separator: "\n").first ?? "").utf8))
        let truncated = reader.buildRouting(date: "2026-12-19", now: now, calendar: utc)
        #expect(truncated.mergingIncrement(from: merged, limit: 2) == truncated)
    }

    @Test("A bare quota account is not a provider name")
    func quotaSingleToken() async throws {
        let files = ObservabilityFakeFiles()
        let raw = #"{"privateAccount":{"5h":[{"at":"2026-12-19T10:00:00Z","left":72}]}}"#
        files.setFile("~/.config/magpie/quota-history.json", Data(raw.utf8))
        let store = try UsageHistoryStore(databasePath: ":memory:")
        let result = await MagpieQuotaHistoryReader(fileAccess: files).buildQuotaHistory(
            store: store, now: iso("2026-12-19T12:00:00Z"))
        #expect(result.series.first?.provider == "unknown")
        #expect(result.series.first?.accountLabel == "p***")
        #expect(!String(decoding: try JSONEncoder().encode(result), as: UTF8.self).contains("privateAccount"))
    }

    @Test("Concurrent remote reads share one incremental ingest and see the committed totals")
    func concurrentIngestion() async throws {
        let files = ObservabilityFakeFiles()
        let path = MagpieUsageIngestor.defaultUsagePath
        let line = #"{"t":"2026-12-19T10:00:00Z","agent":"codex","provider":"codex","model":"gpt-5.2","in":10,"out":5}"# + "\n"
        let clock = ObservabilityClock(date: iso("2026-12-19T10:30:00Z"))
        let store = try UsageHistoryStore(databasePath: ":memory:")
        let ingestor = MagpieUsageIngestor(fileAccess: files, clock: clock)
        files.setFile(path, Data(line.utf8))
        _ = try await ingestor.ingestIncremental(into: store, pricing: .init())
        files.setFile(path, Data(String(repeating: line, count: 101).utf8))
        let reads = files.readCount(path)
        let service = TideRemoteService(store: store, ingestor: ingestor, antigravityIngestor: .init(fileAccess: files),
                                        balanceReader: .init(fileAccess: files),
                                        fileAccess: files, clock: clock, fetchCurrentSnapshots: { [] }, performManualRefresh: { [] })
        async let overview = service.overviewResponse()
        async let analytics = service.analyticsResponse(range: .day1, sessionLimit: 1)
        async let recap = service.recapResponse(year: 2026)
        let (summary, usage, yearly) = await (overview, analytics, recap)
        #expect(summary.hero.todayCalls == 101)
        #expect(usage.totals.calls == 101)
        #expect(yearly.totalCalls == 101)
        #expect(files.readCount(path) - reads == 2) // one metadata lookup + one readChunk
    }

    @Test("Trace and JSONL share rich route parsing and account redaction")
    func traceMapping() async throws {
        let clock = TraceClock()
        let http = TraceHTTP([traceReply(81, [tracePending, traceCompleted]), traceReply(81, []),
                              traceReply(82, [tracePending.replacingOccurrences(of: "false", with: "true")]), traceReply(1, [])])
        let environment = TraceEnvironment(values: ["TIDE_MAGPIE_WEB_URL": "http://localhost:8345", "TIDE_MAGPIE_WEB_KEY": "fixture"])
        let client = MagpieLiveTraceClient(httpClient: http, environment: environment, clock: clock)
        let pricing = MagpiePricingCatalog(customOverrides: [
            "gpt-5.2": ModelPriceSpec(inputPerMillion: 10, outputPerMillion: 20, cacheReadPerMillion: 1, cacheWritePerMillion: 2)
        ])
        let result = try #require(await client.fetchTrace(afterSeq: 80, wait: true, pricing: pricing))
        let request = try #require(await http.requests.first)
        #expect(request.url.absoluteString == "http://localhost:8345/api/gateway/trace?after=80&wait=1")
        #expect(request.method == .get && request.timeout == 25 && !request.allowsRedirects)
        #expect(request.headers["X-Magpie-Key"] == "fixture")
        #expect(result.liveSource == "trace" && result.traceSeq == 81)
        #expect(result.gatewayAddress == "http://localhost:8345")
        #expect(result.routes.map(\.id) == [41, 42])
        let pending = try #require(result.routes.first)
        #expect(!pending.done && pending.isPending && pending.fastBolts == 1)
        #expect(pending.icon == "file:abc.ico")
        #expect(pending.movedTo == "p***" && pending.movedWhy == "timeout")
        #expect(pending.sessionTitle == "Pair ali***@***.com with bob***@***.org")
        #expect(pending.masked?.count == 2 && pending.prompt?.parts.map(\.kind) == ["other", "skills"])
        let c = try #require(pending.candidates.first)
        #expect(c.isResting && c.restReason == "rate limit" && c.isFast && !c.isUltra && c.isFallback)
        #expect(c.usedPercent == 37 && c.lateTps == 21.5 && c.contextWindow == 128000)
        #expect(c.dueAt == iso("2026-12-21T01:00:00Z"))
        #expect(c.isAside && c.why == "speed" && c.balanceText == "$10")
        #expect(c.amount == 10 && c.limit == 20 && c.unit == "USD")
        #expect(c.accountLabel == "ali***@***.com")
        #expect(pending.candidates.last?.isResting == true && pending.candidates.last?.accountLabel == "i***")
        let done = try #require(result.routes.last)
        #expect(!done.isPending && done.fastBolts == 2 && done.icon == "file:final.png")
        #expect(done.movedTo == "bob***@***.org" && done.candidates.last?.isUltra == true)
        #expect(done.attempts.last?.durationMs == 1260 && done.durationMs == 1350)
        #expect(done.inputTokens == 1000 && done.outputTokens == 200 && abs(done.costUSD - 0.0145) < 0.000001)
        let encoded = try JSONEncoder().encode(result)
        #expect(try JSONDecoder().decode(RemoteRoutingResponse.self, from: encoded) == result)
        let json = String(decoding: encoded, as: UTF8.self)
        for value in ["example.com", "work.org", "internalAlias", "privateSeat", "secret-seat", "hidden-", "fixture"] {
            #expect(!json.contains(value))
        }
        let unchanged = try #require(await client.fetchTrace(afterSeq: 81, wait: true))
        #expect(unchanged.routes == result.routes)
        let completed = try #require(await client.fetchTrace(afterSeq: 81, wait: true))
        #expect(completed.routes.map(\.id) == [42, 41] && !completed.routes.contains(where: \.isPending))
        #expect(await client.fetchTrace(afterSeq: 82, wait: true)?.routes.isEmpty == true)

        let files = ObservabilityFakeFiles()
        let line = tracePending.replacingOccurrences(of: "\n", with: "")
        files.setFile("~/.config/magpie/routing/2026-12-19.jsonl", Data(line.utf8))
        let archive = MagpieRoutingReader(fileAccess: files).buildRouting(date: "2026-12-19", pricing: pricing)
        #expect(archive.routes == [pending] && archive.liveSource == "jsonl" && archive.traceSeq == nil)
    }

    @Test("Trace bypasses HTTP during cooldown and retries after 15 seconds or Retry-After")
    func traceCircuitBreaker() async throws {
        for status in [0, 401, 404, 429] {
            let clock = TraceClock()
            let http = TraceHTTP(status == 0 ? [] : [.init(statusCode: status, headers: ["Retry-After": "60"])])
            let client = MagpieLiveTraceClient(httpClient: http, environment: TraceEnvironment(), clock: clock)
            #expect(await client.fetchTrace() == nil)
            let request = try #require(await http.requests.first)
            #expect(request.url.absoluteString == "http://127.0.0.1:3426/api/gateway/trace?after=0")
            #expect(request.headers["X-Magpie-Key"] == nil && request.timeout == 1.5)
            clock.advance(status == 429 ? 59 : 14)
            #expect(await client.fetchTrace(wait: true) == nil)
            #expect(await http.requests.count == 1)
            clock.advance(1)
            #expect(await client.fetchTrace() == nil)
            #expect(await http.requests.count == 2)
        }
    }

    @Test("Live service merges before limiting, counts once, bypasses trace for history and falls back offline")
    func routingService() async throws {
        let files = ObservabilityFakeFiles(), clock = TraceClock()
        let day = MagpieLog.dayKey(clock.now(), calendar: .current)
        let path = MagpieRoutingReader.defaultRoutingDirectory
        files.setDirectory(path, entries: [day + ".jsonl", "2025-12-19.jsonl.gz"])
        let raw = #"{"id":41,"time":"2026-12-19T10:00:00Z","done":true,"status":501}"# + "\n" + routingJSONL
        files.setFile(path + "/" + day + ".jsonl", Data(raw.utf8))
        let http = TraceHTTP([traceReply(100, [tracePending, traceCompleted]), traceReply(101, [traceCompleted])])
        let client = MagpieLiveTraceClient(httpClient: http, environment: TraceEnvironment(), clock: clock)
        let service = TideRemoteService(store: try UsageHistoryStore(databasePath: ":memory:"), fileAccess: files,
                                        clock: clock, liveTraceClient: client, fetchCurrentSnapshots: { [] }, performManualRefresh: { [] })
        let historical = await service.routingResponse(date: day, wait: true)
        #expect(historical.liveSource == "jsonl" && historical.stats.totalCount == 4)
        #expect(await http.requests.isEmpty)
        let result = await service.routingResponse()
        #expect(result.liveSource == "trace" && result.routes.map(\.id) == [41, 103, 102, 101, 42])
        #expect(result.stats == RoutingStageStats(totalCount: 5, reroutedCount: 3, errorCount: 1))
        #expect(result.availableDates == [day, "2025-12-19"] && result.latestID == 103)
        let next = await service.routingResponse(limit: 1, afterID: 103, afterSeq: 100, wait: true)
        #expect(next.routes.map(\.id) == [41] && next.traceSeq == 101)
        #expect(next.mergingIncrement(from: result, limit: 5).traceSeq == 101)
        let offline = await service.routingResponse()
        #expect(offline.liveSource == "jsonl" && offline.routes == historical.routes)
        #expect(await service.routingResponse().routes == historical.routes)
        #expect(await http.requests.count == 3)
    }

    @Test("Icons are bounded regular files inside a non-symlink directory")
    func iconFiles() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let dir = root.appendingPathComponent("icons")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let reader = MagpieIconReader(iconsDirectory: dir.path)
        let data = Data([0, 1, 2, 255])
        for (name, mime) in [("a-2_x.1.ico", "image/x-icon"), ("a.svg", "image/svg+xml"),
                             ("a.png", "image/png"), ("a.webp", "image/webp")] {
            try data.write(to: dir.appendingPathComponent(name))
            #expect(reader.readIcon(name: name)?.data == data)
            #expect(reader.readIcon(name: "file:" + name)?.contentType == mime)
        }
        for name in ["../a.png", "file:/a.png", "file:file:a.png", "..\\a.png", "bad..x.ico", "a.json", "a.key",
                     "a.png\0", ".hidden.png", "a.png\n", "a.PNG", "a%2Fb.png", "/tmp/test.ico"] {
            #expect(MagpieIconReader.filename(name) == nil)
        }
        try Data(repeating: 1, count: 512 * 1024 + 1).write(to: dir.appendingPathComponent("big.png"))
        try fm.createDirectory(at: dir.appendingPathComponent("dir.ico"), withIntermediateDirectories: false)
        try fm.createSymbolicLink(at: dir.appendingPathComponent("link.png"), withDestinationURL: dir.appendingPathComponent("a.png"))
        try data.write(to: root.appendingPathComponent("outer.png"))
        try fm.createSymbolicLink(at: dir.appendingPathComponent("escape.png"), withDestinationURL: root.appendingPathComponent("outer.png"))
        try fm.createSymbolicLink(at: root.appendingPathComponent("proxy"), withDestinationURL: dir)
        for name in ["big.png", "dir.ico", "link.png", "escape.png", "missing.png"] {
            #expect(reader.readIcon(name: name) == nil)
        }
        #expect(MagpieIconReader(iconsDirectory: root.appendingPathComponent("proxy").path).readIcon(name: "a.png") == nil)
    }

    @Test("Old route and ledger payloads decode with defaults and derive pending and tier flags")
    func compatibleDecoding() throws {
        func legacy<T: Codable>(_ value: T) throws -> T {
            let fields = ["icon", "isFast", "isUltra", "isResting", "isAside", "fastBolts", "liveSource", "isPending"]
            func strip(_ object: Any) -> Any {
                if let list = object as? [Any] { return list.map(strip) }
                if let dict = object as? LogObject {
                    return dict.filter { !fields.contains($0.key) || ($0.key == "isFast" && dict["agent"] != nil) }.mapValues(strip)
                }
                return object
            }
            let raw = try JSONSerialization.jsonObject(with: JSONEncoder().encode(value))
            return try JSONDecoder().decode(T.self, from: JSONSerialization.data(withJSONObject: strip(raw)))
        }
        let files = ObservabilityFakeFiles()
        let raw = routingJSONL.replacingOccurrences(of: "\"done\":true", with: "\"done\":false")
        files.setFile("~/.config/magpie/routing/2026-12-19.jsonl", Data(raw.utf8))
        let result = try legacy(MagpieRoutingReader(fileAccess: files).buildRouting(date: "2026-12-19"))
        #expect(result.liveSource == "jsonl" && result.routes.allSatisfy(\.isPending))
        #expect(result.routes.last?.candidates.first?.isAside == false)
        let ledger = ledgerJSONL.replacingOccurrences(of: "\"priority\"", with: "\"ULTRA\",\"icon\":\"file:test.ico\"")
        files.setFile(MagpieUsageIngestor.defaultUsagePath, Data(ledger.utf8))
        let rows = MagpieLedgerReader(fileAccess: files).buildLedger(now: iso("2026-12-19T15:00:00Z"), calendar: utc).rows
        #expect(rows.last?.icon == "file:test.ico")
        #expect(try legacy(rows).map(\.fastBolts) == [1, 0, 2])
    }

    @Test("Heatmap accepts up to 371 days")
    func heatmap371() async throws {
        let store = try UsageHistoryStore(databasePath: ":memory:")
        let now = iso("2026-12-19T23:00:00Z")
        let engine = AnalyticsQueryEngine(store: store, balanceReader: MagpieBalanceReader(), clock: ObservabilityClock(date: now))
        let heatmap = await engine.buildHeatmap(days: 500, fxRateCNY: nil, now: now)
        #expect(heatmap.days.count == 371)
    }
}

@Suite("Observability Local API Routes")
struct RoutingAndLedgerRouteTests {
    private let now = iso("2026-12-19T12:00:00Z")
    private let token = "test-bearer-token"

    private func request(_ method: String, _ path: String, query: [String: String] = [:], auth: Bool = true) -> LocalHTTPRequest {
        LocalHTTPRequest(method: method, path: path, queryItems: query, headers: auth ? ["Authorization": "Bearer \(token)"] : [:])
    }

    @Test("Bearer-protected icon route returns raw bytes and the routing route forwards a 64-bit cursor")
    func traceAndIcons() async {
        let provider = StubRemoteDataProvider(now: now)
        let router = LocalAPIRouter(provider: provider, bearerToken: token)
        let path = "/api/v1/icon"
        #expect(await router.handle(request("GET", path, auth: false)).statusCode == 401)
        #expect(await router.handle(request("POST", path)).statusCode == 405)
        #expect(await router.handle(request("GET", path)).statusCode == 400)
        #expect(await router.handle(request("GET", path, query: ["name": "../custom.ico"])).statusCode == 400)
        #expect(await router.handle(request("GET", path, query: ["name": "missing.ico"])).statusCode == 404)
        let ok = await router.handle(request("GET", path, query: ["name": "file:custom.ico"]))
        #expect(ok.statusCode == 200 && ok.body == Data([0, 0, 1, 0]))
        #expect(ok.headers["Content-Type"] == "image/x-icon" && ok.headers["Cache-Control"] == "private, max-age=86400")
        for flag in ["1", "true", "false", "0"] {
            let query = ["afterSeq": "5000000000", "wait": flag]
            #expect(await router.handle(request("GET", "/api/v1/routing", query: query)).statusCode == 200)
            #expect(await provider.routingAfterSeq == 5000000000)
            #expect(await provider.routingWait == ["1", "true"].contains(flag))
        }
        for query in [["afterSeq": "-1"], ["afterSeq": "NaN"], ["wait": "maybe"]] {
            #expect(await router.handle(request("GET", "/api/v1/routing", query: query)).statusCode == 400)
        }
    }

    @Test("New observability endpoints require GET and valid Bearer auth")
    func authAndMethods() async {
        let provider = StubRemoteDataProvider(now: now)
        let router = LocalAPIRouter(provider: provider, bearerToken: token, clock: ObservabilityClock(date: now))
        for path in ["/api/v1/ledger", "/api/v1/quota-history", "/api/v1/recap", "/api/v1/context", "/api/v1/routing"] {
            #expect(await router.handle(request("GET", path, auth: false)).statusCode == 401)
            #expect(await router.handle(request("POST", path)).statusCode == 405)
            #expect(await router.handle(request("GET", path)).statusCode == 200)
        }
    }

    @Test("Ledger route parses query parameters, clamps limits, and validates enum values")
    func ledgerRoute() async {
        let provider = StubRemoteDataProvider(now: now)
        let router = LocalAPIRouter(provider: provider, bearerToken: token, clock: ObservabilityClock(date: now))
        let ok = await router.handle(request("GET", "/api/v1/ledger", query: [
            "period": "day30", "filter": "mismatch", "limit": "999", "agent": "codex", "q": "gpt"
        ]))
        #expect(ok.statusCode == 200)
        #expect(await provider.ledgerPeriod == .day30)
        #expect(await provider.ledgerFilter == .mismatch)
        #expect(await provider.ledgerLimit == 300)
        #expect(await provider.ledgerQuery == "gpt")
        #expect(await router.handle(request("GET", "/api/v1/ledger", query: ["period": "bad"])).statusCode == 400)
        #expect(await router.handle(request("GET", "/api/v1/ledger", query: ["filter": "bad"])).statusCode == 400)
        #expect(await router.handle(request("GET", "/api/v1/ledger", query: ["limit": "abc"])).statusCode == 400)
        #expect(await router.handle(request("GET", "/api/v1/ledger", query: ["limit": "0"])).statusCode == 200)
        #expect(await provider.ledgerLimit == 1)
    }

    @Test("Quota, recap, context, routing, and heatmap routes clamp and validate parameters")
    func otherRoutes() async {
        let provider = StubRemoteDataProvider(now: now)
        let router = LocalAPIRouter(provider: provider, bearerToken: token, clock: ObservabilityClock(date: now))
        #expect(await router.handle(request("GET", "/api/v1/quota-history", query: ["days": "0"])).statusCode == 200)
        #expect(await provider.quotaDays == 1)
        #expect(await router.handle(request("GET", "/api/v1/quota-history", query: ["days": "999"])).statusCode == 200)
        #expect(await provider.quotaDays == 90)
        #expect(await router.handle(request("GET", "/api/v1/quota-history")).statusCode == 200)
        #expect(await provider.quotaDays == 7)
        #expect(await router.handle(request("GET", "/api/v1/quota-history", query: ["days": "x"])).statusCode == 400)
        #expect(await router.handle(request("GET", "/api/v1/recap", query: ["year": "2025"])).statusCode == 200)
        #expect(await provider.recapYear == 2025)
        #expect(await router.handle(request("GET", "/api/v1/recap", query: ["year": "abc"])).statusCode == 400)
        #expect(await router.handle(request("GET", "/api/v1/context", query: ["date": "2026-12-19"])).statusCode == 200)
        #expect(await provider.contextDate == "2026-12-19")
        #expect(await router.handle(request("GET", "/api/v1/context", query: ["date": "2026-02-31"])).statusCode == 400)
        #expect(await router.handle(request("GET", "/api/v1/routing", query: [
            "date": "2026-12-18", "limit": "999", "afterId": "123"
        ])).statusCode == 200)
        #expect(await provider.routingDate == "2026-12-18")
        #expect(await provider.routingLimit == 250)
        #expect(await provider.routingAfterID == 123)
        #expect(await router.handle(request("GET", "/api/v1/routing", query: ["afterId": "-1"])).statusCode == 400)
        #expect(await router.handle(request("GET", "/api/v1/routing", query: ["limit": "bad"])).statusCode == 400)
        let heatmap = await router.handle(request("GET", "/api/v1/heatmap", query: ["days": "999"]))
        #expect(heatmap.statusCode == 200)
        #expect(String(decoding: heatmap.body, as: UTF8.self).contains("\"activeDays\":371"))
    }
}
