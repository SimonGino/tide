import Charts
import SwiftUI
import TideModels

struct QuotaHistorySheet: View {
    @Bindable var store: TideIOSStore
    @Environment(\.dismiss) private var dismiss
    @State private var days: Int = 7

    private struct ChartPoint: Identifiable {
        let id: String
        let date: Date
        let value: Double
        let seriesID: String
    }

    private struct SeriesDisplay: Identifiable {
        let id: String
        let label: String
        let color: Color
        let series: QuotaHistorySeries
    }

    private var response: RemoteQuotaHistoryResponse? {
        store.quotaHistoryByDays[days]
    }

    private var displays: [SeriesDisplay] {
        guard let response else { return [] }
        let palette: [Color] = [
            TideIOSStyle.tideAccent,
            Color(red: 0.85, green: 0.47, blue: 0.34),
            Color(red: 0.10, green: 0.67, blue: 0.54),
            Color(red: 0.26, green: 0.52, blue: 0.96),
            Color(red: 0.56, green: 0.40, blue: 0.92),
            Color(red: 0.94, green: 0.62, blue: 0.16)
        ]
        return response.series.enumerated().map { idx, series in
            let account = store.strictAccountMasking
                ? AccountPrivacyMasker.strictHide(series.accountLabel)
                : series.accountLabel
            let label = "\(series.provider) · \(series.windowLabel) · \(account)"
            return SeriesDisplay(
                id: series.id,
                label: label,
                color: palette[idx % palette.count],
                series: series
            )
        }
    }

    private var points: [ChartPoint] {
        displays.flatMap { display in
            display.series.points.map { point in
                ChartPoint(
                    id: "\(display.id)-\(point.id)",
                    date: point.recordedAt,
                    value: min(100, max(0, point.remainingPercent)),
                    seriesID: display.id
                )
            }
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    Picker("时间范围", selection: $days) {
                        Text("7 天").tag(7)
                        Text("30 天").tag(30)
                    }
                    .pickerStyle(.segmented)

                    if let response = response, !response.series.isEmpty {
                        chartCard(response)
                        legendCard
                    } else if response != nil {
                        ContentUnavailableView(
                            "暂无配额历史",
                            systemImage: "chart.xyaxis.line",
                            description: Text("Mac 端记录到配额快照后，这里会绘制剩余额度曲线。")
                        )
                        .padding(.top, 40)
                    } else if store.isLoadingQuotaHistory {
                        ProgressView("正在加载配额历史…")
                            .padding(.top, 60)
                    } else {
                        SectionLoadFailure(message: store.isConfigured || store.isDemoMode
                            ? store.sectionErrors[.quotaHistory] : TideAPIError.missingConfiguration.localizedDescription) {
                            await store.refreshQuotaHistory(days: days)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("配额历史走势")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        store.strictAccountMasking.toggle()
                    } label: {
                        Label(
                            store.strictAccountMasking ? "已隐藏" : "2A脱敏",
                            systemImage: store.strictAccountMasking ? "eye.slash.fill" : "eye"
                        )
                        .font(.caption.weight(.semibold))
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .font(.subheadline.weight(.semibold))
                }
            }
            .task(id: days) {
                await store.refreshQuotaHistory(days: days)
            }
        }
    }

    private func chartCard(_ response: RemoteQuotaHistoryResponse) -> some View {
        let colors = displays.map(\.color)
        let chartPoints = points

        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("剩余额度百分比")
                    .font(.headline)
                Text("近 \(response.days) 天 · \(response.series.count) 条额度窗口曲线")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Chart(chartPoints) { point in
                AreaMark(
                    x: .value("时间", point.date),
                    y: .value("剩余", point.value)
                )
                .foregroundStyle(by: .value("系列", point.seriesID))
                .opacity(0.10)
                .interpolationMethod(.monotone)

                LineMark(
                    x: .value("时间", point.date),
                    y: .value("剩余", point.value)
                )
                .foregroundStyle(by: .value("系列", point.seriesID))
                .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                .interpolationMethod(.monotone)
            }
            .chartForegroundStyleScale(domain: displays.map(\.id), range: colors)
            .chartYScale(domain: 0...100)
            .chartYAxis {
                AxisMarks(position: .leading, values: [0, 25, 50, 75, 100]) { value in
                    AxisGridLine()
                    AxisTick()
                    AxisValueLabel {
                        if let pct = value.as(Int.self) {
                            Text("\(pct)%")
                                .font(.caption2)
                                .monospacedDigit()
                        }
                    }
                }
            }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { value in
                    AxisGridLine()
                    AxisValueLabel(format: .dateTime.month(.twoDigits).day(.twoDigits))
                }
            }
            .chartLegend(.hidden)
            .frame(height: 220)

            // Explicit legend so masked labels always stay readable & accessible.
            VStack(alignment: .leading, spacing: 6) {
                ForEach(displays) { display in
                    HStack(spacing: 8) {
                        Circle()
                            .fill(display.color)
                            .frame(width: 7, height: 7)
                        Text(display.label)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer()
                        if let last = display.series.points.last {
                            Text(QuotaFormatter.percentString(last.remainingPercent))
                                .font(.caption2.weight(.semibold))
                                .monospacedDigit()
                        }
                    }
                }
            }
            .padding(.top, 2)
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var legendCard: some View {
        HStack(spacing: 8) {
            Image(systemName: "lock.shield")
                .font(.caption)
                .foregroundStyle(TideIOSStyle.tideAccent)
            Text(store.strictAccountMasking
                 ? "已开启全局严格隐藏：所有账号标识统一显示为「已隐藏账号」。"
                 : "账号已在数据源脱敏（2A），可继续开启严格隐藏用于截图分享。")
                .font(.caption2)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
