import Foundation

public enum QuotaFormatter {
    /// Formats a remaining percentage for tabular display (e.g. `9%`, `100%`).
    public static func percentString(_ percent: Double) -> String {
        guard percent.isFinite else { return "--" }
        let rounded = Int(percent.rounded())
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
}
