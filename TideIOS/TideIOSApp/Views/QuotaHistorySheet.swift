import Charts
import SwiftUI
import TideModels

struct QuotaHistorySheet: View {
    @Bindable var store: TideIOSStore
    @Environment(\.dismiss) private var dismiss

    @State private var days: Int = 7
    @State private var selectedProvider: String? = nil
    @State private var selectedWindowFilter: WindowFilter = .all
    @State private var focusedSeriesID: String? = nil
    @State private var cachedDisplays: [SeriesDisplay]

    init(store: TideIOSStore) {
        self.store = store
        _cachedDisplays = State(
            initialValue: Self.buildDisplays(
                from: store.quotaHistoryByDays[7],
                strictAccountMasking: store.strictAccountMasking
            )
        )
    }

    fileprivate enum WindowKind: Equatable {
        case short
        case weekly
        case other
    }

    fileprivate enum WindowFilter: String, CaseIterable, Identifiable {
        case all = "全部"
        case short = "5h"
        case weekly = "7d"

        var id: String { rawValue }

        func matches(_ kind: WindowKind) -> Bool {
            switch self {
            case .all: return true
            case .short: return kind == .short
            case .weekly: return kind == .weekly
            }
        }
    }

    fileprivate struct SanitizedPoint: Identifiable {
        let id: String
        let recordedAt: Date
        let remainingPercent: Double
    }

    fileprivate struct SeriesDisplay: Identifiable {
        let id: String
        let providerKey: String
        let providerTitle: String
        let windowTitle: String
        let windowKind: WindowKind
        let accountTitle: String
        let sourceTitle: String
        let color: Color
        let minPercent: Double
        let latestPercent: Double
        let maxScrubGap: TimeInterval
        let points: [SanitizedPoint]
    }

    private static let palette: [Color] = [
        TideIOSStyle.tideAccent,
        Color(red: 0.85, green: 0.47, blue: 0.34), // Terracotta
        Color(red: 0.10, green: 0.67, blue: 0.54), // Emerald
        Color(red: 0.26, green: 0.52, blue: 0.96), // Ocean Blue
        Color(red: 0.56, green: 0.40, blue: 0.92), // Violet
        Color(red: 0.94, green: 0.62, blue: 0.16), // Amber
        Color(red: 0.88, green: 0.34, blue: 0.56), // Rose
        Color(red: 0.12, green: 0.67, blue: 0.78), // Cyan
        Color(red: 0.46, green: 0.72, blue: 0.24), // Leaf Green
        Color(red: 0.36, green: 0.46, blue: 0.92), // Indigo
        Color(red: 0.82, green: 0.38, blue: 0.76), // Orchid
        Color(red: 0.68, green: 0.50, blue: 0.32)  // Warm Bronze
    ]

    private var response: RemoteQuotaHistoryResponse? {
        store.quotaHistoryByDays[days]
    }

    private var hasMultipleSources: Bool {
        Set(cachedDisplays.map(\.sourceTitle)).count > 1
    }

    private var availableProviders: [(key: String, title: String, count: Int)] {
        let grouped = Dictionary(grouping: cachedDisplays, by: \.providerKey)
        return grouped
            .map { key, items in
                (key: key, title: items.first?.providerTitle ?? key, count: items.count)
            }
            .sorted { ($0.title, $0.key) < ($1.title, $1.key) }
    }

    private var providerScopedDisplays: [SeriesDisplay] {
        guard let selectedProvider else { return cachedDisplays }
        return cachedDisplays.filter { $0.providerKey == selectedProvider }
    }

    private var hasMultipleWindowTypes: Bool {
        let hasShort = providerScopedDisplays.contains { $0.windowKind == .short }
        let hasWeekly = providerScopedDisplays.contains { $0.windowKind == .weekly }
        return hasShort && hasWeekly
    }

    private var filteredDisplays: [SeriesDisplay] {
        providerScopedDisplays.filter { selectedWindowFilter.matches($0.windowKind) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    Picker("时间范围", selection: $days) {
                        Text("7 天").tag(7)
                        Text("30 天").tag(30)
                    }
                    .pickerStyle(.segmented)

                    if let response, !cachedDisplays.isEmpty {
                        if availableProviders.count > 1 || selectedProvider != nil {
                            providerFilterBar
                        }
                        QuotaHistoryChartCard(
                            days: response.days,
                            totalSeriesCount: cachedDisplays.count,
                            visibleDisplays: filteredDisplays,
                            hasMultipleSources: hasMultipleSources,
                            showWindowFilter: hasMultipleWindowTypes || selectedWindowFilter != .all,
                            lowThresholdPercent: store.lowThresholdPercent,
                            selectedWindowFilter: $selectedWindowFilter,
                            focusedSeriesID: $focusedSeriesID,
                            onResetFilters: resetFilters
                        )
                        privacyFootnoteCard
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
                    .tint(store.strictAccountMasking ? TideIOSStyle.tideAccent : nil)
                    .accessibilityLabel(store.strictAccountMasking ? "已开启严格账号隐藏" : "开启严格账号隐藏")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .font(.subheadline.weight(.semibold))
                }
            }
            .task(id: days) {
                rebuildCacheAndReconcile()
                await store.refreshQuotaHistory(days: days)
                rebuildCacheAndReconcile()
            }
            .onChange(of: days) { _, _ in
                rebuildCacheAndReconcile()
            }
            .onChange(of: response?.generatedAt) { _, _ in
                rebuildCacheAndReconcile()
            }
            .onChange(of: store.strictAccountMasking) { _, _ in
                rebuildCacheAndReconcile()
            }
            .onChange(of: selectedProvider) { _, _ in
                reconcileFilters()
            }
            .onChange(of: selectedWindowFilter) { _, _ in
                reconcileFocus()
            }
        }
    }

    // MARK: - Provider Filter Chips

    private var providerFilterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                filterChip(
                    title: "全部",
                    count: cachedDisplays.count,
                    isSelected: selectedProvider == nil
                ) {
                    selectedProvider = nil
                }

                ForEach(availableProviders, id: \.key) { item in
                    filterChip(
                        title: item.title,
                        count: item.count,
                        isSelected: selectedProvider == item.key
                    ) {
                        selectedProvider = (selectedProvider == item.key) ? nil : item.key
                    }
                }
            }
            .padding(.vertical, 1)
        }
    }

    private func filterChip(
        title: String,
        count: Int,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(title)
                    .font(.caption.weight(.semibold))
                Text("\(count)")
                    .font(.caption2.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(isSelected ? TideIOSStyle.tideAccent : .secondary)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(
                isSelected
                    ? TideIOSStyle.tideAccent.opacity(0.16)
                    : Color(.secondarySystemGroupedBackground),
                in: Capsule()
            )
            .foregroundStyle(isSelected ? TideIOSStyle.tideAccent : .primary)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title)，共 \(count) 条曲线")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var privacyFootnoteCard: some View {
        HStack(spacing: 8) {
            Image(systemName: "lock.shield")
                .font(.caption)
                .foregroundStyle(TideIOSStyle.tideAccent)
            Text(store.strictAccountMasking
                 ? "已开启全局严格隐藏：所有账号标识统一显示为「已隐藏账号」。"
                 : "账号已在数据源脱敏（2A），点击左上角眼睛图标可切换严格隐藏用于截图分享。")
                .font(.caption2)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: - Cache & Filter Reconciliation

    private func rebuildCacheAndReconcile() {
        cachedDisplays = Self.buildDisplays(
            from: response,
            strictAccountMasking: store.strictAccountMasking
        )
        reconcileFilters()
    }

    private func resetFilters() {
        selectedProvider = nil
        selectedWindowFilter = .all
        focusedSeriesID = nil
    }

    private func reconcileFilters() {
        if let selectedProvider,
           !cachedDisplays.contains(where: { $0.providerKey == selectedProvider }) {
            self.selectedProvider = nil
        }
        if selectedWindowFilter != .all,
           !providerScopedDisplays.contains(where: { selectedWindowFilter.matches($0.windowKind) }) {
            selectedWindowFilter = .all
        }
        reconcileFocus()
    }

    private func reconcileFocus() {
        if let focusedSeriesID,
           !filteredDisplays.contains(where: { $0.id == focusedSeriesID }) {
            self.focusedSeriesID = nil
        }
    }

    // MARK: - Display Construction & Normalization

    private static func buildDisplays(
        from response: RemoteQuotaHistoryResponse?,
        strictAccountMasking: Bool
    ) -> [SeriesDisplay] {
        guard let response else { return [] }

        struct RawDescriptor {
            let id: String
            let providerKey: String
            let providerTitle: String
            let windowTitle: String
            let windowKind: WindowKind
            let baseAccount: String
            let sourceTitle: String
            let dedupeKey: String
            let points: [SanitizedPoint]
        }

        let rawList: [RawDescriptor] = response.series.compactMap { series in
            let validPoints: [SanitizedPoint] = series.points
                .compactMap { point in
                    guard point.remainingPercent.isFinite else { return nil }
                    return SanitizedPoint(
                        id: point.id,
                        recordedAt: point.recordedAt,
                        remainingPercent: min(100, max(0, point.remainingPercent))
                    )
                }
                .sorted { $0.recordedAt < $1.recordedAt }
            guard !validPoints.isEmpty else { return nil }

            let providerKey = canonicalProviderKey(series.provider)
            let providerTitle = providerDisplayName(providerKey, fallback: series.provider)
            let (windowTitle, windowKind) = normalizeWindow(series.windowLabel)
            let baseAccount = strictAccountMasking
                ? AccountPrivacyMasker.strictHide(series.accountLabel)
                : series.accountLabel
            let sourceTitle = sourceDisplayName(series.source)
            let dedupeKey = "\(providerKey)|\(windowTitle)|\(baseAccount)|\(sourceTitle)"
            return RawDescriptor(
                id: series.id,
                providerKey: providerKey,
                providerTitle: providerTitle,
                windowTitle: windowTitle,
                windowKind: windowKind,
                baseAccount: baseAccount,
                sourceTitle: sourceTitle,
                dedupeKey: dedupeKey,
                points: validPoints
            )
        }

        var totalByKey: [String: Int] = [:]
        for item in rawList {
            totalByKey[item.dedupeKey, default: 0] += 1
        }
        var seenByKey: [String: Int] = [:]

        return rawList.enumerated().map { idx, item in
            let count = totalByKey[item.dedupeKey, default: 1]
            let accountTitle: String
            if count > 1 && !strictAccountMasking {
                let seq = seenByKey[item.dedupeKey, default: 0] + 1
                seenByKey[item.dedupeKey] = seq
                accountTitle = "\(item.baseAccount) #\(seq)"
            } else {
                accountTitle = item.baseAccount
            }
            let minPercent = item.points.map(\.remainingPercent).min() ?? 100
            let latestPercent = item.points.last?.remainingPercent ?? 0
            let maxScrubGap = computeMaxScrubGap(for: item.points, days: response.days)

            return SeriesDisplay(
                id: item.id,
                providerKey: item.providerKey,
                providerTitle: item.providerTitle,
                windowTitle: item.windowTitle,
                windowKind: item.windowKind,
                accountTitle: accountTitle,
                sourceTitle: item.sourceTitle,
                color: palette[idx % palette.count],
                minPercent: minPercent,
                latestPercent: latestPercent,
                maxScrubGap: maxScrubGap,
                points: item.points
            )
        }
    }

    private static func computeMaxScrubGap(for points: [SanitizedPoint], days: Int) -> TimeInterval {
        let cap: TimeInterval = days <= 7 ? 12 * 3600 : 24 * 3600
        guard points.count >= 2 else { return 3600 }
        var intervals: [TimeInterval] = []
        intervals.reserveCapacity(points.count - 1)
        for i in 1..<points.count {
            let delta = points[i].recordedAt.timeIntervalSince(points[i - 1].recordedAt)
            if delta > 0 {
                intervals.append(delta)
            }
        }
        guard !intervals.isEmpty else { return 3600 }
        intervals.sort()
        let median = intervals[intervals.count / 2]
        return min(cap, max(3600, median * 2.5))
    }

    private static func canonicalProviderKey(_ raw: String) -> String {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch lower {
        case "agy", "antigravity":
            return "antigravity"
        case "claude", "anthropic":
            return "claude"
        case "codex", "openai":
            return "codex"
        default:
            return lower.isEmpty ? "unknown" : lower
        }
    }

    private static func providerDisplayName(_ key: String, fallback: String) -> String {
        switch key {
        case "antigravity":
            return "Antigravity"
        case "claude":
            return "Claude"
        case "codex":
            return "Codex"
        default:
            let trimmed = fallback.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "Unknown" : trimmed
        }
    }

    private static func normalizeWindow(_ raw: String) -> (label: String, kind: WindowKind) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()

        let isShort = lower == "5h"
            || lower == "5 hours"
            || lower == "5 hour"
            || lower == "5-hour"
            || lower.contains("5h")
            || lower.contains("5 hour")
            || lower.contains("5-hour")
            || lower.contains("session")

        let isWeekly = lower == "7d"
            || lower == "7 days"
            || lower == "7 day"
            || lower == "7-day"
            || lower.contains("7d")
            || lower.contains("7 day")
            || lower.contains("7-day")
            || lower.contains("weekly")

        let normalizedLabel: String
        if lower == "5 hours" || lower == "5 hour" || lower == "5-hour" {
            normalizedLabel = "5h"
        } else if lower == "7 days" || lower == "7 day" || lower == "7-day" {
            normalizedLabel = "7d"
        } else {
            normalizedLabel = trimmed.isEmpty ? "默认" : trimmed
        }

        if isShort && !isWeekly {
            return (normalizedLabel, .short)
        }
        if isWeekly && !isShort {
            return (normalizedLabel, .weekly)
        }
        return (normalizedLabel, .other)
    }

    private static func sourceDisplayName(_ raw: String) -> String {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "tide":
            return "Tide"
        case "magpie":
            return "Magpie"
        default:
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "未知" : trimmed
        }
    }
}

// MARK: - Isolated Chart & Interactive Legend Card

/// Owns `selectedDate` locally so scrubbing only re-renders the chart card instead of rebuilding the full sheet and cached series.
private struct QuotaHistoryChartCard: View {
    let days: Int
    let totalSeriesCount: Int
    let visibleDisplays: [QuotaHistorySheet.SeriesDisplay]
    let hasMultipleSources: Bool
    let showWindowFilter: Bool
    let lowThresholdPercent: Double
    @Binding var selectedWindowFilter: QuotaHistorySheet.WindowFilter
    @Binding var focusedSeriesID: String?
    let onResetFilters: () -> Void

    @State private var selectedDate: Date? = nil

    private var activeFocusedDisplay: QuotaHistorySheet.SeriesDisplay? {
        guard let focusedSeriesID else { return nil }
        return visibleDisplays.first { $0.id == focusedSeriesID }
    }

    /// Series eligible for soft unstacked area fill (either explicitly focused or the sole visible curve).
    private var areaFillDisplay: QuotaHistorySheet.SeriesDisplay? {
        if let focused = activeFocusedDisplay {
            return focused
        }
        if visibleDisplays.count == 1 {
            return visibleDisplays.first
        }
        return nil
    }

    /// Draws background lines first and the focused series last so it always sits cleanly on top.
    private var orderedChartDisplays: [QuotaHistorySheet.SeriesDisplay] {
        guard let focused = activeFocusedDisplay else {
            return visibleDisplays
        }
        return visibleDisplays.filter { $0.id != focused.id } + [focused]
    }

    private var visibleIdentitySignature: String {
        "\(days)|\(visibleDisplays.map(\.id).joined(separator: ","))"
    }

    var body: some View {
        let focused = activeFocusedDisplay
        let areaDisplay = areaFillDisplay

        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("剩余额度百分比")
                        .font(.headline)
                    subtitleView(focused: focused)
                }

                Spacer(minLength: 4)

                if showWindowFilter {
                    windowFilterControl
                }
            }

            if let focused {
                HStack(spacing: 6) {
                    Circle()
                        .fill(focused.color)
                        .frame(width: 7, height: 7)
                    Text("已聚焦：\(focused.providerTitle) · \(focused.windowTitle) · \(focused.accountTitle)")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(TideIOSStyle.tideAccent)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Button("显示全部") {
                        focusedSeriesID = nil
                    }
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(TideIOSStyle.tideAccent.opacity(0.14), in: Capsule())
                    .foregroundStyle(TideIOSStyle.tideAccent)
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(focused.color.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            if visibleDisplays.isEmpty {
                VStack(spacing: 10) {
                    ContentUnavailableView(
                        "当前筛选无曲线",
                        systemImage: "line.3.horizontal.decrease.circle",
                        description: Text("请切换平台或窗口筛选条件。")
                    )
                    Button("重置筛选", action: onResetFilters)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(TideIOSStyle.tideAccent.opacity(0.14), in: Capsule())
                        .foregroundStyle(TideIOSStyle.tideAccent)
                        .buttonStyle(.plain)
                }
                .frame(minHeight: 180)
            } else {
                chartView(focused: focused, areaDisplay: areaDisplay)
            }

            if !visibleDisplays.isEmpty {
                Divider()

                VStack(alignment: .leading, spacing: 4) {
                    ForEach(visibleDisplays) { display in
                        legendRow(
                            display,
                            isFocused: focused?.id == display.id,
                            isDimmed: focused != nil && focused?.id != display.id
                        )
                    }
                }
            }
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .onChange(of: visibleIdentitySignature) { _, _ in
            selectedDate = nil
        }
        .onChange(of: focusedSeriesID) { _, _ in
            selectedDate = nil
        }
    }

    @ViewBuilder
    private func subtitleView(focused: QuotaHistorySheet.SeriesDisplay?) -> some View {
        if let selectedDate {
            Text("已选时刻：\(Self.scrubTimeText(selectedDate))")
                .font(.caption2.weight(.medium))
                .foregroundStyle(TideIOSStyle.tideAccent)
                .monospacedDigit()
        } else {
            Text("近 \(days) 天 · 显示 \(visibleDisplays.count)/\(totalSeriesCount) 条曲线 · 点图例可聚焦")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    private func chartView(
        focused: QuotaHistorySheet.SeriesDisplay?,
        areaDisplay: QuotaHistorySheet.SeriesDisplay?
    ) -> some View {
        let ordered = orderedChartDisplays

        return Chart {
            if let areaDisplay, areaDisplay.points.count >= 2 {
                ForEach(areaDisplay.points) { point in
                    AreaMark(
                        x: .value("时间", point.recordedAt),
                        yStart: .value("基线", 0.0),
                        yEnd: .value("剩余", point.remainingPercent)
                    )
                    .interpolationMethod(.linear)
                    .foregroundStyle(
                        LinearGradient(
                            colors: [areaDisplay.color.opacity(0.22), areaDisplay.color.opacity(0.02)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                }
            }

            ForEach(ordered) { display in
                let isFocused = (focused?.id == display.id)
                let isDimmed = (focused != nil && !isFocused)
                let lineOpacity = isDimmed ? 0.16 : (focused != nil ? 1.0 : 0.88)
                let lineWidth: CGFloat = isFocused ? 2.5 : (isDimmed ? 1.1 : 1.8)

                if display.points.count == 1, let only = display.points.first {
                    PointMark(
                        x: .value("时间", only.recordedAt),
                        y: .value("剩余", only.remainingPercent)
                    )
                    .symbolSize(isFocused ? 52 : 34)
                    .foregroundStyle(display.color.opacity(lineOpacity))
                } else {
                    ForEach(display.points) { point in
                        LineMark(
                            x: .value("时间", point.recordedAt),
                            y: .value("剩余", point.remainingPercent),
                            series: .value("系列", display.id)
                        )
                        .foregroundStyle(display.color.opacity(lineOpacity))
                        .lineStyle(StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
                        .interpolationMethod(.linear)
                    }
                }
            }

            if let selectedDate {
                RuleMark(x: .value("选中时间", selectedDate))
                    .foregroundStyle(Color.secondary.opacity(0.45))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))

                if let target = areaDisplay,
                   let nearest = Self.nearestPoint(in: target.points, to: selectedDate, maxGap: target.maxScrubGap) {
                    PointMark(
                        x: .value("时间", nearest.recordedAt),
                        y: .value("剩余", nearest.remainingPercent)
                    )
                    .symbolSize(56)
                    .foregroundStyle(target.color)
                }
            }
        }
        .chartYScale(domain: 0...100)
        .chartXSelection(value: $selectedDate)
        .chartPlotStyle { plotArea in
            plotArea.clipped()
        }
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
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine()
                AxisValueLabel(format: .dateTime.month(.twoDigits).day(.twoDigits))
            }
        }
        .chartLegend(.hidden)
        .frame(height: 220)
        .clipped()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("近 \(days) 天剩余额度走势图")
        .accessibilityValue(chartAccessibilitySummary(focused: focused))
    }

    private func chartAccessibilitySummary(focused: QuotaHistorySheet.SeriesDisplay?) -> String {
        if let focused {
            return "已聚焦 \(focused.providerTitle) \(focused.windowTitle) \(focused.accountTitle)，最新 \(QuotaFormatter.percentString(focused.latestPercent))，最低 \(QuotaFormatter.percentString(focused.minPercent))"
        }
        let lowest = visibleDisplays.min(by: { $0.latestPercent < $1.latestPercent })
        if let lowest {
            return "显示 \(visibleDisplays.count) 条曲线，当前最低为 \(lowest.providerTitle) \(lowest.windowTitle) \(QuotaFormatter.percentString(lowest.latestPercent))"
        }
        return "显示 \(visibleDisplays.count) 条曲线"
    }

    private var windowFilterControl: some View {
        HStack(spacing: 2) {
            ForEach(QuotaHistorySheet.WindowFilter.allCases) { option in
                let isSelected = selectedWindowFilter == option
                Button {
                    selectedWindowFilter = option
                } label: {
                    Text(option.rawValue)
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            isSelected ? TideIOSStyle.tideAccent.opacity(0.16) : Color.clear,
                            in: Capsule()
                        )
                        .foregroundStyle(isSelected ? TideIOSStyle.tideAccent : .secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("窗口筛选：\(option.rawValue)")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Color(.tertiarySystemGroupedBackground), in: Capsule())
    }

    private func legendRow(
        _ display: QuotaHistorySheet.SeriesDisplay,
        isFocused: Bool,
        isDimmed: Bool
    ) -> some View {
        let displayedPercent: Double? = {
            if let selectedDate {
                return Self.nearestPoint(in: display.points, to: selectedDate, maxGap: display.maxScrubGap)?.remainingPercent
            }
            return display.latestPercent
        }()

        let valueColor: Color = {
            guard let pct = displayedPercent else { return .secondary }
            if pct <= max(lowThresholdPercent + 15.0, 30.0) {
                return TideIOSStyle.remainingBarColor(remainingPercent: pct, lowThreshold: lowThresholdPercent)
            }
            return .primary
        }()

        return Button {
            focusedSeriesID = isFocused ? nil : display.id
        } label: {
            HStack(spacing: 8) {
                Circle()
                    .fill(display.color)
                    .frame(width: isFocused ? 9 : 7, height: isFocused ? 9 : 7)

                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text("\(display.providerTitle) · \(display.windowTitle)")
                            .font(.caption.weight(isFocused ? .semibold : .medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        if hasMultipleSources {
                            Text(display.sourceTitle)
                                .font(.system(size: 9, weight: .semibold))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color(.tertiarySystemGroupedBackground), in: Capsule())
                                .foregroundStyle(.secondary)
                        }
                    }

                    HStack(spacing: 6) {
                        Text(display.accountTitle)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        if display.minPercent < 99.5 {
                            Text("最低 \(QuotaFormatter.percentString(display.minPercent))")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                                .monospacedDigit()
                        }
                    }
                }

                Spacer(minLength: 8)

                Text(displayedPercent.map { QuotaFormatter.percentString($0) } ?? "—")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(valueColor)
                    .monospacedDigit()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                isFocused ? display.color.opacity(0.11) : Color.clear,
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .opacity(isDimmed ? 0.55 : 1.0)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(display.providerTitle) \(display.windowTitle) \(display.accountTitle)")
        .accessibilityValue(displayedPercent.map { QuotaFormatter.percentString($0) } ?? "此时刻无采样")
        .accessibilityHint(isFocused ? "再次点按取消聚焦" : "点按聚焦此曲线")
        .accessibilityAddTraits(isFocused ? .isSelected : [])
    }

    private static func nearestPoint(
        in points: [QuotaHistorySheet.SanitizedPoint],
        to date: Date,
        maxGap: TimeInterval
    ) -> QuotaHistorySheet.SanitizedPoint? {
        guard !points.isEmpty else { return nil }
        let target = date.timeIntervalSince1970
        var low = 0
        var high = points.count - 1
        while low < high {
            let mid = (low + high) / 2
            if points[mid].recordedAt.timeIntervalSince1970 < target {
                low = mid + 1
            } else {
                high = mid
            }
        }
        let candidate: QuotaHistorySheet.SanitizedPoint
        if low > 0 {
            let prev = points[low - 1]
            let curr = points[low]
            let prevDiff = abs(prev.recordedAt.timeIntervalSince1970 - target)
            let currDiff = abs(curr.recordedAt.timeIntervalSince1970 - target)
            candidate = prevDiff <= currDiff ? prev : curr
        } else {
            candidate = points[low]
        }
        guard abs(candidate.recordedAt.timeIntervalSince1970 - target) <= maxGap else {
            return nil
        }
        return candidate
    }

    private static func scrubTimeText(_ date: Date) -> String {
        date.formatted(.dateTime.month(.twoDigits).day(.twoDigits).hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
    }
}
