import Foundation
import TideCore

enum PreviewFixtures {
    static func multiAccountSnapshots(now: Date = Date()) -> [AccountSnapshot] {
        [
            AccountSnapshot(
                accountID: UUID(uuidString: "11111111-1111-1111-1111-111111111111")!,
                provider: .claude,
                alias: "主力",
                source: .systemDefault,
                isActive: true,
                state: .loaded(QuotaPayload(
                    planBadge: "Max",
                    windows: [
                        QuotaWindow(id: "5h", label: "5h", remainingPercent: 9, resetsAt: now.addingTimeInterval(68 * 60)),
                        QuotaWindow(id: "7d", label: "7d", remainingPercent: 7, resetsAt: now.addingTimeInterval((2 * 24 + 14) * 3600)),
                        QuotaWindow(id: "7d-fable", label: "7d · Fable", remainingPercent: 61, resetsAt: now.addingTimeInterval((2 * 24 + 14) * 3600))
                    ],
                    fetchedAt: now
                ))
            ),
            AccountSnapshot(
                accountID: UUID(uuidString: "11111111-1111-1111-1111-111111111112")!,
                provider: .claude,
                alias: "备用",
                source: .isolatedProfile(path: "~/.config/tide/profiles/claude-alt"),
                isActive: false,
                state: .loaded(QuotaPayload(
                    planBadge: "Max",
                    windows: [
                        QuotaWindow(id: "5h", label: "5h", remainingPercent: 92, resetsAt: now.addingTimeInterval((4 * 60 + 50) * 60)),
                        QuotaWindow(id: "7d", label: "7d", remainingPercent: 78, resetsAt: now.addingTimeInterval((5 * 24 + 3) * 3600)),
                        QuotaWindow(id: "7d-fable", label: "7d · Fable", remainingPercent: 100, resetsAt: now.addingTimeInterval((5 * 24 + 3) * 3600))
                    ],
                    fetchedAt: now
                ))
            ),
            AccountSnapshot(
                accountID: UUID(uuidString: "22222222-2222-2222-2222-222222222221")!,
                provider: .antigravity,
                alias: "默认",
                source: .systemDefault,
                isActive: true,
                state: .loaded(QuotaPayload(
                    planBadge: "AI Ultra",
                    windows: [
                        QuotaWindow(id: "g-5h", label: "Gemini · 5h", remainingPercent: 99, resetsAt: now.addingTimeInterval(57 * 60)),
                        QuotaWindow(id: "g-7d", label: "Gemini · 7d", remainingPercent: 2, resetsAt: now.addingTimeInterval((9 * 60 + 8) * 60)),
                        QuotaWindow(id: "c-5h", label: "Claude · 5h", remainingPercent: 100, resetsAt: nil),
                        QuotaWindow(id: "c-7d", label: "Claude · 7d", remainingPercent: 100, resetsAt: nil)
                    ],
                    fetchedAt: now
                ))
            ),
            AccountSnapshot(
                accountID: UUID(uuidString: "33333333-3333-3333-3333-333333333331")!,
                provider: .codex,
                alias: "主力",
                source: .systemDefault,
                isActive: true,
                state: .loaded(QuotaPayload(
                    planBadge: "Pro",
                    windows: [
                        QuotaWindow(id: "5h", label: "5h", remainingPercent: 93, resetsAt: now.addingTimeInterval((2 * 60 + 11) * 60)),
                        QuotaWindow(id: "7d", label: "7d", remainingPercent: 83, resetsAt: now.addingTimeInterval((6 * 24 + 13) * 3600))
                    ],
                    fetchedAt: now
                ))
            ),
            AccountSnapshot(
                accountID: UUID(uuidString: "33333333-3333-3333-3333-333333333332")!,
                provider: .codex,
                alias: "公司",
                source: .appKeychain(slotID: "codex-work"),
                isActive: false,
                state: .loaded(QuotaPayload(
                    planBadge: "Plus",
                    windows: [
                        QuotaWindow(id: "5h", label: "5h", remainingPercent: 14, resetsAt: now.addingTimeInterval(42 * 60)),
                        QuotaWindow(id: "7d", label: "7d", remainingPercent: 46, resetsAt: now.addingTimeInterval((3 * 24 + 2) * 3600))
                    ],
                    fetchedAt: now
                ))
            )
        ]
    }
}
