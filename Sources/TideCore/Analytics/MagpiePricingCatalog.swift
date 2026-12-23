import Foundation

/// Per-million-token USD pricing specification for a model.
public struct ModelPriceSpec: Codable, Equatable, Sendable {
    public let inputPerMillion: Double
    public let outputPerMillion: Double
    public let cacheReadPerMillion: Double
    public let cacheWritePerMillion: Double
    public let cacheWrite1hPerMillion: Double?
    public let contextTierThreshold: Int?
    public let tierInputPerMillion: Double?
    public let tierOutputPerMillion: Double?
    public let tierCacheReadPerMillion: Double?
    public let tierCacheWritePerMillion: Double?

    public init(
        inputPerMillion: Double,
        outputPerMillion: Double,
        cacheReadPerMillion: Double = 0,
        cacheWritePerMillion: Double = 0,
        cacheWrite1hPerMillion: Double? = nil,
        contextTierThreshold: Int? = nil,
        tierInputPerMillion: Double? = nil,
        tierOutputPerMillion: Double? = nil,
        tierCacheReadPerMillion: Double? = nil,
        tierCacheWritePerMillion: Double? = nil
    ) {
        self.inputPerMillion = inputPerMillion
        self.outputPerMillion = outputPerMillion
        self.cacheReadPerMillion = cacheReadPerMillion
        self.cacheWritePerMillion = cacheWritePerMillion
        self.cacheWrite1hPerMillion = cacheWrite1hPerMillion
        self.contextTierThreshold = contextTierThreshold
        self.tierInputPerMillion = tierInputPerMillion
        self.tierOutputPerMillion = tierOutputPerMillion
        self.tierCacheReadPerMillion = tierCacheReadPerMillion
        self.tierCacheWritePerMillion = tierCacheWritePerMillion
    }

    public var hasNonZeroPricing: Bool {
        inputPerMillion > 0 || outputPerMillion > 0 || cacheReadPerMillion > 0 || cacheWritePerMillion > 0
    }

    /// Computes USD cost for a single API request.
    /// Note: `reasoning` tokens are already included in `output` by most providers; we bill `max(output, reasoning)`.
    public func costUSD(
        input: Int,
        output: Int,
        cacheRead: Int,
        cacheWrite: Int,
        cacheWrite1h: Int = 0,
        reasoning: Int = 0
    ) -> Double {
        let safeIn = max(0, input)
        let safeOut = max(0, max(output, reasoning))
        let safeCacheRead = max(0, cacheRead)
        let safeCacheWrite = max(0, cacheWrite)
        let safeCacheWrite1h = max(0, cacheWrite1h)

        let totalPromptContext = safeIn + safeCacheRead + safeCacheWrite + safeCacheWrite1h
        let useHighTier = contextTierThreshold.map { totalPromptContext > $0 } ?? false

        let inRate = useHighTier ? (tierInputPerMillion ?? inputPerMillion) : inputPerMillion
        let outRate = useHighTier ? (tierOutputPerMillion ?? outputPerMillion) : outputPerMillion
        let crRate = useHighTier ? (tierCacheReadPerMillion ?? cacheReadPerMillion) : cacheReadPerMillion
        let cwRate = useHighTier ? (tierCacheWritePerMillion ?? cacheWritePerMillion) : cacheWritePerMillion
        let cw1hRate = cacheWrite1hPerMillion ?? (cwRate > 0 ? cwRate * 1.6 : inRate * 2.0)

        let million = 1_000_000.0
        return (Double(safeIn) * inRate
            + Double(safeOut) * outRate
            + Double(safeCacheRead) * crRate
            + Double(safeCacheWrite) * cwRate
            + Double(safeCacheWrite1h) * cw1hRate) / million
    }

    /// Computes USD saved by serving `cacheRead` tokens from prompt cache instead of full input pricing.
    public func cacheSavingsUSD(
        input: Int,
        cacheRead: Int,
        cacheWrite: Int,
        cacheWrite1h: Int = 0
    ) -> Double {
        let safeCacheRead = max(0, cacheRead)
        guard safeCacheRead > 0 else { return 0 }
        let safeIn = max(0, input)
        let safeCacheWrite = max(0, cacheWrite)
        let safeCacheWrite1h = max(0, cacheWrite1h)

        let totalPromptContext = safeIn + safeCacheRead + safeCacheWrite + safeCacheWrite1h
        let useHighTier = contextTierThreshold.map { totalPromptContext > $0 } ?? false

        let inRate = useHighTier ? (tierInputPerMillion ?? inputPerMillion) : inputPerMillion
        let crRate = useHighTier ? (tierCacheReadPerMillion ?? cacheReadPerMillion) : cacheReadPerMillion
        let deltaPerMillion = max(0.0, inRate - crRate)
        return (Double(safeCacheRead) * deltaPerMillion) / 1_000_000.0
    }
}

/// Strictly read-only pricing catalog backed by Magpie's local cache (`~/.cache/magpie/models.json` & `fxrate.json`).
public struct MagpiePricingCatalog: Sendable {
    public static let defaultModelsPath = "~/.cache/magpie/models.json"
    public static let defaultFXRatePath = "~/.cache/magpie/fxrate.json"

    /// Canonical upstream vendor priority when a model exists across multiple resellers in `models.json`.
    private static let canonicalVendors: [String] = [
        "anthropic",
        "openai",
        "google",
        "google-vertex",
        "minimax",
        "deepseek",
        "alibaba",
        "alibaba-cn",
        "moonshotai",
        "moonshotai-cn",
        "zhipuai",
        "xai",
        "mistral"
    ]

    public let fxRateCNY: Double?
    private let byProviderAndModel: [String: ModelPriceSpec]
    private let byCanonicalModel: [String: ModelPriceSpec]
    private let customOverrides: [String: ModelPriceSpec]

    public var pricedModelCount: Int {
        byCanonicalModel.count + customOverrides.count
    }

    public init(
        fxRateCNY: Double? = nil,
        byProviderAndModel: [String: ModelPriceSpec] = [:],
        byCanonicalModel: [String: ModelPriceSpec] = [:],
        customOverrides: [String: ModelPriceSpec] = [:]
    ) {
        self.fxRateCNY = fxRateCNY
        self.byProviderAndModel = byProviderAndModel
        self.byCanonicalModel = byCanonicalModel
        self.customOverrides = customOverrides
    }

    /// Loads pricing data read-only from Magpie cache files via `FileAccessing`.
    public static func load(
        fileAccess: FileAccessing = LocalFileAccessor(),
        modelsPath: String = defaultModelsPath,
        fxRatePath: String = defaultFXRatePath,
        customOverrides: [String: ModelPriceSpec] = [:]
    ) -> MagpiePricingCatalog {
        let fxRate = loadFXRate(fileAccess: fileAccess, path: fxRatePath)

        guard fileAccess.fileExists(atPath: modelsPath),
              let data = try? fileAccess.readData(atPath: modelsPath),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return MagpiePricingCatalog(fxRateCNY: fxRate, customOverrides: normalizeOverrides(customOverrides))
        }

        var providerModelMap: [String: ModelPriceSpec] = [:]
        var canonicalMap: [String: (priority: Int, spec: ModelPriceSpec)] = [:]

        let vendorPriorityLookup = Dictionary(
            uniqueKeysWithValues: canonicalVendors.enumerated().map { ($0.element, $0.offset) }
        )

        for (providerID, rawProvider) in root {
            guard let providerDict = rawProvider as? [String: Any],
                  let modelsDict = providerDict["models"] as? [String: Any] else {
                continue
            }
            let lowerProvider = providerID.lowercased()
            let vendorRank = vendorPriorityLookup[lowerProvider] ?? (canonicalVendors.count + 1)

            for (modelID, rawModel) in modelsDict {
                guard let modelDict = rawModel as? [String: Any],
                      let costDict = modelDict["cost"] as? [String: Any],
                      let spec = parseCostDict(costDict),
                      spec.hasNonZeroPricing else {
                    continue
                }

                let rawLower = modelID.lowercased()
                let normalized = ModelNormalizer.normalize(modelID)

                providerModelMap["\(lowerProvider)|\(rawLower)"] = spec
                providerModelMap["\(lowerProvider)|\(normalized)"] = spec

                for key in [normalized, rawLower] {
                    if let existing = canonicalMap[key] {
                        if vendorRank < existing.priority {
                            canonicalMap[key] = (vendorRank, spec)
                        }
                    } else {
                        canonicalMap[key] = (vendorRank, spec)
                    }
                }
            }
        }

        let resolvedCanonical = canonicalMap.mapValues(\.spec)
        return MagpiePricingCatalog(
            fxRateCNY: fxRate,
            byProviderAndModel: providerModelMap,
            byCanonicalModel: resolvedCanonical,
            customOverrides: normalizeOverrides(customOverrides)
        )
    }

    public func price(forModel rawModel: String?, provider rawProvider: String? = nil) -> ModelPriceSpec? {
        let candidates = ModelNormalizer.lookupCandidates(for: rawModel)
        guard !candidates.isEmpty else { return nil }

        // 1. User overrides win first.
        for key in candidates {
            if let override = customOverrides[key] {
                return override
            }
        }

        // 2. Exact upstream vendor match if provider maps directly to a known catalog vendor.
        if let mappedVendor = canonicalVendor(forProvider: rawProvider) {
            for key in candidates {
                if let match = byProviderAndModel["\(mappedVendor)|\(key)"] {
                    return match
                }
            }
        }

        // 3. Best canonical vendor price across models.json.
        for key in candidates {
            if let match = byCanonicalModel[key] {
                return match
            }
        }

        return nil
    }

    private func canonicalVendor(forProvider rawProvider: String?) -> String? {
        guard let lower = rawProvider?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !lower.isEmpty else {
            return nil
        }
        switch lower {
        case "claude", "anthropic":
            return "anthropic"
        case "codex", "openai", "chatgpt-api":
            return "openai"
        case "google", "agy-tui", "antigravity":
            return "google"
        case "qwen-cn", "alibaba":
            return "alibaba"
        case "moonshot-cn":
            return "moonshotai-cn"
        case "minimax":
            return "minimax"
        case "deepseek":
            return "deepseek"
        default:
            return lower
        }
    }

    private static func normalizeOverrides(_ overrides: [String: ModelPriceSpec]) -> [String: ModelPriceSpec] {
        var result: [String: ModelPriceSpec] = [:]
        for (k, v) in overrides {
            result[ModelNormalizer.normalize(k)] = v
            result[k.lowercased()] = v
        }
        return result
    }

    private static func loadFXRate(fileAccess: FileAccessing, path: String) -> Double? {
        guard fileAccess.fileExists(atPath: path),
              let data = try? fileAccess.readData(atPath: path),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rate = number(obj["rate"]),
              rate > 0 else {
            return nil
        }
        return rate
    }

    private static func parseCostDict(_ dict: [String: Any]) -> ModelPriceSpec? {
        let input = number(dict["input"]) ?? 0
        let output = number(dict["output"]) ?? 0
        let cacheRead = number(dict["cache_read"]) ?? 0
        let cacheWrite = number(dict["cache_write"]) ?? 0
        let cacheWrite1h = number(dict["cache_write_1h"])

        var tierThreshold: Int?
        var tierIn: Double?
        var tierOut: Double?
        var tierCR: Double?
        var tierCW: Double?

        if let tiers = dict["tiers"] as? [[String: Any]] {
            for tier in tiers {
                if let tierMeta = tier["tier"] as? [String: Any],
                   let size = number(tierMeta["size"]) {
                    tierThreshold = Int(size)
                    tierIn = number(tier["input"])
                    tierOut = number(tier["output"])
                    tierCR = number(tier["cache_read"])
                    tierCW = number(tier["cache_write"])
                    break
                }
            }
        } else if let over200k = dict["context_over_200k"] as? [String: Any] {
            tierThreshold = 200_000
            tierIn = number(over200k["input"])
            tierOut = number(over200k["output"])
            tierCR = number(over200k["cache_read"])
            tierCW = number(over200k["cache_write"])
        }

        return ModelPriceSpec(
            inputPerMillion: input,
            outputPerMillion: output,
            cacheReadPerMillion: cacheRead,
            cacheWritePerMillion: cacheWrite,
            cacheWrite1hPerMillion: cacheWrite1h,
            contextTierThreshold: tierThreshold,
            tierInputPerMillion: tierIn,
            tierOutputPerMillion: tierOut,
            tierCacheReadPerMillion: tierCR,
            tierCacheWritePerMillion: tierCW
        )
    }

    private static func number(_ raw: Any?) -> Double? {
        if let d = raw as? Double { return d }
        if let i = raw as? Int { return Double(i) }
        if let n = raw as? NSNumber { return n.doubleValue }
        if let s = raw as? String { return Double(s) }
        return nil
    }
}
