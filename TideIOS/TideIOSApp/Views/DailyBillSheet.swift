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
    @State private var bill: RemoteBillResponse?
    @State private var isLoading = false
    @State private var errorText: String?
    @State private var renderedPNGData: Data?
    @State private var copiedTextSummary = false

    private enum BillCardStyle: String, CaseIterable, Identifiable {
        case receipt = "小票风"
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
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    controlsBar

                    if let bill {
                        billCardContent(bill)
                            .shadow(color: .black.opacity(cardStyle == .receipt ? 0.10 : 0.22), radius: 16, y: 8)
                            .padding(.vertical, 4)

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
            .onChange(of: store.currency) { _, _ in
                refreshRenderedImage()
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
                quickDateChip(title: "本周战报", isSelected: selectedPeriod == .weekly) {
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

    // MARK: - Card Rendering & Sharing

    @ViewBuilder
    private func billCardContent(_ bill: RemoteBillResponse) -> some View {
        switch cardStyle {
        case .receipt:
            ThermalReceiptBillCard(
                bill: bill,
                currency: store.currency,
                fxRateCNY: bill.fxRateCNY ?? store.effectiveFXRateCNY
            )
        case .poster:
            OceanPosterBillCard(
                bill: bill,
                currency: store.currency,
                fxRateCNY: bill.fxRateCNY ?? store.effectiveFXRateCNY
            )
        }
    }

    private func shareActionsBar(_ bill: RemoteBillResponse) -> some View {
        HStack(spacing: 12) {
            if let pngData = renderedPNGData {
                let shareItem = RenderedBillPNG(data: pngData, filename: "\(bill.receiptNumber).png")
                ShareLink(
                    item: shareItem,
                    preview: SharePreview("Tide · \(bill.title)", image: shareItem.previewImage)
                ) {
                    Label("分享 / 保存图片", systemImage: "square.and.arrow.up")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent)
            } else {
                Button {
                    refreshRenderedImage()
                } label: {
                    Label("生成分享图片", systemImage: "photo")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent)
            }

            Button {
                UIPasteboard.general.string = buildTextSummary(for: bill)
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
            renderedPNGData = nil
            return
        }
        let exportView = ZStack {
            (cardStyle == .receipt ? Color(red: 0.92, green: 0.91, blue: 0.88) : Color(red: 0.04, green: 0.10, blue: 0.18))
            billCardContent(bill)
                .padding(18)
        }
        .frame(width: 390)

        let renderer = ImageRenderer(content: exportView)
        renderer.scale = 3.0
        if let uiImage = renderer.uiImage {
            renderedPNGData = uiImage.pngData()
        }
    }

    private func buildTextSummary(for bill: RemoteBillResponse) -> String {
        let fx = bill.fxRateCNY ?? store.effectiveFXRateCNY
        let actual = TideIOSStyle.currencyText(usd: bill.totals.costUSD, currency: store.currency, fxRateCNY: fx)
        let uncached = TideIOSStyle.currencyText(usd: bill.totals.uncachedCostUSD, currency: store.currency, fxRateCNY: fx)
        let saved = TideIOSStyle.currencyText(usd: bill.totals.cacheSavingsUSD, currency: store.currency, fxRateCNY: fx)
        var lines: [String] = [
            "🌊 Tide · \(bill.title) (\(bill.receiptNumber))",
            "\(bill.personaEmoji) \(bill.personaTitle) — \(bill.personaTagline)",
            "• 等价实烧：\(actual)（\(bill.totals.calls) 次 · 总 Token \(QuotaFormatter.compactTokenString(bill.totals.totalTokens))）"
        ]
        if bill.totals.cacheSavingsUSD > 0.01 {
            lines.append("• Prompt Cache 省下：\(saved)（原价 \(uncached)）")
        }
        if !bill.topModels.isEmpty {
            let topM = bill.topModels.prefix(3).map {
                "\($0.name) \(QuotaFormatter.percentString($0.shareOfCost * 100))"
            }.joined(separator: " / ")
            lines.append("• 主力模型：\(topM)")
        }
        if !bill.funFacts.isEmpty {
            lines.append("• 亮点：" + bill.funFacts.map { "\($0.label) \($0.value)" }.joined(separator: " · "))
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - Transferable PNG Wrapper

private struct RenderedBillPNG: Transferable {
    let data: Data
    let filename: String

    var previewImage: Image {
        if let uiImage = UIImage(data: data) {
            return Image(uiImage: uiImage)
        }
        return Image(systemName: "doc.text.image")
    }

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { item in
            item.data
        }
    }
}

// MARK: - Style 1: Thermal Receipt Bill Card

private struct ThermalReceiptBillCard: View {
    let bill: RemoteBillResponse
    let currency: CurrencyMode
    let fxRateCNY: Double?

    private let paperBg = Color(red: 0.985, green: 0.976, blue: 0.955)
    private let inkPrimary = Color(red: 0.11, green: 0.13, blue: 0.16)
    private let inkSecondary = Color(red: 0.42, green: 0.44, blue: 0.48)
    private let accentTeal = Color(red: 0.08, green: 0.46, blue: 0.58)
    private let saveGreen = Color(red: 0.09, green: 0.56, blue: 0.36)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Header
            VStack(spacing: 4) {
                HStack {
                    Text("TIDE · AI COMPUTE RECEIPT")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .tracking(1.4)
                        .foregroundStyle(accentTeal)
                    Spacer()
                    Text("#\(bill.receiptNumber)")
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(inkSecondary)
                }

                HStack(alignment: .firstTextBaseline) {
                    Text(bill.title)
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                        .foregroundStyle(inkPrimary)
                    Spacer()
                    Text(bill.subtitle)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(inkSecondary)
                }
            }

            // Persona Stamp
            HStack(spacing: 10) {
                Text(bill.personaEmoji)
                    .font(.system(size: 26))
                VStack(alignment: .leading, spacing: 2) {
                    Text(bill.personaTitle)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(inkPrimary)
                    Text(bill.personaTagline)
                        .font(.system(size: 11.5))
                        .foregroundStyle(inkSecondary)
                }
                Spacer()
                if let ratio = TideIOSStyle.ratioBadgeText(bill.vsSevenDayRatio) {
                    Text(ratio)
                        .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(accentTeal.opacity(0.12), in: Capsule())
                        .foregroundStyle(accentTeal)
                }
            }
            .padding(11)
            .background(Color.black.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            dashedDivider

            // Itemized Model Consumption
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("模型明细")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundStyle(inkSecondary)
                    Spacer()
                    Text("调用 · 等价金额")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(inkSecondary)
                }

                if bill.topModels.isEmpty {
                    Text("该周期暂无模型调用记录")
                        .font(.system(size: 12))
                        .foregroundStyle(inkSecondary)
                        .padding(.vertical, 4)
                } else {
                    ForEach(bill.topModels.prefix(5)) { model in
                        HStack(spacing: 7) {
                            Circle()
                                .fill(TideIOSStyle.modelColor(model.name))
                                .frame(width: 7, height: 7)
                            Text(model.name)
                                .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(inkPrimary)
                                .lineLimit(1)
                            Spacer()
                            Text("\(model.totals.calls)×")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(inkSecondary)
                            Text(TideIOSStyle.currencyText(usd: model.totals.costUSD, currency: currency, fxRateCNY: fxRateCNY))
                                .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(inkPrimary)
                                .frame(minWidth: 68, alignment: .trailing)
                        }
                    }
                }
            }

            dashedDivider

            // Pricing Summary + Prompt Cache Discount!
            VStack(spacing: 7) {
                receiptRow(
                    label: "总 Token 吞吐",
                    value: "\(QuotaFormatter.compactTokenString(bill.totals.totalTokens)) (\(bill.totals.calls) 次)",
                    valueColor: inkPrimary
                )

                if bill.totals.cacheSavingsUSD > 0.01 {
                    receiptRow(
                        label: "无缓存原价估算",
                        value: TideIOSStyle.currencyText(usd: bill.totals.uncachedCostUSD, currency: currency, fxRateCNY: fxRateCNY),
                        valueColor: inkSecondary,
                        strikethrough: true
                    )
                    let hitText = bill.totals.cacheHitRate.map { " (\((QuotaFormatter.percentString($0 * 100))) 命中)" } ?? ""
                    receiptRow(
                        label: "Prompt Cache 立省\(hitText)",
                        value: "-" + TideIOSStyle.currencyText(usd: bill.totals.cacheSavingsUSD, currency: currency, fxRateCNY: fxRateCNY),
                        valueColor: saveGreen,
                        boldValue: true
                    )
                }

                Rectangle()
                    .fill(inkPrimary.opacity(0.15))
                    .frame(height: 1)
                    .padding(.vertical, 2)

                HStack(alignment: .firstTextBaseline) {
                    Text("等价实烧 TOTAL")
                        .font(.system(size: 13, weight: .bold, design: .monospaced))
                        .foregroundStyle(inkPrimary)
                    Spacer()
                    Text(TideIOSStyle.currencyText(usd: bill.totals.costUSD, currency: currency, fxRateCNY: fxRateCNY))
                        .font(.system(size: 28, weight: .heavy, design: .rounded))
                        .foregroundStyle(inkPrimary)
                        .monospacedDigit()
                }
            }

            // Agent Mix & Top Session
            if !bill.topAgents.isEmpty || bill.topSession != nil {
                dashedDivider

                VStack(alignment: .leading, spacing: 7) {
                    if !bill.topAgents.isEmpty {
                        HStack(spacing: 6) {
                            Text("主力工具")
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .foregroundStyle(inkSecondary)
                            Spacer()
                            HStack(spacing: 6) {
                                ForEach(bill.topAgents.prefix(3)) { agent in
                                    let aColor = TideIOSStyle.agentColor(agent.name)
                                    Text("\(agent.name) \(QuotaFormatter.percentString(agent.shareOfCost * 100))")
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(aColor.opacity(0.14), in: Capsule())
                                        .foregroundStyle(aColor)
                                }
                            }
                        }
                    }

                    if let session = bill.topSession {
                        HStack {
                            Text("最烧单次会话")
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .foregroundStyle(inkSecondary)
                            Spacer()
                            Text("[\(session.agent)] \(session.primaryModel) · \(TideIOSStyle.currencyText(usd: session.totals.costUSD, currency: currency, fxRateCNY: fxRateCNY))")
                                .font(.system(size: 11, weight: .medium, design: .monospaced))
                                .foregroundStyle(inkPrimary)
                                .lineLimit(1)
                        }
                    }
                }
            }

            // Fun Facts
            if !bill.funFacts.isEmpty {
                dashedDivider
                HStack(spacing: 8) {
                    ForEach(bill.funFacts.prefix(3)) { fact in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(fact.label)
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(inkSecondary)
                            Text(fact.value)
                                .font(.system(size: 11.5, weight: .bold))
                                .foregroundStyle(inkPrimary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.black.opacity(0.035), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }
            }

            // Barcode Footer
            VStack(spacing: 6) {
                ReceiptBarcodeView(seed: bill.receiptNumber, color: inkPrimary.opacity(0.75))
                    .frame(height: 30)
                    .padding(.top, 4)

                HStack {
                    Text("POWERED BY TIDE")
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .tracking(1.6)
                    Spacer()
                    Text("VERIFIED LOCAL TELEMETRY")
                        .font(.system(size: 9, design: .monospaced))
                }
                .foregroundStyle(inkSecondary)
            }
        }
        .padding(20)
        .background(paperBg)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.black.opacity(0.07), lineWidth: 1)
        )
    }

    private var dashedDivider: some View {
        LineDivider()
            .stroke(style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            .foregroundStyle(inkPrimary.opacity(0.18))
            .frame(height: 1)
    }

    private func receiptRow(
        label: String,
        value: String,
        valueColor: Color,
        strikethrough: Bool = false,
        boldValue: Bool = false
    ) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(inkSecondary)
            Spacer()
            Text(value)
                .font(.system(size: 12, weight: boldValue ? .bold : .medium, design: .monospaced))
                .foregroundStyle(valueColor)
                .strikethrough(strikethrough, color: valueColor)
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

private struct ReceiptBarcodeView: View {
    let seed: String
    let color: Color

    var body: some View {
        GeometryReader { geo in
            let bars = generateWidths()
            let totalUnits = bars.reduce(0, +)
            let unitWidth = geo.size.width / max(1, CGFloat(totalUnits))
            HStack(spacing: 0) {
                ForEach(Array(bars.enumerated()), id: \.offset) { index, units in
                    Rectangle()
                        .fill(index % 2 == 0 ? color : .clear)
                        .frame(width: max(1, unitWidth * CGFloat(units)))
                }
            }
        }
    }

    private func generateWidths() -> [Int] {
        var hash: UInt64 = 1469598103934665603
        for b in seed.utf8 {
            hash ^= UInt64(b)
            hash = hash &* 1099511628211
        }
        var widths: [Int] = []
        for i in 0..<64 {
            let nibble = Int((hash >> ((i % 16) * 4)) & 0x3)
            widths.append(1 + (nibble % 3))
            if i % 7 == 0 {
                hash = hash &* 6364136223846793005 &+ 1
            }
        }
        return widths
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
                Text(TideIOSStyle.currencyText(usd: bill.totals.costUSD, currency: currency, fxRateCNY: fxRateCNY))
                    .font(.system(size: 40, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
                    .monospacedDigit()

                HStack(spacing: 10) {
                    Label("总 Token \(QuotaFormatter.compactTokenString(bill.totals.totalTokens))", systemImage: "cpu")
                    Label("\(bill.totals.calls) 次调用", systemImage: "bolt.fill")
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(.white.opacity(0.84))
                .monospacedDigit()

                if bill.totals.cacheSavingsUSD > 0.01 {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkles")
                        Text("Prompt Cache 已省 \(TideIOSStyle.currencyText(usd: bill.totals.cacheSavingsUSD, currency: currency, fxRateCNY: fxRateCNY))")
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
                VStack(alignment: .leading, spacing: 6) {
                    Text(bill.periodKind == .daily ? "24h 算力波形" : "7 日算力走势")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.7))

                    Chart(bill.series) { bucket in
                        BarMark(
                            x: .value("时间", bucket.label),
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
                        if bill.periodKind == .daily {
                            AxisMarks(values: ["00:00", "06:00", "12:00", "18:00", "23:00"]) { _ in
                                AxisValueLabel()
                                    .foregroundStyle(.white.opacity(0.65))
                                    .font(.system(size: 9))
                            }
                        } else {
                            AxisMarks { _ in
                                AxisValueLabel()
                                    .foregroundStyle(.white.opacity(0.65))
                                    .font(.system(size: 9))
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
            if !bill.topModels.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    GeometryReader { geo in
                        HStack(spacing: 2) {
                            ForEach(bill.topModels.prefix(4)) { model in
                                let w = max(6, geo.size.width * CGFloat(max(0, model.shareOfCost)))
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(TideIOSStyle.modelColor(model.name))
                                    .frame(width: w)
                            }
                        }
                    }
                    .frame(height: 8)

                    VStack(spacing: 5) {
                        ForEach(bill.topModels.prefix(4)) { model in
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
                                Text(TideIOSStyle.currencyText(usd: model.totals.costUSD, currency: currency, fxRateCNY: fxRateCNY))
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
