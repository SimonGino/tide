import SwiftUI
import TideModels

enum TideIOSStyle {
    /// Calm oceanic slate-teal accent (#5E8B97) shared across routing stage, privacy toggles and calm highlights.
    static let tideAccent = Color(red: 0.369, green: 0.545, blue: 0.592)

    static func providerColor(_ provider: ProviderID) -> Color {
        switch provider {
        case .claude:
            return Color(red: 0.85, green: 0.47, blue: 0.34) // Warm Claude terracotta
        case .antigravity:
            return Color(red: 0.26, green: 0.52, blue: 0.96) // Google blue
        case .codex:
            return Color(red: 0.10, green: 0.67, blue: 0.54) // Emerald green
        }
    }

    static func providerAssetName(_ provider: ProviderID) -> String {
        switch provider {
        case .claude:
            return "brand-claude"
        case .antigravity:
            return "brand-antigravity"
        case .codex:
            return "brand-codex"
        }
    }

    static func severityColor(_ severity: QuotaSeverity) -> Color {
        switch severity {
        case .normal:
            return .green
        case .warning:
            return .orange
        case .low:
            return .red
        }
    }

    static func remainingBarColor(remainingPercent: Double, lowThreshold: Double = 15.0) -> Color {
        if remainingPercent <= lowThreshold {
            return .red
        }
        if remainingPercent <= max(lowThreshold + 15.0, 30.0) {
            return .orange
        }
        return .green
    }

    static func currencyText(usd: Double, currency: CurrencyMode, fxRateCNY: Double?) -> String {
        QuotaFormatter.currencyString(usd: usd, currency: currency, fxRateCNY: fxRateCNY)
    }

    static func balanceText(amount: Double, currencyCode: String) -> String {
        let symbol = currencyCode.uppercased() == "CNY" ? "¥" : "$"
        if abs(amount) >= 100 {
            return String(format: "%@%.1f", symbol, amount)
        }
        return String(format: "%@%.2f", symbol, amount)
    }

    static func ratioBadgeText(_ ratio: Double?) -> String? {
        guard let ratio, ratio.isFinite, ratio > 0 else { return nil }
        return String(format: "%.1fx 平时", ratio)
    }

    // MARK: - Distinct Category Palettes (Agent / Model / Channel)

    private static let fallbackPalette: [Color] = [
        Color(red: 0.22, green: 0.56, blue: 0.94), // Ocean Blue
        Color(red: 0.87, green: 0.45, blue: 0.30), // Terracotta
        Color(red: 0.14, green: 0.68, blue: 0.52), // Emerald
        Color(red: 0.56, green: 0.40, blue: 0.92), // Violet
        Color(red: 0.94, green: 0.62, blue: 0.16), // Amber
        Color(red: 0.88, green: 0.34, blue: 0.56), // Rose
        Color(red: 0.12, green: 0.67, blue: 0.78), // Cyan
        Color(red: 0.36, green: 0.46, blue: 0.92), // Indigo
        Color(red: 0.46, green: 0.72, blue: 0.24), // Leaf Green
        Color(red: 0.82, green: 0.38, blue: 0.76)  // Orchid
    ]

    static func agentColor(_ raw: String) -> Color {
        let lower = raw.lowercased()
        if lower.contains("claude") { return Color(red: 0.86, green: 0.45, blue: 0.31) }
        if lower == "pi" || lower.hasPrefix("pi-") { return Color(red: 0.10, green: 0.65, blue: 0.78) }
        if lower.contains("codex") { return Color(red: 0.12, green: 0.68, blue: 0.50) }
        if lower.contains("alma") { return Color(red: 0.55, green: 0.38, blue: 0.92) }
        if lower.contains("cherry") { return Color(red: 0.90, green: 0.32, blue: 0.52) }
        if lower.contains("agy") { return Color(red: 0.24, green: 0.52, blue: 0.96) }
        if lower.contains("t3") { return Color(red: 0.35, green: 0.44, blue: 0.92) }
        if lower.contains("memory") { return Color(red: 0.92, green: 0.62, blue: 0.18) }
        return deterministicColor(for: "agent:\(lower)")
    }

    static func modelColor(_ raw: String) -> Color {
        let lower = raw.lowercased()
        if lower.contains("claude") {
            if lower.contains("opus") { return Color(red: 0.86, green: 0.42, blue: 0.28) }
            if lower.contains("sonnet") { return Color(red: 0.92, green: 0.56, blue: 0.34) }
            return Color(red: 0.94, green: 0.68, blue: 0.44)
        }
        if lower.contains("gemini") {
            if lower.contains("neon") || lower.contains("pro") { return Color(red: 0.22, green: 0.52, blue: 0.96) }
            return Color(red: 0.18, green: 0.68, blue: 0.88)
        }
        if lower.contains("gpt") || lower.contains("o3") || lower.contains("o4") {
            if lower.contains("6.3") { return Color(red: 0.08, green: 0.62, blue: 0.48) }
            return Color(red: 0.18, green: 0.74, blue: 0.56)
        }
        if lower.contains("minimax") { return Color(red: 0.62, green: 0.38, blue: 0.92) }
        if lower.contains("deepseek") { return Color(red: 0.34, green: 0.44, blue: 0.92) }
        if lower.contains("qwen") { return Color(red: 0.94, green: 0.58, blue: 0.16) }
        if lower.contains("glm") { return Color(red: 0.12, green: 0.68, blue: 0.72) }
        if lower.contains("kimi") || lower.contains("moonshot") { return Color(red: 0.88, green: 0.34, blue: 0.58) }
        if lower.contains("未匹配") || lower == "unknown" { return Color(.systemGray) }
        return deterministicColor(for: "model:\(lower)")
    }

    static func channelColor(_ raw: String) -> Color {
        let lower = raw.lowercased()
        if lower == "路由拦截" || lower == "unknown" { return Color(.systemGray) }
        if lower.contains("claude") { return Color(red: 0.86, green: 0.45, blue: 0.31) }
        if lower.contains("agy") || lower.contains("google") { return Color(red: 0.24, green: 0.52, blue: 0.96) }
        if lower.contains("codex") || lower.contains("openai") || lower.contains("chatgpt") { return Color(red: 0.12, green: 0.68, blue: 0.50) }
        if lower.contains("speedbear") { return Color(red: 0.94, green: 0.56, blue: 0.16) }
        if lower.contains("paratera") { return Color(red: 0.46, green: 0.38, blue: 0.92) }
        if lower.contains("ziying") { return Color(red: 0.86, green: 0.34, blue: 0.58) }
        if lower.contains("qwen") { return Color(red: 0.90, green: 0.66, blue: 0.14) }
        if lower.contains("moonshot") { return Color(red: 0.10, green: 0.68, blue: 0.78) }
        return deterministicColor(for: "channel:\(lower)")
    }

    private static func deterministicColor(for key: String) -> Color {
        var hash: UInt64 = 5381
        for b in key.utf8 {
            hash = ((hash &<< 5) &+ hash) &+ UInt64(b)
        }
        return fallbackPalette[Int(hash % UInt64(fallbackPalette.count))]
    }
}

enum TideChartAxis {
    /// Picks uniform-interval bucket start dates so every grid band and label has equal spacing without right-edge collision.
    static func tickDates(for buckets: [TimeBucketUsage], isHourly: Bool, maxDailyTicks: Int = 5) -> [Date] {
        guard !buckets.isEmpty else { return [] }
        if isHourly {
            let targetIndices = [0, 6, 12, 18].filter { $0 < buckets.count }
            if targetIndices.count >= 2 {
                return targetIndices.map { buckets[$0].bucketStart }
            }
            return buckets.map(\.bucketStart)
        }
        guard buckets.count > maxDailyTicks, maxDailyTicks >= 2 else {
            return buckets.map(\.bucketStart)
        }
        let step = max(1, Int(ceil(Double(buckets.count) / Double(maxDailyTicks))))
        let minTrailingBuckets = max(2, (step + 1) / 2)
        return stride(from: 0, to: buckets.count, by: step)
            .filter { buckets.count - $0 >= minTrailingBuckets }
            .map { buckets[$0].bucketStart }
    }

    static func labelLookup(for buckets: [TimeBucketUsage]) -> [Date: String] {
        Dictionary(buckets.map { ($0.bucketStart, $0.label) }, uniquingKeysWith: { first, _ in first })
    }

    static func labelText(for date: Date, lookup: [Date: String], isHourly: Bool) -> String {
        if let exact = lookup[date] {
            return exact
        }
        let cal = Calendar.current
        if isHourly {
            return String(format: "%02d:00", cal.component(.hour, from: date))
        }
        let comps = cal.dateComponents([.month, .day], from: date)
        return String(format: "%02d-%02d", comps.month ?? 0, comps.day ?? 0)
    }
}
