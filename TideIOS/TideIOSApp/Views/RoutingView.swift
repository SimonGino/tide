import SwiftUI
import TideModels

enum RoutingListFilter: String, CaseIterable, Identifiable {
    case all
    case rerouted
    case error

    var id: Self { self }
}

enum RoutingGrouping: String, CaseIterable, Identifiable {
    case request = "按请求"
    case session = "按会话"
    case channel = "按渠道"

    var id: Self { self }
}

/// Tab 3: read-only live routing observability stage + 1:1 magpie-remote route cards.
struct RoutingView: View {
    @Bindable var store: TideIOSStore
    var isActive: Bool = true

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("tide.ios.routingShowBird") private var showBird = true
    @State private var filter: RoutingListFilter = .all
    @State private var grouping: RoutingGrouping = .request
    @State private var inspectedRoute: RoutingRecord?
    @State private var selectedRouteID: Int64?
    @State private var recentActivity = false

    private var pollingKey: String {
        "\(isActive)|\(scenePhase == .active)|\(store.selectedRoutingDate ?? "live")|\(store.isDemoMode)|\(store.isConfigured)"
    }

    private var response: RemoteRoutingResponse? {
        store.routing
    }

    private var isLiveMode: Bool {
        store.selectedRoutingDate == nil
    }

    private var filteredRoutes: [RoutingRecord] {
        guard let routes = response?.routes else { return [] }
        switch filter {
        case .all: return routes
        case .rerouted: return routes.filter(\.isRerouted)
        case .error: return routes.filter(\.isError)
        }
    }

    /// User-pinned route wins, then the first in-flight route (magpie-remote order),
    /// otherwise the first filtered route, otherwise the newest route.
    private var stageRoute: RoutingRecord? {
        if let selectedRouteID, let pinned = response?.routes.first(where: { $0.id == selectedRouteID }) {
            return pinned
        }
        return response?.routes.first(where: \.isPending)
            ?? filteredRoutes.first
            ?? response?.routes.first
    }

    private var pinnedRoute: RoutingRecord? {
        guard let selectedRouteID else { return nil }
        return response?.routes.first(where: { $0.id == selectedRouteID })
    }

    /// Animate the stage while a request is in flight, during a demo pulse, for a short
    /// burst when a new live route arrives, and (in Demo Mode) on today's view so the
    /// flying magpies are visible immediately. Never animates historical dates.
    private var isStageAnimating: Bool {
        guard !reduceMotion, isActive, scenePhase == .active else { return false }
        let isTodayView = isLiveMode || response?.isToday == true
        guard isTodayView else { return false }
        if store.isRoutingPulseActive { return true }
        if stageRoute?.isPending == true { return true }
        if store.isDemoMode { return true }
        if isLiveMode && recentActivity { return true }
        return false
    }

    private func sessionSeries(for route: RoutingRecord) -> [RoutingContextSessionPoint] {
        guard let sessionID = route.sessionID, !sessionID.isEmpty, let routes = response?.routes else { return [] }
        let points = routes
            .filter { $0.sessionID == sessionID && ($0.prompt?.tokens ?? 0) > 0 }
            .sorted { $0.timestamp == $1.timestamp ? $0.id < $1.id : $0.timestamp < $1.timestamp }
            .map { RoutingContextSessionPoint(id: $0.id, tokens: $0.prompt?.tokens ?? 0, timestamp: $0.timestamp) }
        return points.count >= 2 ? points : []
    }

    private var sourcePillText: String {
        if store.isDemoMode { return "演示模式" }
        if !isLiveMode { return "历史只读" }
        switch response?.liveSource {
        case "trace": return "长轮询 trace · 真实时"
        case "jsonl": return "本地 jsonl · 2s"
        default: return store.isConfigured ? "连接中…" : "未连接"
        }
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 12) {
                    if store.isDemoMode || isLiveMode {
                        sourceStrip
                    }

                    if let response, store.selectedRoutingDate == nil || store.selectedRoutingDate == response.selectedDate {
                        if let error = store.sectionErrors[.routing] {
                            Label(error, systemImage: "exclamationmark.triangle")
                                .font(.caption)
                                .foregroundStyle(.orange)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if pinnedRoute != nil {
                            pinnedBanner
                                .transition(.opacity.combined(with: .move(edge: .top)))
                        }
                        if let stageRoute {
                            RoutingStageView(
                                route: stageRoute,
                                stats: response.stats,
                                filter: $filter,
                                strictAccountMasking: store.strictAccountMasking,
                                isLive: response.isToday && isLiveMode && !store.isDemoMode,
                                isPulseActive: isStageAnimating,
                                routes: response.routes,
                                liveSource: store.isDemoMode ? nil : response.liveSource,
                                gatewayAddress: response.gatewayAddress,
                                showBird: showBird,
                                pairing: store.pairingConfig
                            )
                            if stageRoute.prompt != nil {
                                RoutingContextWindowCard(
                                    route: stageRoute,
                                    sessionSeries: sessionSeries(for: stageRoute),
                                    foldable: true,
                                    onSelectRoute: { id in
                                        pinRoute(id)
                                    }
                                )
                                .id("routing-context")
                                .transition(.opacity)
                            }
                        }

                        groupingPicker
                            .id("routing-requests")

                        contentList(response)
                    } else if !store.isDemoMode && !store.isConfigured {
                        ContentUnavailableView(
                            "尚未连接 Mac",
                            systemImage: "arrow.triangle.branch",
                            description: Text("配对 Mac 后即可查看 Magpie 实时路由轨迹（只读观测）。")
                        )
                        .padding(.top, 50)
                    } else if store.isLoadingRouting {
                        ProgressView("正在读取路由日志…")
                            .padding(.top, 60)
                    } else {
                        SectionLoadFailure(message: store.sectionErrors[.routing]) {
                            await store.refreshRouting(date: store.selectedRoutingDate, incremental: false)
                        }
                    }
                }
                .padding(.horizontal, 13)
                .padding(.vertical, 10)
                }
                .onAppear {
                    if let target = ProcessInfo.processInfo.environment["TIDE_INITIAL_SCROLL"], !target.isEmpty {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                            proxy.scrollTo(target, anchor: .top)
                        }
                    }
                }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("路由")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        store.strictAccountMasking.toggle()
                    } label: {
                        Label(
                            store.strictAccountMasking ? "已打码" : "隐藏账号",
                            systemImage: store.strictAccountMasking ? "eye.slash.fill" : "eye"
                        )
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 2)
                    }
                    .accessibilityLabel(store.strictAccountMasking ? "已开启严格账号隐藏" : "开启严格账号隐藏")
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    dateMenu
                    overflowMenu
                }
            }
            .refreshable {
                await store.refreshRouting(date: store.selectedRoutingDate, incremental: false)
            }
            .task(id: pollingKey) {
                await runPollingLoop()
            }
            .task(id: response?.latestID) {
                await flashRecentActivity()
            }
            .onChange(of: store.selectedRoutingDate) { _, _ in
                selectedRouteID = nil
            }
            .onChange(of: response?.selectedDate) { _, _ in
                selectedRouteID = nil
            }
            .onChange(of: response?.routes.map(\.id)) { _, newIDs in
                if let pinned = selectedRouteID, !(newIDs?.contains(pinned) ?? false) {
                    selectedRouteID = nil
                }
            }
            .sheet(item: $inspectedRoute) { route in
                RouteDetailSheet(
                    route: route,
                    strictAccountMasking: store.strictAccountMasking,
                    pairing: store.pairingConfig
                )
            }
        }
    }

    private func pinRoute(_ id: Int64) {
        if reduceMotion {
            selectedRouteID = id
        } else {
            withAnimation(.snappy(duration: 0.3)) { selectedRouteID = id }
        }
    }

    private func clearPin() {
        if reduceMotion {
            selectedRouteID = nil
        } else {
            withAnimation(.snappy(duration: 0.3)) { selectedRouteID = nil }
        }
    }

    /// Briefly animate the stage when a fresh live route arrives, then go idle for battery.
    private func flashRecentActivity() async {
        guard !store.isDemoMode, isLiveMode, isActive, scenePhase == .active, !reduceMotion, response?.latestID ?? 0 > 0 else {
            recentActivity = false
            return
        }
        recentActivity = true
        do { try await Task.sleep(for: .seconds(4)) } catch {
            // Do not clear on cancellation — a newer arrival task may already own `recentActivity`.
            return
        }
        if !Task.isCancelled { recentActivity = false }
    }

    private var pinnedBanner: some View {
        HStack(spacing: 7) {
            Image(systemName: "pin.fill")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(RoutingStagePalette.color(for: stageRoute?.agent ?? "claude"))
            Text("正在查看 #\(pinnedRoute.map { String($0.id) } ?? "--")")
                .font(.system(size: 11, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(.secondary)
            if let agent = pinnedRoute?.agent, !agent.isEmpty {
                Text("· \(agent)")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Button {
                clearPin()
            } label: {
                Text("回到实时")
                    .font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color(.tertiarySystemFill), in: Capsule())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.primary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color(.separator).opacity(0.4), lineWidth: 0.65)
        )
    }

    // MARK: - True Real-Time Long-Polling Loop

    /// Live mode:
    /// - First request is immediate (`wait: false`).
    /// - If the server says `liveSource == "trace"`, switch to true HTTP long-poll (`wait: true`, `afterSeq`),
    ///   with a tiny 0.25s coalesce pause between polls so CPU stays light.
    /// - If the server falls back to `"jsonl"`, poll every 2s with exponential backoff on failure.
    private func runPollingLoop() async {
        guard isActive, scenePhase == .active else { return }
        var delay = 2.0
        var incremental = false
        var isLongPollTrace = false

        while !Task.isCancelled {
            if let deadline = store.routingRetryAfterDate, deadline > Date() {
                do { try await Task.sleep(for: .seconds(min(86_400, deadline.timeIntervalSinceNow))) }
                catch { return }
                continue
            }

            let useWait = incremental && isLongPollTrace && isLiveMode && !store.isDemoMode && store.isConfigured
            await store.refreshRouting(date: store.selectedRoutingDate, incremental: incremental, wait: useWait)

            guard !Task.isCancelled, store.selectedRoutingDate == nil, !store.isDemoMode,
                  store.isConfigured, isActive, scenePhase == .active else { return }

            let failed = store.sectionErrors[.routing] != nil
            if failed {
                // Exponential backoff, capped at 15s.
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                delay = min(15, delay * 2)
                incremental = true
                continue
            }

            delay = 2
            incremental = true
            if store.routing?.liveSource == "trace" {
                isLongPollTrace = true
                // Brief coalesce pause between long-poll returns.
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            } else {
                isLongPollTrace = false
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
            }
        }
    }

    // MARK: - Source Strip

    private var sourceStrip: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(store.isDemoMode ? Color.orange : liveDotColor)
                .frame(width: 6, height: 6)
            Text(sourcePillText)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.secondary)
            if let addr = response?.gatewayAddress, let host = URL(string: addr)?.host, let port = URL(string: addr)?.port {
                Text("\(host):\(port)")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if response?.routes.contains(where: \.isPending) == true {
                Text("\(response?.routes.filter(\.isPending).count ?? 0) 个进行中")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(RoutingStagePalette.color(for: "claude"))
            }
            if store.isDemoMode {
                Button {
                    Task { await store.simulateDemoRoute(failover: false) }
                } label: {
                    Text("⚡ 模拟请求")
                        .font(.system(size: 10.5, weight: .semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(RoutingStagePalette.color(for: "claude"))
                Button {
                    Task { await store.simulateDemoRoute(failover: true) }
                } label: {
                    Text("⚠ 429 转移")
                        .font(.system(size: 10.5, weight: .semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.orange)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color(.separator).opacity(0.4), lineWidth: 0.65)
        )
    }

    private var liveDotColor: Color {
        if response?.liveSource == "trace" { return .green }
        return store.isConfigured ? Color(.systemTeal) : .secondary
    }

    // MARK: - Toolbar Menus

    private var dateMenu: some View {
        let title: String = {
            if store.isDemoMode {
                return store.selectedRoutingDate ?? "今天"
            }
            if let selected = store.selectedRoutingDate {
                return selected
            }
            return "● Live · 实时"
        }()

        return Menu {
            Button {
                store.selectedRoutingDate = nil
            } label: {
                Label("● Live · 今天", systemImage: store.selectedRoutingDate == nil ? "checkmark" : "circle")
            }
            if let dates = response?.availableDates, !dates.isEmpty {
                Divider()
                ForEach(dates, id: \.self) { date in
                    Button {
                        store.selectedRoutingDate = date
                    } label: {
                        Label(date, systemImage: store.selectedRoutingDate == date ? "checkmark" : "calendar")
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: store.selectedRoutingDate == nil ? "dot.radiowaves.left.and.right" : "calendar")
                    .font(.caption.weight(.semibold))
                Text(title)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(.thinMaterial, in: Capsule())
        }
    }

    private var overflowMenu: some View {
        Menu {
            Button {
                showBird.toggle()
            } label: {
                Label(showBird ? "舞台飞鸟动效：开" : "舞台飞鸟动效：关", systemImage: showBird ? "bird.fill" : "bird")
            }
            Divider()
            Button {
                store.strictAccountMasking.toggle()
            } label: {
                Label(store.strictAccountMasking ? "关闭账号隐藏" : "隐藏账号（2A 打码）",
                      systemImage: store.strictAccountMasking ? "eye" : "eye.slash")
            }
            if store.isDemoMode {
                Divider()
                Button {
                    Task { await store.simulateDemoRoute(failover: false) }
                } label: {
                    Label("模拟实时请求", systemImage: "bolt.horizontal")
                }
                Button {
                    Task { await store.simulateDemoRoute(failover: true) }
                } label: {
                    Label("模拟 429 故障转移", systemImage: "arrow.triangle.swap")
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.subheadline.weight(.semibold))
        }
    }

    // MARK: - Grouping Picker

    private var groupingPicker: some View {
        Picker("分组方式", selection: $grouping) {
            ForEach(RoutingGrouping.allCases) { item in
                Text(item.rawValue).tag(item)
            }
        }
        .pickerStyle(.segmented)
    }

    // MARK: - Content List

    @ViewBuilder
    private func contentList(_ response: RemoteRoutingResponse) -> some View {
        let routes = filteredRoutes
        if routes.isEmpty {
            ContentUnavailableView(
                "当前筛选下没有路由",
                systemImage: "line.3.horizontal.decrease.circle",
                description: Text(filter == .all ? "该日期暂无路由记录。" : "切换到「全部」或刷新后再试。")
            )
            .padding(.top, 20)
        } else {
            switch grouping {
            case .request:
                LazyVStack(spacing: 8) {
                    ForEach(routes) { route in
                        routeButton(route)
                    }
                }
            case .session:
                LazyVStack(spacing: 10) {
                    ForEach(sessionGroups(routes)) { group in
                        groupCard(
                            title: group.title,
                            subtitle: group.subtitle,
                            icon: "bubble.left.and.text.bubble.right",
                            routes: group.routes
                        )
                    }
                }
            case .channel:
                LazyVStack(spacing: 10) {
                    ForEach(channelGroups(routes)) { group in
                        groupCard(
                            title: group.title,
                            subtitle: group.subtitle,
                            icon: "square.stack.3d.up",
                            routes: group.routes
                        )
                    }
                }
            }
        }
    }

    private struct RouteGroupSection: Identifiable {
        let id: String
        let title: String
        let subtitle: String
        let routes: [RoutingRecord]
    }

    private func sessionGroups(_ routes: [RoutingRecord]) -> [RouteGroupSection] {
        var order: [String] = []
        var buckets: [String: [RoutingRecord]] = [:]
        for route in routes {
            let key = route.sessionID ?? "未知会话"
            if buckets[key] == nil {
                order.append(key)
                buckets[key] = []
            }
            buckets[key, default: []].append(route)
        }
        return order.map { key in
            let list = buckets[key] ?? []
            let cost = list.reduce(0) { $0 + $1.costUSD }
            let agent = list.first?.agent ?? "--"
            let title = key == "未知会话" ? key : "#\(String(key.prefix(14)))"
            return RouteGroupSection(
                id: key,
                title: title,
                subtitle: "\(agent) · \(list.count) 次 · \(String(format: "$%.2f", cost))",
                routes: list
            )
        }
    }

    private func channelGroups(_ routes: [RoutingRecord]) -> [RouteGroupSection] {
        var order: [String] = []
        var buckets: [String: [RoutingRecord]] = [:]
        for route in routes {
            let key = route.provider ?? route.group?.name ?? "未知渠道"
            if buckets[key] == nil {
                order.append(key)
                buckets[key] = []
            }
            buckets[key, default: []].append(route)
        }
        return order.map { key in
            let list = buckets[key] ?? []
            let cost = list.reduce(0) { $0 + $1.costUSD }
            let failures = list.filter { $0.isError || $0.isRerouted }.count
            return RouteGroupSection(
                id: key,
                title: key,
                subtitle: "\(list.count) 次 · \(String(format: "$%.2f", cost))\(failures > 0 ? " · 异常 \(failures)" : "")",
                routes: list
            )
        }
    }

    private func groupCard(title: String, subtitle: String, icon: String, routes: [RoutingRecord]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(RoutingStagePalette.color(for: routes.first?.agent ?? title))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Spacer()
            }
            ForEach(routes) { route in
                routeButton(route)
            }
        }
        .padding(10)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color(.separator).opacity(0.35), lineWidth: 0.65)
        )
    }

    private func routeButton(_ route: RoutingRecord) -> some View {
        let isCurrent = stageRoute?.id == route.id
        return ZStack(alignment: .topTrailing) {
            Button {
                if isCurrent {
                    inspectedRoute = route
                } else {
                    pinRoute(route.id)
                }
            } label: {
                RoutingRouteRow(route: route, pairing: store.pairingConfig, isCurrent: isCurrent)
            }
            .buttonStyle(RouteCardPressStyle())

            Button {
                inspectedRoute = route
            } label: {
                Image(systemName: "info.circle")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(isCurrent ? Color.accentColor : Color.secondary)
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.top, 2)
            .padding(.trailing, 3)
            .accessibilityLabel("查看路由 #\(String(route.id)) 详情")
        }
    }
}

private struct RouteCardPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.988 : 1)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

// MARK: - Route Card (1:1 magpie-remote Left 3.5pt Accent Bar)

struct RoutingRouteRow: View {
    let route: RoutingRecord
    var pairing: TidePairingConfig? = nil
    var isCurrent: Bool = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var stripePulse = false

    private var stripeColor: Color {
        if route.isPending { return RoutingStagePalette.color(for: route.agent) }
        if route.isError { return .red }
        if route.isRerouted || route.movedTo != nil || route.isModelMismatch { return .orange }
        return .green
    }

    private var statusChip: (text: String, tint: Color, filled: Bool) {
        if route.isPending {
            return ("● 回答中…", RoutingStagePalette.color(for: route.agent), false)
        }
        if route.isError {
            return ("HTTP \(route.status ?? 0)", .red, false)
        }
        if let status = route.status {
            return ("\(status) OK", .green, false)
        }
        if route.isRerouted || route.movedTo != nil {
            return ("改派", .orange, false)
        }
        return ("完成", .secondary, false)
    }

    private var timeText: String {
        route.timestamp.formatted(.dateTime.hour().minute())
    }

    private var costText: String {
        if route.isPending { return "…" }
        return String(format: "$%.3f", route.costUSD)
    }

    private var titleModel: String {
        route.model ?? route.servedModel ?? "--"
    }

    private var subtitle: String {
        if let title = route.sessionTitle, !title.isEmpty { return title }
        if let folder = route.folder, !folder.isEmpty { return "\(folder) · #\(String(route.id))" }
        return "#\(String(route.id))"
    }

    var body: some View {
        HStack(spacing: 0) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(stripeColor)
                .frame(width: 3.5)
                .padding(.vertical, 7)
                .padding(.leading, 7)
                .opacity(route.isPending && !reduceMotion ? (stripePulse ? 1.0 : 0.45) : 1.0)
                .shadow(color: route.isPending ? stripeColor.opacity(0.55) : .clear, radius: 3)
                .onAppear { updateStripePulse() }
                .onChange(of: route.isPending) { _, _ in updateStripePulse() }
                .onChange(of: reduceMotion) { _, _ in updateStripePulse() }

            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .center, spacing: 8) {
                    TideColorBrandIcon(
                        name: route.agent,
                        icon: route.icon,
                        kind: .agent,
                        size: 26,
                        cornerRadius: 6,
                        pairing: pairing
                    )

                    VStack(alignment: .leading, spacing: 1) {
                        Text(titleModel)
                            .font(.system(size: 13, weight: .bold, design: .monospaced))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Text(subtitle)
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)

                    Text(statusChip.text)
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(statusChip.tint.opacity(0.15), in: Capsule())
                        .foregroundStyle(statusChip.tint)
                        .lineLimit(1)
                }
                .padding(.trailing, 24)

                if let moved = route.movedTo, !moved.isEmpty {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.triangle.swap")
                            .font(.system(size: 9, weight: .bold))
                        Text("改派转移至: \(moved)")
                            .font(.system(size: 10, weight: .semibold))
                        if let why = route.movedWhy, !why.isEmpty {
                            Text("· \(why)")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }

                HStack(spacing: 5) {
                    Text(route.provider ?? route.group?.name ?? "--")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    if isCurrent {
                        Text("正在查看")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(RoutingStagePalette.color(for: route.agent))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(RoutingStagePalette.color(for: route.agent).opacity(0.14), in: Capsule())
                    }
                    if route.affinity?.kept == true {
                        Text("亲和命中")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.cyan)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color.cyan.opacity(0.14), in: RoundedRectangle(cornerRadius: 3, style: .continuous))
                    }
                    if let masked = route.masked, masked.count > 0 {
                        Text("🛡 \(masked.count)")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.purple)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color.purple.opacity(0.14), in: RoundedRectangle(cornerRadius: 3, style: .continuous))
                    }
                    if route.isModelMismatch, let served = route.servedModel {
                        Text("⚠ 实答 \(served)")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.orange)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Text(timeText)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.tertiary)
                    Text("·")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                    Text(costText)
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(route.isPending ? Color.secondary : Color.green)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8.5)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(
                    isCurrent ? RoutingStagePalette.color(for: route.agent).opacity(0.65) : Color(.separator).opacity(0.35),
                    lineWidth: isCurrent ? 1.2 : 0.65
                )
        )
        .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
    }

    private func updateStripePulse() {
        guard route.isPending, !reduceMotion else {
            stripePulse = false
            return
        }
        stripePulse = false
        withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) {
            stripePulse = true
        }
    }
}
