import Foundation
import TideCore

public enum TideVersion {
    public static let current = "0.3.0"
}

@main
struct TideCLIMain {
    static func main() async {
        let args = Array(CommandLine.arguments.dropFirst())
        if args.contains("--version") || args.contains("-v") {
            print("tide-cli \(TideVersion.current)")
            return
        }
        if args.contains("--help") || args.contains("-h") {
            printUsage()
            return
        }

        if args.first == "analytics" {
            await runAnalytics(args: Array(args.dropFirst()))
            return
        }
        if args.first == "bill" {
            await runBill(args: Array(args.dropFirst()))
            return
        }
        if args.first == "serve" {
            await runServe(args: Array(args.dropFirst()))
            return
        }

        let jsonMode = args.contains("--json")
        var filterProvider: ProviderID?
        if let idx = args.firstIndex(of: "--provider"), idx + 1 < args.count {
            let raw = args[idx + 1].lowercased()
            guard let parsed = ProviderID(rawValue: raw) else {
                fputs("Unknown provider: \(raw). Expected one of: claude, antigravity, codex.\n", stderr)
                Foundation.exit(2)
            }
            filterProvider = parsed
        }

        let store = AccountStore()
        let prefs = await store.load()
        let targetAccounts = prefs.accounts.filter { account in
            guard account.isEnabled else { return false }
            if let filterProvider {
                return account.provider == filterProvider
            }
            return true
        }

        let registry = ProviderRegistry.live(
            allowClaudeKeychainRead: prefs.allowClaudeKeychainRead,
            proxyMode: prefs.proxyMode,
            proxyURL: prefs.proxyURL
        )
        let snapshots = await registry.fetchAll(accounts: targetAccounts)

        if jsonMode {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            if let data = try? encoder.encode(snapshots),
               let text = String(data: data, encoding: .utf8) {
                print(text)
            }
            return
        }

        let now = Date()
        for snap in snapshots {
            let plan = snap.planBadge.map { " (\($0))" } ?? ""
            let sourceTag = snap.state.activePayload?.sourceLabel.map { " [\($0)]" } ?? ""
            let emailTag = snap.state.activePayload?.accountEmail.map { " <\($0)>" } ?? ""
            print("[\(snap.provider.displayName)] \(snap.alias)\(plan)\(sourceTag)\(emailTag)")
            switch snap.state {
            case .loaded(let payload):
                for win in payload.windows {
                    let reset = QuotaFormatter.resetCountdown(from: now, to: win.resetsAt) ?? "-"
                    print("  \(win.label.padding(toLength: 14, withPad: " ", startingAt: 0)) \(QuotaFormatter.percentString(win.remainingPercent).padding(toLength: 6, withPad: " ", startingAt: 0)) reset: \(reset)")
                }
            case .unconfigured(let hint):
                print("  unconfigured: \(hint)")
            case .accountSuspended(let message, _):
                print("  account_suspended: \(message)")
            case .authExpired(let message, _):
                print("  auth_expired: \(message)")
            case .rateLimited(let retryAt, _):
                let wait = QuotaFormatter.resetCountdown(from: now, to: retryAt) ?? "later"
                print("  rate_limited: retry in \(wait)")
            case .error(let message, _):
                print("  error: \(message)")
            case .idle, .loading:
                print("  pending")
            }
        }
    }

    private static func ingestUsage(into store: UsageHistoryStore, pricing: MagpiePricingCatalog) async throws -> String {
        let magpie = try? await MagpieUsageIngestor().ingestIncremental(into: store, pricing: pricing)
        let agy = try? await AntigravityTranscriptIngestor().ingestIncremental(into: store, pricing: pricing)
        guard magpie != nil || agy != nil else { throw CocoaError(.fileReadUnknown) }
        if magpie == nil { fputs("Magpie ingestion failed; using stored history.\n", stderr) }
        if agy == nil { fputs("Antigravity ingestion failed; using stored history.\n", stderr) }
        let m = magpie?.totalIngestedRecords ?? 0, a = agy?.totalIngestedRecords ?? 0
        let added = (magpie?.linesProcessed ?? 0) + (agy?.linesProcessed ?? 0)
        return "ingested \(m + a) records (+\(added) new; Magpie \(m), agy \(a))"
    }

    private static func runAnalytics(args: [String]) async {
        let jsonMode = args.contains("--json")

        var range: AnalyticsRange = .day7
        if let idx = args.firstIndex(of: "--range"), idx + 1 < args.count {
            let raw = args[idx + 1].lowercased()
            guard let parsed = AnalyticsRange(rawValue: raw) else {
                fputs("Unknown range: \(raw). Expected one of: 1d, 7d, 30d.\n", stderr)
                Foundation.exit(2)
            }
            range = parsed
        }

        var currency: CurrencyMode = .usd
        if let idx = args.firstIndex(of: "--currency"), idx + 1 < args.count {
            let raw = args[idx + 1].lowercased()
            guard let parsed = CurrencyMode(rawValue: raw) else {
                fputs("Unknown currency: \(raw). Expected one of: usd, cny.\n", stderr)
                Foundation.exit(2)
            }
            currency = parsed
        }

        do {
            let historyStore = try UsageHistoryStore()
            let pricing = MagpiePricingCatalog.load()
            let summary = try await ingestUsage(into: historyStore, pricing: pricing)
            let engine = AnalyticsQueryEngine(store: historyStore)
            let analytics = await engine.buildAnalytics(range: range, fxRateCNY: pricing.fxRateCNY)

            if jsonMode {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                encoder.dateEncodingStrategy = .iso8601
                let data = try encoder.encode(analytics)
                if let text = String(data: data, encoding: .utf8) {
                    print(text)
                }
                return
            }

            let costText = QuotaFormatter.currencyString(
                usd: analytics.totals.costUSD,
                currency: currency,
                fxRateCNY: analytics.fxRateCNY
            )
            print("Tide Analytics (\(range.displayName)) — \(summary)")
            print("  Total: \(costText) | \(analytics.totals.calls) calls | eff \(QuotaFormatter.compactTokenString(analytics.totals.effectiveTokens)) | cache \(QuotaFormatter.compactTokenString(analytics.totals.cacheReadTokens))")

            let cacheHit = analytics.health.cacheHitRate.map { QuotaFormatter.percentString($0 * 100) } ?? "--"
            let reasonPct = analytics.health.reasoningRatio.map { QuotaFormatter.percentString($0 * 100) } ?? "--"
            let errPct = QuotaFormatter.percentString(analytics.health.overallErrorRate * 100)
            print("  Health: cache hit \(cacheHit) | reasoning \(reasonPct) | errors \(analytics.health.totalErrorCalls) (\(errPct))")

            if !analytics.byAgent.isEmpty {
                print("\nTop Agents:")
                for item in analytics.byAgent.prefix(5) {
                    let c = QuotaFormatter.currencyString(usd: item.totals.costUSD, currency: currency, fxRateCNY: analytics.fxRateCNY)
                    print("  \(item.name.padding(toLength: 14, withPad: " ", startingAt: 0)) \(c.padding(toLength: 9, withPad: " ", startingAt: 0)) \(String(item.totals.calls).padding(toLength: 6, withPad: " ", startingAt: 0)) calls (\(QuotaFormatter.percentString(item.shareOfCost * 100)))")
                }
            }

            if !analytics.byModel.isEmpty {
                print("\nTop Models:")
                for item in analytics.byModel.prefix(5) {
                    let c = QuotaFormatter.currencyString(usd: item.totals.costUSD, currency: currency, fxRateCNY: analytics.fxRateCNY)
                    print("  \(item.name.padding(toLength: 22, withPad: " ", startingAt: 0)) \(c.padding(toLength: 9, withPad: " ", startingAt: 0)) \(String(item.totals.calls).padding(toLength: 6, withPad: " ", startingAt: 0)) calls (\(QuotaFormatter.percentString(item.shareOfCost * 100)))")
                }
            }

            if !analytics.topSessions.isEmpty {
                print("\nTop Sessions:")
                for session in analytics.topSessions.prefix(5) {
                    let c = QuotaFormatter.currencyString(usd: session.totals.costUSD, currency: currency, fxRateCNY: analytics.fxRateCNY)
                    let dur = QuotaFormatter.durationString(seconds: session.durationSeconds)
                    let shortID = String(session.sessionID.prefix(8))
                    print("  \(shortID) [\(session.agent)] \(session.primaryModel.padding(toLength: 18, withPad: " ", startingAt: 0)) \(c.padding(toLength: 8, withPad: " ", startingAt: 0)) \(session.totals.calls) calls · \(dur)")
                }
            }
        } catch {
            fputs("Analytics failed: \(error)\n", stderr)
            Foundation.exit(1)
        }
    }

    private static func runServe(args: [String]) async {
        let store = AccountStore()
        let prefs = await store.load()

        var port: UInt16 = UInt16(clamping: prefs.remoteServerPort)
        if let idx = args.firstIndex(of: "--port"), idx + 1 < args.count {
            guard let parsed = UInt16(args[idx + 1]), parsed == 0 || parsed >= 1024 else {
                fputs("Invalid port: \(args[idx + 1]). Expected 0 or 1024...65535.\n", stderr)
                Foundation.exit(2)
            }
            port = parsed
        }

        var bindScope: RemoteServerBindScope = prefs.remoteServerBindScope
        if let idx = args.firstIndex(of: "--host"), idx + 1 < args.count {
            let rawHost = args[idx + 1].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            switch rawHost {
            case "0.0.0.0", "all", "*", "::":
                bindScope = .lanAndMesh
            case "127.0.0.1", "localhost", "loopback":
                bindScope = .loopbackOnly
            default:
                fputs("Invalid host: \(args[idx + 1]). Expected 0.0.0.0 (all) or 127.0.0.1 (loopback).\n", stderr)
                Foundation.exit(2)
            }
        }

        var tokenEnvName = "TIDE_REMOTE_TOKEN"
        if let idx = args.firstIndex(of: "--token-env"), idx + 1 < args.count {
            tokenEnvName = args[idx + 1]
        }

        let skipInitialRefresh = args.contains("--no-initial-refresh")

        do {
            let tokenStore = RemoteAccessTokenStore()
            let token: String
            let tokenSourceLabel: String
            if let envToken = ProcessInfo.processInfo.environment[tokenEnvName]?
                .trimmingCharacters(in: .whitespacesAndNewlines),
               !envToken.isEmpty {
                token = envToken
                tokenSourceLabel = "env $\(tokenEnvName)"
            } else {
                token = try tokenStore.loadOrCreateToken()
                tokenSourceLabel = RemoteAccessTokenStore.defaultTokenPath()
            }

            let historyStore = try UsageHistoryStore()
            let registry = ProviderRegistry.live(
                allowClaudeKeychainRead: prefs.allowClaudeKeychainRead,
                proxyMode: prefs.proxyMode,
                proxyURL: prefs.proxyURL
            )
            let coordinator = QuotaRefreshCoordinator(registry: registry)
            let accounts = prefs.accounts

            let remoteService = TideRemoteService(
                store: historyStore,
                serverVersion: TideVersion.current,
                fetchCurrentSnapshots: {
                    await coordinator.currentSnapshots(for: accounts)
                },
                performManualRefresh: {
                    await coordinator.refresh(accounts: accounts, manual: true)
                }
            )

            let router = LocalAPIRouter(
                provider: remoteService,
                bearerToken: token
            )
            let server = LocalAPIServer(router: router)
            let boundPort = try await server.start(port: port, bindScope: bindScope)

            print("tide-cli serve listening on http://\(bindScope.displayHost):\(boundPort)")
            let addresses = NetworkAddressDiscovery.discoverAddresses(
                port: Int(boundPort),
                bindScope: bindScope
            )
            for addr in addresses {
                print("  [\(addr.label)] \(addr.url)")
            }
            print("Auth: Bearer token loaded from \(tokenSourceLabel) (\(RemoteAccessTokenStore.maskedPreview(token)))")
            if bindScope == .loopbackOnly {
                let httpsPort = boundPort < 65535 ? boundPort + 1 : boundPort - 1
                print("Tailscale expose: tailscale serve --bg --https=\(httpsPort) http://127.0.0.1:\(boundPort)")
            }
            fflush(stdout)

            if !skipInitialRefresh {
                let initialSnapshots = await coordinator.refresh(accounts: accounts, manual: true)
                await remoteService.recordSnapshotsAndEvaluateAlerts(
                    snapshots: initialSnapshots,
                    webhookConfig: prefs.webhookAlert
                )
            }

            let interval = max(60, prefs.refreshIntervalSeconds)
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(interval))
                let latestPrefs = await store.load()
                if latestPrefs.autoRefreshEnabled {
                    let updated = await coordinator.refresh(accounts: latestPrefs.accounts, manual: false)
                    await remoteService.recordSnapshotsAndEvaluateAlerts(
                        snapshots: updated,
                        webhookConfig: latestPrefs.webhookAlert
                    )
                }
            }
            await server.stop()
        } catch {
            fputs("Failed to start server: \(error)\n", stderr)
            Foundation.exit(1)
        }
    }

    private static func runBill(args: [String]) async {
        let jsonMode = args.contains("--json")
        let periodKind: BillPeriodKind = args.contains("--weekly") ? .weekly : .daily

        var dateKey: String?
        if let idx = args.firstIndex(of: "--date"), idx + 1 < args.count {
            dateKey = args[idx + 1]
        }

        var currency: CurrencyMode = .cny
        if let idx = args.firstIndex(of: "--currency"), idx + 1 < args.count {
            let raw = args[idx + 1].lowercased()
            guard let parsed = CurrencyMode(rawValue: raw) else {
                fputs("Unknown currency: \(raw). Expected one of: usd, cny.\n", stderr)
                Foundation.exit(2)
            }
            currency = parsed
        }

        do {
            let historyStore = try UsageHistoryStore()
            let pricing = MagpiePricingCatalog.load()
            let summary = try await ingestUsage(into: historyStore, pricing: pricing)
            let engine = AnalyticsQueryEngine(store: historyStore)
            let bill = await engine.buildBill(
                dateKey: dateKey,
                periodKind: periodKind,
                fxRateCNY: pricing.fxRateCNY
            )

            if jsonMode {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                encoder.dateEncodingStrategy = .iso8601
                let data = try encoder.encode(bill)
                if let text = String(data: data, encoding: .utf8) {
                    print(text)
                }
                return
            }

            let actual = QuotaFormatter.currencyString(usd: bill.totals.costUSD, currency: currency, fxRateCNY: bill.fxRateCNY)
            let uncached = QuotaFormatter.currencyString(usd: bill.totals.uncachedCostUSD, currency: currency, fxRateCNY: bill.fxRateCNY)
            let saved = QuotaFormatter.currencyString(usd: bill.totals.cacheSavingsUSD, currency: currency, fxRateCNY: bill.fxRateCNY)
            print("========================================")
            print("  TIDE · \(bill.title) (\(bill.receiptNumber))")
            print("  \(summary)")
            print("  \(bill.personaEmoji) \(bill.personaTitle) — \(bill.personaTagline)")
            print("----------------------------------------")
            print("  总 Token : \(QuotaFormatter.compactTokenString(bill.totals.totalTokens)) (\(bill.totals.calls) calls)")
            print("  无缓存原价: \(uncached)")
            print("  缓存立省 : -\(saved)")
            print("  等价实烧 : \(actual)")
            if !bill.topModels.isEmpty {
                print("----------------------------------------")
                for m in bill.topModels.prefix(4) {
                    let mc = QuotaFormatter.currencyString(usd: m.totals.costUSD, currency: currency, fxRateCNY: bill.fxRateCNY)
                    print("  \(m.name.padding(toLength: 20, withPad: " ", startingAt: 0)) \(mc.padding(toLength: 9, withPad: " ", startingAt: 0)) \(QuotaFormatter.percentString(m.shareOfCost * 100))")
                }
            }
            if !bill.funFacts.isEmpty {
                print("----------------------------------------")
                for f in bill.funFacts {
                    print("  · \(f.label): \(f.value)")
                }
            }
            print("========================================")
        } catch {
            fputs("Bill generation failed: \(error)\n", stderr)
            Foundation.exit(1)
        }
    }

    private static func printUsage() {
        print("""
        tide-cli \(TideVersion.current)
        Usage:
          tide-cli [--all] [--provider <claude|antigravity|codex>] [--json]
          tide-cli analytics [--range <1d|7d|30d>] [--currency <usd|cny>] [--json]
          tide-cli bill [--date YYYY-MM-DD] [--weekly] [--currency <usd|cny>] [--json]
          tide-cli serve [--port <1024-65535>] [--host <0.0.0.0|127.0.0.1>] [--token-env <VAR>] [--no-initial-refresh]
          tide-cli --version
          tide-cli --help
        """)
    }
}
