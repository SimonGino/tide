import Charts
import SwiftUI
import TideModels
import UIKit

struct BillPresentationRequest: Identifiable, Equatable {
    let id = UUID()
    let dateKey: String?
    let periodKind: BillPeriodKind
}

struct DailyBillSheet: View {
    @Bindable var store: TideIOSStore
    let initialDateKey: String?
    let initialPeriodKind: BillPeriodKind

    @Environment(\.dismiss) private var dismiss
    @State private var selectedPeriod: BillPeriodKind
    @State private var selectedDateKey: String?
    @State private var cardStyle: BillCardStyle = .receipt
    @State private var receiptBackdrop: ReceiptBackdropStyle = .alpineMist
    @State private var bill: RemoteBillResponse?
    @State private var isLoading = false
    @State private var errorText: String?
    @State private var renderedImage: UIImage?
    @State private var isShowingShareOverlay = false
    @State private var copiedTextSummary = false

    private enum BillCardStyle: String, CaseIterable, Identifiable {
        case receipt = "极简小票"
        case poster = "潮汐海报"
        var id: Self { self }
    }

    init(
        store: TideIOSStore,
        initialDateKey: String? = nil,
        initialPeriodKind: BillPeriodKind = .daily
    ) {
        self.store = store
        self.initialDateKey = initialDateKey
        self.initialPeriodKind = initialPeriodKind
        _selectedPeriod = State(initialValue: initialPeriodKind)
        _selectedDateKey = State(initialValue: initialDateKey)
    }

    var body: some View {
        ZStack {
            NavigationStack {
                ScrollView {
                    VStack(spacing: 16) {
                        controlsBar

                        if let bill {
                            billPreviewStage(bill)

                            shareActionsBar(bill)
                        } else if isLoading {
                            VStack(spacing: 12) {
                                ProgressView()
                                Text("正在生成 AI 算力账单…")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 90)
                        } else {
                            ContentUnavailableView {
                                Label("账单加载失败", systemImage: "doc.text.magnifyingglass")
                            } description: {
                                Text(errorText ?? "请确认 Mac 端 Tide 在线后重试。")
                            } actions: {
                                Button("重试") {
                                    Task { await loadCurrentBill() }
                                }
                                .buttonStyle(.borderedProminent)
                            }
                            .padding(.top, 40)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
                .background(Color(.systemGroupedBackground))
                .navigationTitle("AI 算力账单")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            store.currency = (store.currency == .usd) ? .cny : .usd
                        } label: {
                            Text(store.currency == .usd ? "USD $" : "CNY ¥")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(.thinMaterial, in: Capsule())
                        }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("完成") {
                            dismiss()
                        }
                        .fontWeight(.semibold)
                    }
                }
                .task(id: billFetchKey) {
                    await loadCurrentBill()
                }
                .onChange(of: cardStyle) { _, _ in
                    refreshRenderedImage()
                }
                .onChange(of: receiptBackdrop) { _, _ in
                    refreshRenderedImage()
                }
                .onChange(of: store.currency) { _, _ in
                    refreshRenderedImage()
                }
            }

            if isShowingShareOverlay, let renderedImage {
                ScreenshotShareOverlay(
                    image: renderedImage,
                    shareTitle: bill.map { "Tide · \($0.periodKind == .daily ? "每日 AI 账单" : "每周 AI 账单") (\($0.title))" } ?? "Tide · AI 算力账单",
                    onDismiss: {
                        withAnimation(.easeOut(duration: 0.2)) {
                            isShowingShareOverlay = false
                        }
                    }
                )
                .transition(.opacity)
                .zIndex(10)
            }
        }
        .animation(.spring(response: 0.30, dampingFraction: 0.88), value: isShowingShareOverlay)
        .onAppear {
            store.isPresentingBillSheet = true
        }
        .onDisappear {
            store.isPresentingBillSheet = false
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.userDidTakeScreenshotNotification)) { _ in
            guard !isShowingShareOverlay else { return }
            if renderedImage == nil {
                refreshRenderedImage()
            }
            if renderedImage == nil {
                renderedImage = WindowScreenshotCapture.captureKeyWindow()
            }
            if renderedImage != nil {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                isShowingShareOverlay = true
            }
        }
    }

    private var billFetchKey: String {
        "\(selectedPeriod.rawValue)|\(selectedDateKey ?? "today")"
    }

    // MARK: - Controls

    private var controlsBar: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                quickDateChip(title: "今日", isSelected: selectedPeriod == .daily && selectedDateKey == nil) {
                    selectedPeriod = .daily
                    selectedDateKey = nil
                }
                quickDateChip(title: "昨日", isSelected: selectedPeriod == .daily && selectedDateKey == yesterdayDateKey) {
                    selectedPeriod = .daily
                    selectedDateKey = yesterdayDateKey
                }
                quickDateChip(title: "本周账单", isSelected: selectedPeriod == .weekly) {
                    selectedPeriod = .weekly
                    selectedDateKey = nil
                }
                if let custom = selectedDateKey, custom != yesterdayDateKey, selectedPeriod == .daily {
                    quickDateChip(title: String(custom.suffix(5)), isSelected: true) {}
                }
                Spacer()
            }

            Picker("卡片风格", selection: $cardStyle) {
                ForEach(BillCardStyle.allCases) { style in
                    Text(style.rawValue).tag(style)
                }
            }
            .pickerStyle(.segmented)

            if cardStyle == .receipt {
                HStack(spacing: 8) {
                    Text("底图氛围")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    ForEach(ReceiptBackdropStyle.allCases) { style in
                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                receiptBackdrop = style
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(style.swatchGradient)
                                    .frame(width: 11, height: 11)
                                    .overlay(Circle().strokeBorder(.black.opacity(0.15), lineWidth: 0.5))
                                Text(style.displayName)
                                    .font(.caption.weight(receiptBackdrop == style ? .semibold : .regular))
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(
                                receiptBackdrop == style
                                    ? Color.accentColor.opacity(0.14)
                                    : Color(.secondarySystemGroupedBackground),
                                in: Capsule()
                            )
                            .foregroundStyle(receiptBackdrop == style ? Color.accentColor : Color.primary)
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                }
            }
        }
    }

    private func quickDateChip(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(
                    isSelected ? Color.accentColor : Color(.secondarySystemGroupedBackground),
                    in: Capsule()
                )
                .foregroundStyle(isSelected ? .white : .primary)
        }
        .buttonStyle(.plain)
    }

    private var yesterdayDateKey: String {
        let cal = Calendar.current
        let yesterday = cal.date(byAdding: .day, value: -1, to: cal.startOfDay(for: Date())) ?? Date().addingTimeInterval(-86_400)
        let fmt = DateFormatter()
        fmt.calendar = cal
        fmt.timeZone = cal.timeZone
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "yyyy-MM-dd"
        return fmt.string(from: yesterday)
    }

    // MARK: - Preview & Export Stage

    @ViewBuilder
    private func billPreviewStage(_ bill: RemoteBillResponse) -> some View {
        switch cardStyle {
        case .receipt:
            exportableReceiptComposition(bill)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .shadow(color: .black.opacity(0.14), radius: 14, y: 6)
        case .poster:
            OceanPosterBillCard(
                bill: bill,
                currency: store.currency,
                fxRateCNY: bill.fxRateCNY ?? store.effectiveFXRateCNY
            )
            .shadow(color: .black.opacity(0.22), radius: 16, y: 8)
        }
    }

    private func exportableReceiptComposition(_ bill: RemoteBillResponse) -> some View {
        ZStack {
            ReceiptBackdropView(style: receiptBackdrop)
            ThermalReceiptBillCard(
                bill: bill,
                currency: store.currency,
                fxRateCNY: bill.fxRateCNY ?? store.effectiveFXRateCNY
            )
            .shadow(color: .black.opacity(receiptBackdrop == .cleanPaper ? 0.10 : 0.28), radius: 18, y: 10)
            .padding(.horizontal, 26)
            .padding(.vertical, 34)
        }
    }

    private func shareActionsBar(_ bill: RemoteBillResponse) -> some View {
        HStack(spacing: 12) {
            Button {
                if renderedImage == nil {
                    refreshRenderedImage()
                }
                if renderedImage != nil {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    isShowingShareOverlay = true
                }
            } label: {
                Label("分享 / 保存图片", systemImage: "square.and.arrow.up")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            }
            .buttonStyle(.borderedProminent)

            Button {
                UIPasteboard.general.string = buildTextSummary(for: bill)
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                copiedTextSummary = true
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(1.8))
                    copiedTextSummary = false
                }
            } label: {
                Label(
                    copiedTextSummary ? "已复制文字" : "复制文字版",
                    systemImage: copiedTextSummary ? "checkmark" : "doc.on.doc"
                )
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
            }
            .buttonStyle(.bordered)
        }
    }

    private func loadCurrentBill() async {
        isLoading = true
        errorText = nil
        let loaded = await store.fetchBill(dateKey: selectedDateKey, period: selectedPeriod)
        isLoading = false
        if let loaded {
            bill = loaded
            refreshRenderedImage()
        } else {
            errorText = store.errorMessage ?? "无法获取该日期账单。"
        }
    }

    private func refreshRenderedImage() {
        guard let bill else {
            renderedImage = nil
            return
        }

        let exportView: AnyView
        switch cardStyle {
        case .receipt:
            exportView = AnyView(
                exportableReceiptComposition(bill)
                    .frame(width: 400)
            )
        case .poster:
            exportView = AnyView(
                ZStack {
                    Color(red: 0.04, green: 0.10, blue: 0.18)
                    OceanPosterBillCard(
                        bill: bill,
                        currency: store.currency,
                        fxRateCNY: bill.fxRateCNY ?? store.effectiveFXRateCNY
                    )
                    .padding(18)
                }
                .frame(width: 390)
            )
        }

        let renderer = ImageRenderer(content: exportView)
        renderer.scale = 3.0
        renderedImage = renderer.uiImage
    }

    private func buildTextSummary(for bill: RemoteBillResponse) -> String {
        let fx = bill.fxRateCNY ?? store.effectiveFXRateCNY
        let actual = BillFormatting.groupedCurrency(usd: bill.totals.costUSD, currency: store.currency, fxRateCNY: fx)
        let saved = BillFormatting.groupedCurrency(usd: bill.totals.cacheSavingsUSD, currency: store.currency, fxRateCNY: fx)
        var lines: [String] = [
            "🧾 Tide · \(bill.periodKind == .daily ? "每日 AI 账单" : "每周 AI 账单") (\(bill.title))",
            "• API 总费用：\(actual)（\(BillFormatting.groupedInteger(bill.totals.calls)) 次请求 · 总 Token \(QuotaFormatter.compactTokenString(bill.totals.totalTokens))）"
        ]
        if bill.currentStreakDays > 0 {
            lines.append("• 连续使用：\(bill.currentStreakDays) 天")
        }
        if bill.totals.cacheSavingsUSD > 0.01 {
            lines.append("• Prompt Cache 立省：\(saved)")
        }
        let displayableAgents = bill.agentBreakdowns.filter {
            BillFormatting.isDisplayableCost(usd: $0.totals.costUSD, currency: store.currency, fxRateCNY: fx)
        }
        let summaryAgents = displayableAgents.isEmpty ? bill.agentBreakdowns : displayableAgents
        if !summaryAgents.isEmpty {
            let summary = summaryAgents.prefix(4).map {
                "\($0.name.uppercased()) \(BillFormatting.groupedCurrency(usd: $0.totals.costUSD, currency: store.currency, fxRateCNY: fx))"
            }.joined(separator: " / ")
            lines.append("• Agent 分布：\(summary)")
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - Formatting Helpers

private enum BillFormatting {
    static func displayAmount(usd: Double, currency: CurrencyMode, fxRateCNY: Double?) -> Double {
        (currency == .cny && (fxRateCNY ?? 0) > 0) ? (usd * (fxRateCNY ?? 1.0)) : usd
    }

    /// Returns `true` when the formatted two-decimal value is at least `0.01` (`>= 0.005` before rounding).
    static func isDisplayableCost(usd: Double, currency: CurrencyMode, fxRateCNY: Double?) -> Bool {
        displayAmount(usd: usd, currency: currency, fxRateCNY: fxRateCNY) >= 0.005
    }

    static func groupedCurrency(usd: Double, currency: CurrencyMode, fxRateCNY: Double?) -> String {
        let value = displayAmount(usd: usd, currency: currency, fxRateCNY: fxRateCNY)
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        let digits = formatter.string(from: NSNumber(value: value)) ?? String(format: "%.2f", value)
        return "\(currency.symbol)\(digits)"
    }

    static func groupedInteger(_ value: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }

    static func chineseDateTime(_ date: Date) -> String {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "zh_CN")
        fmt.dateFormat = "yyyy年MM月dd日 HH:mm"
        return fmt.string(from: date)
    }

    static func receiptDateLabel(bill: RemoteBillResponse) -> String {
        if bill.periodKind == .daily {
            return bill.title
        }
        return bill.subtitle
    }
}

// MARK: - Atmospheric Backdrops for Thermal Receipt

enum ReceiptBackdropStyle: String, CaseIterable, Identifiable {
    case alpineMist
    case oceanTide
    case cleanPaper

    var id: Self { self }

    var displayName: String {
        switch self {
        case .alpineMist: "山雾"
        case .oceanTide: "潮汐"
        case .cleanPaper: "纯纸"
        }
    }

    var swatchGradient: LinearGradient {
        switch self {
        case .alpineMist:
            return LinearGradient(
                colors: [Color(red: 0.64, green: 0.70, blue: 0.69), Color(red: 0.16, green: 0.25, blue: 0.24)],
                startPoint: .top,
                endPoint: .bottom
            )
        case .oceanTide:
            return LinearGradient(
                colors: [Color(red: 0.22, green: 0.42, blue: 0.54), Color(red: 0.06, green: 0.15, blue: 0.24)],
                startPoint: .top,
                endPoint: .bottom
            )
        case .cleanPaper:
            return LinearGradient(
                colors: [Color(red: 0.93, green: 0.92, blue: 0.89), Color(red: 0.86, green: 0.85, blue: 0.82)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }
}

private struct ReceiptBackdropView: View {
    let style: ReceiptBackdropStyle

    var body: some View {
        switch style {
        case .alpineMist:
            alpineMistBackdrop
        case .oceanTide:
            oceanTideBackdrop
        case .cleanPaper:
            LinearGradient(
                colors: [
                    Color(red: 0.93, green: 0.925, blue: 0.905),
                    Color(red: 0.885, green: 0.88, blue: 0.86)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }

    /// Procedural moody misty alpine lake landscape inspired by fine-art receipt posters.
    private var alpineMistBackdrop: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            ZStack {
                // Misty sky & lake gradient
                LinearGradient(
                    stops: [
                        .init(color: Color(red: 0.81, green: 0.84, blue: 0.84), location: 0.0),
                        .init(color: Color(red: 0.54, green: 0.61, blue: 0.60), location: 0.28),
                        .init(color: Color(red: 0.20, green: 0.30, blue: 0.28), location: 0.56),
                        .init(color: Color(red: 0.26, green: 0.35, blue: 0.35), location: 0.78),
                        .init(color: Color(red: 0.52, green: 0.58, blue: 0.59), location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )

                // Far misty mountain peak silhouette
                Path { p in
                    p.move(to: CGPoint(x: 0, y: h * 0.26))
                    p.addLine(to: CGPoint(x: w * 0.16, y: h * 0.15))
                    p.addLine(to: CGPoint(x: w * 0.36, y: h * 0.23))
                    p.addLine(to: CGPoint(x: w * 0.68, y: h * 0.11))
                    p.addLine(to: CGPoint(x: w * 0.86, y: h * 0.06))
                    p.addLine(to: CGPoint(x: w, y: h * 0.13))
                    p.addLine(to: CGPoint(x: w, y: h * 0.45))
                    p.addLine(to: CGPoint(x: 0, y: h * 0.45))
                    p.closeSubpath()
                }
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.26, green: 0.32, blue: 0.33).opacity(0.68),
                            Color(red: 0.15, green: 0.22, blue: 0.22).opacity(0.45)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )

                // Mid-ground pine slope left & right
                Path { p in
                    p.move(to: CGPoint(x: 0, y: h * 0.20))
                    p.addLine(to: CGPoint(x: w * 0.22, y: h * 0.32))
                    p.addLine(to: CGPoint(x: w * 0.48, y: h * 0.42))
                    p.addLine(to: CGPoint(x: w * 0.78, y: h * 0.26))
                    p.addLine(to: CGPoint(x: w, y: h * 0.18))
                    p.addLine(to: CGPoint(x: w, y: h * 0.56))
                    p.addLine(to: CGPoint(x: 0, y: h * 0.56))
                    p.closeSubpath()
                }
                .fill(Color(red: 0.11, green: 0.19, blue: 0.16).opacity(0.75))

                // Soft drifting valley mist band
                Ellipse()
                    .fill(
                        RadialGradient(
                            colors: [.white.opacity(0.42), .white.opacity(0.0)],
                            center: .center,
                            startRadius: 10,
                            endRadius: w * 0.65
                        )
                    )
                    .frame(width: w * 1.4, height: h * 0.22)
                    .position(x: w * 0.48, y: h * 0.24)

                // Tranquil lake reflection silhouette in lower half
                Path { p in
                    p.move(to: CGPoint(x: 0, y: h * 0.54))
                    p.addLine(to: CGPoint(x: w, y: h * 0.54))
                    p.addLine(to: CGPoint(x: w, y: h * 0.88))
                    p.addLine(to: CGPoint(x: w * 0.76, y: h * 0.78))
                    p.addLine(to: CGPoint(x: w * 0.46, y: h * 0.64))
                    p.addLine(to: CGPoint(x: w * 0.18, y: h * 0.74))
                    p.addLine(to: CGPoint(x: 0, y: h * 0.84))
                    p.closeSubpath()
                }
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.10, green: 0.18, blue: 0.16).opacity(0.55),
                            Color(red: 0.18, green: 0.26, blue: 0.26).opacity(0.18)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )

                // Subtle water haze sheen at bottom
                LinearGradient(
                    colors: [.clear, Color.white.opacity(0.18)],
                    startPoint: .center,
                    endPoint: .bottom
                )
            }
        }
    }

    private var oceanTideBackdrop: some View {
        ZStack {
            LinearGradient(
                stops: [
                    .init(color: Color(red: 0.14, green: 0.26, blue: 0.36), location: 0.0),
                    .init(color: Color(red: 0.07, green: 0.19, blue: 0.28), location: 0.45),
                    .init(color: Color(red: 0.05, green: 0.12, blue: 0.19), location: 1.0)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            RadialGradient(
                colors: [Color(red: 0.38, green: 0.78, blue: 0.88).opacity(0.24), .clear],
                center: .topTrailing,
                startRadius: 12,
                endRadius: 340
            )
            RadialGradient(
                colors: [Color(red: 0.14, green: 0.56, blue: 0.66).opacity(0.18), .clear],
                center: .bottomLeading,
                startRadius: 10,
                endRadius: 280
            )
        }
    }
}

// MARK: - Style 1: Minimalist Editorial Thermal Receipt

private struct ThermalReceiptBillCard: View {
    let bill: RemoteBillResponse
    let currency: CurrencyMode
    let fxRateCNY: Double?

    private let paperBg = Color(red: 0.984, green: 0.980, blue: 0.968)
    private let inkPrimary = Color(red: 0.10, green: 0.11, blue: 0.13)
    private let inkBody = Color(red: 0.18, green: 0.19, blue: 0.21)
    private let inkMuted = Color(red: 0.46, green: 0.47, blue: 0.49)
    private let inkSubtle = Color(red: 0.56, green: 0.57, blue: 0.59)
    private let saveGreen = Color(red: 0.08, green: 0.52, blue: 0.34)

    private var resolvedAgentBreakdowns: [BillAgentBreakdown] {
        let rawBreakdowns: [BillAgentBreakdown]
        if !bill.agentBreakdowns.isEmpty {
            rawBreakdowns = bill.agentBreakdowns
        } else if !bill.topAgents.isEmpty {
            // Graceful fallback when connected to an older Mac server without agentBreakdowns.
            rawBreakdowns = bill.topAgents.map { agent in
                BillAgentBreakdown(
                    name: agent.name,
                    totals: agent.totals,
                    shareOfCost: agent.shareOfCost,
                    models: []
                )
            }
        } else if !bill.topModels.isEmpty {
            rawBreakdowns = [
                BillAgentBreakdown(
                    name: "ALL AGENTS",
                    totals: bill.totals,
                    shareOfCost: 1.0,
                    models: bill.topModels
                )
            ]
        } else {
            return []
        }

        // Hide $0.00 / ¥0.00 rows when the receipt has real billable spend,
        // while still falling back gracefully on 100%-free/unpriced days.
        let hasBillableSpend = BillFormatting.isDisplayableCost(
            usd: bill.totals.costUSD,
            currency: currency,
            fxRateCNY: fxRateCNY
        )
        guard hasBillableSpend else { return rawBreakdowns }

        let filtered: [BillAgentBreakdown] = rawBreakdowns.compactMap { agent in
            guard BillFormatting.isDisplayableCost(
                usd: agent.totals.costUSD,
                currency: currency,
                fxRateCNY: fxRateCNY
            ) else {
                return nil
            }
            let visibleModels = agent.models.filter {
                BillFormatting.isDisplayableCost(
                    usd: $0.totals.costUSD,
                    currency: currency,
                    fxRateCNY: fxRateCNY
                )
            }
            return BillAgentBreakdown(
                name: agent.name,
                totals: agent.totals,
                shareOfCost: agent.shareOfCost,
                models: visibleModels
            )
        }
        return filtered.isEmpty ? rawBreakdowns : filtered
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Centered Title Header
            VStack(spacing: 4) {
                Text(bill.periodKind == .daily ? "每日 AI 账单" : "每周 AI 账单")
                    .font(.system(size: 22, weight: .bold))
                    .tracking(1.0)
                    .foregroundStyle(inkPrimary)

                Text("经 Tide · Magpie 路由")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(inkMuted)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 4)

            // Date & Issue Metadata
            VStack(spacing: 5) {
                metaRow(label: "日期", value: BillFormatting.receiptDateLabel(bill: bill))
                metaRow(label: "开具", value: BillFormatting.chineseDateTime(bill.generatedAt))
            }

            dashedDivider

            // Hero Total Cost
            VStack(spacing: 5) {
                Text("API 总费用")
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(inkMuted)

                Text(BillFormatting.groupedCurrency(usd: bill.totals.costUSD, currency: currency, fxRateCNY: fxRateCNY))
                    .font(.system(size: 38, weight: .heavy, design: .monospaced))
                    .foregroundStyle(inkPrimary)
                    .minimumScaleFactor(0.65)
                    .lineLimit(1)

                Text("按 API 价格折算 · 非发票")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(inkSubtle)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)

            // Core Metrics Summary
            VStack(spacing: 6) {
                if bill.currentStreakDays > 0 {
                    metaRow(label: "连续使用", value: "\(bill.currentStreakDays) 天")
                }
                metaRow(label: "请求数", value: BillFormatting.groupedInteger(bill.totals.calls))
                metaRow(label: "错误", value: BillFormatting.groupedInteger(bill.totals.errorCalls))
                if let ratio = bill.vsSevenDayRatio, ratio.isFinite, ratio > 0 {
                    metaRow(label: "对比日均", value: String(format: "%.1f×", ratio))
                }
            }

            dashedDivider

            // Hierarchical AGENT / MODEL Breakdown
            VStack(alignment: .leading, spacing: 11) {
                HStack {
                    Text("AGENT / 模型")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(inkMuted)
                    Spacer()
                    Text("费用")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(inkMuted)
                }

                if resolvedAgentBreakdowns.isEmpty {
                    Text("该周期暂无调用记录")
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(inkMuted)
                        .padding(.vertical, 4)
                } else {
                    ForEach(resolvedAgentBreakdowns) { agent in
                        VStack(alignment: .leading, spacing: 6) {
                            // Agent parent row
                            HStack(spacing: 7) {
                                ReceiptBrandIcon(
                                    name: agent.name,
                                    kind: .agent,
                                    size: 13.5,
                                    slotWidth: 15,
                                    tint: inkPrimary
                                )

                                Text(agent.name.uppercased())
                                    .font(.system(size: 12.5, weight: .bold, design: .monospaced))
                                    .foregroundStyle(inkPrimary)
                                    .lineLimit(1)

                                Spacer(minLength: 8)

                                Text(BillFormatting.groupedCurrency(usd: agent.totals.costUSD, currency: currency, fxRateCNY: fxRateCNY))
                                    .font(.system(size: 12.5, weight: .bold, design: .monospaced))
                                    .foregroundStyle(inkPrimary)
                            }

                            // Indented model child rows
                            if !agent.models.isEmpty {
                                VStack(alignment: .leading, spacing: 5) {
                                    ForEach(agent.models) { model in
                                        HStack(spacing: 6) {
                                            ReceiptBrandIcon(
                                                name: model.name,
                                                kind: .model,
                                                size: 11,
                                                slotWidth: 13,
                                                tint: inkBody.opacity(0.88)
                                            )

                                            Text(model.name.uppercased())
                                                .font(.system(size: 11.5, weight: .regular, design: .monospaced))
                                                .foregroundStyle(inkBody)
                                                .lineLimit(1)
                                                .truncationMode(.middle)

                                            Spacer(minLength: 8)

                                            Text(BillFormatting.groupedCurrency(usd: model.totals.costUSD, currency: currency, fxRateCNY: fxRateCNY))
                                                .font(.system(size: 11.5, weight: .regular, design: .monospaced))
                                                .foregroundStyle(inkBody)
                                        }
                                        .padding(.leading, 18)
                                    }
                                }
                            }
                        }
                    }
                }
            }

            dashedDivider

            // Token & Cache Totals
            VStack(alignment: .leading, spacing: 6) {
                metaRow(label: "TOKEN 总量", value: QuotaFormatter.compactTokenString(bill.totals.totalTokens))
                metaRow(label: "输入", value: QuotaFormatter.compactTokenString(bill.totals.inputTokens))
                metaRow(label: "输出", value: QuotaFormatter.compactTokenString(bill.totals.outputTokens))
                if let hitRate = bill.totals.cacheHitRate {
                    metaRow(label: "缓存命中率", value: "\(Int((hitRate * 100).rounded()))%")
                }
                if bill.totals.cacheSavingsUSD > 0.01 {
                    HStack {
                        Text("缓存立省")
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(inkMuted)
                        Spacer()
                        Text("-" + BillFormatting.groupedCurrency(usd: bill.totals.cacheSavingsUSD, currency: currency, fxRateCNY: fxRateCNY))
                            .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(saveGreen)
                    }
                }
                if bill.unpricedCalls > 0 {
                    Text("\(BillFormatting.groupedInteger(bill.unpricedCalls)) 次请求没有价格")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(inkSubtle)
                        .padding(.top, 2)
                }
            }

            dashedDivider

            // Editorial Footer
            VStack(spacing: 4) {
                Text("Tide · 本地 AI 配额与算力账单")
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(inkMuted)
                Text("在 Mac 与 iPhone 上统计每个 Agent 的 AI 用量")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(inkSubtle)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 2)
            .padding(.bottom, 12)
        }
        .padding(.horizontal, 22)
        .padding(.top, 22)
        .padding(.bottom, 14)
        .background(paperBg)
        .clipShape(ReceiptSerratedShape(toothWidth: 10, toothHeight: 5))
    }

    private var dashedDivider: some View {
        LineDivider()
            .stroke(style: StrokeStyle(lineWidth: 0.9, dash: [3.5, 3]))
            .foregroundStyle(inkPrimary.opacity(0.22))
            .frame(height: 1)
    }

    private func metaRow(label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(inkMuted)
            Spacer()
            Text(value)
                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                .foregroundStyle(inkBody)
        }
    }
}

private struct LineDivider: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: 0, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        return path
    }
}

/// Thermal receipt paper shape with crisp straight top/sides and a sawtooth torn bottom edge.
private struct ReceiptSerratedShape: Shape {
    let toothWidth: CGFloat
    let toothHeight: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - toothHeight))

        let count = max(1, Int(floor(rect.width / toothWidth)))
        let actualWidth = rect.width / CGFloat(count)

        var x = rect.maxX
        for _ in 0..<count {
            let midX = x - actualWidth / 2
            let nextX = x - actualWidth
            path.addLine(to: CGPoint(x: midX, y: rect.maxY))
            path.addLine(to: CGPoint(x: nextX, y: rect.maxY - toothHeight))
            x = nextX
        }

        path.closeSubpath()
        return path
    }
}

// MARK: - Style 2: Ocean Poster Bill Card

private struct OceanPosterBillCard: View {
    let bill: RemoteBillResponse
    let currency: CurrencyMode
    let fxRateCNY: Double?

    var body: some View {
        let scale = (currency == .cny) ? (fxRateCNY ?? 1.0) : 1.0

        VStack(alignment: .leading, spacing: 16) {
            // Top Header & Persona Pill
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("TIDE · \(bill.periodKind == .daily ? "DAILY BILL" : "WEEKLY REPORT")")
                        .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                        .tracking(1.4)
                        .foregroundStyle(Color(red: 0.56, green: 0.88, blue: 0.96))
                    Text(bill.title)
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    Text(bill.subtitle)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.72))
                }
                Spacer()
                HStack(spacing: 5) {
                    Text(bill.personaEmoji)
                    Text(bill.personaTitle)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(.white.opacity(0.14), in: Capsule())
            }

            // Hero Spend + Cache Savings
            VStack(alignment: .leading, spacing: 8) {
                Text(BillFormatting.groupedCurrency(usd: bill.totals.costUSD, currency: currency, fxRateCNY: fxRateCNY))
                    .font(.system(size: 40, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
                    .monospacedDigit()

                HStack(spacing: 10) {
                    Label("总 Token \(QuotaFormatter.compactTokenString(bill.totals.totalTokens))", systemImage: "cpu")
                    Label("\(BillFormatting.groupedInteger(bill.totals.calls)) 次调用", systemImage: "bolt.fill")
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(.white.opacity(0.84))
                .monospacedDigit()

                if bill.totals.cacheSavingsUSD > 0.01 {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkles")
                        Text("Prompt Cache 已省 \(BillFormatting.groupedCurrency(usd: bill.totals.cacheSavingsUSD, currency: currency, fxRateCNY: fxRateCNY))")
                            .fontWeight(.semibold)
                        if let rate = bill.totals.cacheSavingsRate {
                            Text("(\(QuotaFormatter.percentString(rate * 100)))")
                                .opacity(0.85)
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(Color(red: 0.55, green: 0.98, blue: 0.78))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color(red: 0.14, green: 0.72, blue: 0.50).opacity(0.24), in: Capsule())
                }
            }

            // Mini Burn Chart
            if !bill.series.isEmpty {
                let isHourly = bill.periodKind == .daily
                let labelLookup = TideChartAxis.labelLookup(for: bill.series)
                let ticks = TideChartAxis.tickDates(for: bill.series, isHourly: isHourly, maxDailyTicks: 5)

                VStack(alignment: .leading, spacing: 6) {
                    Text(isHourly ? "24h 算力波形" : "7 日算力走势")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.7))

                    Chart(bill.series) { bucket in
                        BarMark(
                            x: .value("时间", bucket.bucketStart, unit: isHourly ? .hour : .day),
                            y: .value("费用", bucket.totals.costUSD * scale)
                        )
                        .foregroundStyle(
                            LinearGradient(
                                colors: [Color(red: 0.42, green: 0.90, blue: 0.98), Color(red: 0.22, green: 0.62, blue: 0.95)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .cornerRadius(3)
                    }
                    .chartXAxis {
                        if isHourly {
                            AxisMarks(values: ticks) { value in
                                AxisValueLabel {
                                    if let date = value.as(Date.self) {
                                        Text(TideChartAxis.labelText(for: date, lookup: labelLookup, isHourly: true))
                                            .foregroundStyle(.white.opacity(0.65))
                                            .font(.system(size: 9))
                                    }
                                }
                            }
                        } else {
                            AxisMarks(values: .stride(by: .day, count: 1)) { value in
                                AxisValueLabel(centered: true) {
                                    if let date = value.as(Date.self) {
                                        Text(TideChartAxis.labelText(for: date, lookup: labelLookup, isHourly: false))
                                            .foregroundStyle(.white.opacity(0.65))
                                            .font(.system(size: 9))
                                    }
                                }
                            }
                        }
                    }
                    .chartYAxis(.hidden)
                    .frame(height: 82)
                }
                .padding(12)
                .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }

            // Model Proportion Stacked Bar + Legend
            let visibleTopModels: [BreakdownItem] = {
                let filtered = bill.topModels.filter {
                    BillFormatting.isDisplayableCost(usd: $0.totals.costUSD, currency: currency, fxRateCNY: fxRateCNY)
                }
                return filtered.isEmpty ? bill.topModels : filtered
            }()
            if !visibleTopModels.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    GeometryReader { geo in
                        HStack(spacing: 2) {
                            ForEach(visibleTopModels.prefix(4)) { model in
                                let w = max(6, geo.size.width * CGFloat(max(0, model.shareOfCost)))
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(TideIOSStyle.modelColor(model.name))
                                    .frame(width: w)
                            }
                        }
                    }
                    .frame(height: 8)

                    VStack(spacing: 5) {
                        ForEach(visibleTopModels.prefix(4)) { model in
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(TideIOSStyle.modelColor(model.name))
                                    .frame(width: 7, height: 7)
                                Text(model.name)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                Spacer()
                                Text(QuotaFormatter.percentString(model.shareOfCost * 100))
                                    .font(.caption2)
                                    .foregroundStyle(.white.opacity(0.7))
                                Text(BillFormatting.groupedCurrency(usd: model.totals.costUSD, currency: currency, fxRateCNY: fxRateCNY))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .monospacedDigit()
                            }
                        }
                    }
                }
            }

            // Fun Facts Row
            if !bill.funFacts.isEmpty {
                HStack(spacing: 8) {
                    ForEach(bill.funFacts.prefix(3)) { fact in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(fact.label)
                                .font(.system(size: 9.5))
                                .foregroundStyle(.white.opacity(0.65))
                            Text(fact.value)
                                .font(.system(size: 11.5, weight: .bold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }
            }

            // Footer
            HStack {
                Text("“\(bill.personaTagline)”")
                    .font(.caption2.italic())
                    .foregroundStyle(.white.opacity(0.72))
                    .lineLimit(1)
                Spacer()
                Text("TIDE")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .tracking(2)
                    .foregroundStyle(.white.opacity(0.55))
            }
        }
        .padding(20)
        .background(
            ZStack {
                LinearGradient(
                    colors: [
                        Color(red: 0.05, green: 0.14, blue: 0.25),
                        Color(red: 0.08, green: 0.28, blue: 0.42),
                        Color(red: 0.09, green: 0.40, blue: 0.49)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                RadialGradient(
                    colors: [Color(red: 0.32, green: 0.85, blue: 0.96).opacity(0.24), .clear],
                    center: .topTrailing,
                    startRadius: 10,
                    endRadius: 240
                )
            }
        )
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(.white.opacity(0.16), lineWidth: 1)
        )
    }
}
