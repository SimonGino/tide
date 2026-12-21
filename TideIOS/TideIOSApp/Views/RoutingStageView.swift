import SwiftUI
import TideModels

// MARK: - 1:1 magpie-remote Routing Stage

/// Read-only observability stage: Agent → magpie Hub → candidate accounts, with Canvas Bezier wires,
/// optional flying birds, and decision caption + KPI filter buttons. No control-plane actions.
struct RoutingStageView: View {
    let route: RoutingRecord
    let stats: RoutingStageStats
    @Binding var filter: RoutingListFilter
    let strictAccountMasking: Bool
    let isLive: Bool
    let isPulseActive: Bool
    var routes: [RoutingRecord] = []
    var liveSource: String? = nil
    var gatewayAddress: String? = nil
    var showBird: Bool = false
    var pairing: TidePairingConfig? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var anchors: [String: CGRect] = [:]
    @State private var accountsExpanded = true

    private var accounts: [RoutingCandidate] { route.candidates }
    private var isPending: Bool { route.isPending }
    private var isAnimatingWires: Bool { (isPending || isPulseActive) && !reduceMotion }

    private var stageAgents: [RoutingStageAgent] {
        var seen = Set<String>()
        var out: [RoutingStageAgent] = []
        for item in routes {
            let agent = item.agent.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !agent.isEmpty, seen.insert(agent.lowercased()).inserted else { continue }
            out.append(RoutingStageAgent(id: agent, model: item.model))
            if out.count >= 3 { break }
        }
        if out.isEmpty, !route.agent.isEmpty {
            out.append(RoutingStageAgent(id: route.agent, model: route.model))
        }
        return out
    }

    private var agentWireColors: [String: Color] {
        var out: [String: Color] = [:]
        for (index, agent) in stageAgents.enumerated() {
            out["agent-\(index)"] = RoutingStagePalette.color(for: agent.id)
        }
        return out
    }

    private var chosenCandidateID: String? {
        if route.isPending, let last = route.attempts.last {
            return last.candidateID
        }
        if let last = route.attempts.last, let status = last.status, (200..<300).contains(status) {
            return last.candidateID
        }
        return route.attempts.last?.candidateID
            ?? accounts.first(where: { !$0.isFallback })?.id
            ?? accounts.first?.id
    }

    private var chosenCandidateIndex: Int? {
        guard let chosen = chosenCandidateID else { return accounts.indices.first }
        return accounts.firstIndex(where: { $0.id == chosen }) ?? accounts.indices.first
    }

    private var accent: Color {
        RoutingStagePalette.color(for: stageAgents.first?.id ?? route.agent)
    }

    private var groupDisplayName: String {
        route.group?.name ?? route.provider ?? route.agent
    }

    private var strategyRaw: String {
        if let raw = route.group?.routing, !raw.isEmpty { return raw }
        if let raw = accounts.first(where: { !$0.isFallback })?.routing, !raw.isEmpty { return raw }
        if let raw = accounts.first?.routing, !raw.isEmpty { return raw }
        return "smart"
    }

    private var strategyShort: String? { RoutingStagePalette.strategyShort(strategyRaw) }

    private var enabledCount: Int {
        route.group?.members.count ?? accounts.filter { !$0.isFallback }.count
    }

    private var headlineTail: String {
        var parts: [String] = []
        if route.group != nil { parts.append("路由组") }
        if accounts.isEmpty {
            if isPending { parts.append("正在读取请求") }
        } else {
            parts.append("启用 \(enabledCount) 个")
        }
        if stageAgents.count > 1 {
            parts.append("\(stageAgents.count) 个 Agent 同时在发")
        }
        return parts.isEmpty ? "" : " · " + parts.joined(separator: " · ")
    }

    private var modeText: String {
        if accounts.isEmpty {
            return isPending ? "magpie 正在读取请求并决定去向。" : "这次请求没有可用的账号或 Key。"
        }
        if route.group == nil, enabledCount <= 1 {
            return "当前仅启用 1 个账号或密钥；在提供商详情中添加更多密钥后即可自动分流与故障转移。"
        }
        return RoutingStagePalette.strategyDescription(strategyRaw)
    }

    private var hubHost: String {
        if let raw = gatewayAddress, let url = URL(string: raw), let host = url.host {
            return url.port.map { "\(host):\($0)" } ?? host
        }
        return "127.0.0.1:3426"
    }

    private var hubSubtitle: String {
        if !route.isPending, !isLive, !isPulseActive, liveSource == nil {
            return "历史记录 · \(hubHost)"
        }
        if isPending {
            return "正在路由 · \(hubHost)"
        }
        if liveSource == "trace" { return "长轮询待命 · \(hubHost)" }
        return "日志轮询 · \(hubHost)"
    }

    private var sourceBadge: String? {
        if isPending { return "真实时 · 长轮询" }
        switch liveSource {
        case "trace": return "长轮询 trace"
        case "jsonl": return "本地 jsonl"
        default: return nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header

            stageLayout

            footer
        }
        .padding(.horizontal, 14)
        .padding(.top, 13)
        .padding(.bottom, 11)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color(.separator).opacity(0.55), lineWidth: 0.8)
        )
    }

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(groupDisplayName)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                Text(headlineTail)
                    .font(.system(size: 13))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 4)
                if let sourceBadge {
                    Text(sourceBadge)
                        .font(.system(size: 9.5, weight: .semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color(.tertiarySystemFill), in: Capsule())
                        .foregroundStyle(.secondary)
                }
            }
            Text(modeText)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Stage Layout

    private var stageLayout: some View {
        VStack(spacing: 22) {
            HStack(alignment: .center, spacing: 26) {
                agentColumn.frame(maxWidth: .infinity)
                hubNode.frame(maxWidth: .infinity)
            }

            accountsColumn
                .padding(.leading, 28)
        }
        .padding(.top, 14)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .coordinateSpace(name: "routing-stage")
        .onPreferenceChange(RoutingStageAnchorKey.self) { newAnchors in
            guard newAnchors != anchors else { return }
            anchors = newAnchors
        }
        .background(
            RoutingStageWires(
                anchors: anchors,
                colors: agentWireColors,
                accent: accent,
                chosenAccountIndex: chosenCandidateIndex,
                animated: isAnimatingWires
            )
            .allowsHitTesting(false)
        )
        .overlay {
            if showBird && isAnimatingWires {
                RoutingStageFliers(
                    anchors: anchors,
                    colors: agentWireColors,
                    accent: accent,
                    chosenAccountIndex: chosenCandidateIndex
                )
                .allowsHitTesting(false)
            }
        }
    }

    private var agentColumn: some View {
        VStack(spacing: 8) {
            if stageAgents.isEmpty {
                RoutingStageIdleNode(text: "等待 Agent")
            } else {
                ForEach(Array(stageAgents.enumerated()), id: \.element.id) { index, agent in
                    RoutingStageAgentNode(agent: agent, color: RoutingStagePalette.color(for: agent.id), pairing: pairing)
                        .routingStageAnchor("agent-\(index)")
                }
            }
        }
    }

    private var hubNode: some View {
        RoutingStageHubNode(
            subtitle: hubSubtitle,
            chip: strategyShort,
            isAnimated: isPending && !reduceMotion
        )
        .routingStageAnchor("hub")
    }

    private var accountsColumn: some View {
        VStack(alignment: .leading, spacing: 7) {
            if accounts.isEmpty {
                Text("等待网关的路由记录")
                    .font(.system(size: 12))
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(Color(.secondarySystemGroupedBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(Color(.separator).opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    )
            } else {
                if let group = route.group {
                    groupHeader(group)
                }
                if accountsExpanded {
                    ForEach(Array(accounts.enumerated()), id: \.element.id) { index, candidate in
                        RoutingStageAccountRow(
                            candidate: candidate,
                            index: index,
                            masked: strictAccountMasking,
                            isChosen: index == chosenCandidateIndex,
                            isPending: isPending,
                            accent: accent,
                            pairing: pairing
                        )
                        .routingStageAnchor("account-\(index)")
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .routingStageAnchor("accounts")
    }

    private func groupHeader(_ group: RoutingGroupInfo) -> some View {
        Button {
            if reduceMotion {
                accountsExpanded.toggle()
            } else {
                withAnimation(.snappy(duration: 0.2)) { accountsExpanded.toggle() }
            }
        } label: {
            HStack(spacing: 7) {
                TideColorBrandIcon(
                    name: group.name,
                    icon: accounts.first?.icon ?? group.id,
                    kind: .provider,
                    size: 18,
                    cornerRadius: 4,
                    pairing: pairing
                )

                Text(group.name)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Text(group.ref ?? accounts.first?.model ?? "")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .layoutPriority(-1)

                Spacer(minLength: 4)

                if let strategy = strategyShort {
                    Text(strategy)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .overlay(Capsule().stroke(Color(.separator).opacity(0.6), lineWidth: 1))
                }

                Image(systemName: accountsExpanded ? "chevron.up" : "chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color(.tertiarySystemGroupedBackground))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(Color(.separator).opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: accountsExpanded ? [] : [4, 3]))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Footer

    private var footer: some View {
        VStack(spacing: 9) {
            Divider().overlay(Color(.separator).opacity(0.5))
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .bottom, spacing: 14) {
                    caption
                    Spacer(minLength: 6)
                    statsRow
                }
                VStack(alignment: .leading, spacing: 8) {
                    caption
                    HStack {
                        Spacer()
                        statsRow
                    }
                }
            }
        }
        .padding(.top, 9)
    }

    private var caption: some View {
        Text(RoutingStagePalette.decisionCaption(for: route, chosen: accounts[safe: chosenCandidateIndex]))
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .lineSpacing(2)
            .lineLimit(3)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var statsRow: some View {
        HStack(spacing: 14) {
            statButton("请求", stats.totalCount, .all, .primary)
            statButton("改写", stats.reroutedCount, .rerouted, .primary)
            statButton("错误", stats.errorCount, .error, stats.errorCount > 0 ? .red : .primary)
        }
    }

    private func statButton(_ title: String, _ value: Int, _ target: RoutingListFilter, _ color: Color) -> some View {
        let isSelected = filter == target
        return Button {
            withAnimation(.easeInOut(duration: 0.16)) { filter = target }
        } label: {
            VStack(alignment: .trailing, spacing: 0) {
                Text(RoutingStagePalette.count(value))
                    .font(.system(size: 19, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(isSelected ? color : .secondary)
                Text(title)
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title) \(value)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private extension Array {
    subscript(safe index: Int?) -> Element? {
        guard let index, indices.contains(index) else { return nil }
        return self[index]
    }
}

// MARK: - Stage Data & Palette

struct RoutingStageAgent: Identifiable {
    let id: String
    let model: String?
}

enum RoutingStagePalette {
    /// Quiet 12-color palette from magpie-remote: terracotta Claude first, indigo Codex, cyan Gemini, green Pi…
    private static let palette: [Color] = [
        Color(hex: "d97757"), Color(hex: "bd8638"), Color(hex: "a59234"),
        Color(hex: "849e4a"), Color(hex: "5aa66c"), Color(hex: "25a98f"),
        Color(hex: "00a6b0"), Color(hex: "2e9fc9"), Color(hex: "5e95d7"),
        Color(hex: "858ad7"), Color(hex: "a47fca"), Color(hex: "bb77b1")
    ]

    private static let known: [String: Int] = [
        "claude": 0, "claudecode": 0, "claude code": 0, "codex": 9, "gemini": 7,
        "copilot": 10, "cursor": 5, "opencode": 2, "crush": 11, "goose": 3,
        "pi": 4, "omp": 11, "omo": 10, "dsh": 6, "commandcode": 1, "mimocode": 8,
        "deveco": 7, "antigravity": 7, "agy": 7, "t3": 9, "t3 code": 9
    ]

    static func color(for id: String) -> Color {
        let key = id.lowercased()
        let index: Int
        if let fixed = known[key] {
            index = fixed
        } else if key.contains("claude") {
            index = 0
        } else if key.contains("codex") || key.contains("gpt") {
            index = 9
        } else if key.contains("gemini") || key.contains("agy") || key.contains("antigravity") {
            index = 7
        } else if key.contains("pi") {
            index = 4
        } else {
            var hash: UInt32 = 0
            for scalar in key.unicodeScalars {
                hash = hash &* 31 &+ scalar.value
            }
            index = Int(hash % UInt32(palette.count))
        }
        return palette[index % palette.count]
    }

    static func strategyShort(_ raw: String?) -> String? {
        switch raw?.lowercased() {
        case "", nil, "smart": return "额度"
        case "order": return "按序"
        case "drain": return "用完"
        case "rotate": return "轮询"
        case "usage": return "少用"
        case "pace": return "到期"
        case "weight": return "加权"
        case "free": return "免费"
        case "fast", "fastest", "speed": return "测速"
        case "cheap": return "低价"
        case "expiring": return "先到期"
        case "fit": return "小窗"
        case "manual": return "手动"
        case let other? where !other.isEmpty: return other
        default: return nil
        }
    }

    static func strategyDescription(_ raw: String?) -> String {
        switch raw?.lowercased() {
        case "", nil, "smart":
            return "额度优先：有余量的账号中额度最先重置的排第一，以免剩余额度在重置时作废。"
        case "order":
            return "按序：按账号列表的顺序依次尝试，前面的账号不能应答时才往后走。"
        case "drain":
            return "逐个用完：固定用完当前账号额度再切下一个，前面恢复也不抢回流量。"
        case "rotate":
            return "轮询：在可用账号之间轮流分配请求，让每个账号的用量保持均衡。"
        case "usage":
            return "少用优先：优先选择当前用量最低、余量最多的账号。"
        case "pace":
            return "到期前用完：选择剩余额度与重置时间最匹配的账号，尽量不让额度闲置或提前用尽。"
        case "weight":
            return "加权：按账号权重分配请求，权重高的账号承担更多调用。"
        case "free":
            return "免费优先：优先使用不消耗配额或免费的成员。"
        case "fast", "fastest", "speed":
            return "测速优先：优先选择最近首 token 与输出最快的账号。"
        case "cheap":
            return "最低价优先：按当前价格与时段汇率选择最便宜的成员。"
        case "expiring":
            return "免费额度先到期：先消耗即将重置或过期的免费额度，再用付费额度。"
        case "fit":
            return "小上下文优先：选择能装下本次请求的最小上下文窗口模型，把大窗口留给长对话。"
        case "manual":
            return "手动指定：所有请求固定发往选定成员。"
        default:
            return "网关正在实时权衡账号，选择这次请求的去向。"
        }
    }

    static func contextShort(_ tokens: Int) -> String {
        if tokens >= 1_000_000 {
            let m = Double(tokens) / 1_000_000
            return m == m.rounded() ? "\(Int(m))M" : String(format: "%.1fM", m)
        }
        if tokens >= 1_000 { return "\(tokens / 1_000)K" }
        return "\(tokens)"
    }

    static func count(_ value: Int) -> String {
        if value >= 1_000_000 { return String(format: "%.1fM", Double(value) / 1_000_000) }
        if value >= 1_000 { return String(format: "%.1fK", Double(value) / 1_000) }
        return "\(value)"
    }

    static func reset(_ date: Date?) -> String? {
        guard let date else { return nil }
        let days = Calendar.current.dateComponents([.day], from: Date(), to: date).day
        if let days, days >= 0, days <= 30 {
            return days == 0 ? "今天" : "\(days) 天后"
        }
        let formatter = DateFormatter()
        formatter.dateFormat = "MM-dd HH:mm"
        return formatter.string(from: date)
    }

    static func decisionCaption(for route: RoutingRecord, chosen: RoutingCandidate?) -> String {
        if route.isPending {
            if let moved = route.movedTo, !moved.isEmpty {
                return "正在改派转移至 \(moved)…"
            }
            let target = chosen?.name ?? route.provider ?? route.group?.name ?? "账号"
            return "magpie 正在让 \(target) 回答，完成后会自动落盘为一条可回看的路由记录。"
        }
        if let moved = route.movedTo, !moved.isEmpty {
            let why = (route.movedWhy?.isEmpty == false) ? " · \(route.movedWhy!)" : ""
            return "改派转移至 \(moved)\(why)。"
        }
        if route.isError {
            let code = route.status.map { "HTTP \($0)" } ?? "上游错误"
            if let last = route.attempts.last, let error = last.error, !error.isEmpty {
                return "本次请求失败：\(code) · \(error)。"
            }
            return "本次请求失败：\(code)。"
        }
        if let affinity = route.affinity, affinity.kept == true, let why = affinity.why, !why.isEmpty {
            let turn = affinity.turn.map { "第 \($0) 轮" } ?? "本会话"
            return "\(turn)亲和命中：\(why)。"
        }
        if let why = route.affinity?.why, !why.isEmpty {
            return why + "。"
        }
        if let movedWhy = route.movedWhy, !movedWhy.isEmpty {
            return movedWhy + "。"
        }
        if route.isRerouted {
            return "已自动改派并成功完成本次请求。"
        }
        let provider = route.provider ?? route.group?.name ?? chosen?.provider ?? "账号"
        let model = route.servedModel ?? route.model
        if let model, route.isModelMismatch {
            return "请求 \(route.model ?? "--") 实答 \(model)，已记为模型降级。"
        }
        if let model {
            return "已由 \(provider) 的 \(model) 完成本次请求。"
        }
        return "已由 \(provider) 完成本次请求。"
    }
}

// MARK: - Stage Nodes

private struct RoutingStageIdleNode: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(.tertiary)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 8)
            .padding(.vertical, 14)
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color(.separator).opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            )
    }
}

private struct RoutingStageAgentNode: View {
    let agent: RoutingStageAgent
    let color: Color
    var pairing: TidePairingConfig? = nil

    var body: some View {
        VStack(spacing: 2) {
            TideColorBrandIcon(name: agent.id, kind: .agent, size: 26, cornerRadius: 6, pairing: pairing)
                .padding(.bottom, 3)

            HStack(spacing: 6) {
                Circle().fill(color).frame(width: 7, height: 7)
                Text(agent.id)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
            }

            if let model = agent.model, !model.isEmpty {
                Text(model)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 8)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color(.separator).opacity(0.6), lineWidth: 0.85)
        )
    }
}

private struct RoutingStageHubNode: View {
    let subtitle: String
    let chip: String?
    var isAnimated: Bool = false

    var body: some View {
        VStack(spacing: 2) {
            MagpieHubLogoView(size: 26, showText: false, isAnimated: isAnimated)
                .padding(.bottom, 3)

            Text("magpie")
                .font(.system(size: 13, weight: .semibold))

            Text(subtitle)
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)

            if let chip {
                Text(chip)
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(Color(.secondarySystemGroupedBackground))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 1.5)
                    .background(Color.primary, in: Capsule())
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 8)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .background(
            RoundedRectangle(cornerRadius: 11.5, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11.5, style: .continuous)
                .strokeBorder(Color.primary, lineWidth: 1)
        )
        .padding(3.5)
        .background(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .fill(Color(.tertiarySystemGroupedBackground))
        )
    }
}

// MARK: - Candidate Row

private struct RoutingStageAccountRow: View {
    let candidate: RoutingCandidate
    let index: Int
    let masked: Bool
    let isChosen: Bool
    let isPending: Bool
    let accent: Color
    var pairing: TidePairingConfig? = nil

    private var displayName: String {
        if masked { return "\(candidate.provider) · 席位 \(index + 1)" }
        return candidate.name
    }

    private var isAnswering: Bool { isPending && isChosen }

    private var statusText: String {
        if let why = candidate.why, !why.isEmpty { return why }
        if candidate.isResting { return candidate.restReason ?? "休息中" }
        if candidate.isAside { return "本次未参与" }
        var parts: [String] = []
        if let used = candidate.usedPercent {
            parts.append("剩余 \(max(0, 100 - Int(used.rounded())))%")
            if let reset = RoutingStagePalette.reset(candidate.dueAt ?? candidate.renewsAt) {
                parts.append("\(reset)重置")
            }
        } else if let balance = candidate.balanceText, !balance.isEmpty {
            parts.append(balance)
        }
        if let tps = candidate.lateTps, tps > 0 {
            parts.append(String(format: "%.0f tok/s", tps))
        }
        if let ctx = candidate.contextWindow, ctx > 0 {
            parts.append("窗口 \(RoutingStagePalette.contextShort(ctx))")
        }
        if parts.isEmpty { return "可用" }
        return parts.joined(separator: " · ")
    }

    private var statusColor: Color {
        if candidate.isResting { return .red }
        if candidate.isAside { return Color(.tertiaryLabel) }
        return .secondary
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 10) {
                Circle()
                    .fill(isChosen ? Color.primary : Color.clear)
                    .overlay(
                        Circle().stroke(
                            isChosen ? Color.primary : Color.secondary.opacity(0.6),
                            lineWidth: 1.5
                        )
                    )
                    .frame(width: 8, height: 8)
                    .padding(.top, 4)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        TideColorBrandIcon(
                            name: candidate.provider,
                            icon: candidate.icon,
                            kind: .provider,
                            size: 16,
                            cornerRadius: 4,
                            pairing: pairing
                        )

                        Text(displayName)
                            .font(.system(size: 13, weight: .medium))
                            .lineLimit(1)

                        if let plan = candidate.plan, !plan.isEmpty {
                            Text(plan)
                                .font(.system(size: 11))
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                        }

                        if let model = candidate.model, !model.isEmpty {
                            Text(model)
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(
                                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                                        .fill(Color(.tertiarySystemGroupedBackground))
                                )
                                .lineLimit(1)
                        }

                        if candidate.isUltra {
                            Text("ULTRA")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(.purple)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(Color.purple.opacity(0.14), in: Capsule())
                        } else if candidate.isFast {
                            Text("FAST")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(.cyan)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(Color.cyan.opacity(0.14), in: Capsule())
                        }

                        if candidate.isFallback {
                            Text("备选")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(.tertiary)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .overlay(Capsule().stroke(Color(.separator).opacity(0.6), lineWidth: 1))
                        }
                    }

                    if isAnswering {
                        Text("回答中…")
                            .font(.system(size: 11.5))
                            .foregroundStyle(accent)
                    } else {
                        Text(statusText)
                            .font(.system(size: 11.5))
                            .foregroundStyle(statusColor)
                            .lineLimit(2)
                    }
                }

                Spacer(minLength: 0)
            }

            if let used = candidate.usedPercent {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color(.tertiarySystemGroupedBackground))
                        Capsule()
                            .fill(isChosen ? Color.primary : Color.secondary.opacity(0.5))
                            .frame(width: max(geo.size.width * CGFloat(min(max(used / 100, 0), 1)), 2))
                    }
                }
                .frame(height: 3)
                .padding(.leading, 18)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    isChosen ? Color.primary : Color(.separator).opacity(0.5),
                    lineWidth: isChosen ? 1.1 : 0.75
                )
        )
        .opacity(candidate.isAside ? 0.5 : 1)
    }
}

// MARK: - Anchors & Wires

struct RoutingStageAnchorKey: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { $1 })
    }
}

extension View {
    func routingStageAnchor(_ id: String) -> some View {
        background(
            GeometryReader { geo in
                Color.clear.preference(
                    key: RoutingStageAnchorKey.self,
                    value: [id: geo.frame(in: .named("routing-stage"))]
                )
            }
        )
    }
}

private struct RoutingStageWires: View {
    let anchors: [String: CGRect]
    let colors: [String: Color]
    let accent: Color
    let chosenAccountIndex: Int?
    let animated: Bool

    var body: some View {
        if animated {
            TimelineView(AnimationTimelineSchedule(minimumInterval: 1.0 / 30.0)) { timeline in
                // Modulo the dash period (3.5 + 5 = 8.5) to avoid float precision drift.
                let phase = -CGFloat((timeline.date.timeIntervalSinceReferenceDate * 18).truncatingRemainder(dividingBy: 8.5))
                canvas(phase: phase)
            }
        } else {
            canvas(phase: 0)
        }
    }

    private func canvas(phase: CGFloat) -> some View {
        Canvas { context, _ in
            guard !anchors.isEmpty else { return }
            let activeStyle = StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [3.5, 5], dashPhase: phase)
            let idleStyle = StrokeStyle(lineWidth: 1, lineCap: .round)

            let hub = anchors["hub"]
            let accounts = anchors["accounts"]
            let agentKeys = anchors.keys
                .filter { $0.hasPrefix("agent-") }
                .sorted { Int($0.dropFirst("agent-".count)) ?? 0 < Int($1.dropFirst("agent-".count)) ?? 0 }

            if let hub {
                for key in agentKeys {
                    guard let agent = anchors[key] else { continue }
                    let start = CGPoint(x: agent.maxX, y: agent.midY)
                    let end = CGPoint(x: hub.minX, y: hub.midY)
                    var path = Path()
                    path.move(to: start)
                    path.addCurve(
                        to: end,
                        control1: CGPoint(x: start.x + (end.x - start.x) * 0.45, y: start.y),
                        control2: CGPoint(x: start.x + (end.x - start.x) * 0.55, y: end.y)
                    )
                    context.stroke(path, with: .color(colors[key] ?? accent), style: activeStyle)
                }
            }

            guard let hub, let accounts else { return }
            let accountKeys = anchors.keys
                .filter { $0.hasPrefix("account-") }
                .sorted { Int($0.dropFirst("account-".count)) ?? 0 < Int($1.dropFirst("account-".count)) ?? 0 }
            let chosenKey = chosenAccountIndex.map { "account-\($0)" } ?? accountKeys.first

            if accounts.minX < hub.midX {
                // Left indented trunk lane. Route the turn strictly below the tallest top-row card
                // so the trunk never crosses behind an agent card.
                let laneX = accounts.minX - 14
                let lastY = accountKeys.compactMap { anchors[$0]?.midY }.max() ?? accounts.midY
                let chosenRow = chosenKey.flatMap { anchors[$0] }
                let chosenY = chosenRow?.midY ?? accounts.midY
                let topBottom = max(hub.maxY, agentKeys.compactMap { anchors[$0]?.maxY }.max() ?? hub.maxY)
                let turnStartY = topBottom + 4
                let turnEndY = topBottom + 14

                if !accountKeys.isEmpty {
                    var baseTrunk = Path()
                    baseTrunk.move(to: CGPoint(x: hub.midX, y: hub.maxY))
                    baseTrunk.addLine(to: CGPoint(x: hub.midX, y: turnStartY))
                    baseTrunk.addCurve(
                        to: CGPoint(x: laneX, y: turnEndY),
                        control1: CGPoint(x: hub.midX, y: turnEndY),
                        control2: CGPoint(x: laneX, y: turnStartY)
                    )
                    baseTrunk.addLine(to: CGPoint(x: laneX, y: lastY))
                    context.stroke(baseTrunk, with: .color(Color(.separator).opacity(0.7)), style: idleStyle)
                }

                var activeTrunk = Path()
                activeTrunk.move(to: CGPoint(x: hub.midX, y: hub.maxY))
                activeTrunk.addLine(to: CGPoint(x: hub.midX, y: turnStartY))
                activeTrunk.addCurve(
                    to: CGPoint(x: laneX, y: turnEndY),
                    control1: CGPoint(x: hub.midX, y: turnEndY),
                    control2: CGPoint(x: laneX, y: turnStartY)
                )
                activeTrunk.addLine(to: CGPoint(x: laneX, y: chosenY))
                if accountKeys.isEmpty {
                    activeTrunk.addLine(to: CGPoint(x: accounts.minX, y: accounts.midY))
                } else {
                    let targetX = chosenRow?.minX ?? accounts.minX
                    activeTrunk.addLine(to: CGPoint(x: targetX, y: chosenY))
                }
                context.stroke(activeTrunk, with: .color(accent.opacity(0.9)), style: activeStyle)

                for key in accountKeys where key != chosenKey {
                    guard let row = anchors[key] else { continue }
                    var stub = Path()
                    stub.move(to: CGPoint(x: laneX, y: row.midY))
                    stub.addLine(to: CGPoint(x: row.minX, y: row.midY))
                    context.stroke(stub, with: .color(Color(.separator).opacity(0.7)), style: idleStyle)
                }
            } else {
                for key in accountKeys where key != chosenKey {
                    guard let row = anchors[key] else { continue }
                    let start = CGPoint(x: hub.maxX, y: hub.midY)
                    let end = CGPoint(x: row.minX, y: row.midY)
                    var path = Path()
                    path.move(to: start)
                    path.addCurve(
                        to: end,
                        control1: CGPoint(x: start.x + 20, y: start.y),
                        control2: CGPoint(x: end.x - 20, y: end.y)
                    )
                    context.stroke(path, with: .color(Color(.separator).opacity(0.7)), style: idleStyle)
                }

                let targetRow = chosenKey.flatMap { anchors[$0] } ?? accounts
                let start = CGPoint(x: hub.maxX, y: hub.midY)
                let end = CGPoint(x: targetRow.minX, y: targetRow.midY)
                var path = Path()
                path.move(to: start)
                path.addCurve(
                    to: end,
                    control1: CGPoint(x: start.x + 20, y: start.y),
                    control2: CGPoint(x: end.x - 20, y: end.y)
                )
                context.stroke(path, with: .color(accent.opacity(0.9)), style: activeStyle)
            }
        }
    }
}

// MARK: - Optional Flying Bird (small glowing orbs + mini magpie along wires)

private struct RoutingStageFliers: View {
    let anchors: [String: CGRect]
    let colors: [String: Color]
    let accent: Color
    let chosenAccountIndex: Int?

    private struct Flight: Identifiable {
        let id: String
        let segments: [StageCubic]
        let color: Color
        let duration: Double
        let delay: Double

        func point(at t: CGFloat) -> CGPoint? {
            guard !segments.isEmpty else { return nil }
            let clamped = min(max(t, 0), 1)
            if segments.count == 1 { return segments[0].point(at: clamped) }
            let lengths = segments.map(\.estimatedLength)
            let total = lengths.reduce(0, +)
            guard total > 0.001 else { return segments.last?.point(at: 1) }
            var target = clamped * total
            for (index, segment) in segments.enumerated() {
                let len = lengths[index]
                if target <= len || index == segments.count - 1 {
                    let local = len > 0.001 ? min(max(target / len, 0), 1) : 1
                    return segment.point(at: local)
                }
                target -= len
            }
            return segments.last?.point(at: 1)
        }
    }

    private var flights: [Flight] {
        guard let hub = anchors["hub"] else { return [] }
        var out: [Flight] = []
        let agentKeys = anchors.keys
            .filter { $0.hasPrefix("agent-") }
            .sorted { Int($0.dropFirst("agent-".count)) ?? 0 < Int($1.dropFirst("agent-".count)) ?? 0 }
        for (index, key) in agentKeys.enumerated() {
            guard let agent = anchors[key] else { continue }
            let start = CGPoint(x: agent.maxX, y: agent.midY)
            let end = CGPoint(x: hub.minX, y: hub.midY)
            let cubic = StageCubic(
                p0: start,
                p1: CGPoint(x: start.x + (end.x - start.x) * 0.45, y: start.y),
                p2: CGPoint(x: start.x + (end.x - start.x) * 0.55, y: end.y),
                p3: end
            )
            out.append(Flight(id: "agent-\(index)", segments: [cubic], color: colors[key] ?? accent,
                              duration: 1.45, delay: Double(index) * 0.42))
        }
        if let accounts = anchors["accounts"], accounts.minX < hub.midX {
            let accountKeys = anchors.keys
                .filter { $0.hasPrefix("account-") }
                .sorted { Int($0.dropFirst("account-".count)) ?? 0 < Int($1.dropFirst("account-".count)) ?? 0 }
            let chosenKey = chosenAccountIndex.map { "account-\($0)" } ?? accountKeys.first
            let target = chosenKey.flatMap { anchors[$0] } ?? accounts
            let topBottom = max(hub.maxY, agentKeys.compactMap { anchors[$0]?.maxY }.max() ?? hub.maxY)
            let laneX = accounts.minX - 14
            let turnStartY = topBottom + 4
            let turnEndY = topBottom + 14
            let curve = StageCubic(
                p0: CGPoint(x: hub.midX, y: hub.maxY),
                p1: CGPoint(x: hub.midX, y: turnEndY),
                p2: CGPoint(x: laneX, y: turnStartY),
                p3: CGPoint(x: laneX, y: turnEndY)
            )
            let segments: [StageCubic] = [
                curve,
                .line(from: curve.p3, to: CGPoint(x: laneX, y: target.midY)),
                .line(from: CGPoint(x: laneX, y: target.midY), to: CGPoint(x: target.minX, y: target.midY))
            ]
            out.append(Flight(id: "trunk", segments: segments, color: accent, duration: 1.5, delay: 0.35))
        }
        return out
    }

    var body: some View {
        TimelineView(AnimationTimelineSchedule(minimumInterval: 1.0 / 30.0)) { timeline in
            let now = timeline.date.timeIntervalSinceReferenceDate
            Canvas { context, _ in
                for flight in flights {
                    let cycle = flight.duration + 0.9
                    let local = ((now + flight.delay).truncatingRemainder(dividingBy: cycle)) / flight.duration
                    guard local >= 0, local <= 1 else { continue }
                    let t = CGFloat(local)
                    guard let point = flight.point(at: t) else { continue }
                    let ahead = flight.point(at: min(t + 0.02, 1)) ?? point
                    let behind = flight.point(at: max(t - 0.02, 0)) ?? point
                    let angle = atan2(ahead.y - behind.y, ahead.x - behind.x)
                    let fade = min(min(t / 0.08, (1 - t) / 0.08), 1)

                    // Glow orb
                    let glow = flight.color.opacity(0.28 * fade)
                    context.fill(Path(ellipseIn: CGRect(x: point.x - 6, y: point.y - 6, width: 12, height: 12)), with: .color(glow))
                    context.fill(Path(ellipseIn: CGRect(x: point.x - 3.2, y: point.y - 3.2, width: 6.4, height: 6.4)), with: .color(flight.color.opacity(fade)))

                    // Tiny magpie wing chevron oriented along the tangent
                    var wing = Path()
                    wing.move(to: CGPoint(x: -5, y: -4))
                    wing.addLine(to: CGPoint(x: 1, y: 0))
                    wing.addLine(to: CGPoint(x: -5, y: 4))
                    let transform = CGAffineTransform(rotationAngle: angle)
                        .concatenating(CGAffineTransform(translationX: point.x, y: point.y))
                    context.stroke(
                        wing.applying(transform),
                        with: .color(Color(.secondarySystemGroupedBackground).opacity(fade)),
                        style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round)
                    )
                }
            }
        }
    }

    private struct StageCubic {
        let p0: CGPoint
        let p1: CGPoint
        let p2: CGPoint
        let p3: CGPoint

        static func line(from: CGPoint, to: CGPoint) -> StageCubic {
            StageCubic(
                p0: from,
                p1: CGPoint(x: from.x + (to.x - from.x) / 3, y: from.y + (to.y - from.y) / 3),
                p2: CGPoint(x: from.x + (to.x - from.x) * 2 / 3, y: from.y + (to.y - from.y) * 2 / 3),
                p3: to
            )
        }

        var estimatedLength: CGFloat {
            var total: CGFloat = 0
            var prev = p0
            for i in 1...8 {
                let pt = point(at: CGFloat(i) / 8)
                total += hypot(pt.x - prev.x, pt.y - prev.y)
                prev = pt
            }
            return total
        }

        func point(at t: CGFloat) -> CGPoint {
            let u = 1 - t
            let x = u * u * u * p0.x + 3 * u * u * t * p1.x + 3 * u * t * t * p2.x + t * t * t * p3.x
            let y = u * u * u * p0.y + 3 * u * u * t * p1.y + 3 * u * t * t * p2.y + t * t * t * p3.y
            return CGPoint(x: x, y: y)
        }
    }

}
