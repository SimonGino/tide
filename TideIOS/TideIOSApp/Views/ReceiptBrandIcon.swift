import SwiftUI

/// Monochrome template brand icon renderer for thermal receipt and analytics rows.
/// Assets are bundled as vector SVGs / alpha-masked PNGs with `template` rendering intent
/// inside `Assets.xcassets/BrandIcons`, falling back to a refined centered ink dot (`•`).
struct ReceiptBrandIcon: View {
    enum Kind {
        case agent
        case model
        case provider
    }

    let name: String
    let kind: Kind
    let size: CGFloat
    let slotWidth: CGFloat
    let tint: Color

    init(
        name: String,
        kind: Kind,
        size: CGFloat,
        slotWidth: CGFloat? = nil,
        tint: Color
    ) {
        self.name = name
        self.kind = kind
        self.size = size
        self.slotWidth = slotWidth ?? size
        self.tint = tint
    }

    var body: some View {
        Group {
            if let assetName = resolvedAssetName {
                Image(assetName)
                    .resizable()
                    .renderingMode(.template)
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: size, height: size)
                    .foregroundStyle(tint)
            } else {
                Circle()
                    .fill(tint)
                    .frame(width: fallbackDotDiameter, height: fallbackDotDiameter)
            }
        }
        .frame(width: slotWidth, height: max(size, 12), alignment: .center)
        .accessibilityHidden(true)
    }

    private var fallbackDotDiameter: CGFloat {
        switch kind {
        case .agent, .provider: 5.5
        case .model: 4.2
        }
    }

    private var resolvedAssetName: String? {
        switch kind {
        case .agent:
            return Self.agentAssetName(for: name)
        case .model:
            return Self.modelAssetName(for: name)
        case .provider:
            return Self.providerAssetName(for: name)
        }
    }

    static func agentAssetName(for raw: String) -> String? {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return nil }

        if lower == "claude" || lower == "cc" || lower.contains("claude-code") || lower.contains("claudecode") || lower.hasPrefix("claude ") {
            return "brand-claudecode"
        }
        if lower.contains("claude") {
            return "brand-claude"
        }
        if lower.contains("codex") {
            return "brand-codex"
        }
        if lower == "pi" || lower.hasPrefix("pi-") || lower.hasPrefix("pi/") || lower == "omp" || lower == "oh-my-pi" {
            return "brand-pi"
        }
        if lower.contains("alma") {
            return "brand-alma"
        }
        if lower == "agy" || lower.hasPrefix("agy-") || lower.contains("antigravity") {
            return "brand-antigravity"
        }
        if lower == "curl" || lower.hasPrefix("curl/") {
            return "brand-curl"
        }
        if lower.contains("qoder") {
            return "brand-qoder"
        }
        if lower.contains("t3") {
            return "brand-t3code"
        }
        if lower.contains("cursor") {
            return "brand-cursor"
        }
        if lower.contains("opencode") {
            return "brand-opencode"
        }
        if lower == "zed" || lower.hasPrefix("zed-") {
            return "brand-zed"
        }
        if lower.contains("cline") {
            return "brand-cline"
        }
        if lower.contains("windsurf") {
            return "brand-windsurf"
        }
        if lower.contains("copilot") {
            return "brand-copilot"
        }
        if lower.contains("vscode") || lower.contains("vs-code") {
            return "brand-vscode"
        }
        if lower.contains("raycast") {
            return "brand-raycast"
        }
        if lower.contains("gemini") {
            return "brand-gemini"
        }
        if lower.contains("kimi") {
            return "brand-kimi"
        }
        if lower.contains("qwen") {
            return "brand-qwen"
        }
        if lower.contains("deepseek") || lower == "dsh" {
            return "brand-deepseek"
        }
        if lower.contains("minimax") || lower == "mcode" {
            return "brand-minimax"
        }
        if lower.contains("grok") || lower == "xai" {
            return "brand-xai"
        }
        if lower.contains("magpie") {
            return "brand-magpie"
        }
        return nil
    }

    static func modelAssetName(for raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return nil }

        // Strip vendor/router prefix (e.g. `anthropic/claude-opus-5.5` -> `claude-opus-5.5`)
        let modelID: String
        if let slash = trimmed.lastIndex(of: "/") {
            let suffix = String(trimmed[trimmed.index(after: slash)...])
            modelID = suffix.isEmpty ? trimmed : suffix
        } else {
            modelID = trimmed
        }

        if modelID.contains("claude") {
            return "brand-claude"
        }
        if modelID.contains("gpt")
            || modelID.contains("codex")
            || modelID.contains("chatgpt")
            || modelID.hasPrefix("o1")
            || modelID.hasPrefix("o3")
            || modelID.hasPrefix("o4") {
            return "brand-openai"
        }
        if modelID.contains("gemini") || modelID.contains("gemma") {
            return "brand-gemini"
        }
        if modelID.contains("deepseek") {
            return "brand-deepseek"
        }
        if modelID.contains("kimi") || modelID.contains("moonshot") {
            return "brand-kimi"
        }
        if modelID.contains("qwen") || modelID.contains("qwq") {
            return "brand-qwen"
        }
        if modelID.contains("glm") || modelID.contains("zhipu") {
            return "brand-zhipu"
        }
        if modelID.contains("minimax") {
            return "brand-minimax"
        }
        if modelID.contains("grok") || modelID.contains("xai") {
            return "brand-xai"
        }
        if modelID.contains("mistral") || modelID.contains("codestral") || modelID.contains("devstral") || modelID.contains("magistral") {
            return "brand-mistral"
        }
        if trimmed.hasPrefix("openrouter/") {
            return "brand-openrouter"
        }
        return nil
    }

    static func providerAssetName(for raw: String) -> String? {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return nil }

        if lower.contains("claude") || lower.contains("anthropic") {
            return "brand-claude"
        }
        if lower == "agy" || lower.hasPrefix("agy-") || lower.contains("antigravity") {
            return "brand-antigravity"
        }
        if lower.contains("codex") {
            return "brand-codex"
        }
        if lower.contains("openai") || lower.contains("chatgpt") {
            return "brand-openai"
        }
        if lower.contains("gemini") || lower.contains("google") {
            return "brand-gemini"
        }
        if lower.contains("deepseek") {
            return "brand-deepseek"
        }
        if lower.contains("qwen") || lower.contains("alibaba") {
            return "brand-qwen"
        }
        if lower.contains("kimi") || lower.contains("moonshot") {
            return "brand-kimi"
        }
        if lower.contains("minimax") {
            return "brand-minimax"
        }
        if lower.contains("zhipu") || lower.contains("glm") {
            return "brand-zhipu"
        }
        if lower.contains("openrouter") {
            return "brand-openrouter"
        }
        if lower.contains("xai") || lower.contains("grok") {
            return "brand-xai"
        }
        if lower.contains("mistral") {
            return "brand-mistral"
        }
        if lower.contains("copilot") {
            return "brand-copilot"
        }
        return nil
    }
}
