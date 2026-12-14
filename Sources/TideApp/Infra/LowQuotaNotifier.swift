import Foundation
import TideCore
import UserNotifications

@MainActor
final class LowQuotaNotifier {
    private struct AlertKey: Hashable {
        let accountID: UUID
        let windowID: String
    }

    private var notifiedResetDates: [AlertKey: Date?] = [:]

    private var isBundledApp: Bool {
        Bundle.main.bundleURL.pathExtension == "app"
            && !(Bundle.main.bundleIdentifier ?? "").isEmpty
    }

    func requestAuthorizationIfNeeded() {
        guard isBundledApp else { return }
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func evaluate(
        snapshots: [AccountSnapshot],
        lowThresholdPercent: Double,
        displayMode: QuotaDisplayMode,
        enabled: Bool
    ) {
        guard enabled else {
            notifiedResetDates.removeAll()
            return
        }
        guard isBundledApp else { return }

        let recoveryThreshold = lowThresholdPercent + 5.0
        var activeLowKeys: Set<AlertKey> = []

        for snapshot in snapshots {
            guard !snapshot.windows.isEmpty else { continue }
            for window in snapshot.windows {
                let key = AlertKey(accountID: snapshot.accountID, windowID: window.id)
                if window.remainingPercent <= lowThresholdPercent {
                    activeLowKeys.insert(key)
                    if let previousReset = notifiedResetDates[key], previousReset == window.resetsAt {
                        continue
                    }
                    notifiedResetDates[key] = window.resetsAt
                    postNotification(
                        snapshot: snapshot,
                        window: window,
                        displayMode: displayMode
                    )
                } else if window.remainingPercent >= recoveryThreshold {
                    notifiedResetDates.removeValue(forKey: key)
                }
            }
        }

        // Drop stale entries for removed accounts.
        let validAccountIDs = Set(snapshots.map(\.accountID))
        notifiedResetDates = notifiedResetDates.filter { key, _ in
            validAccountIDs.contains(key.accountID) || activeLowKeys.contains(key)
        }
    }

    private func postNotification(
        snapshot: AccountSnapshot,
        window: QuotaWindow,
        displayMode: QuotaDisplayMode
    ) {
        let content = UNMutableNotificationContent()
        let alias = snapshot.alias.isEmpty ? "默认" : snapshot.alias
        content.title = "\(snapshot.provider.displayName)（\(alias)）额度紧张"
        let displayed = QuotaFormatter.percentString(
            displayMode.displayedPercent(fromRemaining: window.remainingPercent)
        )
        let metricText = displayMode == .used
            ? "\(window.label) 已用 \(displayed)"
            : "\(window.label) 仅剩 \(displayed)"
        if let countdown = QuotaFormatter.resetCountdown(from: Date(), to: window.resetsAt) {
            content.body = "\(metricText)，预计 \(countdown) 后重置。"
        } else {
            content.body = metricText
        }
        content.sound = .default

        let identifier = "tide.lowquota.\(snapshot.accountID.uuidString).\(window.id)"
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}
