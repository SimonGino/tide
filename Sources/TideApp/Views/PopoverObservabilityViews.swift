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

    private var latestRoute: RoutingRecord? {
        routing?.routes.first
    }

    private var isLive: Bool {
        routing?.isToday == true && !isDemoMode
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            flowStrip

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
        let agent = latestRoute?.agent ?? "Agent"
        let provider = latestRoute?.provider ?? latestRoute?.group?.name ?? "--"
        let strategy: String = {
            let raw = (latestRoute?.group?.routing ?? "").lowercased()
            if raw.contains("smart") { return "Smart" }
            if raw.contains("auto") { return "Auto" }
            return latestRoute?.group?.isAuto == true ? "Auto" : "Smart"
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

            DashedFlowLine()
                .stroke(PopoverObsPalette.accent.opacity(0.8), style: StrokeStyle(lineWidth: 1.4, lineCap: .round, dash: [3, 3]))
                .frame(width: 22, height: 6)

            Image(systemName: "arrowtriangle.right.fill")
                .font(.system(size: 6))
                .foregroundStyle(PopoverObsPalette.accent)

            Text("\(provider) · \(strategy)")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer(minLength: 2)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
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

            if let prompt = route.prompt, let window = prompt.window, window > 0, let tokens = prompt.tokens {
                Text("上下文 \(QuotaFormatter.compactTokenString(tokens)) / \(QuotaFormatter.compactTokenString(window)) · \(QuotaFormatter.percentString(Double(tokens) / Double(window) * 100))")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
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

private struct DashedFlowLine: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        return path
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
