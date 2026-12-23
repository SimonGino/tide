import CryptoKit
import Foundation

public enum ModelNormalizer {
    /// Normalizes model identifiers across providers so equivalent models aggregate together.
    /// Examples:
    /// - `models/gemini-4-neon` -> `gemini-4-neon`
    /// - `anthropic/claude-opus-5.5` -> `claude-opus-5-5`
    /// - `claude-opus-5.5` -> `claude-opus-5-5`
    /// - `MiniMax-M4` -> `minimax-m4`
    public static func normalize(_ raw: String?) -> String {
        guard let raw else { return "unknown" }
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return "unknown" }

        // Strip vendor/path prefixes such as `models/`, `anthropic/`, `agy-tui/`, `openrouter/google/`.
        if let slash = cleaned.lastIndex(of: "/") {
            let suffix = String(cleaned[cleaned.index(after: slash)...])
            if !suffix.isEmpty {
                cleaned = suffix
            }
        }

        // Strip trailing `:free` / `:thinking` / `@latest` qualifiers if present.
        if let colon = cleaned.firstIndex(of: ":") {
            let prefix = String(cleaned[..<colon])
            if !prefix.isEmpty {
                cleaned = prefix
            }
        }

        cleaned = cleaned.lowercased()

        // Normalize Claude minor-version dot variants (`claude-opus-5.5` -> `claude-opus-5-5`,
        // `claude-sonnet-4.6` -> `claude-sonnet-4-6`).
        if cleaned.hasPrefix("claude-") {
            cleaned = replaceVersionDotsWithHyphens(cleaned)
        }

        return cleaned
    }

    /// Antigravity appends effort to model IDs. Keep this separate from general normalization:
    /// suffixes such as "-max" can be part of the model name.
    public static func stripTrailingEffortSuffix(_ raw: String) -> (model: String, effort: String?) {
        let model = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = model.lowercased()
        for effort in ["xhigh", "high", "medium", "low", "minimal", "none"] where lower.hasSuffix("-" + effort) {
            let base = model.dropLast(effort.count + 1)
            if !base.isEmpty { return (String(base), effort) }
        }
        return (model, nil)
    }

    /// Generates lookup candidate keys from most specific to most general for pricing catalog lookups.
    public static func lookupCandidates(for raw: String?) -> [String] {
        guard let raw else { return [] }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        var candidates: [String] = []
        func appendUnique(_ value: String) {
            if !value.isEmpty && !candidates.contains(value) {
                candidates.append(value)
            }
        }

        let lower = trimmed.lowercased()
        let normalized = normalize(trimmed)

        appendUnique(normalized)
        appendUnique(lower)

        // Strip slash prefix on raw lowercased form
        if let slash = lower.lastIndex(of: "/") {
            appendUnique(String(lower[lower.index(after: slash)...]))
        }

        // Try dot <-> hyphen version swap on normalized form
        if normalized.hasPrefix("claude-") {
            appendUnique(replaceVersionHyphensWithDots(normalized))
        } else {
            appendUnique(replaceVersionDotsWithHyphens(normalized))
        }

        // Strip trailing YYYYMMDD date suffix (e.g. `claude-sonnet-4-5-20250929` -> `claude-sonnet-4-5`)
        if let strippedDate = stripTrailingDateSuffix(normalized) {
            appendUnique(strippedDate)
        }

        if normalized.hasSuffix("-tiered") {
            appendUnique(String(normalized.dropLast("-tiered".count)))
        }

        return candidates
    }

    private static func replaceVersionDotsWithHyphens(_ text: String) -> String {
        let chars = Array(text)
        var out = ""
        out.reserveCapacity(chars.count)
        for i in chars.indices {
            if chars[i] == ".",
               i > 0, i + 1 < chars.count,
               chars[i - 1].isNumber, chars[i + 1].isNumber {
                out.append("-")
            } else {
                out.append(chars[i])
            }
        }
        return out
    }

    private static func replaceVersionHyphensWithDots(_ text: String) -> String {
        let chars = Array(text)
        var out = ""
        out.reserveCapacity(chars.count)
        for i in chars.indices {
            if chars[i] == "-",
               i > 0, i + 1 < chars.count,
               chars[i - 1].isNumber, chars[i + 1].isNumber {
                out.append(".")
            } else {
                out.append(chars[i])
            }
        }
        return out
    }

    private static func stripTrailingDateSuffix(_ text: String) -> String? {
        guard text.count > 9 else { return nil }
        let suffix8 = text.suffix(8)
        let sepIndex = text.index(text.endIndex, offsetBy: -9)
        if text[sepIndex] == "-", suffix8.allSatisfy(\.isNumber) {
            return String(text[..<sepIndex])
        }
        return nil
    }
}

/// Converts raw provider account strings (which may contain emails or partial API keys)
/// into deterministic, non-reversible display labels so PII never enters Tide's store or API.
public enum AccountLabelSanitizer {
    public static func sanitize(provider: String, rawAccount: String?) -> String {
        let trimmed = rawAccount?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmed.isEmpty else {
            return "默认"
        }
        let material = "\(provider.lowercased())|\(trimmed)"
        let digest = SHA256.hash(data: Data(material.utf8))
        let shortHex = digest.prefix(3).map { String(format: "%02x", $0) }.joined()
        return "账号-\(shortHex)"
    }
}
