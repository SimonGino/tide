import SwiftUI
import TideCore

private enum PopoverObsPalette {
    static let accent = Color(red: 0.37, green: 0.55, blue: 0.59)

    static func agentColor(_ raw: String) -> Color {
        let lower = raw.lowercased()
        if lower.contains("claude") { return Color(red: 0.86, green: 0.45, blue: 0.31) }
        if lower == "pi" || lower.hasPrefix("pi-") { return Color(red: 0.10, green: 0.65, blue: 0.78) }
        if lower.contains("codex") { return Color(red: 0.12, green: 0.68, blue: 0.50) }
        if lower.contains("t3") { return Color(red: 0.35, green: 0.44, blue: 0.92) }
        if lower.contains("agy") || lower.contains("antigravity") { return Color(red: 0.24, green: 0.52, blue: 0.96) }
        return Color.secondary
    }

    static func modelColor(_ raw: String) -> Color {
        let lower = raw.lowercased()
        if lower.contains("opus") { return Color(red: 0.86, green: 0.42, blue: 0.28) }
        if lower.contains("sonnet") { return Color(red: 0.92, green: 0.56, blue: 0.34) }
        if lower.contains("claude") { return Color(red: 0.86, green: 0.45, blue: 0.31) }
        if lower.contains("gpt") || lower.contains("o3") || lower.contains("o4") { return Color(red: 0.12, green: 0.68, blue: 0.50) }
        if lower.contains("gemini") { return Color(red: 0.22, green: 0.52, blue: 0.96) }
        if lower.contains("deepseek") { return Color(red: 0.34, green: 0.44, blue: 0.92) }
        return accent
    }
}

// MARK: - 实时路由 (Read-Only)

struct PopoverRoutingObservabilityView: View {
    let routing: RemoteRoutingResponse?
    let isDemoMode: Bool

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var expandedRouteID: Int64?
    @State private var isBreathing = false
    @State private var stripePulse = false

    private var focusedRoute: RoutingRecord? {
        guard let routes = routing?.routes else { return nil }
        return routes.prefix(5).first { $0.id == expandedRouteID } ?? routes.first
    }

    private var isLive: Bool {
        routing?.isToday == true && !isDemoMode
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            flowStrip
            if let route = focusedRoute, let prompt = route.prompt {
                RoutingContextCard(route: route, prompt: prompt)
            }

            if let routing, !routing.routes.isEmpty {
                ForEach(Array(routing.routes.prefix(5))) { route in
                    routeCard(route)
                }
                Text(footerSourceText)
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 2)
            } else {
                emptyState
            }
        }
        .onAppear { startBreathing() }
        .onChange(of: isLive) { _, _ in startBreathing() }
        .onChange(of: reduceMotion) { _, _ in startBreathing() }
    }

    private var footerSourceText: String {
        guard let routing else { return "历史快照 · 只读观测" }
        if routing.routes.contains(where: \.isPending) { return "长轮询实时 · 进行中 · 只读观测" }
        return routing.liveSource == "trace" ? "长轮询 trace · 只读观测" : "本地 jsonl · 每 2 秒 · 只读观测"
    }

    private var flowStrip: some View {
        let route = focusedRoute
        let agent = route?.agent ?? "Agent"
        let provider = route?.provider ?? route?.group?.name ?? "--"
        let strategy: String = {
            let raw = (route?.group?.routing ?? "").lowercased()
            if raw.contains("smart") { return "Smart" }
            if raw.contains("auto") { return "Auto" }
            return route?.group?.isAuto == true ? "Auto" : "Smart"
        }()

        return HStack(spacing: 6) {
            ZStack {
                if isLive && !reduceMotion {
                    Circle()
                        .fill(Color.green.opacity(isBreathing ? 0.0 : 0.3))
                        .frame(width: 6, height: 6)
                        .scaleEffect(isBreathing ? 2.0 : 1.0)
                }
                Circle()
                    .fill(isLive ? Color.green : Color.secondary.opacity(0.6))
                    .frame(width: 5.5, height: 5.5)
                    .opacity(isLive && !reduceMotion ? (isBreathing ? 0.55 : 1.0) : 1.0)
            }
            .frame(width: 10, height: 10)

            Text(agent)
                .font(.system(size: 11.5, weight: .semibold))
                .lineLimit(1)

            MagpieFlight(tint: PopoverObsPalette.agentColor(agent), animated: (isLive || isDemoMode) && !reduceMotion)

            Text("\(provider) · \(strategy)")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(TideTheme.trayBackground(for: colorScheme))
        )
    }

    private func stripeColor(_ route: RoutingRecord) -> Color {
        if route.isPending { return PopoverObsPalette.agentColor(route.agent) }
        if route.isError { return .red }
        if route.isRerouted || route.movedTo != nil || route.isModelMismatch { return .orange }
        return .green
    }

    private func routeCard(_ route: RoutingRecord) -> some View {
        let isExpanded = expandedRouteID == route.id
        let stripe = stripeColor(route)
        return HStack(spacing: 0) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(stripe)
                .frame(width: 3.5)
                .padding(.vertical, 6)
                .padding(.leading, 6)
                .opacity(route.isPending && !reduceMotion ? (stripePulse ? 1.0 : 0.45) : 1.0)
                .shadow(color: route.isPending ? stripe.opacity(0.55) : .clear, radius: 3)
                .onAppear { updateStripePulse() }
                .onChange(of: route.isPending) { _, _ in updateStripePulse() }
                .onChange(of: reduceMotion) { _, _ in updateStripePulse() }

            VStack(alignment: .leading, spacing: 4) {
                Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
                        expandedRouteID = isExpanded ? nil : route.id
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 5) {
                            Text(route.model ?? "--")
                                .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                                .lineLimit(1)
                            Spacer(minLength: 3)
                            Text(liveChipText(route))
                                .font(.system(size: 9, weight: .bold, design: .monospaced))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(liveChipTint(route).opacity(0.15), in: Capsule())
                                .foregroundStyle(liveChipTint(route))
                                .lineLimit(1)
                        }

                        HStack(spacing: 4) {
                            Text("\(route.agent) → \(route.provider ?? route.group?.name ?? "--")")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Spacer(minLength: 2)
                            Text(String(format: "$%.3f", route.costUSD))
                                .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(route.isPending ? Color.secondary : Color.green)
                            Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                                .font(.system(size: 8, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }

                        if let moved = route.movedTo, !moved.isEmpty {
                            HStack(spacing: 4) {
                                Image(systemName: "arrow.triangle.swap")
                                    .font(.system(size: 8.5, weight: .bold))
                                Text("改派至: \(moved)")
                                    .font(.system(size: 9.5, weight: .semibold))
                                if let why = route.movedWhy, !why.isEmpty {
                                    Text("· \(why)")
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 0)
                            }
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2.5)
                            .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                        }

                        HStack(spacing: 3) {
                            if route.affinity?.kept == true {
                                miniBadge("亲和命中", tint: .cyan)
                            }
                            if let masked = route.masked, masked.count > 0 {
                                miniBadge("🛡 \(masked.count)", tint: .purple)
                            }
                            if route.isModelMismatch { miniBadge("降级", tint: Color(red: 0.56, green: 0.40, blue: 0.92)) }
                            if route.isRerouted && route.movedTo == nil { miniBadge("转移", tint: .orange) }
                            if route.isError { miniBadge("错误", tint: .red) }
                            Spacer(minLength: 0)
                            badgeStack(route)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if isExpanded {
                    Divider().opacity(0.4)
                    expandedDetail(route)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7.5)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(TideTheme.trayBackground(for: colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.65)
        )
    }

    private func liveChipText(_ route: RoutingRecord) -> String {
        if route.isPending { return "● 回答中…" }
        if route.isError { return "HTTP \(route.status ?? 0)" }
        if let status = route.status { return "\(status) OK" }
        if route.isRerouted || route.movedTo != nil { return "改派" }
        return "完成"
    }

    private func liveChipTint(_ route: RoutingRecord) -> Color {
        if route.isPending { return PopoverObsPalette.agentColor(route.agent) }
        if route.isError { return .red }
        if let status = route.status, !(200..<300).contains(status) { return .orange }
        return .green
    }

    private func updateStripePulse() {
        guard routing?.routes.contains(where: \.isPending) == true, !reduceMotion else {
            stripePulse = false
            return
        }
        stripePulse = false
        withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) {
            stripePulse = true
        }
    }

    @ViewBuilder
    private func badgeStack(_ route: RoutingRecord) -> some View {
        HStack(spacing: 3) {
            if let duration = route.durationMs {
                Text(duration >= 1000 ? String(format: "%.1fs", Double(duration) / 1000) : "\(duration)ms")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
    }

    private func miniBadge(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.system(size: 9, weight: .semibold))
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .background(tint.opacity(0.16), in: Capsule())
            .foregroundStyle(tint)
    }

    @ViewBuilder
    private func expandedDetail(_ route: RoutingRecord) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            if !route.attempts.isEmpty {
                Text("上游尝试")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                ForEach(Array(route.attempts.enumerated()), id: \.element.id) { index, attempt in
                    HStack(spacing: 5) {
                        Text("#\(index + 1)")
                            .font(.system(size: 9.5, weight: .bold))
                            .monospacedDigit()
                        Text(attempt.status.map(String.init) ?? "--")
                            .font(.system(size: 9.5, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(attemptTint(attempt))
                        if let duration = attempt.durationMs {
                            Text(duration >= 1000 ? String(format: "%.1fs", Double(duration) / 1000) : "\(duration)ms")
                                .font(.system(size: 9.5))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        if let ttft = attempt.ttftMs {
                            Text("TTFT \(ttft)ms")
                                .font(.system(size: 9.5))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        if let error = attempt.error, !error.isEmpty {
                            Text(error)
                                .font(.system(size: 9.5))
                                .foregroundStyle(.red)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                }
            }

            if let affinity = route.affinity {
                let lastMasked = AccountPrivacyMasker.maskEmailOrAccount(affinity.last) ?? affinity.last
                Text("亲和 · \(affinity.mode ?? "--")\(affinity.turn.map { " · 第 \($0) 轮" } ?? "")\(affinity.kept == true ? " · 保持账号" : "")\(lastMasked.map { " · \($0)" } ?? "")")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            if let masked = route.masked {
                Text("隐私脱敏 \(masked.count) 次 / \(masked.distinctCount) 项（仅计数，不含原文）")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func attemptTint(_ attempt: RoutingAttempt) -> Color {
        if let status = attempt.status {
            if (200..<300).contains(status) { return .green }
            if status == 429 { return .orange }
            return .red
        }
        return attempt.error != nil ? .red : .secondary
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("暂无路由记录")
                .font(.system(size: 12, weight: .semibold))
            Text("Magpie 记录到路由日志后，会在这里展示最近的请求流向（只读）。")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(TideTheme.trayBackground(for: colorScheme))
        )
    }

    private func startBreathing() {
        guard isLive, !reduceMotion else {
            isBreathing = false
            return
        }
        isBreathing = false
        withAnimation(.easeInOut(duration: 1.5).repeatForever(autoreverses: true)) {
            isBreathing = true
        }
    }
}

private struct MagpieFlight: View {
    let tint: Color
    let animated: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !animated)) { tick in
            let time = animated ? tick.date.timeIntervalSinceReferenceDate : 0
            Canvas { context, size in
                let mid = size.height / 2 + 2
                let t = animated ? time.truncatingRemainder(dividingBy: 3) / 3 : 0.5
                let phase = time.truncatingRemainder(dividingBy: 0.42) / 0.42 * 2 * .pi
                var arc = Path()
                arc.move(to: CGPoint(x: 0, y: mid))
                arc.addQuadCurve(to: CGPoint(x: size.width, y: mid), control: CGPoint(x: size.width / 2, y: mid - 7))
                context.stroke(arc, with: .color(tint.opacity(0.55)), style: StrokeStyle(
                    lineWidth: 1.2, lineCap: .round, dash: [2, 4], dashPhase: -t * 54
                ))
                // The packet follows the quadratic curve; keep the tail and beak inside the strip.
                let x = 24 + t * (size.width - 28)
                let u = x / max(1, size.width)
                context.translateBy(x: x, y: mid - 14 * u * (1 - u))
                context.scaleBy(x: 0.72, y: 0.72)
                context.translateBy(x: -1, y: 3.3)
                context.opacity = min(1, min(t, 1 - t) * 14)
                drawBird(in: context, phase: phase)
            }
        }
        .frame(minWidth: 58, maxWidth: .infinity, minHeight: 30, maxHeight: 30)
        .accessibilityHidden(true)
    }

    // Magpie FLIER coordinates, with each wing pivoting independently at its shoulder.
    private func drawBird(in c: GraphicsContext, phase: Double) {
        let ink = Color.primary
        let paper = TideTheme.trayBackground(for: scheme)
        func wing(far: Bool) {
            var wing = c
            wing.translateBy(x: 0, y: -3)
            wing.scaleBy(x: 1, y: 0.19 + 0.81 * cos(phase + (far ? 0.45 : 0)))
            wing.translateBy(x: 0, y: 3)
            var p = Path()
            if far {
                p.move(to: .init(x: -14.5, y: -3.4))
                p.addCurve(to: .init(x: -8.6, y: -18.6), control1: .init(x: -16.5, y: -9.5), control2: .init(x: -14.2, y: -15))
                p.addCurve(to: .init(x: -9.2, y: -3.2), control1: .init(x: -9.4, y: -12.6), control2: .init(x: -9.6, y: -7.4))
                wing.fill(p, with: .color(ink.opacity(0.45)))
            } else {
                p.move(to: .init(x: -15.6, y: -3.2))
                p.addCurve(to: .init(x: -8.4, y: -20.4), control1: .init(x: -17.8, y: -10.2), control2: .init(x: -15.2, y: -16.4))
                p.addCurve(to: .init(x: -8.8, y: -2.8), control1: .init(x: -9.3, y: -13.6), control2: .init(x: -9.4, y: -7.8))
                wing.fill(p, with: .color(ink))
                var bar = Path()
                bar.move(to: .init(x: -14.6, y: -5.6))
                bar.addCurve(to: .init(x: -10.4, y: -17.2), control1: .init(x: -15.4, y: -10.4), control2: .init(x: -13.8, y: -14.4))
                wing.stroke(bar, with: .color(paper), lineWidth: 1.3)
            }
        }
        wing(far: true)
        var outline = Path()
        outline.addLines([.init(x: -31.5, y: 3.1), .init(x: -18.6, y: -1.8), .init(x: -17.4, y: 1.2), .init(x: -30.8, y: 4.6)])
        outline.closeSubpath()
        outline.addEllipse(in: CGRect(x: -19.8, y: -5.3, width: 15.2, height: 7.8))
        outline.addEllipse(in: CGRect(x: -8, y: -6.8, width: 6.2, height: 6.2))
        outline.addLines([.init(x: -2.3, y: -4.8), .init(x: 1.4, y: -3.3), .init(x: -2.3, y: -2.2)])
        c.fill(outline, with: .color(ink))
        c.fill(Path(ellipseIn: CGRect(x: -17.1, y: -1.2, width: 8.6, height: 3.2)), with: .color(paper))
        wing(far: false)
        c.fill(Path(ellipseIn: CGRect(x: 0, y: -6.8, width: 7, height: 7)), with: .color(tint))
    }
}

private struct RoutingContextCard: View {
    let route: RoutingRecord
    let prompt: RoutingPromptSummary
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var folded = false
    @State private var selected: Kind?

    private enum Kind: String, CaseIterable {
        case system, tools, skills, memory, files, results, chat, other

        init(_ kind: String) {
            switch kind {
            case "mcp": self = .tools
            case "history", "conversation", "user", "assistant": self = .chat
            default: self = Kind(rawValue: kind) ?? .other
            }
        }

        // Magpie's context palette, in display order (light / dark).
        var style: (name: String, light: Int, dark: Int) {
            switch self {
            case .system: ("系统", 0x8b5cf6, 0xc4b5fd)
            case .tools: ("工具", 0x0ea5e9, 0x7dd3fc)
            case .skills: ("技能", 0x64748b, 0x94a3b8)
            case .memory: ("记忆", 0xf59e0b, 0xfcd34d)
            case .files: ("文件", 0x10b981, 0x6ee7b7)
            case .results: ("结果", 0xea580c, 0xfdba74)
            case .chat: ("对话", 0x4f46e5, 0xa5b4fc)
            case .other: ("其他", 0x898989, 0xbbbbbb)
            }
        }

        func tint(_ scheme: ColorScheme) -> Color {
            let rgb = scheme == .dark ? style.dark : style.light
            return Color(red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
        }
    }

    private struct Segment: Identifiable {
        let id: Kind
        let tokens: Int
        var label: String { "\(id.style.name) · \(QuotaFormatter.compactTokenString(tokens))" }
    }

    private var segments: [Segment] {
        let counts = prompt.parts.reduce(into: [Kind: Int]()) { result, part in
            result[Kind(part.kind), default: 0] += max(0, part.tokens)
        }
        return Kind.allCases.compactMap { kind in
            guard let tokens = counts[kind], tokens > 0 else { return nil }
            return Segment(id: kind, tokens: tokens)
        }
    }

    private var used: Int { max(0, prompt.tokens ?? 0) }
    private var window: Int { max(0, prompt.window ?? 0) }
    private var summary: String {
        let amount = QuotaFormatter.compactTokenString(used)
        guard window > 0 else { return "\(amount) · 窗口未知" }
        let percent = QuotaFormatter.percentString(100 * Double(used) / Double(window))
        return "\(amount) / \(QuotaFormatter.compactTokenString(window)) · \(percent)"
    }

    var body: some View {
        let parts = segments
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) { folded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Text("上下文窗口").fontWeight(.semibold)
                    Spacer(minLength: 2)
                    Text(summary).monospacedDigit().foregroundStyle(.secondary)
                    Image(systemName: folded ? "chevron.right" : "chevron.down")
                        .font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
                }
                .font(.system(size: 11))
                .lineLimit(1)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(folded ? "已折叠" : "已展开")

            if !folded {
                chunkBar(parts)
                HStack(spacing: 0) {
                    ForEach(parts) { part in
                        Button { select(part.id) } label: {
                            HStack(spacing: 3) {
                                Circle().fill(part.id.tint(scheme)).frame(width: 6, height: 6)
                                Text(part.id.style.name).font(.system(size: 9.5)).lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, minHeight: 17)
                            .background(part.id.tint(scheme).opacity(selected == part.id ? 0.18 : 0), in: Capsule())
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(part.label)
                        .accessibilityLabel(part.label)
                        .accessibilityAddTraits(selected == part.id ? .isSelected : [])
                    }
                }
                if let part = parts.first(where: { $0.id == selected }) { detail(part) }
                metadata
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(TideTheme.trayBackground(for: scheme), in: RoundedRectangle(cornerRadius: 11))
        .onChange(of: route.id) { selected = nil }
    }

    private func select(_ kind: Kind) {
        selected = selected == kind ? nil : kind
    }

    private func chunkBar(_ parts: [Segment]) -> some View {
        let sum = parts.reduce(0) { $0 + $1.tokens }
        let fill = window > 0 ? min(1, Double(used) / Double(window)) : 1
        return GeometryReader { geo in
            let width = geo.size.width * fill
            HStack(spacing: 0) {
                if sum == 0 {
                    PopoverObsPalette.accent.frame(width: width)
                } else {
                    ForEach(parts) { part in
                        Button { select(part.id) } label: {
                            part.id.tint(scheme)
                                .opacity(selected == nil || selected == part.id ? 1 : 0.4)
                                .frame(width: width * Double(part.tokens) / Double(sum))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(part.label)
                        .accessibilityHidden(true) // The legend offers larger targets for the same actions.
                    }
                }
                Canvas { context, size in
                    var path = Path()
                    for x in stride(from: 0, to: size.width + size.height, by: 5) {
                        path.move(to: CGPoint(x: x, y: 0))
                        path.addLine(to: CGPoint(x: x - size.height, y: size.height))
                    }
                    context.stroke(path, with: .color(.primary.opacity(0.15)), lineWidth: 1)
                }
                .background(Color.primary.opacity(0.05))
                .help("剩余 \(QuotaFormatter.compactTokenString(max(0, window - used)))")
            }
            .clipShape(RoundedRectangle(cornerRadius: 4))
        }
        .frame(height: 15)
    }

    private func detail(_ part: Segment) -> some View {
        let items = prompt.parts.filter { Kind($0.kind) == part.id }.flatMap(\.items).sorted { $0.tokens > $1.tokens }
        return VStack(alignment: .leading, spacing: 3) {
            Text(part.label).fontWeight(.semibold)
            ForEach(items.prefix(3)) { item in
                HStack(spacing: 4) {
                    Text(item.name).truncationMode(.middle)
                    if let count = item.count { Text("×\(count)").foregroundStyle(.secondary) }
                    Spacer(minLength: 2)
                    Text(QuotaFormatter.compactTokenString(item.tokens)).monospacedDigit()
                }
            }
        }
        .font(.system(size: 10))
        .lineLimit(1)
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(part.id.tint(scheme).opacity(0.09), in: RoundedRectangle(cornerRadius: 6))
    }

    private var metadata: some View {
        let total = Double(route.inputTokens) + Double(route.cacheReadTokens) + Double(route.cacheWriteTokens)
        return HStack(spacing: 6) {
            if let turns = prompt.turns { Text("\(turns) 轮") }
            if prompt.held == true { Text("上游保留历史") }
            if prompt.counted == false { Text("估算") }
            Spacer(minLength: 0)
            if total > 0 && prompt.counted != false {
                let rate = QuotaFormatter.percentString(100 * Double(route.cacheReadTokens) / total)
                Label("缓存命中 \(rate)", systemImage: "bolt.fill")
            }
        }
        .font(.system(size: 10))
        .monospacedDigit()
        .foregroundStyle(.secondary)
    }
}

// MARK: - 今日用量 (Read-Only)

struct PopoverTodayObservabilityView: View {
    let overview: RemoteOverviewResponse?
    let topModels: [BreakdownItem]
    let mismatchCount: Int
    let reroutedCount: Int
    let dailyBudgetUSD: Double

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if let overview {
                spendCard(overview)
                if !topModels.isEmpty {
                    topModelsCard
                }
                anomalyCard(overview)
            } else {
                emptyState
            }
        }
    }

    private func spendCard(_ overview: RemoteOverviewResponse) -> some View {
        let hero = overview.hero
        let budget = max(1.0, dailyBudgetUSD)
        let ratio = hero.todayCostUSD / budget
        let percent = min(999, max(0, ratio * 100))
        let tint: Color = ratio >= 1.0 ? .red : (ratio >= 0.85 ? .orange : .green)

        return VStack(alignment: .leading, spacing: 7) {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 7), GridItem(.flexible(), spacing: 7)], spacing: 7) {
                kpiBox(title: "今日花费", value: String(format: "$%.2f", hero.todayCostUSD), tint: tint, sub: String(format: "/ $%.0f 预算", budget))
                kpiBox(title: "缓存命中", value: String(format: "省 $%.2f", hero.todayCacheSavingsUSD), tint: .cyan, sub: "Prompt Cache")
                kpiBox(title: "调用次数", value: "\(hero.todayCalls)", tint: .primary, sub: "今日请求")
                kpiBox(title: "Tokens", value: QuotaFormatter.compactTokenString(hero.todayTotalTokens), tint: .primary, sub: "今日合计")
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(TideTheme.trackBackground(for: colorScheme))
                    Capsule()
                        .fill(tint)
                        .frame(width: max(4, geo.size.width * min(1.0, max(0.0, ratio))))
                }
            }
            .frame(height: 5)

            HStack(spacing: 6) {
                Text(QuotaFormatter.percentString(percent))
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(tint)
                    .monospacedDigit()
                Text("预算")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(ratio >= 1.0 ? "已超预算" : (ratio >= 0.85 ? "接近预算" : "预算内"))
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(tint)
            }
        }
    }

    private func kpiBox(title: String, value: String, tint: Color, sub: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.tertiary)
            Text(value)
                .font(.system(size: 17, weight: .bold, design: .rounded))
                .foregroundStyle(tint)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(sub)
                .font(.system(size: 9))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(TideTheme.trayBackground(for: colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.65)
        )
    }

    private var topModelsCard: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("今日 Top 模型")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.secondary)

            ForEach(Array(topModels.prefix(3).enumerated()), id: \.element.id) { index, item in
                let tint = PopoverObsPalette.modelColor(item.name)
                HStack(spacing: 6) {
                    Text("\(index + 1)")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(index == 0 ? .white : .secondary)
                        .frame(width: 16, height: 16)
                        .background(index == 0 ? tint : TideTheme.trackBackground(for: colorScheme), in: Circle())
                    Circle()
                        .fill(tint)
                        .frame(width: 5, height: 5)
                    Text(item.name)
                        .font(.system(size: 11, weight: .medium))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text("\(item.totals.calls) 次")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    Text(String(format: "$%.2f", item.totals.costUSD))
                        .font(.system(size: 11, weight: .semibold))
                        .monospacedDigit()
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(TideTheme.trayBackground(for: colorScheme))
        )
    }

    private func anomalyCard(_ overview: RemoteOverviewResponse) -> some View {
        HStack(spacing: 8) {
            Circle()
                .fill(mismatchCount > 0 || reroutedCount > 0 ? Color.orange : Color.green)
                .frame(width: 6, height: 6)
            Text("模型降级 \(mismatchCount) · 故障转移 \(reroutedCount)")
                .font(.system(size: 10.5, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(mismatchCount > 0 || reroutedCount > 0 ? .primary : .secondary)
            Spacer(minLength: 4)
            if let ratio = overview.hero.todayVsSevenDayRatio {
                Text(String(format: "%.2fx 平时", ratio))
                    .font(.system(size: 9.5, weight: .semibold))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background((ratio >= 1.3 ? Color.orange : PopoverObsPalette.accent).opacity(0.15), in: Capsule())
                    .foregroundStyle(ratio >= 1.3 ? .orange : PopoverObsPalette.accent)
                    .monospacedDigit()
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(TideTheme.trayBackground(for: colorScheme))
        )
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("暂无今日用量")
                .font(.system(size: 12, weight: .semibold))
            Text("Mac 端记录到今天的 Magpie 用量后，会在这里汇总花费、预算与异常。")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(TideTheme.trayBackground(for: colorScheme))
        )
    }
}
