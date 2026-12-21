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
    var showBird: Bool = true
    var pairing: TidePairingConfig? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var anchors: [String: CGRect] = [:]
    @State private var accountsExpanded = true
    @State private var showStrategyNote = false
    @State private var showAllCandidates = false

    private var isCompactVertical: Bool { horizontalSizeClass != .regular }
    private var accounts: [RoutingCandidate] { route.candidates }
    private var isPending: Bool { route.isPending }
    private var isAnimatingWires: Bool { ((isLive && isPending) || isPulseActive) && !reduceMotion }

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

    private var chosenCandidate: RoutingCandidate? {
        guard let idx = chosenCandidateIndex, accounts.indices.contains(idx) else { return accounts.first }
        return accounts[idx]
    }

    private var otherCandidates: [(index: Int, candidate: RoutingCandidate)] {
        accounts.enumerated().compactMap { index, candidate in
            guard index != chosenCandidateIndex else { return nil }
            return (index, candidate)
        }
    }

    private var accent: Color {
        RoutingStagePalette.color(for: route.agent.isEmpty ? (stageAgents.first?.id ?? "claude") : route.agent)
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
            if isPending { parts.append("读取中") }
        } else {
            parts.append("\(enabledCount) 账号")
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
        .padding(.horizontal, 13)
        .padding(.top, 11)
        .padding(.bottom, 10)
        .background(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .strokeBorder(Color(.separator).opacity(0.5), lineWidth: 0.75)
        )
    }

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Text(groupDisplayName)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                Text(headlineTail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Spacer(minLength: 4)
                if let sourceBadge {
                    Text(sourceBadge)
                        .font(.system(size: 9.5, weight: .semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color(.tertiarySystemFill), in: Capsule())
                        .foregroundStyle(.secondary)
                }
                Button {
                    if reduceMotion {
                        showStrategyNote.toggle()
                    } else {
                        withAnimation(.snappy(duration: 0.2)) { showStrategyNote.toggle() }
                    }
                } label: {
                    Image(systemName: showStrategyNote ? "info.circle.fill" : "info.circle")
                        .font(.system(size: 12.5))
                        .foregroundStyle(showStrategyNote ? accent : Color(.tertiaryLabel))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("路由策略说明")
            }

            if showStrategyNote {
                Text(modeText)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineSpacing(1.5)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    // MARK: - Stage Layout

    private var stageLayout: some View {
        Group {
            if !isCompactVertical {
                HStack(alignment: .top, spacing: 26) {
                    agentColumn.frame(width: 156)
                    hubNode.frame(width: 176)
                    accountsColumn
                }
                .padding(.top, 14)
                .padding(.bottom, 12)
            } else {
                compactVerticalStage
                    .padding(.top, 10)
                    .padding(.bottom, 8)
            }
        }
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
                activeAgentIndex: activeAgentIndex,
                chosenAccountIndex: chosenCandidateIndex,
                isVertical: isCompactVertical,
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
                    activeAgentIndex: activeAgentIndex,
                    chosenAccountIndex: chosenCandidateIndex,
                    isVertical: isCompactVertical
                )
                .allowsHitTesting(false)
            }
        }
    }

    private var activeAgentIndex: Int {
        stageAgents.firstIndex(where: { $0.id.caseInsensitiveCompare(route.agent) == .orderedSame }) ?? 0
    }

    // MARK: - Compact Vertical Flow Stage (iPhone Portrait)

    private var compactVerticalStage: some View {
        VStack(spacing: 0) {
            // Tier 1: Horizontal Agent Pills
            HStack(spacing: 7) {
                if stageAgents.isEmpty {
                    RoutingStageIdleNode(text: "等待 Agent")
                } else {
                    ForEach(Array(stageAgents.enumerated()), id: \.element.id) { index, agent in
                        RoutingStageCompactAgentPill(
                            agent: agent,
                            color: RoutingStagePalette.color(for: agent.id),
                            isPrimary: index == activeAgentIndex,
                            compact: stageAgents.count >= 3,
                            pairing: pairing
                        )
                        .routingStageAnchor("agent-\(index)")
                    }
                }
            }

            // Upper flight corridor (open sky for converging Bezier arcs + flying magpies)
            Color.clear.frame(height: 44)

            // Tier 2: Centered Floating Magpie Hub Pill
            RoutingStageCompactHubPill(
                host: hubHost,
                chip: strategyShort,
                accent: accent,
                isAnimated: isAnimatingWires
            )
            .routingStageAnchor("hub")

            // Lower flight corridor (symmetrical outbound + return duplex arcs)
            Color.clear.frame(height: 42)

            // Tier 3: Target Account Card + Collapsible Fallback Strip
            compactAccountsSection
                .routingStageAnchor("accounts")
        }
    }

    private var compactAccountsSection: some View {
        VStack(spacing: 6) {
            if let chosen = chosenCandidate, let chosenIdx = chosenCandidateIndex {
                RoutingStageCompactTargetCard(
                    candidate: chosen,
                    index: chosenIdx,
                    masked: strictAccountMasking,
                    isPending: isPending,
                    accent: accent,
                    pairing: pairing
                )
                .routingStageAnchor("account-chosen")

                if !otherCandidates.isEmpty {
                    compactFallbackBar
                }
            } else {
                Text("等待网关的路由记录")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .routingStageAnchor("account-chosen")
            }
        }
    }

    private var compactFallbackBar: some View {
        VStack(spacing: 5) {
            Button {
                if reduceMotion {
                    showAllCandidates.toggle()
                } else {
                    withAnimation(.snappy(duration: 0.2)) { showAllCandidates.toggle() }
                }
            } label: {
                HStack(spacing: 6) {
                    Text("备选")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.tertiary)

                    HStack(spacing: 8) {
                        ForEach(otherCandidates.prefix(2), id: \.index) { item in
                            HStack(spacing: 4) {
                                Circle()
                                    .stroke(item.candidate.isResting ? Color.red.opacity(0.8) : Color.secondary.opacity(0.6), lineWidth: 1.2)
                                    .frame(width: 6, height: 6)
                                Text(strictAccountMasking ? "\(item.candidate.provider) #\(item.index + 1)" : item.candidate.name)
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                if let plan = item.candidate.plan, !plan.isEmpty {
                                    Text(plan)
                                        .font(.system(size: 10))
                                        .foregroundStyle(.tertiary)
                                        .lineLimit(1)
                                }
                                if let used = item.candidate.usedPercent {
                                    Text("余 \(max(0, 100 - Int(used.rounded())))%")
                                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                                        .foregroundStyle(.tertiary)
                                } else if item.candidate.isResting {
                                    Text("休息中")
                                        .font(.system(size: 10))
                                        .foregroundStyle(.red)
                                }
                            }
                        }
                        if otherCandidates.count > 2 {
                            Text("+\(otherCandidates.count - 2)")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
                    }

                    Spacer(minLength: 4)

                    Image(systemName: showAllCandidates ? "chevron.up" : "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color(.tertiarySystemGroupedBackground).opacity(0.75))
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if showAllCandidates {
                ForEach(otherCandidates, id: \.index) { item in
                    RoutingStageAccountRow(
                        candidate: item.candidate,
                        index: item.index,
                        masked: strictAccountMasking,
                        isChosen: false,
                        isPending: false,
                        accent: accent,
                        pairing: pairing
                    )
                }
                .transition(.opacity)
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
            isAnimated: isAnimatingWires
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
        VStack(spacing: 7) {
            Divider().overlay(Color(.separator).opacity(0.45))
            HStack(alignment: .center, spacing: 10) {
                caption
                Spacer(minLength: 4)
                statsRow
            }
        }
        .padding(.top, 6)
    }

    private var caption: some View {
        Text(RoutingStagePalette.decisionCaption(for: route, chosen: accounts[safe: chosenCandidateIndex]))
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .lineSpacing(1.5)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var statsRow: some View {
        HStack(spacing: 12) {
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
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(isSelected ? color : .secondary)
                Text(title)
                    .font(.system(size: 9.5))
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

// MARK: - Compact Vertical Flow Nodes (iPhone Portrait)

private struct RoutingStageCompactAgentPill: View {
    let agent: RoutingStageAgent
    let color: Color
    let isPrimary: Bool
    let compact: Bool
    var pairing: TidePairingConfig? = nil

    var body: some View {
        HStack(spacing: compact ? 5 : 7) {
            TideColorBrandIcon(
                name: agent.id,
                kind: .agent,
                size: compact ? 18 : 20,
                cornerRadius: 5,
                pairing: pairing
            )

            VStack(alignment: .leading, spacing: 0.5) {
                HStack(spacing: 4) {
                    Circle()
                        .fill(color)
                        .frame(width: 5.5, height: 5.5)
                    Text(agent.id)
                        .font(.system(size: compact ? 11 : 12, weight: .semibold))
                        .foregroundStyle(isPrimary ? .primary : .secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                if let model = agent.model, !model.isEmpty {
                    Text(model)
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, compact ? 7 : 9)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(isPrimary ? color.opacity(0.08) : Color(.tertiarySystemGroupedBackground).opacity(0.75))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(
                    isPrimary ? color.opacity(0.45) : Color(.separator).opacity(0.45),
                    lineWidth: isPrimary ? 1 : 0.7
                )
        )
    }
}

private struct RoutingStageCompactHubPill: View {
    let host: String
    let chip: String?
    let accent: Color
    var isAnimated: Bool = false

    var body: some View {
        HStack(spacing: 7) {
            MagpieHubLogoView(size: 20, showText: false, isAnimated: isAnimated)

            VStack(alignment: .leading, spacing: 0) {
                Text("magpie")
                    .font(.system(size: 12.5, weight: .semibold))
                Text(host)
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }

            if let chip {
                Text(chip)
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(Color(.secondarySystemGroupedBackground))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color.primary, in: Capsule())
                    .padding(.leading, 2)
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 7)
        .background(
            Capsule()
                .fill(Color(.secondarySystemGroupedBackground))
                .shadow(color: isAnimated ? accent.opacity(0.18) : .clear, radius: 8, y: 2)
        )
        .overlay(
            Capsule()
                .strokeBorder(Color.primary.opacity(0.85), lineWidth: 1)
        )
    }
}

private struct RoutingStageCompactTargetCard: View {
    let candidate: RoutingCandidate
    let index: Int
    let masked: Bool
    let isPending: Bool
    let accent: Color
    var pairing: TidePairingConfig? = nil

    private var displayName: String {
        if masked { return "\(candidate.provider) · 席位 \(index + 1)" }
        return candidate.name
    }

    private var remainingPercent: Int? {
        guard let used = candidate.usedPercent else { return nil }
        return max(0, 100 - Int(used.rounded()))
    }

    private var remainingColor: Color {
        if candidate.isResting { return .red }
        guard let rem = remainingPercent else { return .secondary }
        if rem <= 10 { return .red }
        if rem <= 25 { return .orange }
        return .primary
    }

    private var metaLine: String {
        if let why = candidate.why, !why.isEmpty { return why }
        if candidate.isResting { return candidate.restReason ?? "休息中" }
        var parts: [String] = []
        if let reset = RoutingStagePalette.reset(candidate.dueAt ?? candidate.renewsAt) {
            parts.append("\(reset)重置")
        } else if let balance = candidate.balanceText, !balance.isEmpty {
            parts.append(balance)
        }
        if let tps = candidate.lateTps, tps > 0 {
            parts.append(String(format: "%.0f tok/s", tps))
        }
        if let ctx = candidate.contextWindow, ctx > 0 {
            parts.append("窗口 \(RoutingStagePalette.contextShort(ctx))")
        }
        return parts.isEmpty ? "可用" : parts.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .center, spacing: 6) {
                Circle()
                    .fill(isPending ? accent : Color.primary)
                    .frame(width: 6.5, height: 6.5)

                TideColorBrandIcon(
                    name: candidate.provider,
                    icon: candidate.icon,
                    kind: .provider,
                    size: 17,
                    cornerRadius: 4,
                    pairing: pairing
                )

                Text(displayName)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)

                if let plan = candidate.plan, !plan.isEmpty {
                    Text(plan)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }

                if candidate.isUltra {
                    Text("ULTRA")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(.purple)
                        .padding(.horizontal, 4.5)
                        .padding(.vertical, 1)
                        .background(Color.purple.opacity(0.14), in: Capsule())
                } else if candidate.isFast {
                    Text("FAST")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(.cyan)
                        .padding(.horizontal, 4.5)
                        .padding(.vertical, 1)
                        .background(Color.cyan.opacity(0.14), in: Capsule())
                }

                Spacer(minLength: 4)

                if isPending {
                    Text("回答中…")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(accent)
                } else if let rem = remainingPercent {
                    Text("剩余 \(rem)%")
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(remainingColor)
                }
            }

            HStack(spacing: 6) {
                if let model = candidate.model, !model.isEmpty {
                    Text(model)
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                        .lineLimit(1)
                }

                Text(metaLine)
                    .font(.system(size: 10.5))
                    .foregroundStyle(candidate.isResting ? Color.red : Color.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)

                Spacer(minLength: 0)
            }
            .padding(.leading, 12.5)

            if let used = candidate.usedPercent {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color(.tertiarySystemGroupedBackground))
                        Capsule()
                            .fill(remainingColor == .primary ? Color.primary.opacity(0.85) : remainingColor)
                            .frame(width: max(geo.size.width * CGFloat(min(max(used / 100, 0), 1)), 2))
                    }
                }
                .frame(height: 2.5)
                .padding(.leading, 12.5)
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.75), lineWidth: 1)
        )
    }
}

// MARK: - Stage Nodes (Regular / Expanded)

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
    let activeAgentIndex: Int
    let chosenAccountIndex: Int?
    let isVertical: Bool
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
            let secondaryStyle = StrokeStyle(lineWidth: 1.2, lineCap: .round, dash: [3, 5], dashPhase: phase)
            let returnStyle = StrokeStyle(lineWidth: 1.2, lineCap: .round, dash: [3, 5], dashPhase: -phase)
            let idleStyle = StrokeStyle(lineWidth: 1, lineCap: .round)

            guard let hub = anchors["hub"] else { return }
            let agentKeys = anchors.keys
                .filter { $0.hasPrefix("agent-") }
                .sorted { Int($0.dropFirst("agent-".count)) ?? 0 < Int($1.dropFirst("agent-".count)) ?? 0 }

            if isVertical {
                // Upper converging curves: Agent pills bottom -> Hub top
                let count = max(1, agentKeys.count)
                for (idx, key) in agentKeys.enumerated() {
                    guard let agent = anchors[key] else { continue }
                    let start = CGPoint(x: agent.midX, y: agent.maxY)
                    let spread: CGFloat = count == 1 ? 0 : (CGFloat(idx) / CGFloat(count - 1) - 0.5) * min(56, hub.width * 0.36)
                    let end = CGPoint(x: hub.midX + spread, y: hub.minY)
                    let dy = max(8, end.y - start.y)
                    var path = Path()
                    path.move(to: start)
                    path.addCurve(
                        to: end,
                        control1: CGPoint(x: start.x, y: start.y + dy * 0.56),
                        control2: CGPoint(x: end.x, y: end.y - dy * 0.44)
                    )
                    let isPrimary = idx == activeAgentIndex
                    let strokeColor = (colors[key] ?? accent).opacity(isPrimary ? 0.92 : 0.48)
                    context.stroke(path, with: .color(strokeColor), style: isPrimary ? activeStyle : secondaryStyle)
                }

                // Lower duplex curves: Hub bottom <-> Target card top
                let target = anchors["account-chosen"] ?? anchors["accounts"]
                if let target {
                    let topCenter = CGPoint(x: hub.midX, y: hub.maxY)
                    let bottomCenter = CGPoint(x: target.midX, y: target.minY)
                    let dy = max(8, bottomCenter.y - topCenter.y)
                    let bow: CGFloat = 22

                    // Outbound arc (bows left)
                    var outPath = Path()
                    outPath.move(to: CGPoint(x: topCenter.x - 10, y: topCenter.y))
                    outPath.addCurve(
                        to: CGPoint(x: bottomCenter.x - 10, y: bottomCenter.y),
                        control1: CGPoint(x: topCenter.x - 10 - bow, y: topCenter.y + dy * 0.34),
                        control2: CGPoint(x: bottomCenter.x - 10 - bow, y: bottomCenter.y - dy * 0.34)
                    )
                    context.stroke(outPath, with: .color(accent.opacity(0.92)), style: activeStyle)

                    // Inbound return arc (bows right, subtle)
                    var inPath = Path()
                    inPath.move(to: CGPoint(x: topCenter.x + 10, y: topCenter.y))
                    inPath.addCurve(
                        to: CGPoint(x: bottomCenter.x + 10, y: bottomCenter.y),
                        control1: CGPoint(x: topCenter.x + 10 + bow, y: topCenter.y + dy * 0.34),
                        control2: CGPoint(x: bottomCenter.x + 10 + bow, y: bottomCenter.y - dy * 0.34)
                    )
                    context.stroke(inPath, with: .color(accent.opacity(0.42)), style: returnStyle)
                }
                return
            }

            // Regular 3-column horizontal layout (iPad)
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

            guard let accounts = anchors["accounts"] else { return }
            let accountKeys = anchors.keys
                .filter { $0.hasPrefix("account-") }
                .sorted { Int($0.dropFirst("account-".count)) ?? 0 < Int($1.dropFirst("account-".count)) ?? 0 }
            let chosenKey = chosenAccountIndex.map { "account-\($0)" } ?? accountKeys.first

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

// MARK: - True Flying Magpie (1:1 with magpie-remote OriginalFlyingMagpie)

/// Flies the magpie silhouette along the exact Bezier wires:
/// outbound Agent → Hub and Hub → chosen Account as a solid packet orb,
/// inbound chosen Account → Hub as a hollow ring. Precomputed flights keep
/// the per-frame Canvas work light.
private struct RoutingStageFliers: View {
    let flights: [RoutingFlight]
    let birdScale: CGFloat

    init(
        anchors: [String: CGRect],
        colors: [String: Color],
        accent: Color,
        activeAgentIndex: Int,
        chosenAccountIndex: Int?,
        isVertical: Bool
    ) {
        self.birdScale = isVertical ? 0.78 : 1.0
        self.flights = Self.makeFlights(
            anchors: anchors,
            colors: colors,
            accent: accent,
            activeAgentIndex: activeAgentIndex,
            chosenAccountIndex: chosenAccountIndex,
            isVertical: isVertical
        )
    }

    static func makeFlights(
        anchors: [String: CGRect],
        colors: [String: Color],
        accent: Color,
        activeAgentIndex: Int,
        chosenAccountIndex: Int?,
        isVertical: Bool
    ) -> [RoutingFlight] {
        guard let hub = anchors["hub"] else { return [] }
        var out: [RoutingFlight] = []

        let agentKeys = anchors.keys
            .filter { $0.hasPrefix("agent-") }
            .sorted { Int($0.dropFirst("agent-".count)) ?? 0 < Int($1.dropFirst("agent-".count)) ?? 0 }

        if isVertical {
            let count = max(1, agentKeys.count)
            for (index, key) in agentKeys.enumerated() {
                guard let agent = anchors[key] else { continue }
                let start = CGPoint(x: agent.midX, y: agent.maxY)
                let spread: CGFloat = count == 1 ? 0 : (CGFloat(index) / CGFloat(count - 1) - 0.5) * min(56, hub.width * 0.36)
                let end = CGPoint(x: hub.midX + spread, y: hub.minY)
                let dy = max(8, end.y - start.y)
                let cubic = RoutingCubic(
                    p0: start,
                    p1: CGPoint(x: start.x, y: start.y + dy * 0.56),
                    p2: CGPoint(x: end.x, y: end.y - dy * 0.44),
                    p3: end
                )
                let defaultRight = end.x >= start.x
                out.append(
                    RoutingFlight(
                        id: "agent-\(index)",
                        segments: [cubic],
                        color: colors[key] ?? accent,
                        duration: 1.45,
                        delay: Double(index) * 0.55,
                        cycle: 2.5,
                        reversed: false,
                        defaultFacingRight: defaultRight
                    )
                )
            }

            let target = anchors["account-chosen"] ?? anchors["accounts"]
            if let target {
                let topCenter = CGPoint(x: hub.midX, y: hub.maxY)
                let bottomCenter = CGPoint(x: target.midX, y: target.minY)
                let dy = max(8, bottomCenter.y - topCenter.y)
                let bow: CGFloat = 22

                let outboundCurve = RoutingCubic(
                    p0: CGPoint(x: topCenter.x - 10, y: topCenter.y),
                    p1: CGPoint(x: topCenter.x - 10 - bow, y: topCenter.y + dy * 0.34),
                    p2: CGPoint(x: bottomCenter.x - 10 - bow, y: bottomCenter.y - dy * 0.34),
                    p3: CGPoint(x: bottomCenter.x - 10, y: bottomCenter.y)
                )
                let inboundCurve = RoutingCubic(
                    p0: CGPoint(x: topCenter.x + 10, y: topCenter.y),
                    p1: CGPoint(x: topCenter.x + 10 + bow, y: topCenter.y + dy * 0.34),
                    p2: CGPoint(x: bottomCenter.x + 10 + bow, y: bottomCenter.y - dy * 0.34),
                    p3: CGPoint(x: bottomCenter.x + 10, y: bottomCenter.y)
                )

                out.append(
                    RoutingFlight(
                        id: "outbound",
                        segments: [outboundCurve],
                        color: accent,
                        duration: 1.35,
                        delay: 0.3,
                        cycle: 2.35,
                        reversed: false,
                        defaultFacingRight: false
                    )
                )
                out.append(
                    RoutingFlight(
                        id: "inbound",
                        segments: [inboundCurve],
                        color: accent,
                        duration: 1.35,
                        delay: 1.45,
                        cycle: 2.35,
                        reversed: true,
                        defaultFacingRight: true
                    )
                )
            }
            return out
        }

        // Regular 3-column horizontal flights (iPad)
        for (index, key) in agentKeys.enumerated() {
            guard let agent = anchors[key] else { continue }
            let start = CGPoint(x: agent.maxX, y: agent.midY)
            let end = CGPoint(x: hub.minX, y: hub.midY)
            let cubic = RoutingCubic(
                p0: start,
                p1: CGPoint(x: start.x + (end.x - start.x) * 0.45, y: start.y),
                p2: CGPoint(x: start.x + (end.x - start.x) * 0.55, y: end.y),
                p3: end
            )
            out.append(
                RoutingFlight(
                    id: "agent-\(index)",
                    segments: [cubic],
                    color: colors[key] ?? accent,
                    duration: 1.55,
                    delay: Double(index) * 0.42,
                    cycle: 2.35,
                    reversed: false,
                    defaultFacingRight: true
                )
            )
        }

        let accountKeys = anchors.keys
            .filter { $0.hasPrefix("account-") }
            .sorted { Int($0.dropFirst("account-".count)) ?? 0 < Int($1.dropFirst("account-".count)) ?? 0 }
        let chosenKey = chosenAccountIndex.map { "account-\($0)" } ?? accountKeys.first
        if let accounts = anchors["accounts"] {
            let targetRect = (chosenKey.flatMap { anchors[$0] }) ?? accounts
            let rowEnd = CGPoint(x: targetRect.minX, y: targetRect.midY)
            let start = CGPoint(x: hub.maxX, y: hub.midY)
            let segments = [
                RoutingCubic(
                    p0: start,
                    p1: CGPoint(x: start.x + 20, y: start.y),
                    p2: CGPoint(x: rowEnd.x - 20, y: rowEnd.y),
                    p3: rowEnd
                )
            ]

            out.append(
                RoutingFlight(
                    id: "outbound",
                    segments: segments,
                    color: accent,
                    duration: 1.4,
                    delay: 0.4,
                    cycle: 2.3,
                    reversed: false,
                    defaultFacingRight: true
                )
            )
            out.append(
                RoutingFlight(
                    id: "inbound",
                    segments: segments,
                    color: accent,
                    duration: 1.4,
                    delay: 1.5,
                    cycle: 2.3,
                    reversed: true,
                    defaultFacingRight: false
                )
            )
        }
        return out
    }

    var body: some View {
        TimelineView(AnimationTimelineSchedule(minimumInterval: 1.0 / 60.0)) { timeline in
            let now = timeline.date.timeIntervalSinceReferenceDate
            ZStack(alignment: .topLeading) {
                ForEach(flights) { flight in
                    if let pose = flight.pose(at: now) {
                        flyingBird(flight: flight, pose: pose, now: now)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func flyingBird(flight: RoutingFlight, pose: RoutingFlightPose, now: TimeInterval) -> some View {
        let bob = CGFloat(sin(now * 9 + flight.delay * 5) * 1.2)
        let facingRight: Bool = abs(pose.dx) > 0.35 ? (pose.dx >= 0) : flight.defaultFacingRight
        let pitch = atan2(pose.dy, max(abs(pose.dx), 0.6))
        let bank = max(min(pitch * 0.32, CGFloat.pi / 7), -CGFloat.pi / 7)
        let flapProg = (now + flight.delay).truncatingRemainder(dividingBy: 0.42) / 0.42

        return OriginalFlyingMagpie(color: flight.color, progress: flapProg, isReturn: flight.reversed)
            .scaleEffect(x: (facingRight ? 1 : -1) * birdScale, y: birdScale)
            .rotationEffect(.radians(facingRight ? bank : -bank))
            .opacity(pose.opacity)
            .position(x: pose.point.x, y: pose.point.y + bob)
    }
}

private struct RoutingFlight: Identifiable {
    let id: String
    let segments: [RoutingCubic]
    let segmentLengths: [CGFloat]
    let totalLength: CGFloat
    let color: Color
    let duration: TimeInterval
    let delay: TimeInterval
    let cycle: TimeInterval
    let reversed: Bool
    let defaultFacingRight: Bool

    init(
        id: String,
        segments: [RoutingCubic],
        color: Color,
        duration: TimeInterval,
        delay: TimeInterval,
        cycle: TimeInterval,
        reversed: Bool,
        defaultFacingRight: Bool = true
    ) {
        self.id = id
        self.segments = segments
        let lengths = segments.map(\.estimatedLength)
        self.segmentLengths = lengths
        self.totalLength = lengths.reduce(0, +)
        self.color = color
        self.duration = duration
        self.delay = delay
        self.cycle = cycle
        self.reversed = reversed
        self.defaultFacingRight = defaultFacingRight
    }

    func pose(at now: TimeInterval) -> RoutingFlightPose? {
        let local = ((now + delay).truncatingRemainder(dividingBy: cycle)) / duration
        guard local >= 0, local <= 1 else { return nil }
        let t = reversed ? 1 - local : local
        guard let current = point(at: t) else { return nil }
        let ahead = point(at: min(t + 0.012, 1)) ?? current
        let behind = point(at: max(t - 0.012, 0)) ?? current
        let dir: CGFloat = reversed ? -1 : 1
        let dx = (ahead.x - behind.x) * dir
        let dy = (ahead.y - behind.y) * dir
        let fade = min(min(CGFloat(local) / 0.08, (1 - CGFloat(local)) / 0.08), 1)
        return RoutingFlightPose(point: current, dx: dx, dy: dy, opacity: max(fade, 0))
    }

    private func point(at t: CGFloat) -> CGPoint? {
        guard !segments.isEmpty else { return nil }
        let clamped = min(max(t, 0), 1)
        if segments.count == 1 {
            return segments[0].point(at: clamped)
        }
        guard totalLength > 0.001 else { return segments.last?.point(at: 1) }
        var target = clamped * totalLength
        for (index, segment) in segments.enumerated() {
            let len = segmentLengths[index]
            if target <= len || index == segments.count - 1 {
                let local = len > 0.001 ? min(max(target / len, 0), 1) : 1
                return segment.point(at: local)
            }
            target -= len
        }
        return segments.last?.point(at: 1)
    }
}

private struct RoutingFlightPose {
    let point: CGPoint
    let dx: CGFloat
    let dy: CGFloat
    let opacity: CGFloat
}

private struct RoutingCubic {
    let p0: CGPoint
    let p1: CGPoint
    let p2: CGPoint
    let p3: CGPoint

    static func line(from: CGPoint, to: CGPoint) -> RoutingCubic {
        RoutingCubic(
            p0: from,
            p1: CGPoint(x: from.x + (to.x - from.x) / 3, y: from.y + (to.y - from.y) / 3),
            p2: CGPoint(x: from.x + (to.x - from.x) * 2 / 3, y: from.y + (to.y - from.y) * 2 / 3),
            p3: to
        )
    }

    var estimatedLength: CGFloat {
        var total: CGFloat = 0
        var prev = p0
        let steps = 8
        for i in 1...steps {
            let pt = point(at: CGFloat(i) / CGFloat(steps))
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

/// Magpie's original flying silhouette (ported 1:1 from magpie-remote `OriginalFlyingMagpie`):
/// far wing (0.45 opacity) + tail + body + head + beak + contrasting belly + near wing
/// with a contrasting wing-bar stripe. Dual wings flap on a 0.42s cycle (far wing phase
/// shifted +0.0714), scaleY 1.0 → -0.62 with -8° skew and smoothstep easing.
/// The packet orb sits at the beak tip (path center): solid for outbound, hollow for return.
private struct OriginalFlyingMagpie: View {
    let color: Color
    let progress: Double
    var isReturn: Bool = false

    var body: some View {
        Canvas { context, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let p = min(max(CGFloat(progress), 0), 1)
            let (nearScaleY, nearSkew) = flapTransform(t: p)
            let farP = CGFloat((progress + 0.0714).truncatingRemainder(dividingBy: 1.0))
            let (farScaleY, farSkew) = flapTransform(t: farP)

            let baseTransform = CGAffineTransform(translationX: -6.5, y: 3.2)
                .concatenating(CGAffineTransform(scaleX: 1.2, y: 1.2))
                .concatenating(CGAffineTransform(translationX: center.x, y: center.y))
            let featherColor = Color.primary
            let cardFill = Color(.secondarySystemGroupedBackground)

            // 1. Far wing
            let farShoulder = CGPoint(x: -11.5, y: -3.3)
            let farWingTransform = wingTransform(shoulder: farShoulder, scaleY: farScaleY, skew: farSkew)
                .concatenating(baseTransform)
            var farWingPath = Path()
            farWingPath.move(to: CGPoint(x: -14.5, y: -3.4))
            farWingPath.addCurve(to: CGPoint(x: -8.6, y: -18.6), control1: CGPoint(x: -16.5, y: -9.5), control2: CGPoint(x: -14.2, y: -15.0))
            farWingPath.addCurve(to: CGPoint(x: -9.2, y: -3.2), control1: CGPoint(x: -9.4, y: -12.6), control2: CGPoint(x: -9.6, y: -7.4))
            farWingPath.closeSubpath()
            context.fill(farWingPath.applying(farWingTransform), with: .color(featherColor.opacity(0.45)))

            // 2. Tail
            var tailPath = Path()
            tailPath.move(to: CGPoint(x: -31.5, y: 3.1))
            tailPath.addLine(to: CGPoint(x: -18.6, y: -1.8))
            tailPath.addLine(to: CGPoint(x: -17.4, y: 1.2))
            tailPath.addLine(to: CGPoint(x: -30.8, y: 4.6))
            tailPath.closeSubpath()
            context.fill(tailPath.applying(baseTransform), with: .color(featherColor))

            // 3. Body + head + beak
            var bodyPath = Path()
            bodyPath.addEllipse(in: CGRect(x: -12.2 - 7.6, y: -1.4 - 3.9, width: 15.2, height: 7.8))
            bodyPath.addEllipse(in: CGRect(x: -4.9 - 3.1, y: -3.7 - 3.1, width: 6.2, height: 6.2))
            bodyPath.move(to: CGPoint(x: -2.3, y: -4.8))
            bodyPath.addLine(to: CGPoint(x: 1.4, y: -3.3))
            bodyPath.addLine(to: CGPoint(x: -2.3, y: -2.2))
            bodyPath.closeSubpath()
            context.fill(bodyPath.applying(baseTransform), with: .color(featherColor))

            // 4. Contrasting belly
            var bellyPath = Path()
            bellyPath.addEllipse(in: CGRect(x: -12.8 - 4.3, y: 0.4 - 1.6, width: 8.6, height: 3.2))
            context.fill(bellyPath.applying(baseTransform), with: .color(cardFill))

            // 5. Near wing + contrasting wing bar
            let nearShoulder = CGPoint(x: -12.0, y: -3.0)
            let nearWingTransform = wingTransform(shoulder: nearShoulder, scaleY: nearScaleY, skew: nearSkew)
                .concatenating(baseTransform)
            var nearWingPath = Path()
            nearWingPath.move(to: CGPoint(x: -15.6, y: -3.2))
            nearWingPath.addCurve(to: CGPoint(x: -8.4, y: -20.4), control1: CGPoint(x: -17.8, y: -10.2), control2: CGPoint(x: -15.2, y: -16.4))
            nearWingPath.addCurve(to: CGPoint(x: -8.8, y: -2.8), control1: CGPoint(x: -9.3, y: -13.6), control2: CGPoint(x: -9.4, y: -7.8))
            nearWingPath.closeSubpath()
            context.fill(nearWingPath.applying(nearWingTransform), with: .color(featherColor))

            var barPath = Path()
            barPath.move(to: CGPoint(x: -14.6, y: -5.6))
            barPath.addCurve(to: CGPoint(x: -10.4, y: -17.2), control1: CGPoint(x: -15.4, y: -10.4), control2: CGPoint(x: -13.8, y: -14.4))
            context.stroke(
                barPath.applying(nearWingTransform),
                with: .color(cardFill),
                style: StrokeStyle(lineWidth: 1.3 * 1.2, lineCap: .round)
            )

            // 6. Beak-tip packet orb: solid outbound, hollow ring inbound
            let dotRect = CGRect(x: center.x - 4.5, y: center.y - 4.5, width: 9, height: 9)
            if isReturn {
                context.fill(Path(ellipseIn: dotRect), with: .color(cardFill))
                context.stroke(Path(ellipseIn: dotRect), with: .color(color), style: StrokeStyle(lineWidth: 2.25))
            } else {
                context.fill(Path(ellipseIn: dotRect), with: .color(color))
            }
        }
        .frame(width: 90, height: 44)
    }

    private func flapTransform(t: CGFloat) -> (scaleY: CGFloat, skew: CGFloat) {
        if t <= 0.55 {
            let u = t / 0.55
            let s = u * u * (3.0 - 2.0 * u)
            let scaleY = 1.0 - 1.62 * s
            let skew = (-8.0 * .pi / 180.0) * s
            return (scaleY, skew)
        } else {
            let u = (t - 0.55) / 0.45
            let s = u * u * (3.0 - 2.0 * u)
            let scaleY = -0.62 + 1.62 * s
            let skew = (-8.0 * .pi / 180.0) * (1.0 - s)
            return (scaleY, skew)
        }
    }

    private func wingTransform(shoulder: CGPoint, scaleY: CGFloat, skew: CGFloat) -> CGAffineTransform {
        CGAffineTransform(translationX: -shoulder.x, y: -shoulder.y)
            .concatenating(CGAffineTransform(a: 1.0, b: 0.0, c: tan(skew), d: scaleY, tx: 0.0, ty: 0.0))
            .concatenating(CGAffineTransform(translationX: shoulder.x, y: shoulder.y))
    }
}
