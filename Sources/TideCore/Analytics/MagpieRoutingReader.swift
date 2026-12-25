import Foundation

public struct MagpieRoutingReader: Sendable {
    public static let defaultRoutingDirectory = "~/.config/magpie/routing"
    private let fileAccess: FileAccessing
    private let directory: String

    public init(
        fileAccess: FileAccessing = LocalFileAccessor(),
        routingDirectory: String = MagpieRoutingReader.defaultRoutingDirectory
    ) {
        self.fileAccess = fileAccess
        self.directory = routingDirectory
    }

    public func availableDates() -> [String] {
        Set(fileAccess.listDirectory(atPath: directory).compactMap { name -> String? in
            let base: String
            if name.hasSuffix(".jsonl") { base = String(name.dropLast(6)) }
            else if name.hasSuffix(".jsonl.gz") { base = String(name.dropLast(9)) }
            else { return nil }
            return MagpieLog.validDay(base) ? base : nil
        }).sorted(by: >)
    }

    private func filePath(for date: String) -> String? {
        let plain = directory + "/" + date + ".jsonl"
        if fileAccess.fileExists(atPath: plain) { return plain }
        let compressed = plain + ".gz"
        return fileAccess.fileExists(atPath: compressed) ? compressed : nil
    }

    private static func agentLabel(_ line: LogObject) -> String {
        guard let agent = line.string("agent"),
              ["claude", "claude code", "codex", "pi", "t3 code", "t3", "agy", "agy-tui", "antigravity",
               "gemini", "opencode", "amp", "kimi", "other"].contains(agent.lowercased()) else { return "other" }
        return agent
    }

    // Both the gateway delta and the daily log must pass through this privacy boundary.
    static func parseRecord(_ line: LogObject, pricing: MagpiePricingCatalog, fallbackTime: Date? = nil) -> RoutingRecord? {
        guard let timestamp = FastRFC3339Parser.parse(line.string("time")) ?? fallbackTime,
              let id = line["id"] as? Int64 ?? (line["seq"] as? Int).map({ Int64($0) }) else { return nil }
        let order = line["order"] as? [LogObject] ?? []
        // A seat ID can embed the private account ID. Remap both ends of each reference.
        var references = order.enumerated().reduce(into: [String: String]()) { result, pair in
            if let key = pair.element.string("id") { result[key] = "seat-\(pair.offset)" }
        }
        let moved = line["moved"] as? LogObject
        var protected = order.compactMap { $0.string("accountId") ?? $0.string("account_id") }
        if let key = (line["masked"] as? LogObject)?.string("key") { protected.append(key) }
        // Aliases can reappear in a name, title or free-form routing reason.
        let accounts = order.compactMap { $0.string("who") ?? $0.string("accountLabel") } + [moved?.string("to")].compactMap { $0 }
        let aliases = accounts.filter { !$0.contains("@") && AccountPrivacyMasker.maskEmailOrAccount($0) != $0 }
        func safe(_ value: String?) -> String? {
            guard let value, !protected.contains(where: { value.contains($0) }) else { return nil }
            if aliases.contains(value) { return AccountPrivacyMasker.maskEmailOrAccount(value) }
            return MagpieLog.display(value)
        }
        func text(_ value: String?) -> String? {
            guard var value, !protected.contains(where: { value.contains($0) }) else { return nil }
            // Preserve the non-private part of the title even when it mentions several accounts.
            if value.contains("@") {
                value = value.replacing(#/[\p{L}\p{N}._%+\-']+@[\p{L}\p{N}._-]+/#) {
                    AccountPrivacyMasker.maskEmailOrAccount(String($0.output)) ?? "***"
                }
                if value.replacingOccurrences(of: "***@***", with: "").contains("@") {
                    return AccountPrivacyMasker.maskEmailOrAccount(value)
                }
            }
            for alias in aliases where value.contains(alias) {
                value = value.replacingOccurrences(of: alias, with: AccountPrivacyMasker.maskEmailOrAccount(alias) ?? "***")
            }
            let lower = value.lowercased()
            if lower.contains("acct_") || lower.contains("sk-") || lower.contains("bearer ") || lower.contains("ghp_")
                || lower.contains("github_pat_") || lower.hasPrefix("eyj") || lower.contains("/eyj") {
                return AccountPrivacyMasker.maskEmailOrAccount(value)
            }
            return value
        }
        var unknownCount = 0
        func reference(_ value: String?) -> String? {
            guard let value else { return nil }
            if let known = references[value] { return known }
            let anonymous = "seat-\(order.count + unknownCount)"
            unknownCount += 1
            references[value] = anonymous
            return anonymous
        }
        let group = (line["group"] as? LogObject).map { g in
            RoutingGroupInfo(
                id: safe(g.string("id")) ?? "default", ref: safe(g.string("ref")),
                name: safe(g.string("name")) ?? safe(g.string("ref")) ?? "路由组",
                routing: safe(g.string("routing")), affinity: safe(g.string("affinity")), isAuto: g.flag("auto"),
                members: (g["members"] as? [String] ?? []).compactMap(reference)
            )
        }
        let affinity = (line["affinity"] as? LogObject).map { a in
            RoutingAffinityInfo(
                mode: safe(a.string("mode")), turn: a.number("turn"), within: a["within"] as? Bool,
                last: reference(a.string("last")), kept: a["kept"] as? Bool, why: safe(a.string("why")),
                cacheRead: a.number("cacheRead"), cacheWrite: a.number("cacheWrite")
            )
        }
        let candidates = order.enumerated().map { index, c in
            let provider = safe(c.string("provider")) ?? "unknown"
            let renews = c.string("usedRenews") ?? c.string("renewsAt") ?? (c["renews"] as? [String])?.first
            let rest = c["rest"] as? LogObject
            return RoutingCandidate(
                id: "seat-\(index)", provider: provider, name: safe(c.string("name")) ?? provider,
                accountLabel: AccountPrivacyMasker.maskEmailOrAccount(c.string("who") ?? c.string("accountLabel")),
                kind: safe(c.string("kind")), plan: safe(c.string("plan")), model: safe(c.string("model")),
                routing: safe(c.string("routing")), usedPercent: (c["used"] as? Double).flatMap {
                    $0.isFinite ? min(100, max(0, $0)) : nil
                },
                usedWindow: safe(c.string("usedWindow")), weekLow: c.flag("weekLow"), isFallback: c.flag("fallback"),
                renewsAt: FastRFC3339Parser.parse(renews), icon: safe(c.string("icon")),
                isFast: c.flag("fast"), isUltra: c.flag("ultra"), isResting: c.flag("rest") || rest != nil,
                restReason: text(rest?.string("why")), isAside: c.flag("aside"), why: text(c.string("why")),
                balanceText: text(c.string("balance")), contextWindow: c.number("context"), lateTps: c["lateTps"] as? Double,
                amount: c["amount"] as? Double, limit: c["limit"] as? Double, unit: safe(c.string("unit")),
                dueAt: FastRFC3339Parser.parse(c.string("due"))
            )
        }
        let attempts = (line["tries"] as? [LogObject] ?? []).enumerated().map { index, t in
            let byProvider = candidates.first { $0.provider == t.string("provider") }?.id
            let candidateID = reference(t.string("id")) ?? byProvider ?? reference(t.string("provider")) ?? "attempt-\(index)"
            let hasError = t.string("error") != nil || t.flag("fail")
            return RoutingAttempt(
                id: "\(id)-\(index)", candidateID: candidateID, model: safe(t.string("model")),
                servedModel: safe(t.string("served") ?? t.string("wire")), effort: safe(t.string("effort")),
                startedAt: FastRFC3339Parser.parse(t.string("start")), done: t["done"] as? Bool ?? (line.flag("done") || hasError || t.number("status") != nil),
                status: t.number("status"), durationMs: t.number("ms"), ttftMs: t.number("ttft"),
                firstTextMs: t.number("firstText"), firstReasoningMs: t.number("firstReasoning"),
                flowMs: t.number("flow"), error: hasError ? "上游请求失败" : nil
            )
        }
        let prompt = Self.prompt(line) { name in
            // Check the entire input before shortening paths, including discarded directories.
            guard !protected.contains(where: { name.contains($0) }),
                  let label = Self.shortItemName(name) else { return nil }
            return text(label)
        }
        let rawMasked = line["masked"] as? LogObject
        let masked = rawMasked.map { m in
            var kinds: [String: Int] = [:]
            for (key, value) in (m["kinds"] as? LogObject ?? [:]) {
                if let n = value as? Int, let safeKey = safe(key), safeKey.wholeMatch(of: #/[A-Za-z_]{1,32}/#) != nil, n >= 0 { kinds[safeKey] = n }
            }
            return RoutingMaskedSummary(count: m.number("n") ?? 0, distinctCount: m.number("distinct") ?? 0, kinds: kinds)
        }
        let usageItems = line["usage"] as? [LogObject] ?? (line["usage"] as? LogObject).map { [$0] } ?? []
        let provider = safe(line.string("provider") ?? usageItems.first?.string("provider"))
        let model = safe(line.string("model")), served = safe(line.string("served")) ?? attempts.last?.servedModel
        let selected = candidates.first { $0.id == attempts.last?.candidateID }
            ?? candidates.first { $0.provider == provider } ?? candidates.first
        let tier = line.string("tier_served")?.lowercased() ?? ""
        let ultra = line.flag("ultra") || selected?.isUltra == true || tier.contains("ultra")
        let fast = line.flag("fast") || selected?.isFast == true || tier.contains("priority") || tier.contains("fast")
        var totals = UsageTotals()
        let items = usageItems.isEmpty ? [line] : usageItems
        for (index, item) in items.enumerated() {
            let last = index == items.count - 1
            totals.add(MagpieLog.totals(
                item, model: item.string("served") ?? served ?? item.string("model") ?? model,
                provider: item.string("provider") ?? provider, pricing: pricing,
                outputFallback: last ? max(0, (line.number("out") ?? 0) - totals.outputTokens) : 0,
                reasoningFallback: last ? max(0, (line.number("reasoning") ?? 0) - totals.reasoningTokens) : 0
            ))
        }
        let status = line.number("status")
        let isError = (status ?? 0) >= 400 || line.string("error") != nil
        let duration = line.number("millis") ?? line.number("ms"), ttft = line.number("ttft"), flow = line.number("flow")
        return RoutingRecord(
            id: id, timestamp: timestamp, agent: Self.agentLabel(line), provider: provider,
            sessionID: safe(line.string("session")), folder: safe(line.string("folder")), model: model, servedModel: served,
            isModelMismatch: MagpieLog.mismatch(model, served), effort: safe(line.string("effort")),
            group: group, affinity: affinity, candidates: candidates, attempts: attempts, prompt: prompt,
            masked: masked, done: line.flag("done"), status: status, durationMs: duration, ttftMs: ttft,
            flowMs: flow, inputTokens: totals.inputTokens, outputTokens: totals.outputTokens, cacheReadTokens: totals.cacheReadTokens,
            cacheWriteTokens: totals.cacheWriteTokens, reasoningTokens: totals.reasoningTokens, costUSD: totals.costUSD,
            cacheSavingsUSD: totals.cacheSavingsUSD, isRerouted: attempts.count > 1 || moved != nil, isError: isError,
            tokensPerSecond: MagpieLog.speed(output: totals.outputTokens, flow: flow, duration: duration, ttft: ttft),
            sessionTitle: text(line.string("sessionTitle") ?? line.string("session_title")),
            movedTo: AccountPrivacyMasker.maskEmailOrAccount(moved?.string("to")), movedWhy: text(moved?.string("why")),
            fastBolts: ultra ? 2 : (fast ? 1 : 0), icon: safe(line.string("icon")) ?? selected?.icon
        )
    }

    private static let promptKinds: Set<String> = [
        "system", "tools", "mcp", "skills", "memory", "files", "results", "chat",
        "history", "conversation", "upstream", "user", "assistant"
    ]
    private static let itemTags: Set<String> = [
        "mcp", "namespace", "read", "shell", "result", "user", "project", "local",
        "memory", "skills", "reminder", "image", "turn", "turns", "more", "compacted"
    ]

    private static func shortItemName(_ name: String) -> String? {
        guard name.hasPrefix("/") || name.hasPrefix("~/") || name.contains("\\") || name.contains("/Users/") else {
            return name
        }
        var path = name.replacingOccurrences(of: "\\", with: "/").split(separator: "/")[...]
        // Never use a home directory's owner as the parent of a top-level file.
        if let home = path.lastIndex(where: { ["users", "home"].contains($0.lowercased()) }) {
            path = path[home...].dropFirst(2)
        } else if path.first == "~" || path.first?.hasSuffix(":") == true {
            path = path.dropFirst()
        }
        let label = path.suffix(2).joined(separator: "/").trimmingCharacters(in: .whitespacesAndNewlines)
        return label.isEmpty ? nil : label
    }

    // The aggregate overview needs counts only. Never retain names without a record's sanitizer.
    private static func prompt(_ line: LogObject, sanitize: ((String) -> String?)? = nil) -> RoutingPromptSummary? {
        guard let prompt = line["prompt"] as? LogObject else { return nil }
        var counts: [String: Int] = [:]
        var items: [String: [ContextPromptItem]] = [:]
        for part in prompt["parts"] as? [LogObject] ?? [] {
            guard let tokens = part.number("tokens") else { continue }
            let raw = part.string("kind")?.lowercased() ?? "other"
            let kind = promptKinds.contains(raw) ? raw : "other"
            counts[kind, default: 0] += tokens
            guard let sanitize else { continue }
            for item in part["items"] as? [LogObject] ?? [] {
                guard let itemTokens = item.number("tokens"), itemTokens > 0,
                      CFGetTypeID(item["tokens"] as CFTypeRef) != CFBooleanGetTypeID(),
                      let rawName = item.string("name"), let name = sanitize(rawName) else { continue }
                let index = items[kind]?.count ?? 0
                items[kind, default: []].append(ContextPromptItem(
                    id: "\(kind)-\(index)-\(name)", name: name,
                    tag: item.string("tag").flatMap { itemTags.contains($0) ? $0 : nil },
                    tokens: itemTokens, count: item.number("n").flatMap { $0 > 1 ? $0 : nil }
                ))
            }
        }
        let total = prompt.number("tokens") ?? counts.values.reduce(0, +)
        let parts = counts.sorted { $0.key < $1.key }.map { kind, tokens in
            let top = (items[kind] ?? []).sorted { $0.tokens > $1.tokens }.prefix(16)
            return ContextPartShare(
                id: kind, kind: kind, tokens: tokens, share: Double(tokens) / Double(max(1, total)), items: Array(top)
            )
        }
        return RoutingPromptSummary(
            window: prompt.number("window"), tokens: total, turns: prompt.number("turns"), parts: parts,
            counted: prompt["counted"] as? Bool, held: prompt["held"] as? Bool
        )
    }

    private func forEachRecord(on date: String, visit: (LogObject) -> Void) {
        forEachRecentRecord(on: date, requireID: true) { line, _, _ in visit(line) }
    }

    // Appended corrections supersede earlier rows. Quota status records may lack analytics IDs.
    func forEachRecentRecord(
        on date: String, requireID: Bool = false,
        shouldParseLine: ((Data.SubSequence) -> Bool)? = nil,
        visit: (LogObject, Date, inout Bool) -> Void
    ) {
        guard MagpieLog.validDay(date), let path = filePath(for: date),
              let data = MagpieLog.read(path, via: fileAccess) else { return }
        var seen = Set<Int64>()
        var end = data.endIndex
        let newline = Data([10])
        while end > data.startIndex {
            let separator = data.range(of: newline, options: .backwards, in: data.startIndex..<end)
            let start = separator?.upperBound ?? data.startIndex
            defer { end = separator?.lowerBound ?? data.startIndex }
            guard start < end else { continue }
            let raw = data[start..<end]
            guard shouldParseLine?(raw) ?? true,
                  let line = try? JSONSerialization.jsonObject(with: raw) as? LogObject else { continue }
            let fallbackTime = requireID ? nil : (line.string("t") ?? line.string("at"))
            guard let time = FastRFC3339Parser.parse(line.string("time") ?? fallbackTime) else { continue }
            if let id = line["id"] as? Int64 ?? line["seq"] as? Int64 {
                guard seen.insert(id).inserted else { continue }
            } else if requireID { continue }
            var stop = false
            visit(line, time, &stop)
            if stop { break }
        }
    }

    public func buildRouting(
        date: String? = nil, limit: Int = 80, afterID: Int64? = nil,
        pricing: MagpiePricingCatalog = .init(), now: Date = Date(), calendar: Calendar = .current
    ) -> RemoteRoutingResponse {
        let dates = availableDates()
        let today = MagpieLog.dayKey(now, calendar: calendar)
        let selected = date.flatMap { MagpieLog.validDay($0) ? $0 : nil } ?? dates.first ?? today
        let day = readDay(selected, limit: limit, pricing: pricing)
        return day.response(now: now, today: today, dates: dates, limit: limit, afterID: afterID, pricing: pricing)
    }

    // Cache only anonymized rows and per-ID flags. A trace event should not rescan an
    // unchanged day or double-count a completion beyond the current page boundary.
    struct Day: Sendable {
        let date: String
        let metadata: FileMetadata?
        let rows: [RoutingRecord]
        let ids: Set<Int64>
        let errors: Set<Int64>
        let rerouted: Set<Int64>

        func response(
            now: Date, today: String, dates: [String], limit: Int, afterID: Int64?, pricing: MagpiePricingCatalog,
            trace: RemoteRoutingResponse? = nil
        ) -> RemoteRoutingResponse {
            var total = ids.count, failures = errors.count, moves = rerouted.count
            var page = Dictionary(uniqueKeysWithValues: rows.compactMap { row in
                if let afterID, row.id <= afterID { return nil as (Int64, RoutingRecord)? }
                return (row.id, row)
            })
            // Sequence updates can complete an existing ID even if afterId is already higher.
            for row in trace?.routes ?? [] {
                if !ids.contains(row.id) { total += 1 }
                failures += (row.isError ? 1 : 0) - (errors.contains(row.id) ? 1 : 0)
                moves += (row.isRerouted ? 1 : 0) - (rerouted.contains(row.id) ? 1 : 0)
                page[row.id] = row
            }
            let stats = RoutingStageStats(totalCount: total, reroutedCount: moves, errorCount: failures)
            let sorted = page.values.sorted(by: RoutingRecord.liveOrder)
            return RemoteRoutingResponse(
                generatedAt: now, selectedDate: date, isToday: date == today, availableDates: dates,
                latestID: max(rows.first?.id ?? 0, trace?.latestID ?? 0), stats: stats,
                routes: Array(sorted.prefix(min(max(limit, 1), 250))), fxRateCNY: pricing.fxRateCNY,
                liveSource: trace?.liveSource ?? "jsonl", traceSeq: trace?.traceSeq, gatewayAddress: trace?.gatewayAddress
            )
        }
    }

    func readDay(_ date: String, limit: Int, pricing: MagpiePricingCatalog, cached: Day? = nil) -> Day {
        let metadata = filePath(for: date).flatMap { fileAccess.fileMetadata(atPath: $0) }
        if let cached, cached.date == date, let metadata, metadata.modifiedAt != nil, cached.metadata == metadata {
            return cached
        }
        let pageSize = min(max(limit, 1), 250)
        var ids = Set<Int64>(), rerouted = Set<Int64>(), errors = Set<Int64>()
        var page: [(id: Int64, line: LogObject)] = []
        forEachRecord(on: date) { line in
            guard let id = line["id"] as? Int64 ?? line["seq"] as? Int64 else { return }
            ids.insert(id)
            if (line["tries"] as? [Any] ?? []).count > 1 || line["moved"] is LogObject { rerouted.insert(id) }
            if (line.number("status") ?? 0) >= 400 || line.string("error") != nil { errors.insert(id) }
            page.append((id, line))
            if page.count == pageSize * 2 {
                page.sort { $0.id > $1.id }
                page.removeLast(pageSize)
            }
        }
        let rows = page.sorted { $0.id > $1.id }.prefix(pageSize).compactMap { Self.parseRecord($0.line, pricing: pricing) }
        return Day(date: date, metadata: metadata, rows: rows, ids: ids, errors: errors, rerouted: rerouted)
    }

    public func buildContextOverview(
        date: String? = nil, now: Date = Date(), calendar: Calendar = .current
    ) -> RemoteContextOverviewResponse {
        let selected = date.flatMap { MagpieLog.validDay($0) ? $0 : nil } ?? MagpieLog.dayKey(now, calendar: calendar)
        struct Accum {
            var samples = 0, avgPrompt = 0.0, maxPrompt = 0, window = 0, fill = 0.0, turns = 0.0
            var system = 0.0, tools = 0.0, history = 0.0
        }
        var byAgent: [String: Accum] = [:]
        var totalSamples = 0
        forEachRecord(on: selected) { line in
            guard let prompt = Self.prompt(line), let tokens = prompt.tokens, tokens > 0 else { return }
            let agent = Self.agentLabel(line)
            var acc = byAgent[agent] ?? Accum()
            acc.samples += 1
            acc.avgPrompt += Double(tokens)
            acc.maxPrompt = max(acc.maxPrompt, tokens)
            acc.window = max(acc.window, prompt.window ?? 0)
            if let window = prompt.window, window > 0 { acc.fill += Double(tokens) / Double(window) }
            acc.turns += Double(prompt.turns ?? 0)
            let system = min(tokens, prompt.parts.filter { $0.kind.lowercased() == "system" }.reduce(0) { $0 + $1.tokens })
            let tools = min(tokens - system, prompt.parts.filter { ["tools", "mcp"].contains($0.kind.lowercased()) }.reduce(0) { $0 + $1.tokens })
            acc.system += Double(system)
            acc.tools += Double(tools)
            acc.history += Double(tokens - system - tools)
            byAgent[agent] = acc
            totalSamples += 1
        }
        var agents: [ContextAgentSummary] = []
        for (agent, a) in byAgent {
            let count = Double(a.samples)
            let system = a.system / count, tools = a.tools / count, history = a.history / count
            let total = system + tools + history
            func share(_ value: Double, id: String, kind: String) -> ContextPartShare {
                ContextPartShare(id: id, kind: kind, tokens: Int(value.rounded()), share: total > 0 ? value / total : 0)
            }
            let summary = ContextAgentSummary(
                id: agent, agent: agent, sampleCount: a.samples, avgPromptTokens: Int((a.avgPrompt / count).rounded()),
                maxPromptTokens: a.maxPrompt, windowSize: a.window, avgFillRatio: a.window > 0 ? a.fill / count : 0,
                avgTurns: a.turns / count,
                parts: [share(system, id: "system", kind: "System"), share(tools, id: "tools", kind: "Tools & MCP"),
                        share(history, id: "history", kind: "History")]
            )
            agents.append(summary)
        }
        agents.sort { $0.sampleCount == $1.sampleCount ? $0.agent < $1.agent : $0.sampleCount > $1.sampleCount }
        return RemoteContextOverviewResponse(generatedAt: now, date: selected, totalSamples: totalSamples, agents: agents)
    }
}
