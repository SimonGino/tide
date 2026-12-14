import Foundation

public enum ProviderID: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case claude
    case antigravity
    case codex

    public var id: Self { self }

    public var displayName: String {
        switch self {
        case .claude: "Claude"
        case .antigravity: "Antigravity"
        case .codex: "Codex"
        }
    }

    public var iconFileName: String {
        switch self {
        case .claude: "claude.svg"
        case .antigravity: "antigravity.svg"
        case .codex: "codex.svg"
        }
    }
}
