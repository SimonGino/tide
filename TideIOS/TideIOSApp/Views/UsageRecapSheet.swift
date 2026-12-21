import SwiftUI
import TideModels

struct UsageRecapSheet: View {
    @Bindable var store: TideIOSStore
    @Environment(\.dismiss) private var dismiss
    @State private var selectedYear: Int?

    private var activeYear: Int {
        selectedYear
            ?? store.recapByYear.values.map(\.year).max()
            ?? Calendar.current.component(.year, from: Date())
    }

    private var recap: RemoteRecapResponse? {
        store.recapByYear[activeYear]
    }

    private var availableYears: [Int] {
        if let years = recap?.availableYears, !years.isEmpty {
            return years.sorted(by: >)
        }
        return Array(Set(store.recapByYear.keys)).sorted(by: >)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    if availableYears.count > 1 {
                        Picker("年份", selection: Binding(
                            get: { activeYear },
                            set: { newYear in
                                selectedYear = newYear
                            }
                        )) {
                            ForEach(availableYears, id: \.self) { year in
                                Text("\(String(year)) 年").tag(year)
                            }
                        }
                        .pickerStyle(.segmented)
                    }

                    if let recap {
                        kpiGrid(recap)
                        if let busiest = recap.busiestDay {
                            busiestDayCard(busiest)
                        }
                        rankedCard(title: "年度 Top 模型", kind: .model, items: recap.topModels)
                        rankedCard(title: "年度 Top Agent", kind: .agent, items: recap.topAgents)
                        rankedCard(title: "年度 Top 渠道", kind: .provider, items: recap.topProviders)
                        savingsFooter(recap)
                    } else if store.isLoadingRecap {
                        ProgressView("正在生成年度回顾…")
                            .padding(.top, 50)
                    } else if store.isDemoMode || store.isConfigured {
                        SectionLoadFailure(message: store.sectionErrors[.recap]) {
                            await store.refreshRecap(year: activeYear)
                        }
                    } else {
                        ContentUnavailableView(
                            "尚未连接 Mac",
                            systemImage: "calendar",
                            description: Text("配对 Mac 后即可生成年度使用回顾。")
                        )
                        .padding(.top, 40)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("年度回顾")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .font(.subheadline.weight(.semibold))
                }
            }
            .task(id: activeYear) {
                if store.recapByYear[activeYear] == nil {
                    await store.refreshRecap(year: activeYear)
                }
            }
        }
    }

    private func kpiGrid(_ recap: RemoteRecapResponse) -> some View {
        let fx = recap.fxRateCNY ?? store.effectiveFXRateCNY
        let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
        return LazyVGrid(columns: columns, spacing: 10) {
            recapTile(
                icon: "bolt.fill",
                title: "总调用",
                value: "\(recap.totalCalls.formatted()) 次",
                tint: TideIOSStyle.tideAccent
            )
            recapTile(
                icon: "cpu",
                title: "总 Token",
                value: QuotaFormatter.compactTokenString(recap.totalTokens),
                tint: Color(red: 0.26, green: 0.52, blue: 0.96)
            )
            recapTile(
                icon: "yensign.circle.fill",
                title: "估算等价费用",
                value: TideIOSStyle.currencyText(usd: recap.costUSD, currency: store.currency, fxRateCNY: fx),
                tint: Color(red: 0.85, green: 0.47, blue: 0.34)
            )
            recapTile(
                icon: "calendar.badge.checkmark",
                title: "活跃天数",
                value: "\(recap.activeDays) 天",
                tint: Color(red: 0.10, green: 0.67, blue: 0.54)
            )
        }
    }

    private func recapTile(icon: String, title: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Text(value)
                .font(.title3.weight(.bold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func busiestDayCard(_ day: RecapBusiestDay) -> some View {
        let fx = store.effectiveFXRateCNY
        return HStack(spacing: 12) {
            Text("🔥")
                .font(.title2)
            VStack(alignment: .leading, spacing: 3) {
                Text("最忙一天")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(day.dateKey)
                    .font(.headline.weight(.bold))
                    .monospacedDigit()
                Text("\(day.calls) 次 · \(QuotaFormatter.compactTokenString(day.totalTokens)) Token · \(TideIOSStyle.currencyText(usd: day.costUSD, currency: store.currency, fxRateCNY: fx))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Spacer()
        }
        .padding(14)
        .background(
            LinearGradient(
                colors: [Color.orange.opacity(0.16), Color(red: 0.94, green: 0.62, blue: 0.16).opacity(0.08)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
    }

    private func rankedCard(title: String, kind: ReceiptBrandIcon.Kind, items: [RecapRankItem]) -> some View {
        let fx = store.effectiveFXRateCNY
        return VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.headline)
            if items.isEmpty {
                Text("暂无数据")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    let tint = rankTint(item.name, kind: kind)
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 8) {
                            Text("\(index + 1)")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(index < 3 ? .white : .secondary)
                                .frame(width: 20, height: 20)
                                .background(index < 3 ? tint : Color(.systemGray5), in: Circle())

                            TideColorBrandIcon(
                                name: item.name,
                                kind: kind,
                                size: 20,
                                cornerRadius: 5,
                                tint: tint
                            )
                            Text(item.name)
                                .font(.subheadline.weight(.medium))
                                .lineLimit(1)
                            Spacer()
                            Text(TideIOSStyle.currencyText(usd: item.costUSD, currency: store.currency, fxRateCNY: fx))
                                .font(.caption.weight(.semibold))
                                .monospacedDigit()
                        }
                        HStack(spacing: 8) {
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule()
                                        .fill(Color(.systemGray5))
                                    Capsule()
                                        .fill(tint.gradient)
                                        .frame(width: max(4, geo.size.width * min(1, max(0, item.shareOfTokens))))
                                }
                            }
                            .frame(height: 5)
                            Text("\(item.calls) 次 · \(QuotaFormatter.compactTokenString(item.totalTokens))")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                            Text(QuotaFormatter.percentString(item.shareOfTokens * 100))
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                                .frame(width: 36, alignment: .trailing)
                        }
                    }
                }
            }
        }
        .padding(15)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func rankTint(_ name: String, kind: ReceiptBrandIcon.Kind) -> Color {
        switch kind {
        case .model: TideIOSStyle.modelColor(name)
        case .agent: TideIOSStyle.agentColor(name)
        case .provider: TideIOSStyle.channelColor(name)
        }
    }

    private func savingsFooter(_ recap: RemoteRecapResponse) -> some View {
        let fx = recap.fxRateCNY ?? store.effectiveFXRateCNY
        return HStack(spacing: 8) {
            Image(systemName: "sparkles")
                .foregroundStyle(.green)
            Text("全年 Prompt Cache 节省 \(TideIOSStyle.currencyText(usd: recap.cacheSavingsUSD, currency: store.currency, fxRateCNY: fx))")
                .font(.caption.weight(.medium))
            Spacer()
        }
        .padding(12)
        .background(Color.green.opacity(0.09), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
