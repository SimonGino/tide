import Foundation

public enum QuotaFormatter {
    /// Formats a remaining percentage for tabular display (e.g. `9%`, `100%`).
    public static func percentString(_ percent: Double) -> String {
        guard percent.isFinite else { return "--" }
        let rounded = Int(min(100, max(0, percent)).rounded())
        return "\(rounded)%"
    }

    /// Formats remaining duration until `resetsAt` into compact Clam-style units (`57m`, `1h 8m`, `2d 14h`).
    public static func resetCountdown(from now: Date, to resetsAt: Date?) -> String? {
        guard let resetsAt else { return nil }
        let seconds = Int(resetsAt.timeIntervalSince(now))
        if seconds <= 0 {
            return "即将重置"
        }
        let totalMinutes = (seconds + 59) / 60
        if totalMinutes < 60 {
            return "\(totalMinutes)m"
        }
        let totalHours = totalMinutes / 60
        let remMinutes = totalMinutes % 60
        if totalHours < 24 {
            return remMinutes > 0 ? "\(totalHours)h \(remMinutes)m" : "\(totalHours)h"
        }
        let days = totalHours / 24
        let remHours = totalHours % 24
        return remHours > 0 ? "\(days)d \(remHours)h" : "\(days)d"
    }

    public static func relativeUpdatedString(from fetchedAt: Date?, now: Date) -> String {
        guard let fetchedAt else { return "未刷新" }
        let elapsed = max(0, Int(now.timeIntervalSince(fetchedAt)))
        if elapsed < 45 {
            return "刚刚更新"
        }
        let mins = elapsed / 60
        if mins < 60 {
            return "\(mins) 分钟前更新"
        }
        let hours = mins / 60
        return "\(hours) 小时前更新"
    }

    public static func cacheAgeString(from fetchedAt: Date, now: Date) -> String {
        let elapsed = max(0, Int(now.timeIntervalSince(fetchedAt)))
        if elapsed < 60 {
            return "刚刚缓存"
        }
        let mins = elapsed / 60
        if mins < 60 {
            return "\(mins) 分钟前缓存"
        }
        let hours = mins / 60
        if hours < 24 {
            return "\(hours) 小时前缓存"
        }
        let days = hours / 24
        return "\(days) 天前缓存"
    }

    /// Formats compact token counts (`950`, `12.4K`, `3.8M`, `1.5B`).
    public static func compactTokenString(_ count: Int) -> String {
        let absCount = abs(count)
        let sign = count < 0 ? "-" : ""
        switch absCount {
        case 1_000_000_000...:
            return String(format: "%@%.2fB", sign, Double(absCount) / 1_000_000_000.0)
        case 1_000_000...:
            return String(format: "%@%.1fM", sign, Double(absCount) / 1_000_000.0)
        case 1_000...:
            return String(format: "%@%.1fK", sign, Double(absCount) / 1_000.0)
        default:
            return "\(count)"
        }
    }

    /// Formats a USD cost in the selected currency (`$38.42` or `¥257.0`).
    public static func currencyString(usd: Double, currency: CurrencyMode = .usd, fxRateCNY: Double? = nil) -> String {
        guard usd.isFinite else { return "--" }
        let value: Double
        let symbol: String
        switch currency {
        case .usd:
            value = usd
            symbol = "$"
        case .cny:
            if let rate = fxRateCNY, rate > 0 {
                value = usd * rate
                symbol = "¥"
            } else {
                value = usd
                symbol = "$"
            }
        }
        if abs(value) >= 100 {
            return String(format: "%@%.1f", symbol, value)
        }
        return String(format: "%@%.2f", symbol, value)
    }

    /// Formats a duration in seconds into concise human text (`45s`, `12m`, `2h 15m`).
    public static func durationString(seconds: Int) -> String {
        let clamped = max(0, seconds)
        if clamped < 60 {
            return "\(clamped)s"
        }
        let minutes = clamped / 60
        if minutes < 60 {
            return "\(minutes)m"
        }
        let hours = minutes / 60
        let remMinutes = minutes % 60
        return remMinutes > 0 ? "\(hours)h \(remMinutes)m" : "\(hours)h"
    }
}
