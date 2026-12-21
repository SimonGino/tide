import SwiftUI
import TideModels

/// Read-only routing trace detail: header summary, candidate order, upstream attempts,
/// cache affinity & privacy masking counts, and prompt context composition.
struct RouteDetailSheet: View {
    let route: RoutingRecord
    let strictAccountMasking: Bool
    var pairing: TidePairingConfig? = nil

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    headerCard
                    candidateOrderCard
                    attemptsTimelineCard
                    affinityMaskingCard
                    promptContextCard
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("路由详情 #\(String(route.id))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Label("只读", systemImage: "lock.fill")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .font(.subheadline.weight(.semibold))
                }
            }
        }
    }

    private func displayAccount(_ raw: String?) -> String {
        let value = (raw?.isEmpty == false) ? raw! : "默认"
        return strictAccountMasking ? AccountPrivacyMasker.strictHide(value) : value
    }

    // MARK: - 1. Header Summary

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 10) {
                TideColorBrandIcon(
                    name: route.agent,
                    icon: route.icon,
                    kind: .agent,
                    size: 32,
                    cornerRadius: 9,
                    pairing: pairing
                )

                VStack(alignment: .leading, spacing: 2) {
                    Text("\(route.agent) → \(route.provider ?? route.group?.name ?? "未知渠道")")
                        .font(.headline)
                        .lineLimit(1)
                    Text(route.timestamp.formatted(date: .abbreviated, time: .standard))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }

                Spacer(minLength: 4)

                statusPill
            }

            HStack(spacing: 8) {
                modelCompareChip(label: "请求", model: route.model ?? "--", tint: TideIOSStyle.modelColor(route.model ?? ""))
                Image(systemName: "arrow.right")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                modelCompareChip(
                    label: "实答",
                    model: route.servedModel ?? route.model ?? "--",
                    tint: route.isModelMismatch ? .orange : TideIOSStyle.modelColor(route.servedModel ?? route.model ?? "")
                )
            }

            if let movedTo = route.movedTo, !movedTo.isEmpty {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.triangle.swap")
                    Text("改派转移至: \(movedTo)")
                        .font(.caption2.weight(.semibold))
                    if let why = route.movedWhy, !why.isEmpty {
                        Text("· \(why)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .foregroundStyle(.orange)
                .padding(8)
                .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }

            if route.isModelMismatch {
                HStack(spacing: 5) {
                    Image(systemName: "exclamationmark.triangle.fill")
                    Text("模型降级：请求 \(route.model ?? "--")，实际由 \(route.servedModel ?? "--") 作答")
                    Spacer()
                }
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.orange)
                .padding(8)
                .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }

            Divider()

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 9) {
                infoPair("文件夹", route.folder ?? "--")
                infoPair("费用", String(format: "$%.3f", route.costUSD))
                infoPair("耗时", route.durationMs.map(Self.durationText) ?? "--")
                infoPair("首字 TTFT", route.ttftMs.map { "\($0)ms" } ?? "--")
                infoPair("速度", route.tokensPerSecond.map { String(format: "%.1f t/s", $0) } ?? "--")
                infoPair("努力档位", route.effort ?? "--")
                infoPair("输入 / 输出", "\(QuotaFormatter.compactTokenString(route.inputTokens)) / \(QuotaFormatter.compactTokenString(route.outputTokens))")
                infoPair("缓存节省", String(format: "$%.3f", route.cacheSavingsUSD))
            }

            if let group = route.group {
                HStack(spacing: 6) {
                    Image(systemName: "square.stack.3d.up")
                        .font(.caption2)
                        .foregroundStyle(TideIOSStyle.tideAccent)
                    Text("组 \(group.name) · 策略 \(group.routing ?? (group.isAuto ? "auto" : "smart"))\(group.affinity.map { " · 亲和 \($0)" } ?? "")")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
            }
        }
        .padding(15)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var statusPill: some View {
        let tint: Color = route.isPending ? RoutingStagePalette.color(for: route.agent)
            : (route.isError ? .red : ((route.isRerouted || route.movedTo != nil) ? .orange : .green))
        let label = route.isPending ? "回答中…" : (route.isError ? "失败" : ((route.isRerouted || route.movedTo != nil) ? "已转移" : "成功"))
        return Text(label)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(tint.opacity(0.15), in: Capsule())
            .foregroundStyle(tint)
    }

    private func modelCompareChip(label: String, model: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
            HStack(spacing: 4) {
                TideColorBrandIcon(name: model, kind: .model, size: 14, cornerRadius: 3, tint: tint, pairing: pairing)
                Text(model)
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private func infoPair(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption.weight(.medium))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }

    // MARK: - 2. Candidate Evaluation Order

    private var candidateOrderCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("候选评估顺序", systemImage: "list.number")

            if route.candidates.isEmpty {
                Text("未记录候选账号。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array(route.candidates.enumerated()), id: \.element.id) { index, candidate in
                    HStack(spacing: 9) {
                        Text("\(index + 1)")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(index == 0 ? .white : .secondary)
                            .frame(width: 20, height: 20)
                            .background(index == 0 ? TideIOSStyle.tideAccent : Color(.systemGray5), in: Circle())

                        TideColorBrandIcon(
                            name: candidate.provider,
                            icon: candidate.icon,
                            kind: .provider,
                            size: 20,
                            cornerRadius: 5,
                            pairing: pairing
                        )

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 5) {
                                Text(strictAccountMasking ? "\(candidate.provider) · 席位 \(index + 1)" : candidate.name)
                                    .font(.caption.weight(.semibold))
                                    .lineLimit(1)
                                if let plan = candidate.plan, !plan.isEmpty {
                                    Text(plan)
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(Color(.tertiarySystemGroupedBackground), in: Capsule())
                                        .foregroundStyle(.secondary)
                                }
                                if candidate.weekLow {
                                    Text("周低")
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(Color.orange.opacity(0.16), in: Capsule())
                                        .foregroundStyle(.orange)
                                }
                                if candidate.isFallback {
                                    Text("备用")
                                        .font(.system(size: 9.5, weight: .medium))
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Text("\(displayAccount(candidate.accountLabel)) · \(candidate.model ?? "--")")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        Spacer(minLength: 4)

                        if let used = candidate.usedPercent {
                            VStack(alignment: .trailing, spacing: 1) {
                                Text(QuotaFormatter.percentString(used))
                                    .font(.caption.weight(.semibold))
                                    .monospacedDigit()
                                if let window = candidate.usedWindow {
                                    Text(window)
                                        .font(.system(size: 9))
                                        .foregroundStyle(.tertiary)
                                }
                            }
                        }
                    }
                    .padding(9)
                    .background(
                        Color(.tertiarySystemGroupedBackground).opacity(candidate.isFallback ? 0.6 : 1.0),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                }
            }
        }
        .padding(15)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: - 3. Upstream Attempts Timeline

    private var attemptsTimelineCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("上游尝试时间线", systemImage: "point.topleft.down.to.point.bottomright.curvepath")

            if route.attempts.isEmpty {
                Text("未记录上游尝试。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array(route.attempts.enumerated()), id: \.element.id) { index, attempt in
                    let tint = Self.attemptTint(status: attempt.status, error: attempt.error)
                    HStack(alignment: .top, spacing: 9) {
                        VStack(spacing: 0) {
                            Circle()
                                .fill(tint)
                                .frame(width: 9, height: 9)
                            if index < route.attempts.count - 1 {
                                Rectangle()
                                    .fill(Color(.systemGray4))
                                    .frame(width: 1.5, height: 34)
                            }
                        }
                        .padding(.top, 3)

                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text("#\(index + 1)")
                                    .font(.caption.weight(.bold))
                                    .monospacedDigit()
                                Text(attempt.status.map(String.init) ?? (attempt.done ? "--" : "进行中"))
                                    .font(.caption2.weight(.bold))
                                    .monospacedDigit()
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1.5)
                                    .background(tint.opacity(0.15), in: Capsule())
                                    .foregroundStyle(tint)
                                if let error = attempt.error, !error.isEmpty {
                                    Text(error)
                                        .font(.caption2)
                                        .foregroundStyle(.red)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 4)
                                if let duration = attempt.durationMs {
                                    Text(Self.durationText(duration))
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                        .monospacedDigit()
                                }
                            }
                            HStack(spacing: 8) {
                                Text(candidateName(for: attempt.candidateID))
                                    .lineLimit(1)
                                Text(attempt.servedModel ?? attempt.model ?? "--")
                                    .lineLimit(1)
                                if let ttft = attempt.ttftMs {
                                    Text("TTFT \(ttft)ms")
                                        .monospacedDigit()
                                }
                            }
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        }
                        .padding(.bottom, index < route.attempts.count - 1 ? 6 : 0)
                    }
                }
            }
        }
        .padding(15)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func candidateName(for id: String) -> String {
        route.candidates.first(where: { $0.id == id })?.provider ?? "候选 \(id)"
    }

    private static func attemptTint(status: Int?, error: String?) -> Color {
        if let status {
            if (200..<300).contains(status) { return .green }
            if status == 429 { return .orange }
            return .red
        }
        if error != nil { return .red }
        return .secondary
    }

    // MARK: - 4. Cache Affinity & Privacy Masking Counts

    private var affinityMaskingCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("缓存亲和与隐私脱敏", systemImage: "lock.shield")

            if let affinity = route.affinity {
                VStack(alignment: .leading, spacing: 7) {
                    Text("缓存亲和")
                        .font(.caption.weight(.semibold))
                    affinityRow("模式", affinity.mode ?? "--")
                    if let turn = affinity.turn {
                        affinityRow("会话轮次", "第 \(turn) 轮")
                    }
                    if let within = affinity.within {
                        affinityRow("会话内命中", within ? "是" : "否")
                    }
                    if let last = affinity.last {
                        affinityRow("上次命中账号", displayAccount(last))
                    }
                    if let kept = affinity.kept {
                        affinityRow("保持同一账号", kept ? "是" : "否")
                    }
                    if let why = affinity.why, !why.isEmpty {
                        affinityRow("原因", why)
                    }
                    if let cacheRead = affinity.cacheRead {
                        affinityRow("缓存读取 Token", cacheRead.formatted())
                    }
                    if let cacheWrite = affinity.cacheWrite {
                        affinityRow("缓存写入 Token", cacheWrite.formatted())
                    }
                }
                .padding(11)
                .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            } else {
                Text("本次路由未记录缓存亲和信息。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let masked = route.masked {
                VStack(alignment: .leading, spacing: 7) {
                    Text("隐私脱敏计数（仅统计，不含原文）")
                        .font(.caption.weight(.semibold))
                    HStack(spacing: 10) {
                        countBadge(title: "脱敏次数", value: masked.count, tint: TideIOSStyle.tideAccent)
                        countBadge(title: "不同项", value: masked.distinctCount, tint: Color(red: 0.56, green: 0.40, blue: 0.92))
                    }
                    if !masked.kinds.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(masked.kinds.keys.sorted(), id: \.self) { key in
                                HStack {
                                    Text(kindLabel(key))
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    Text("\(masked.kinds[key] ?? 0) 处")
                                        .font(.caption2.weight(.semibold))
                                        .monospacedDigit()
                                }
                            }
                        }
                    }
                    Text("本卡片只展示计数，不保存也不显示任何被脱敏的原始值。")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                .padding(11)
                .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            } else {
                Text("本次路由未触发脱敏。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(15)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func countBadge(title: String, value: Int, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text("\(value)")
                .font(.headline.weight(.bold))
                .foregroundStyle(tint)
                .monospacedDigit()
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func kindLabel(_ raw: String) -> String {
        switch raw.lowercased() {
        case "email": return "邮箱"
        case "phone": return "手机号"
        case "token", "apikey", "key": return "密钥"
        case "url": return "链接"
        case "name": return "姓名"
        default: return raw
        }
    }

    private func affinityRow(_ title: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value)
                .font(.caption2.weight(.medium))
                .multilineTextAlignment(.trailing)
        }
    }

    // MARK: - 5. Prompt Context Breakdown

    private var promptContextCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Prompt 上下文组成", systemImage: "square.stack.3d.up")

            if let prompt = route.prompt {
                let window = prompt.window ?? 0
                let tokens = prompt.tokens ?? 0
                let fill = window > 0 ? min(100, max(0, Double(tokens) / Double(window) * 100)) : 0

                HStack(alignment: .firstTextBaseline) {
                    Text("窗口填充")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(QuotaFormatter.compactTokenString(tokens)) / \(QuotaFormatter.compactTokenString(window))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    Text(QuotaFormatter.percentString(fill))
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(fill >= 80 ? .red : (fill >= 50 ? .orange : TideIOSStyle.tideAccent))
                        .monospacedDigit()
                }

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color(.systemGray5))
                        Capsule()
                            .fill(fill >= 80 ? Color.red : (fill >= 50 ? Color.orange : TideIOSStyle.tideAccent))
                            .frame(width: max(4, geo.size.width * fill / 100))
                    }
                }
                .frame(height: 7)

                if let turns = prompt.turns {
                    Text("约 \(turns) 轮对话")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }

                if !prompt.parts.isEmpty {
                    GeometryReader { geo in
                        HStack(spacing: 1.5) {
                            ForEach(prompt.parts) { part in
                                RoundedRectangle(cornerRadius: 2, style: .continuous)
                                    .fill(Self.partColor(part.kind))
                                    .frame(width: max(2, geo.size.width * max(0, part.share) - 1.5))
                            }
                        }
                        .clipShape(Capsule())
                    }
                    .frame(height: 10)

                    HStack(spacing: 10) {
                        ForEach(prompt.parts) { part in
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(Self.partColor(part.kind))
                                    .frame(width: 6, height: 6)
                                Text(Self.partName(part.kind))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                Text(QuotaFormatter.percentString(part.share * 100))
                                    .font(.caption2.weight(.semibold))
                                    .monospacedDigit()
                            }
                        }
                        Spacer(minLength: 0)
                    }
                }
            } else {
                Text("本次路由未记录 prompt 上下文摘要。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(15)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private static func partName(_ kind: String) -> String {
        switch kind.lowercased() {
        case "system": return "系统"
        case "tools", "tool", "mcp": return "工具与 MCP"
        case "history", "messages", "conversation": return "历史"
        default: return kind
        }
    }

    private static func partColor(_ kind: String) -> Color {
        switch kind.lowercased() {
        case "system": return Color(red: 0.56, green: 0.40, blue: 0.92)
        case "tools", "tool", "mcp": return Color(red: 0.94, green: 0.62, blue: 0.16)
        case "history", "messages", "conversation": return TideIOSStyle.tideAccent
        default: return Color(.systemGray)
        }
    }

    // MARK: - Helpers

    private func sectionTitle(_ title: String, systemImage: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage)
                .font(.caption.weight(.semibold))
                .foregroundStyle(TideIOSStyle.tideAccent)
            Text(title)
                .font(.headline)
        }
    }

    private static func durationText(_ ms: Int) -> String {
        if ms >= 1000 {
            return String(format: "%.1fs", Double(ms) / 1000.0)
        }
        return "\(ms)ms"
    }
}
