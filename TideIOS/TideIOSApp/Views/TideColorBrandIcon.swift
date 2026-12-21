import SwiftUI
import UIKit
import TideModels

/// Renders real official colored brand icons from `ColorBrandIcons` (ported from magpie-remote),
/// remote custom provider icons (`file:...` via `TideAPIClient.fetchIconData`), and falls back
/// cleanly to `ReceiptBrandIcon` when no colored asset is available.
struct TideColorBrandIcon: View {
    enum Kind {
        case agent
        case model
        case provider
        case auto
    }

    let name: String
    var icon: String? = nil
    var kind: Kind = .auto
    var size: CGFloat = 22
    var cornerRadius: CGFloat = 6
    var tint: Color? = nil
    var pairing: TidePairingConfig? = nil

    @State private var remoteImage: UIImage?

    /// Monochrome vectors that should tint with `.primary` instead of rendering as-is.
    private static let monochromeAssets: Set<String> = [
        "pi", "openai", "cursor", "zed", "windsurf", "opencode", "copilot",
        "openrouter", "xai", "anthropic", "vscode"
    ]

    init(name: String, icon: String? = nil, kind: ReceiptBrandIcon.Kind, size: CGFloat = 22,
         cornerRadius: CGFloat = 6, tint: Color? = nil, pairing: TidePairingConfig? = nil) {
        self.name = name
        self.icon = icon
        switch kind {
        case .agent: self.kind = .agent
        case .model: self.kind = .model
        case .provider: self.kind = .provider
        }
        self.size = size
        self.cornerRadius = cornerRadius
        self.tint = tint
        self.pairing = pairing
    }

    var body: some View {
        Group {
            if let assetName = Self.resolveAssetName(for: icon, name: name, kind: kind) {
                if Self.monochromeAssets.contains(assetName) {
                    Image(assetName)
                        .resizable()
                        .renderingMode(.template)
                        .interpolation(.high)
                        .scaledToFit()
                        .foregroundStyle(.primary)
                        .frame(width: size, height: size)
                } else {
                    Image(assetName)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .frame(width: size, height: size)
                        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                }
            } else if let remoteImage {
                Image(uiImage: remoteImage)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            } else if Self.isRemoteIcon(icon) {
                ZStack {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(Color(.tertiarySystemFill))
                    ProgressView()
                        .controlSize(.mini)
                }
                .frame(width: size, height: size)
            } else {
                ReceiptBrandIcon(
                    name: name,
                    kind: legacyKind,
                    size: size * 0.72,
                    slotWidth: size,
                    tint: fallbackTint
                )
            }
        }
        .frame(width: size, height: size)
        .task(id: remoteTaskKey) {
            guard Self.isRemoteIcon(icon), remoteImage == nil else { return }
            let loaded = await TideBrandIconCache.shared.image(
                for: icon ?? "",
                pairing: pairing ?? SharedKeychainStore.loadPairing()
            )
            if let loaded {
                remoteImage = loaded
            }
        }
        .accessibilityHidden(true)
    }

    private var remoteTaskKey: String { icon ?? "" }

    private var legacyKind: ReceiptBrandIcon.Kind {
        switch kind {
        case .agent: return .agent
        case .model: return .model
        case .provider: return .provider
        case .auto:
            let lower = name.lowercased()
            if lower.contains("claude") || lower.contains("gpt") || lower.contains("gemini") || lower.contains("deepseek") {
                return .model
            }
            return .agent
        }
    }

    private var fallbackTint: Color {
        if let tint { return tint }
        switch legacyKind {
        case .agent: return TideIOSStyle.agentColor(name)
        case .model: return TideIOSStyle.modelColor(name)
        case .provider: return TideIOSStyle.channelColor(name)
        }
    }

    // MARK: - Asset Resolution

    static func isRemoteIcon(_ icon: String?) -> Bool {
        guard let icon, icon.hasPrefix("file:") else { return false }
        return !RemoteIconParser.assetStem(from: icon).isEmpty
    }

    static func resolveAssetName(for icon: String?, name: String, kind: Kind = .auto) -> String? {
        var candidates: [String] = []

        if let icon, !icon.isEmpty {
            let raw = RemoteIconParser.stripped(icon)
            if !raw.isEmpty, !icon.hasPrefix("data:") {
                let lowerRaw = raw.lowercased()
                candidates.append(contentsOf: [
                    "\(raw)-color", raw, "\(lowerRaw)-color", lowerRaw
                ])
                if lowerRaw.hasSuffix("-color") {
                    candidates.append(String(lowerRaw.dropLast(6)))
                }
            }
        }

        let lowerName = "\(RemoteIconParser.stripped(icon ?? "")) \(name)".lowercased()
        let isModelLike = kind == .model || lowerName.contains("claude-") || lowerName.contains("gpt-")
            || lowerName.contains("gemini-") || lowerName.contains("deepseek-") || lowerName.contains("qwen")
            || lowerName.contains("kimi") || lowerName.contains("minimax") || lowerName.contains("glm-")
            || lowerName.contains("mistral") || lowerName.contains("llama")

        if lowerName.contains("antigravity") || lowerName.contains("agy") {
            candidates.append(contentsOf: ["antigravity-color", "gemini-color", "google-color"])
        } else if lowerName.contains("claude") || lowerName.contains("anthropic") {
            if kind == .agent && !isModelLike {
                candidates.append(contentsOf: ["claudecode-color", "claude-color", "anthropic"])
            } else {
                candidates.append(contentsOf: ["claude-color", "claudecode-color", "anthropic"])
            }
        } else if lowerName.contains("codex") || lowerName.contains("chatgpt") || lowerName.contains("openai") || lowerName.contains("gpt") {
            if kind == .agent && !isModelLike {
                candidates.append(contentsOf: ["codex-color", "openai"])
            } else {
                candidates.append(contentsOf: ["codex-color", "openai"])
            }
        } else if lowerName.contains("gemini") {
            candidates.append(contentsOf: ["gemini-color", "google-color"])
        } else if lowerName.contains("google") {
            candidates.append(contentsOf: ["google-color", "gemini-color"])
        } else if lowerName.contains("deepseek") || lowerName.contains("dsh") {
            candidates.append("deepseek-color")
        } else if lowerName.contains("qwen") || lowerName.contains("tongyi") {
            candidates.append("qwen-color")
        } else if lowerName.contains("minimax") {
            candidates.append("minimax-color")
        } else if lowerName.contains("zhipu") || lowerName.contains("glm") {
            candidates.append("zhipu-color")
        } else if lowerName.contains("vertex") {
            candidates.append("vertexai-color")
        } else if lowerName.contains("volcengine") || lowerName.contains("doubao") {
            candidates.append("volcengine-color")
        } else if lowerName.contains("mistral") {
            candidates.append("mistral-color")
        } else if lowerName.contains("grok") || lowerName.contains("xai") {
            candidates.append("xai")
        } else if lowerName.contains("openrouter") {
            candidates.append("openrouter")
        } else if lowerName.contains("alma") {
            candidates.append("alma")
        } else if lowerName.contains("copilot") {
            candidates.append("copilot")
        } else if lowerName.contains("cursor") {
            candidates.append("cursor")
        } else if lowerName.contains("zed") {
            candidates.append("zed")
        } else if lowerName.contains("windsurf") {
            candidates.append("windsurf")
        } else if lowerName.contains("opencode") {
            candidates.append("opencode")
        } else if lowerName.contains("vscode") || lowerName.contains("vs-code") {
            candidates.append("vscode")
        } else if lowerName == "pi" || lowerName.hasPrefix("pi ") || lowerName.hasSuffix(" pi")
                    || lowerName.contains("pi-desktop") || lowerName.contains("oh-my-pi") || lowerName.contains("omp") {
            candidates.append("pi")
        } else if lowerName.contains("magpie") {
            candidates.append("magpie-logo")
        }

        for candidate in candidates {
            if UIImage(named: candidate) != nil {
                return candidate
            }
        }
        return nil
    }
}

enum RemoteIconParser {
    static func stripped(_ icon: String) -> String {
        var raw = icon
        if raw.hasPrefix("file:") { raw = String(raw.dropFirst(5)) }
        if raw.hasPrefix("data:") {
            // data URIs are custom provider icons we can't resolve by asset name.
            return ""
        }
        for ext in [".svg", ".png", ".ico", ".webp", ".jpg", ".jpeg"] {
            if raw.lowercased().hasSuffix(ext) {
                raw = String(raw.dropLast(ext.count))
                break
            }
        }
        return raw
    }

    static func assetStem(from icon: String) -> String {
        stripped(icon).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Name passed to `/api/v1/icon?name=` (keeps the filename with extension, without `file:`).
    static func remoteName(from icon: String) -> String? {
        guard icon.hasPrefix("file:") else { return nil }
        let value = String(icon.dropFirst(5)).trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
}

/// In-memory shared cache for remote provider icons (`file:...`), fetched once per icon.
actor TideBrandIconCache {
    static let shared = TideBrandIconCache()

    private let cache = NSCache<NSString, UIImage>()
    private var inFlight: [String: Task<UIImage?, Never>] = [:]

    init() {
        cache.countLimit = 128
    }

    func image(for icon: String, pairing: TidePairingConfig?) async -> UIImage? {
        guard let remoteName = RemoteIconParser.remoteName(from: icon) else { return nil }
        if let cached = cache.object(forKey: remoteName as NSString) {
            return cached
        }
        if let existing = inFlight[remoteName] {
            return await existing.value
        }
        guard let pairing, pairing.isValid else { return nil }
        let task = Task<UIImage?, Never> {
            let client = TideAPIClient(config: pairing, timeout: 8)
            guard let data = try? await client.fetchIconData(name: remoteName),
                  let image = UIImage(data: data) else { return nil }
            return image
        }
        inFlight[remoteName] = task
        let image = await task.value
        inFlight[remoteName] = nil
        if let image {
            cache.setObject(image, forKey: remoteName as NSString)
        }
        return image
    }

    func cachedImage(for icon: String) -> UIImage? {
        guard let remoteName = RemoteIconParser.remoteName(from: icon) else { return nil }
        return cache.object(forKey: remoteName as NSString)
    }
}


// MARK: - Hex Color helper

extension Color {
    /// sRGB hex initializer, e.g. `Color(hex: "d97757")`.
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)
        let r, g, b, a: UInt64
        switch cleaned.count {
        case 3:
            (a, r, g, b) = (255, (value >> 8) * 17, ((value >> 4) & 0xF) * 17, (value & 0xF) * 17)
        case 6:
            (a, r, g, b) = (255, value >> 16, (value >> 8) & 0xFF, value & 0xFF)
        case 8:
            (a, r, g, b) = (value >> 24, (value >> 16) & 0xFF, (value >> 8) & 0xFF, value & 0xFF)
        default:
            (a, r, g, b) = (255, 0, 0, 0)
        }
        self.init(
            .sRGB,
            red: Double(r) / 255,
            green: Double(g) / 255,
            blue: Double(b) / 255,
            opacity: Double(a) / 255
        )
    }
}
