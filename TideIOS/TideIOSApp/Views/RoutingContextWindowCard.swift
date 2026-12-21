import SwiftUI
import UIKit
import TideModels

/// One request's prompt tokens inside a session, used by the context card's
/// session growth sparkline.
struct RoutingContextSessionPoint: Identifiable, Equatable {
    let id: Int64
    let tokens: Int
    let timestamp: Date
}

/// Magpie-style Context Window card: fill & cache metrics, a squarified treemap
/// or 400-cell waffle grid over the window, a 7-part legend, an item breakdown,
/// and a session growth sparkline. Adapts natively to iOS light & dark mode.
struct RoutingContextWindowCard: View {
    let route: RoutingRecord
    var sessionSeries: [RoutingContextSessionPoint] = []
    var foldable: Bool = true
    var onSelectRoute: ((Int64) -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @AppStorage("tide.ios.routingContextFolded") private var folded = false
    @AppStorage("tide.ios.routingContextLook") private var lookRaw = "map"
    @State private var focus: ContextFocus?
    @State private var callout: ContextCallout?
    @State private var contentFilter: String = "all"
    @State private var showAllItems = false
    @State private var livePulse = false

    var body: some View {
        if let prompt = route.prompt {
            cardBody(prompt)
        }
    }

    private var isFolded: Bool { foldable && folded }
    private var isGridLook: Bool { lookRaw == "grid" }

    @ViewBuilder
    private func cardBody(_ prompt: RoutingPromptSummary) -> some View {
        let tokens = max(0, prompt.tokens ?? 0)
        let window = max(0, prompt.window ?? 0)
        let parts = RoutingContextModel.normalizedParts(prompt.parts, totalTokens: tokens)

        VStack(alignment: .leading, spacing: 12) {
            header(prompt: prompt, tokens: tokens, window: window, parts: parts)
            if !isFolded {
                topMetrics(prompt: prompt, tokens: tokens, window: window)
                visualizer(prompt: prompt, tokens: tokens, window: window, parts: parts)
                legend(parts: parts, tokens: tokens, window: window)
                contents(parts: parts, tokens: tokens)
                footer(prompt: prompt, window: window)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color(.separator).opacity(0.55), lineWidth: 0.8)
        )
        .onChange(of: route.id) { _, _ in resetSelection() }
        .onChange(of: route.isPending) { _, _ in updatePulse() }
        .onAppear { updatePulse() }
        .task(id: route.id) { updatePulse() }
    }

    // MARK: - Header

    private func header(prompt: RoutingPromptSummary, tokens: Int, window: Int, parts: [ContextPartShare]) -> some View {
        HStack(spacing: 8) {
            if foldable {
                Button {
                    if reduceMotion {
                        folded.toggle()
                    } else {
                        withAnimation(.snappy(duration: 0.25)) { folded.toggle() }
                    }
                    callout = nil
                    focus = nil
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.tertiary)
                            .rotationEffect(.degrees(isFolded ? -90 : 0))
                        Text("上下文窗口")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.primary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isFolded ? "展开上下文窗口" : "折叠上下文窗口")
            } else {
                Text("上下文窗口")
                    .font(.system(size: 13, weight: .semibold))
            }

            if isFolded {
                Text(foldedSummary(tokens: tokens, window: window))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .fixedSize()
                foldedStackBar(parts: parts, tokens: tokens, window: window)
            }

            Spacer(minLength: 4)

            if let model = route.model ?? route.servedModel, !model.isEmpty {
                Text(model)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .layoutPriority(-1)
            }

            statusPill(prompt: prompt)
        }
    }

    private func foldedSummary(tokens: Int, window: Int) -> String {
        guard window > 0 else { return "\(RoutingContextModel.fmtK(tokens)) tokens" }
        let full = Double(tokens) / Double(window)
        return "\(RoutingContextModel.fmtK(tokens)) / \(RoutingContextModel.fmtK(window)) · \(RoutingContextModel.percentText(full))"
    }

    private func foldedStackBar(parts: [ContextPartShare], tokens: Int, window: Int) -> some View {
        let scale = Double(max(window, tokens, 1))
        return GeometryReader { geo in
            HStack(spacing: 0) {
                ForEach(parts) { part in
                    Rectangle()
                        .fill(RoutingContextPalette.color(for: part.kind))
                        .frame(width: geo.size.width * CGFloat(Double(max(0, part.tokens)) / scale))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minWidth: 28, idealWidth: 112, maxWidth: 150, minHeight: 6, idealHeight: 6, maxHeight: 6)
        .background(Color(.tertiarySystemFill), in: Capsule())
        .clipShape(Capsule())
        .animation(reduceMotion ? nil : .snappy(duration: 0.45), value: route.id)
    }

    private func statusPill(prompt: RoutingPromptSummary) -> some View {
        let live = route.isPending
        let counted = !live && prompt.counted == true
        let word = live ? "实时" : (counted ? "实测" : "估算")
        let dotColor: Color = live ? .green : (counted ? .green : Color(.tertiaryLabel))
        let foreground: Color = live ? .green : (counted ? .green : .secondary)
        return HStack(spacing: 5) {
            Circle()
                .fill(dotColor)
                .frame(width: 6, height: 6)
                .opacity(live && livePulse ? 0.35 : 1)
                .scaleEffect(live && livePulse ? 0.82 : 1)
            Text(word)
                .font(.system(size: 11, weight: .medium))
                .monospacedDigit()
                .fixedSize()
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(live ? Color.green.opacity(0.12) : Color(.tertiarySystemFill), in: Capsule())
        .foregroundStyle(foreground)
        .fixedSize()
    }

    private func updatePulse() {
        guard route.isPending, !reduceMotion else {
            livePulse = false
            return
        }
        livePulse = false
        withAnimation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true)) {
            livePulse = true
        }
    }

    // MARK: - Top Metrics

    @ViewBuilder
    private func topMetrics(prompt: RoutingPromptSummary, tokens: Int, window: Int) -> some View {
        let cacheTotal = route.inputTokens + route.cacheReadTokens + route.cacheWriteTokens
        HStack(alignment: .top, spacing: 14) {
            contextStat(tokens: tokens, window: window)
                .frame(maxWidth: .infinity, alignment: .leading)
            if cacheTotal > 0 {
                cacheStat(total: cacheTotal)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func contextStat(tokens: Int, window: Int) -> some View {
        let full = window > 0 ? Double(tokens) / Double(window) : 0
        let health = RoutingContextModel.health(full: full)
        let free = max(0, window - tokens)
        let subline: String = {
            guard window > 0 else { return "模型窗口未知" }
            let pct = RoutingContextModel.percentText(full)
            if let turns = headroom(free: free) {
                if turns >= 999 { return "\(pct) 已用 · 余量充足" }
                return "\(pct) 已用 · ~\(turns) 次请求余量"
            }
            return "\(pct) 已用 · 剩余 \(RoutingContextModel.fmtK(free))"
        }()
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("上下文已用")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                if window > 0 {
                    Text(health.label)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(health.color)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(health.color.opacity(0.14), in: Capsule())
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(RoutingContextModel.fmtK(tokens))
                    .font(.system(size: 26, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(window > 0 ? "/ \(RoutingContextModel.fmtK(window)) tokens" : "tokens")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            Text(subline)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
    }

    private func cacheStat(total: Int) -> some View {
        let known = !route.isPending
        let read = min(max(0, route.cacheReadTokens), total)
        let ratio = total > 0 ? Double(read) / Double(total) : 0
        return VStack(alignment: .leading, spacing: 4) {
            Text("提示缓存")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(known ? RoutingContextModel.percentText(ratio) : "—")
                    .font(.system(size: 26, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text("命中")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color(.tertiarySystemFill))
                    Capsule()
                        .fill(Color.green.opacity(0.85))
                        .frame(width: known ? max(2, geo.size.width * CGFloat(ratio)) : 0)
                }
            }
            .frame(height: 5)
            Text(known
                 ? "\(RoutingContextModel.fmtK(read)) 缓存 · \(RoutingContextModel.fmtK(max(0, total - read))) 新增"
                 : "等待响应后读取")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
    }

    private func headroom(free: Int) -> Int? {
        guard sessionSeries.count >= 2 else { return nil }
        var steps: [Int] = []
        for i in 1..<sessionSeries.count {
            let prev = sessionSeries[i - 1].tokens
            let cur = sessionSeries[i].tokens
            let delta = cur - prev
            if delta > 0 && Double(cur) >= Double(prev) * 0.6 { steps.append(delta) }
        }
        guard !steps.isEmpty else { return nil }
        let sorted = steps.sorted()
        let median = sorted[sorted.count / 2]
        return median > 0 ? free / median : nil
    }

    // MARK: - Visualizer

    @ViewBuilder
    private func visualizer(prompt: RoutingPromptSummary, tokens: Int, window: Int, parts: [ContextPartShare]) -> some View {
        if isGridLook {
            waffleView(prompt: prompt, tokens: tokens, window: window)
        } else {
            treemapView(prompt: prompt, tokens: tokens, window: window)
        }
    }

    private func treemapView(prompt: RoutingPromptSummary, tokens: Int, window: Int) -> some View {
        let mapHeight: CGFloat = horizontalSizeClass == .regular ? 232 : 196
        let scale = max(window, tokens, 1)
        return VStack(alignment: .leading, spacing: 8) {
            GeometryReader { geo in
                let tiles = RoutingContextModel.tiles(prompt: prompt, window: window, size: geo.size)
                ZStack(alignment: .topLeading) {
                    ForEach(tiles) { tile in
                        tileView(tile, window: window, scale: scale, promptTokens: tokens)
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                .animation(reduceMotion ? nil : .snappy(duration: 0.45), value: route.id)
                .animation(reduceMotion ? nil : .snappy(duration: 0.45), value: window)
            }
            .frame(height: mapHeight)
            if let callout {
                calloutStrip(callout)
            }
        }
    }

    private func tileView(_ tile: ContextTile, window: Int, scale: Int, promptTokens: Int) -> some View {
        let color = tile.isFree ? Color.primary : RoutingContextPalette.color(for: tile.kind)
        let bare = tile.rect.width < 36 || tile.rect.height < 24
        let low = (tile.rect.height < 40 || tile.rect.width < 46) && !bare
        let compact = tile.rect.width < 68
        let selected = focus != nil && tileMatchesFocus(tile)
        let dimmed = focus != nil && !tileMatchesFocus(tile)
        let title = RoutingContextModel.tileTitle(tile, window: window)
        let subtitle = RoutingContextModel.tileSubtitle(tile, window: window, scale: scale)

        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(tile.isFree ? Color.primary.opacity(0.025) : color.opacity(selected ? 0.22 : 0.14))
            if tile.isFree {
                DiagonalHatchShape()
                    .stroke(Color.primary.opacity(0.07), lineWidth: 1)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(
                    tile.isFree
                        ? Color.primary.opacity(selected ? 0.30 : 0.12)
                        : color.opacity(selected ? 0.58 : 0.32),
                    lineWidth: selected ? 1.4 : 1
                )
            if !bare {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: compact ? 10.5 : 11.5, weight: .semibold))
                        .foregroundStyle(tile.isFree ? Color.secondary : color)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    if !low {
                        Text(subtitle)
                            .font(.system(size: compact ? 9.5 : 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                }
                .padding(.horizontal, compact ? 5 : 8)
                .padding(.vertical, low ? 4 : 6)
            }
        }
        .frame(width: max(0, tile.rect.width), height: max(0, tile.rect.height))
        .opacity(dimmed ? 0.32 : 1)
        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .onTapGesture { tapTile(tile, window: window, promptTokens: promptTokens) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(subtitle)
        .accessibilityAddTraits(.isButton)
        .position(x: tile.rect.midX, y: tile.rect.midY)
    }

    private func tileMatchesFocus(_ tile: ContextTile) -> Bool {
        switch focus {
        case nil:
            return false
        case .free:
            return tile.isFree
        case .part(let kind):
            return !tile.isFree && tile.kind == kind
        case .item(let kind, let itemID):
            return !tile.isFree && tile.kind == kind && (tile.item?.id == itemID || tile.items.contains(where: { $0.id == itemID }))
        }
    }

    private func tapTile(_ tile: ContextTile, window: Int, promptTokens: Int) {
        let next = RoutingContextModel.focus(for: tile)
        if focus == next && callout?.key == tile.id {
            clearFocus()
            return
        }
        let info = RoutingContextModel.callout(for: tile, window: window, promptTokens: promptTokens)
        if reduceMotion {
            focus = next
            callout = info
        } else {
            withAnimation(.easeInOut(duration: 0.18)) {
                focus = next
                callout = info
            }
        }
    }

    private func calloutStrip(_ info: ContextCallout) -> some View {
        let color = info.kind.map { RoutingContextPalette.color(for: $0) } ?? Color(.systemGray3)
        let topItems = Array(info.items.sorted { $0.tokens > $1.tokens }.prefix(5))
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                    .fill(color)
                    .frame(width: 8, height: 8)
                Text(info.title)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text("\(RoutingContextModel.fmtK(info.tokens)) · \(RoutingContextModel.percentText(info.share))")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .fixedSize()
                Button {
                    clearFocus()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除选中")
            }
            if !topItems.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(topItems) { item in
                        HStack(spacing: 6) {
                            Text(RoutingContextModel.itemDisplayName(item))
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Text(RoutingContextModel.fmtK(item.tokens))
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }
                }
                if info.items.count > topItems.count {
                    Text("还有 \(info.items.count - topItems.count) 项")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Color(.separator).opacity(0.35), lineWidth: 0.6)
        )
    }

    // MARK: - 400-Cell Waffle Grid

    private func waffleView(prompt: RoutingPromptSummary, tokens: Int, window: Int) -> some View {
        let cells = RoutingContextModel.waffleCells(prompt: prompt, window: window)
        let columns = horizontalSizeClass == .regular ? 50 : 25
        let rows = 400 / columns
        return VStack(alignment: .leading, spacing: 8) {
            GeometryReader { geo in
                let gap: CGFloat = 2
                let side = max(1, (geo.size.width - gap * CGFloat(columns - 1)) / CGFloat(columns))
                Canvas { context, _ in
                    for (index, cell) in cells.enumerated() {
                        let col = index % columns
                        let row = index / columns
                        let rect = CGRect(
                            x: CGFloat(col) * (side + gap),
                            y: CGFloat(row) * (side + gap),
                            width: side,
                            height: side
                        )
                        let fill = cell.kind.map { RoutingContextPalette.color(for: $0) } ?? Color(.tertiarySystemFill)
                        let matches = cellMatchesFocus(cell)
                        let opacity: Double = focus == nil ? 1 : (matches ? 1 : 0.18)
                        let grow: CGFloat = (focus != nil && matches) ? 0.6 : 0
                        context.opacity = opacity
                        context.fill(
                            Path(roundedRect: rect.insetBy(dx: -grow, dy: -grow), cornerRadius: 2),
                            with: .color(fill)
                        )
                    }
                }
                .contentShape(Rectangle())
                .gesture(
                    SpatialTapGesture().onEnded { value in
                        tapWaffleCell(at: value.location, columns: columns, rows: rows, side: side, gap: gap, cells: cells, prompt: prompt, tokens: tokens, window: window)
                    }
                )
            }
            .aspectRatio(CGFloat(columns) / CGFloat(rows), contentMode: .fit)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: focus)
            if let callout {
                calloutStrip(callout)
            }
        }
    }

    private func cellMatchesFocus(_ cell: ContextWaffleCell) -> Bool {
        switch focus {
        case nil:
            return true
        case .free:
            return cell.kind == nil
        case .part(let kind):
            return cell.kind == kind
        case .item(let kind, let itemID):
            return cell.kind == kind && cell.itemID == itemID
        }
    }

    private func tapWaffleCell(
        at location: CGPoint,
        columns: Int,
        rows: Int,
        side: CGFloat,
        gap: CGFloat,
        cells: [ContextWaffleCell],
        prompt: RoutingPromptSummary,
        tokens: Int,
        window: Int
    ) {
        guard location.x >= 0, location.y >= 0, side > 0 else { return }
        let stride = side + gap
        let col = Int(location.x / stride)
        let row = Int(location.y / stride)
        guard col >= 0, col < columns, row >= 0, row < rows else { return }
        let localX = location.x - CGFloat(col) * stride
        let localY = location.y - CGFloat(row) * stride
        guard localX <= side, localY <= side else { return }
        let index = row * columns + col
        guard cells.indices.contains(index) else { return }
        let cell = cells[index]
        let scale = max(window, tokens, 1)
        let parts = RoutingContextModel.normalizedParts(prompt.parts, totalTokens: tokens)

        let next: ContextFocus
        let info: ContextCallout
        if let kind = cell.kind {
            let part = parts.first(where: { $0.kind == kind })
            if let itemID = cell.itemID, let item = part?.items.first(where: { $0.id == itemID }) {
                next = .item(kind: kind, itemID: itemID)
                info = ContextCallout(
                    key: "cell|\(kind)|\(itemID)",
                    kind: kind,
                    title: RoutingContextModel.itemDisplayName(item),
                    tokens: item.tokens,
                    share: Double(item.tokens) / Double(max(1, tokens)),
                    items: []
                )
            } else {
                next = .part(kind)
                let partTokens = part?.tokens ?? 0
                info = ContextCallout(
                    key: "cell|\(kind)",
                    kind: kind,
                    title: RoutingContextPalette.partName(kind),
                    tokens: partTokens,
                    share: Double(partTokens) / Double(max(1, tokens)),
                    items: part?.items ?? []
                )
            }
        } else {
            next = .free
            let freeTokens = max(0, window - tokens)
            info = ContextCallout(
                key: "cell|free",
                kind: nil,
                title: "剩余空间",
                tokens: freeTokens,
                share: Double(freeTokens) / Double(scale),
                items: []
            )
        }

        if focus == next && callout?.key == info.key {
            clearFocus()
            return
        }
        if reduceMotion {
            focus = next
            callout = info
        } else {
            withAnimation(.easeInOut(duration: 0.18)) {
                focus = next
                callout = info
            }
        }
    }

    // MARK: - Legend + Look Switcher

    private func legend(parts: [ContextPartShare], tokens: Int, window: Int) -> some View {
        HStack(alignment: .top, spacing: 8) {
            ContextFlowLayout(spacing: 10, lineSpacing: 4) {
                ForEach(parts) { part in
                    legendChip(
                        color: RoutingContextPalette.color(for: part.kind),
                        label: RoutingContextPalette.partName(part.kind),
                        tokens: part.tokens,
                        focused: focus == .part(part.kind)
                    ) {
                        togglePartFocus(part.kind)
                    }
                }
                if window > tokens {
                    legendChip(
                        color: Color(.systemGray3),
                        label: "剩余空间",
                        tokens: window - tokens,
                        focused: focus == .free
                    ) {
                        toggleFreeFocus(window: window, tokens: tokens)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            lookSwitcher
        }
    }

    private func legendChip(color: Color, label: String, tokens: Int, focused: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                    .fill(color)
                    .frame(width: 8, height: 8)
                Text(label)
                    .font(.system(size: 11.5))
                    .foregroundStyle(focused ? Color.primary : Color.secondary)
                    .lineLimit(1)
                Text(RoutingContextModel.fmtK(tokens))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
            }
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(focused ? Color.primary.opacity(0.08) : Color.clear, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(label) \(RoutingContextModel.fmtK(tokens)) tokens")
        .accessibilityAddTraits(focused ? .isSelected : [])
    }

    private func togglePartFocus(_ kind: String) {
        let next: ContextFocus? = focus == .part(kind) ? nil : .part(kind)
        if reduceMotion {
            focus = next
            callout = nil
        } else {
            withAnimation(.easeInOut(duration: 0.18)) {
                focus = next
                callout = nil
            }
        }
    }

    private func toggleFreeFocus(window: Int, tokens: Int) {
        let next: ContextFocus? = focus == .free ? nil : .free
        if reduceMotion {
            focus = next
        } else {
            withAnimation(.easeInOut(duration: 0.18)) { focus = next }
        }
        callout = nil
    }

    private var lookSwitcher: some View {
        HStack(spacing: 2) {
            lookButton("map", icon: "square.grid.2x2", label: "分块地图")
            lookButton("grid", icon: "square.grid.3x3.fill", label: "400 格矩阵")
        }
        .padding(2)
        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .fixedSize()
    }

    private func lookButton(_ value: String, icon: String, label: String) -> some View {
        let on = lookRaw == value
        return Button {
            guard lookRaw != value else { return }
            if reduceMotion {
                lookRaw = value
                focus = nil
                callout = nil
            } else {
                withAnimation(.snappy(duration: 0.3)) {
                    lookRaw = value
                    focus = nil
                    callout = nil
                }
            }
        } label: {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(on ? Color.primary : Color.secondary.opacity(0.7))
                .frame(width: 28, height: 22)
                .background(
                    on ? Color(.secondarySystemGroupedBackground) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: - Contents Breakdown

    @ViewBuilder
    private func contents(parts: [ContextPartShare], tokens: Int) -> some View {
        let rows = contentRows(parts: parts)
        VStack(alignment: .leading, spacing: 7) {
            Divider().overlay(Color(.separator).opacity(0.4))
            Text("内容明细")
                .font(.system(size: 10.5, weight: .semibold))
                .tracking(0.4)
                .foregroundStyle(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    contentPill(id: "all", label: "全部")
                    ForEach(parts) { part in
                        contentPill(id: part.kind, label: RoutingContextPalette.partName(part.kind))
                    }
                }
                .padding(.vertical, 1)
            }
            if rows.isEmpty {
                Text("暂无明细")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            } else {
                let maxTokens = rows.first?.item.tokens ?? 1
                let shown = showAllItems ? rows : Array(rows.prefix(6))
                VStack(spacing: 1) {
                    ForEach(shown) { row in
                        contentRow(row, maxTokens: maxTokens)
                    }
                }
                if rows.count > 6 {
                    Button {
                        if reduceMotion {
                            showAllItems.toggle()
                        } else {
                            withAnimation(.snappy(duration: 0.22)) { showAllItems.toggle() }
                        }
                    } label: {
                        Text(showAllItems ? "收起" : "展开全部 \(rows.count) 项")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(Color.accentColor)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func contentPill(id: String, label: String) -> some View {
        let on = contentFilter == id
        return Button {
            contentFilter = id
            showAllItems = false
        } label: {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(on ? Color(.secondarySystemGroupedBackground) : Color.secondary)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(on ? Color.primary : Color(.tertiarySystemFill), in: Capsule())
                .fixedSize()
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func contentRows(parts: [ContextPartShare]) -> [ContextContentRow] {
        var rows: [ContextContentRow] = []
        for part in parts {
            if contentFilter != "all" && part.kind != contentFilter { continue }
            for item in part.items where item.tokens > 0 {
                rows.append(ContextContentRow(id: "\(part.kind)|\(item.id)", kind: part.kind, item: item))
            }
        }
        rows.sort { $0.item.tokens > $1.item.tokens }
        return rows
    }

    private func contentRow(_ row: ContextContentRow, maxTokens: Int) -> some View {
        let focused = focus == .item(kind: row.kind, itemID: row.item.id)
        let color = RoutingContextPalette.color(for: row.kind)
        let ratio = min(1, max(0, Double(row.item.tokens) / Double(max(1, maxTokens))))
        return Button {
            toggleItemFocus(row)
        } label: {
            HStack(spacing: 7) {
                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                    .fill(color)
                    .frame(width: 7, height: 7)
                itemLabel(row.item, kind: row.kind)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let count = row.item.count, count > 1, row.item.tag != "turns", row.item.tag != "more" {
                    Text("×\(count)")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .fixedSize()
                }
                if let tag = RoutingContextPalette.tagLabel(row.item.tag) {
                    Text(tag)
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                        .fixedSize()
                }
                ZStack(alignment: .leading) {
                    Capsule().fill(Color(.tertiarySystemFill))
                    Capsule()
                        .fill(color)
                        .frame(width: max(2, 64 * CGFloat(ratio)))
                }
                .frame(width: 64, height: 4)
                Text(RoutingContextModel.fmtK(row.item.tokens))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .frame(minWidth: 42, alignment: .trailing)
                    .fixedSize()
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .background(
                focused ? Color.primary.opacity(0.06) : Color.clear,
                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func itemLabel(_ item: ContextPromptItem, kind: String) -> some View {
        let name = RoutingContextModel.itemDisplayName(item)
        if (kind == "files" || kind == "memory"), let split = RoutingContextModel.splitPath(name) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(split.file)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                Text(split.dir)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .clipped()
        } else {
            Text(name)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
        }
    }

    private func toggleItemFocus(_ row: ContextContentRow) {
        let next: ContextFocus? = focus == .item(kind: row.kind, itemID: row.item.id)
            ? nil
            : .item(kind: row.kind, itemID: row.item.id)
        if reduceMotion {
            focus = next
            callout = nil
        } else {
            withAnimation(.easeInOut(duration: 0.18)) {
                focus = next
                callout = nil
            }
        }
    }

    // MARK: - Footer + Sparkline

    @ViewBuilder
    private func footer(prompt: RoutingPromptSummary, window: Int) -> some View {
        let crumbParts = [route.agent, route.folder ?? "", route.model ?? route.servedModel ?? ""]
            .filter { !$0.isEmpty }
        let crumbs = crumbParts.joined(separator: " › ")
        let note = [
            prompt.held == true ? "更早轮次由供应商保留" : nil,
            prompt.turns.flatMap { $0 > 0 ? "\($0) 轮" : nil }
        ]
        .compactMap { $0 }
        .joined(separator: " · ")

        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(crumbs)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 4)
                if !note.isEmpty {
                    Text(note)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            if sessionSeries.count >= 2 {
                HStack(spacing: 10) {
                    Text("本次会话")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .fixedSize()
                    SessionSparkline(
                        points: sessionSeries,
                        currentID: route.id,
                        window: window,
                        color: RoutingContextPalette.color(for: "chat")
                    ) { id in
                        onSelectRoute?(id)
                    }
                    .frame(height: 34)
                    Text("\(sessionSeries.count) 次请求")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .fixedSize()
                }
            }
        }
        .padding(.top, 2)
    }

    private func clearFocus() {
        if reduceMotion {
            focus = nil
            callout = nil
        } else {
            withAnimation(.easeInOut(duration: 0.18)) {
                focus = nil
                callout = nil
            }
        }
    }

    private func resetSelection() {
        focus = nil
        callout = nil
        contentFilter = "all"
        showAllItems = false
        livePulse = false
    }
}

// MARK: - Sparkline

private struct SessionSparkline: View {
    let points: [RoutingContextSessionPoint]
    let currentID: Int64
    let window: Int
    let color: Color
    var onSelect: ((Int64) -> Void)? = nil

    var body: some View {
        GeometryReader { geo in
            let W = max(1, geo.size.width)
            let H = max(1, geo.size.height)
            let pad: CGFloat = 3
            let peak = max(1, points.map(\.tokens).max() ?? 1)
            let top: Double = (window > 0 && Double(peak) > Double(window) * 0.6)
                ? Double(max(window, peak))
                : Double(peak) * 1.2
            let count = points.count
            let safeTop = max(1, top)

            ZStack {
                Canvas { context, size in
                    let xAt: (Int) -> CGFloat = { i in
                        count < 2 ? W / 2 : pad + CGFloat(Double(i) / Double(count - 1)) * (W - pad * 2)
                    }
                    let yAt: (Int) -> CGFloat = { n in
                        H - pad - CGFloat(Double(n) / safeTop) * (H - pad * 2)
                    }
                    if window > 0 && Double(window) <= safeTop {
                        let wy = yAt(window)
                        var winPath = Path()
                        winPath.move(to: CGPoint(x: 0, y: wy))
                        winPath.addLine(to: CGPoint(x: size.width, y: wy))
                        context.stroke(
                            winPath,
                            with: .color(Color(.separator).opacity(0.7)),
                            style: StrokeStyle(lineWidth: 1, dash: [3, 3])
                        )
                    }
                    guard count > 1 else { return }
                    var line = Path()
                    line.move(to: CGPoint(x: xAt(0), y: yAt(points[0].tokens)))
                    for i in 1..<count {
                        line.addLine(to: CGPoint(x: xAt(i), y: yAt(points[i].tokens)))
                    }
                    var area = line
                    area.addLine(to: CGPoint(x: xAt(count - 1), y: size.height))
                    area.addLine(to: CGPoint(x: xAt(0), y: size.height))
                    area.closeSubpath()
                    context.fill(area, with: .color(color.opacity(0.14)))
                    context.stroke(
                        line,
                        with: .color(color),
                        style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round)
                    )
                    let idx = points.firstIndex(where: { $0.id == currentID }) ?? (count - 1)
                    let dot = CGPoint(x: xAt(idx), y: yAt(points[idx].tokens))
                    let dotRect = CGRect(x: dot.x - 3.5, y: dot.y - 3.5, width: 7, height: 7)
                    context.fill(Path(ellipseIn: dotRect), with: .color(Color(.secondarySystemGroupedBackground)))
                    context.stroke(Path(ellipseIn: dotRect), with: .color(color), style: StrokeStyle(lineWidth: 1.6))
                }
                if onSelect != nil {
                    Color.clear
                        .contentShape(Rectangle())
                        .gesture(
                            SpatialTapGesture().onEnded { value in
                                guard count > 1 else { return }
                                let clamped = min(max(value.location.x, pad), W - pad)
                                let span = max(1, W - pad * 2)
                                let frac = Double((clamped - pad) / span)
                                let idx = min(count - 1, max(0, Int((frac * Double(count - 1)).rounded())))
                                onSelect?(points[idx].id)
                            }
                        )
                }
            }
        }
    }
}

// MARK: - Flow Layout

private struct ContextFlowLayout: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 4

    struct Cache {
        var sizes: [CGSize] = []
    }

    func makeCache(subviews: Subviews) -> Cache {
        Cache(sizes: subviews.map { $0.sizeThatFits(.unspecified) })
    }

    func updateCache(_ cache: inout Cache, subviews: Subviews) {
        cache.sizes = subviews.map { $0.sizeThatFits(.unspecified) }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var maxX: CGFloat = 0
        for size in cache.sizes {
            if x > 0 && x + size.width > maxWidth {
                x = 0
                y += rowHeight + lineSpacing
                rowHeight = 0
            }
            x += size.width + spacing
            maxX = max(maxX, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        let width = maxWidth.isFinite ? maxWidth : maxX
        return CGSize(width: width, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        let maxWidth = bounds.width
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for (index, subview) in subviews.enumerated() where index < cache.sizes.count {
            let size = cache.sizes[index]
            if x > bounds.minX && x + size.width > bounds.minX + maxWidth {
                x = bounds.minX
                y += rowHeight + lineSpacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

// MARK: - Hatching

private struct DiagonalHatchShape: Shape {
    var spacing: CGFloat = 6

    func path(in rect: CGRect) -> Path {
        var path = Path()
        var x = rect.minX - rect.height
        while x < rect.maxX {
            path.move(to: CGPoint(x: x, y: rect.maxY))
            path.addLine(to: CGPoint(x: x + rect.height, y: rect.minY))
            x += spacing
        }
        return path
    }
}

// MARK: - Palette & Model

enum RoutingContextPalette {
    static let baseOrder = ["system", "tools", "skills", "memory", "files", "results", "chat"]

    static func canonicalKind(_ raw: String) -> String {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch key {
        case "", "other": return "other"
        case "history", "messages", "conversation": return "chat"
        case "tool", "mcp": return "tools"
        case "skill": return "skills"
        case "file", "files", "read": return "files"
        case "result": return "results"
        case "memory", "memories": return "memory"
        case "system", "prompt": return "system"
        default: return key
        }
    }

    static func color(for kind: String) -> Color {
        switch canonicalKind(kind) {
        case "system": return adaptive(light: "7c6ae6", dark: "a99cf5")
        case "tools": return adaptive(light: "0ea5a4", dark: "4fd1cf")
        case "skills": return adaptive(light: "6366f1", dark: "8b8cf7")
        case "memory": return adaptive(light: "d99b26", dark: "eab84d")
        case "files": return adaptive(light: "3b82f6", dark: "6ba6ff")
        case "results": return adaptive(light: "ea580c", dark: "fdba74")
        case "chat": return adaptive(light: "d97757", dark: "e88f72")
        default: return adaptive(light: "8e8e93", dark: "aeaeb2")
        }
    }

    static func partName(_ kind: String) -> String {
        switch canonicalKind(kind) {
        case "system": return "系统"
        case "tools": return "工具"
        case "skills": return "技能"
        case "memory": return "记忆"
        case "files": return "文件"
        case "results": return "工具结果"
        case "chat": return "对话"
        case "other": return "其他"
        default: return kind
        }
    }

    static func tagLabel(_ tag: String?) -> String? {
        guard let tag, !tag.isEmpty else { return nil }
        switch tag {
        case "mcp": return "MCP"
        case "namespace": return "namespace"
        case "read": return "read"
        case "shell": return "shell"
        case "result": return "result"
        case "user": return "user"
        case "project": return "project"
        case "local": return "local"
        case "memory": return "memory"
        case "skills": return "skills"
        case "reminder": return "reminder"
        case "image": return "image"
        case "turn", "turns", "more", "compacted": return nil
        default: return tag
        }
    }

    private static func adaptive(light: String, dark: String) -> Color {
        Color(UIColor { traits in
            UIColor(routingHex: traits.userInterfaceStyle == .dark ? dark : light)
        })
    }
}

private extension UIColor {
    convenience init(routingHex hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)
        let red = CGFloat((value >> 16) & 0xFF) / 255.0
        let green = CGFloat((value >> 8) & 0xFF) / 255.0
        let blue = CGFloat(value & 0xFF) / 255.0
        self.init(red: red, green: green, blue: blue, alpha: 1)
    }
}

private enum ContextFocus: Equatable {
    case part(String)
    case item(kind: String, itemID: String)
    case free
}

private struct ContextCallout: Equatable {
    let key: String
    let kind: String?
    let title: String
    let tokens: Int
    let share: Double
    let items: [ContextPromptItem]
}

private struct ContextContentRow: Identifiable {
    let id: String
    let kind: String
    let item: ContextPromptItem
}

private struct ContextWaffleCell: Equatable {
    let kind: String?
    let itemID: String?
}

private struct ContextTile: Identifiable, Equatable {
    let id: String
    let kind: String
    let isFree: Bool
    let isPartLevel: Bool
    let isGrouped: Bool
    let item: ContextPromptItem?
    let items: [ContextPromptItem]
    let tokens: Int
    let rect: CGRect
}

private struct ContextSqVal {
    let v: CGFloat
    let idx: Int
}

private struct ContextSqRect {
    let idx: Int
    let rect: CGRect
}

private struct ContextPartVal {
    let v: CGFloat
    let item: ContextPromptItem?
    let rest: [ContextPromptItem]
}

private enum RoutingContextModel {
    static let tileMin: CGFloat = 1500
    static let tileMax = 12
    static let tileFloor: CGFloat = 700

    static func fmtK(_ raw: Int) -> String {
        let n = max(0, raw)
        func short(_ x: Double, _ digits: Int) -> String {
            var s = String(format: "%.\(digits)f", x)
            if digits > 0 && s.contains(".") {
                while s.hasSuffix("0") { s.removeLast() }
                if s.hasSuffix(".") { s.removeLast() }
            }
            return s
        }
        if n >= 1_000_000 {
            return short(Double(n) / 1_000_000, n >= 10_000_000 ? 1 : 2) + "M"
        }
        if n >= 1_000 {
            return short(Double(n) / 1_000, n >= 100_000 ? 0 : 1) + "K"
        }
        return String(n)
    }

    static func percentText(_ ratio: Double) -> String {
        let clamped = max(0, ratio)
        return "\(Int((clamped * 100).rounded()))%"
    }

    static func health(full: Double) -> (label: String, color: Color) {
        if full < 0.75 { return ("健康", .green) }
        if full < 0.90 { return ("偏高", .orange) }
        return ("接近上限", .red)
    }

    static func itemDisplayName(_ item: ContextPromptItem) -> String {
        switch item.tag {
        case "turn":
            return "第 \(item.name) 轮"
        case "turns":
            return "更早 \(item.count ?? (Int(item.name) ?? 0)) 轮"
        case "more":
            return "还有 \(item.count ?? (Int(item.name) ?? 0)) 项"
        default:
            break
        }
        switch item.name {
        case "prompt": return "Agent prompt"
        case "harness": return "Harness messages"
        case "billing": return "Billing header"
        case "environment": return "Environment notes"
        case "context": return "Context"
        case "skills": return "Skills"
        case "reminders": return "System reminders"
        case "compacted": return "Compacted summary"
        case "image": return "Image"
        case "document": return "Document"
        default: return item.name
        }
    }

    static func splitPath(_ name: String) -> (file: String, dir: String)? {
        guard let slash = name.lastIndex(of: "/") else { return nil }
        let file = String(name[name.index(after: slash)...])
        guard !file.isEmpty else { return nil }
        return (file, String(name[...slash]))
    }

    static func shortDisplayName(_ item: ContextPromptItem, kind: String) -> String {
        let name = itemDisplayName(item)
        if (kind == "files" || kind == "memory"), let split = splitPath(name) {
            return split.file
        }
        return name
    }

    static func dirPrefix(_ name: String) -> String {
        guard let slash = name.lastIndex(of: "/") else { return "" }
        return String(name[...slash])
    }

    static func shortDir(_ dir: String) -> String {
        var trimmed = dir
        if trimmed.hasSuffix("/") { trimmed.removeLast() }
        if let slash = trimmed.lastIndex(of: "/") {
            return String(trimmed[trimmed.index(after: slash)...]) + "/"
        }
        return trimmed + "/"
    }

    static func normalizedParts(_ raw: [ContextPartShare], totalTokens: Int) -> [ContextPartShare] {
        var order: [String] = []
        var buckets: [String: (tokens: Int, items: [ContextPromptItem])] = [:]
        for part in raw where part.tokens > 0 {
            let kind = RoutingContextPalette.canonicalKind(part.kind)
            if buckets[kind] == nil {
                buckets[kind] = (0, [])
                order.append(kind)
            }
            buckets[kind]?.tokens += part.tokens
            buckets[kind]?.items.append(contentsOf: part.items)
        }
        let ordered = RoutingContextPalette.baseOrder.filter { buckets[$0] != nil }
            + order.filter { !RoutingContextPalette.baseOrder.contains($0) }
        let sum = buckets.values.reduce(0) { $0 + $1.tokens }
        let denom = max(1, totalTokens > 0 ? totalTokens : sum)
        return ordered.compactMap { kind in
            guard let bucket = buckets[kind] else { return nil }
            return ContextPartShare(
                id: kind,
                kind: kind,
                tokens: bucket.tokens,
                share: Double(bucket.tokens) / Double(denom),
                items: bucket.items
            )
        }
    }

    // MARK: Treemap layout (Bruls-Huizing-van Wijk squarify)

    static func squarify(_ vals: [ContextSqVal], x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat) -> [ContextSqRect] {
        var out: [ContextSqRect] = []
        let filtered = vals.filter { $0.v > 0 }
        let total = filtered.reduce(CGFloat(0)) { $0 + $1.v }
        guard total > 0, w > 0, h > 0 else { return out }
        var x = x
        var y = y
        var w = w
        var h = h
        let k = (w * h) / total

        func worst(_ row: [ContextSqVal], _ side: CGFloat) -> CGFloat {
            var sum: CGFloat = 0
            var hi: CGFloat = 0
            var lo = CGFloat.greatestFiniteMagnitude
            for a in row {
                let s = a.v * k
                sum += s
                hi = max(hi, s)
                lo = min(lo, s)
            }
            guard sum > 0, side > 0, lo > 0 else { return .greatestFiniteMagnitude }
            return max((side * side * hi) / (sum * sum), (sum * sum) / (side * side * lo))
        }

        func lay(_ row: [ContextSqVal]) {
            guard !row.isEmpty else { return }
            let sum = row.reduce(CGFloat(0)) { $0 + $1.v * k }
            if w >= h {
                guard h > 0 else { return }
                let cw = sum / h
                guard cw > 0 else { return }
                var cy = y
                for a in row {
                    let ch = (a.v * k) / cw
                    out.append(ContextSqRect(idx: a.idx, rect: CGRect(x: x, y: cy, width: cw, height: ch)))
                    cy += ch
                }
                x += cw
                w -= cw
            } else {
                guard w > 0 else { return }
                let rh = sum / w
                guard rh > 0 else { return }
                var cx = x
                for a in row {
                    let cw = (a.v * k) / rh
                    out.append(ContextSqRect(idx: a.idx, rect: CGRect(x: cx, y: y, width: cw, height: rh)))
                    cx += cw
                }
                y += rh
                h -= rh
            }
        }

        var row: [ContextSqVal] = []
        for a in filtered {
            let side = min(w, h)
            if row.isEmpty || worst(row + [a], side) <= worst(row, side) {
                row.append(a)
            } else {
                lay(row)
                row = [a]
            }
        }
        if !row.isEmpty { lay(row) }
        return out
    }

    static func tiles(prompt: RoutingPromptSummary, window: Int, size: CGSize) -> [ContextTile] {
        let tokens = max(0, prompt.tokens ?? 0)
        let W = size.width
        let H = size.height
        guard W > 1, H > 1 else { return [] }
        let scale = max(window, tokens)
        guard scale > 0 else { return [] }
        let across = W >= H
        let long = across ? W : H
        var usedLen: CGFloat = 0
        if tokens > 0 {
            if tokens < scale {
                let share = Double(tokens) / Double(scale)
                let eased = long * CGFloat(pow(share, 0.35))
                usedLen = min(long, max(eased, min(long, 36)))
            } else {
                usedLen = long
            }
        }
        let parts = normalizedParts(prompt.parts, totalTokens: tokens)
        let ur = across
            ? CGRect(x: 0, y: 0, width: usedLen, height: H)
            : CGRect(x: 0, y: 0, width: W, height: usedLen)
        var tiles: [ContextTile] = []

        func floored(_ vals: [ContextSqVal], _ area: CGFloat) -> [ContextSqVal] {
            let sum = vals.reduce(CGFloat(0)) { $0 + $1.v }
            let lo = (sum * tileFloor) / max(1, area)
            return vals.map { ContextSqVal(v: max($0.v, lo), idx: $0.idx) }
        }

        let partVals = parts.enumerated().map { ContextSqVal(v: CGFloat($0.element.tokens), idx: $0.offset) }
        let partRects = usedLen > 0
            ? squarify(floored(partVals, ur.width * ur.height), x: ur.minX, y: ur.minY, w: ur.width, h: ur.height)
            : []

        for r in partRects {
            guard parts.indices.contains(r.idx) else { continue }
            let part = parts[r.idx]
            let partItems = part.items.filter { $0.tokens > 0 }.sorted { $0.tokens > $1.tokens }
            let itemSum = partItems.reduce(0) { $0 + $1.tokens }
            let uncovered = max(0, part.tokens - itemSum)
            let denom = max(part.tokens, itemSum, 1)
            let area = r.rect.width * r.rect.height
            if partItems.isEmpty || area < tileMin * 2 {
                tiles.append(ContextTile(
                    id: part.kind, kind: part.kind, isFree: false, isPartLevel: true,
                    isGrouped: false, item: nil, items: partItems, tokens: part.tokens, rect: r.rect
                ))
                continue
            }
            var kept: [ContextPromptItem] = []
            var rest: [ContextPromptItem] = []
            for item in partItems {
                let share = CGFloat(Double(item.tokens) / Double(denom))
                if kept.count < tileMax && share * area >= tileMin {
                    kept.append(item)
                } else {
                    rest.append(item)
                }
            }
            var vals: [ContextPartVal] = kept.map { ContextPartVal(v: CGFloat($0.tokens), item: $0, rest: []) }
            let restSum = rest.reduce(0) { $0 + $1.tokens } + uncovered
            if rest.count == 1 && kept.isEmpty && uncovered == 0, let only = rest.first {
                vals.append(ContextPartVal(v: CGFloat(only.tokens), item: only, rest: []))
            } else if restSum > 0 {
                vals.append(ContextPartVal(v: CGFloat(restSum), item: nil, rest: rest))
            }
            let raw = vals.enumerated().map { ContextSqVal(v: $0.element.v, idx: $0.offset) }
            let laid = squarify(floored(raw, area), x: r.rect.minX, y: r.rect.minY, w: r.rect.width, h: r.rect.height)
            if laid.contains(where: { min($0.rect.width, $0.rect.height) < 14 }) {
                tiles.append(ContextTile(
                    id: part.kind, kind: part.kind, isFree: false, isPartLevel: true,
                    isGrouped: false, item: nil, items: partItems, tokens: part.tokens, rect: r.rect
                ))
                continue
            }
            for q in laid {
                guard vals.indices.contains(q.idx) else { continue }
                let val = vals[q.idx]
                if let item = val.item {
                    tiles.append(ContextTile(
                        id: "\(part.kind)|\(item.id)", kind: part.kind, isFree: false, isPartLevel: false,
                        isGrouped: false, item: item, items: [item], tokens: item.tokens, rect: q.rect
                    ))
                } else {
                    tiles.append(ContextTile(
                        id: "\(part.kind)|rest", kind: part.kind, isFree: false, isPartLevel: false,
                        isGrouped: true, item: nil, items: val.rest, tokens: Int(val.v.rounded()), rect: q.rect
                    ))
                }
            }
        }

        if tokens < scale {
            let freeRect = across
                ? CGRect(x: usedLen, y: 0, width: max(0, W - usedLen), height: H)
                : CGRect(x: 0, y: usedLen, width: W, height: max(0, H - usedLen))
            if freeRect.width > 0, freeRect.height > 0 {
                tiles.append(ContextTile(
                    id: "|free", kind: "", isFree: true, isPartLevel: false,
                    isGrouped: false, item: nil, items: [], tokens: scale - tokens, rect: freeRect
                ))
            }
        }
        return tiles
    }

    static func tileTitle(_ tile: ContextTile, window: Int) -> String {
        if tile.isFree { return "剩余空间" }
        if let item = tile.item {
            var name = shortDisplayName(item, kind: tile.kind)
            if let count = item.count, count > 1, item.tag != "turns", item.tag != "more" {
                name += " ×\(count)"
            }
            return name
        }
        if tile.isPartLevel { return RoutingContextPalette.partName(tile.kind) }
        if tile.items.isEmpty { return "其余内容" }
        if tile.kind == "files" {
            let dirs = Set(tile.items.map { dirPrefix($0.name) })
            if dirs.count == 1, let dir = dirs.first, !dir.isEmpty {
                return shortDir(dir)
            }
        }
        return "还有 \(tile.items.count) 项"
    }

    static func tileSubtitle(_ tile: ContextTile, window: Int, scale: Int) -> String {
        if tile.isFree {
            let share = Double(tile.tokens) / Double(max(1, scale))
            return "\(fmtK(tile.tokens)) · \(percentText(share))"
        }
        if tile.item != nil {
            return "\(fmtK(tile.tokens)) · \(RoutingContextPalette.partName(tile.kind))"
        }
        if tile.isPartLevel { return fmtK(tile.tokens) }
        if tile.kind == "files" && tile.items.count > 1 {
            let dirs = Set(tile.items.map { dirPrefix($0.name) })
            if dirs.count == 1 {
                return "\(fmtK(tile.tokens)) · \(tile.items.count) 个文件"
            }
        }
        return fmtK(tile.tokens)
    }

    static func focus(for tile: ContextTile) -> ContextFocus {
        if tile.isFree { return .free }
        if let item = tile.item { return .item(kind: tile.kind, itemID: item.id) }
        return .part(tile.kind)
    }

    static func callout(for tile: ContextTile, window: Int, promptTokens: Int) -> ContextCallout {
        if tile.isFree {
            let scale = max(window, promptTokens, 1)
            return ContextCallout(
                key: tile.id, kind: nil, title: "剩余空间",
                tokens: tile.tokens,
                share: Double(tile.tokens) / Double(scale),
                items: []
            )
        }
        let denom = Double(max(1, promptTokens))
        if let item = tile.item {
            return ContextCallout(
                key: tile.id, kind: tile.kind, title: itemDisplayName(item),
                tokens: tile.tokens,
                share: Double(tile.tokens) / denom,
                items: []
            )
        }
        let sortedItems = tile.items.sorted { $0.tokens > $1.tokens }
        if tile.isPartLevel {
            return ContextCallout(
                key: tile.id, kind: tile.kind, title: RoutingContextPalette.partName(tile.kind),
                tokens: tile.tokens,
                share: Double(tile.tokens) / denom,
                items: sortedItems
            )
        }
        return ContextCallout(
            key: tile.id, kind: tile.kind, title: tile.items.isEmpty ? "其余内容" : "其余 \(tile.items.count) 项",
            tokens: tile.tokens,
            share: Double(tile.tokens) / denom,
            items: sortedItems
        )
    }

    // MARK: 400-cell waffle grid

    static func waffleCells(prompt: RoutingPromptSummary, window: Int) -> [ContextWaffleCell] {
        let tokens = max(0, prompt.tokens ?? 0)
        let scale = max(window, tokens, 1)
        let used = min(400, Int((Double(tokens) / Double(scale) * 400).rounded()))
        guard used > 0 else {
            return Array(repeating: ContextWaffleCell(kind: nil, itemID: nil), count: 400)
        }
        let parts = normalizedParts(prompt.parts, totalTokens: tokens)
        if parts.isEmpty {
            return Array(repeating: ContextWaffleCell(kind: "other", itemID: nil), count: used)
                + Array(repeating: ContextWaffleCell(kind: nil, itemID: nil), count: max(0, 400 - used))
        }
        let sum = max(1, parts.reduce(0) { $0 + $1.tokens })
        let want = parts.map { Double($0.tokens) / Double(sum) * Double(used) }
        let minEach = used >= parts.count ? 1 : 0
        var got = want.map { max(minEach, Int($0.rounded(.down))) }
        var left = used - got.reduce(0, +)
        let order = want.enumerated()
            .map { (frac: $0.element - $0.element.rounded(.down), idx: $0.offset) }
            .sorted { $0.frac > $1.frac }
        var cursor = 0
        while left > 0 && !order.isEmpty {
            got[order[cursor % order.count].idx] += 1
            cursor += 1
            left -= 1
        }
        var k = got.count - 1
        while left < 0 && k >= 0 {
            while left < 0 && got[k] > minEach {
                got[k] -= 1
                left += 1
            }
            k -= 1
        }
        var cells: [ContextWaffleCell] = []
        for (pi, part) in parts.enumerated() {
            let items = part.items.filter { $0.tokens > 0 }.sorted { $0.tokens > $1.tokens }
            let isum = max(1, items.reduce(0) { $0 + $1.tokens })
            var at = 0
            var acc = 0
            let count = max(0, got[pi])
            for c in 0..<count {
                let mid = (Double(c) + 0.5) / Double(max(1, count)) * Double(isum)
                while at < items.count - 1 && Double(acc + items[at].tokens) < mid {
                    acc += items[at].tokens
                    at += 1
                }
                cells.append(ContextWaffleCell(kind: part.kind, itemID: items.isEmpty ? nil : items[at].id))
            }
        }
        while cells.count < 400 {
            cells.append(ContextWaffleCell(kind: nil, itemID: nil))
        }
        return Array(cells.prefix(400))
    }
}
