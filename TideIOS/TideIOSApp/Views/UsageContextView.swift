import SwiftUI
import TideModels

/// Read-only per-agent prompt context composition (no raw prompt content, only aggregate shares).
struct UsageContextView: View {
    @Bindable var store: TideIOSStore

    var body: some View {
        VStack(spacing: 14) {
            if let overview = store.contextOverview {
                contextHeader(overview)
                if overview.agents.isEmpty {
                    ContentUnavailableView(
                        "暂无上下文样本",
                        systemImage: "square.stack.3d.up",
                        description: Text("Magpie 路由日志中记录到 prompt 组成后会在这里汇总。")
                    )
                    .padding(.top, 24)
                } else {
                    ForEach(overview.agents) { agent in
                        ContextAgentCard(agent: agent)
                    }
                }
            } else if store.isDemoMode {
                ContentUnavailableView(
                    "暂无上下文样本",
                    systemImage: "square.stack.3d.up",
                    description: Text("当前演示数据未包含上下文记录。")
                )
                .padding(.top, 24)
            } else if !store.isConfigured {
                ContentUnavailableView(
                    "尚未连接 Mac",
                    systemImage: "square.stack.3d.up",
                    description: Text("配对 Mac 后即可查看各 Agent 的上下文组成。")
                )
                .padding(.top, 24)
            } else if store.isLoadingContext {
                ProgressView("正在加载上下文样本…")
                    .padding(.top, 40)
            } else {
                SectionLoadFailure(message: store.sectionErrors[.context]) { await store.refreshContextOverview() }
            }
        }
        .task(id: store.isDemoMode) {
            if store.contextOverview == nil {
                await store.refreshContextOverview(date: nil)
            }
        }
    }

    private func contextHeader(_ overview: RemoteContextOverviewResponse) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "square.stack.3d.up.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(TideIOSStyle.tideAccent)
            Text("日期 \(overview.date) · \(overview.totalSamples) 个样本 · 仅汇总统计，不读取原文")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

private struct ContextAgentCard: View {
    let agent: ContextAgentSummary

    private var fillPercent: Double {
        min(1, max(0, agent.avgFillRatio)) * 100
    }

    private var fillColor: Color {
        if fillPercent >= 80 { return .red }
        if fillPercent >= 50 { return .orange }
        return TideIOSStyle.tideAccent
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                TideColorBrandIcon(
                    name: agent.agent,
                    kind: .agent,
                    size: 20,
                    cornerRadius: 5
                )
                Text(agent.agent)
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text("\(agent.sampleCount) 样本 · 均 \(String(format: "%.1f", agent.avgTurns)) 轮")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            // Window fill ratio
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline) {
                    Text("窗口填充率")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("均 \(QuotaFormatter.compactTokenString(agent.avgPromptTokens)) / \(QuotaFormatter.compactTokenString(agent.windowSize))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    Text(QuotaFormatter.percentString(fillPercent))
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(fillColor)
                        .monospacedDigit()
                        .frame(minWidth: 42, alignment: .trailing)
                }

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color(.systemGray5))
                        Capsule()
                            .fill(fillColor)
                            .frame(width: max(4, geo.size.width * fillPercent / 100))
                    }
                }
                .frame(height: 7)

                Text("峰值 \(QuotaFormatter.compactTokenString(agent.maxPromptTokens)) Token")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
            }

            // Stacked horizontal bar: System / Tools & MCP / History
            VStack(alignment: .leading, spacing: 6) {
                GeometryReader { geo in
                    HStack(spacing: 1.5) {
                        ForEach(agent.parts) { part in
                            RoundedRectangle(cornerRadius: 2, style: .continuous)
                                .fill(Self.partColor(part.kind))
                                .frame(width: max(2, geo.size.width * max(0, part.share) - 1.5))
                        }
                    }
                    .clipShape(Capsule())
                }
                .frame(height: 10)

                HStack(spacing: 10) {
                    ForEach(agent.parts) { part in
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

            insightTip
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var insightTip: some View {
        let historyShare = agent.parts.first(where: { $0.kind == "history" })?.share ?? 0
        let toolsShare = agent.parts.first(where: { $0.kind == "tools" })?.share ?? 0
        let text: String
        if historyShare >= 0.55 {
            text = "历史对话占 \(QuotaFormatter.percentString(historyShare * 100))，建议适时压缩或开启新会话，避免窗口过早吃紧。"
        } else if toolsShare >= 0.35 {
            text = "工具与 MCP 定义占 \(QuotaFormatter.percentString(toolsShare * 100))，精简低频工具可释放更多上下文空间。"
        } else if fillPercent >= 60 {
            text = "平均已填充窗口 \(QuotaFormatter.percentString(fillPercent))，接近中后段，留意长会话截断风险。"
        } else {
            text = "上下文余量充足，系统提示与历史占比均衡。"
        }
        return HStack(alignment: .top, spacing: 6) {
            Image(systemName: "lightbulb")
                .font(.caption2)
                .foregroundStyle(TideIOSStyle.tideAccent)
            Text(text)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(9)
        .background(TideIOSStyle.tideAccent.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    static func partName(_ kind: String) -> String {
        switch kind.lowercased() {
        case "system": return "系统"
        case "tools", "tool", "mcp": return "工具与 MCP"
        case "history", "messages", "conversation": return "历史"
        default: return kind
        }
    }

    static func partColor(_ kind: String) -> Color {
        switch kind.lowercased() {
        case "system": return Color(red: 0.56, green: 0.40, blue: 0.92)
        case "tools", "tool", "mcp": return Color(red: 0.94, green: 0.62, blue: 0.16)
        case "history", "messages", "conversation": return TideIOSStyle.tideAccent
        default: return Color(.systemGray)
        }
    }
}
