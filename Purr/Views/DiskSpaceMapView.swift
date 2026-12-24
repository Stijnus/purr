import SwiftUI
import AppKit

/// Interactive Sunburst & Treemap storage explorer embedded inside Disk Cleanup.
struct DiskSpaceMapView: View {
    enum ChartMode: String, CaseIterable, Identifiable {
        case sunburst, treemap
        var id: String { rawValue }
        var title: String {
            switch self {
            case .sunburst: return L("Sunburst")
            case .treemap: return L("Treemap")
            }
        }
        var symbol: String {
            switch self {
            case .sunburst: return "circle.dashed.inset.filled"
            case .treemap: return "square.grid.3x2.fill"
            }
        }
    }

    var rootNode: DiskMapNode
    var truncated: Bool
    var scannedAt: Date? = nil
    @Binding var activePath: String
    var onTrashNode: (DiskMapNode) -> Void
    var onChooseFolder: () -> Void
    var onRescan: () -> Void

    @Environment(\.colorScheme) private var scheme
    @State private var chartMode: ChartMode = .sunburst
    @State private var hoveredNode: DiskMapNode?

    private var activeNode: DiskMapNode {
        if activePath.isEmpty { return rootNode }
        return rootNode.node(atPath: activePath) ?? rootNode
    }

    private var breadcrumbs: [DiskMapNode] {
        var chain: [DiskMapNode] = [rootNode]
        guard activeNode.path != rootNode.path else { return chain }
        var cursor = rootNode
        while cursor.path != activeNode.path {
            if let next = cursor.children.first(where: { activeNode.path == $0.path || activeNode.path.hasPrefix($0.path + "/") }) {
                chain.append(next)
                cursor = next
            } else {
                break
            }
        }
        return chain
    }

    private static let slicePalette: [Color] = [
        Palette.accent, Palette.blue, Palette.violet, Palette.cyan,
        Palette.amber, Palette.coral, Palette.green,
        Color(red: 0.72, green: 0.42, blue: 0.78),
        Color(red: 0.35, green: 0.68, blue: 0.75)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            toolbar
            if truncated {
                InfoNote(
                    icon: "info.circle",
                    title: L("Large folder map capped for speed"),
                    message: L("This map stopped after scanning %d entries. Drill into or choose a subfolder for full detail.", DiskMapScanner.maxTotalEntries)
                )
            }
            HStack(alignment: .top, spacing: 16) {
                visualCard
                    .frame(minWidth: 360, maxWidth: .infinity)
                inspectorCard
                    .frame(width: 340)
            }
        }
        .onChange(of: rootNode.path) { _, _ in
            activePath = ""
            hoveredNode = nil
        }
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(Array(breadcrumbs.enumerated()), id: \.element.id) { index, crumb in
                        if index > 0 {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundStyle(.tertiary)
                        }
                        Button {
                            withAnimation(.easeOut(duration: 0.16)) {
                                activePath = crumb.path == rootNode.path ? "" : crumb.path
                                hoveredNode = nil
                            }
                        } label: {
                            Text(crumb.name)
                                .font(.system(size: 11.5, weight: index == breadcrumbs.count - 1 ? .semibold : .medium))
                                .foregroundStyle(index == breadcrumbs.count - 1 ? .primary : .secondary)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(RoundedRectangle(cornerRadius: 6).fill(index == breadcrumbs.count - 1 ? Palette.accent.opacity(0.14) : Color.clear))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            Spacer()
            if let scannedAt {
                Text(L("Mapped %@", Fmt.relativeDate(scannedAt)))
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.primary.opacity(0.05)))
            }
            Picker("", selection: $chartMode) {
                ForEach(ChartMode.allCases) { mode in
                    Label(mode.title, systemImage: mode.symbol).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 190)
            Button(L("Choose Folder…"), action: onChooseFolder)
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
    }

    private var visualCard: some View {
        let focus = hoveredNode ?? activeNode
        let pct = activeNode.size > 0 ? Double(focus.size) / Double(activeNode.size) : 0
        return VStack(spacing: 10) {
            Group {
                switch chartMode {
                case .sunburst:
                    SunburstCanvas(
                        node: activeNode,
                        palette: Self.slicePalette,
                        hoveredPath: hoveredNode?.path,
                        onHover: { hoveredNode = $0 },
                        onSelect: { node in
                            if node.isDirectory && !node.children.isEmpty && !node.isSyntheticGroup {
                                withAnimation(.easeOut(duration: 0.18)) {
                                    activePath = node.path
                                    hoveredNode = nil
                                }
                            } else if !node.isSyntheticGroup {
                                QuickLookController.shared.preview(node.url)
                            }
                        },
                        onGoUp: {
                            if breadcrumbs.count > 1 {
                                let parent = breadcrumbs[breadcrumbs.count - 2]
                                withAnimation(.easeOut(duration: 0.18)) {
                                    activePath = parent.path == rootNode.path ? "" : parent.path
                                    hoveredNode = nil
                                }
                            }
                        }
                    )
                    .frame(height: 360)
                case .treemap:
                    TreemapCanvas(
                        node: activeNode,
                        palette: Self.slicePalette,
                        hoveredPath: hoveredNode?.path,
                        onHover: { hoveredNode = $0 },
                        onSelect: { node in
                            if node.isDirectory && !node.children.isEmpty && !node.isSyntheticGroup {
                                withAnimation(.easeOut(duration: 0.18)) {
                                    activePath = node.path
                                    hoveredNode = nil
                                }
                            } else if !node.isSyntheticGroup {
                                QuickLookController.shared.preview(node.url)
                            }
                        }
                    )
                    .frame(height: 360)
                }
            }
            Divider().opacity(0.35)
            HStack(spacing: 10) {
                IconTile(symbol: focus.isDirectory ? "folder.fill" : "doc.fill", tint: Palette.accent, size: 28)
                VStack(alignment: .leading, spacing: 1.5) {
                    Text(focus.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    Text(focus.isSyntheticGroup ? L("Grouped smaller files and folders") : focus.displayPath)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 1.5) {
                    Text(Fmt.bytes(focus.size)).font(.system(size: 12.5, weight: .bold, design: .rounded).monospacedDigit())
                    Text("\(Fmt.percent(pct)) · \(Fmt.items(focus.fileCount))").font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }
        }
        .card(padding: 16, radius: 16)
    }

    private var inspectorCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(activeNode.name).font(.system(size: 13.5, weight: .bold, design: .rounded)).lineLimit(1)
                    Text("\(Fmt.bytes(activeNode.size)) · \(Fmt.items(activeNode.fileCount))")
                        .font(.system(size: 10.5)).foregroundStyle(.secondary)
                }
                Spacer()
                if breadcrumbs.count > 1 {
                    Button {
                        let parent = breadcrumbs[breadcrumbs.count - 2]
                        withAnimation(.easeOut(duration: 0.16)) {
                            activePath = parent.path == rootNode.path ? "" : parent.path
                            hoveredNode = nil
                        }
                    } label: {
                        Label(L("Up"), systemImage: "arrow.up.left")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            Divider().opacity(0.35)
            if activeNode.children.isEmpty {
                Text(L("No larger subfolders to expand here."))
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 160)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(Array(activeNode.children.enumerated()), id: \.element.id) { index, child in
                            let color = Self.slicePalette[index % Self.slicePalette.count]
                            let share = activeNode.size > 0 ? Double(child.size) / Double(activeNode.size) : 0
                            let isHovered = hoveredNode?.path == child.path
                            HStack(spacing: 8) {
                                RoundedRectangle(cornerRadius: 2.5).fill(color).frame(width: 4, height: 24)
                                VStack(alignment: .leading, spacing: 1.5) {
                                    HStack(spacing: 4) {
                                        Text(child.name).font(.system(size: 11.5, weight: .medium)).lineLimit(1)
                                        if child.isProtected && !child.isSyntheticGroup {
                                            Image(systemName: "lock.fill").font(.system(size: 8.5)).foregroundStyle(.tertiary)
                                        }
                                    }
                                    Text("\(Fmt.bytes(child.size)) · \(Fmt.percent(share))")
                                        .font(.system(size: 10).monospacedDigit()).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 4)
                                if !child.isSyntheticGroup {
                                    ActionIconButton(symbol: "sparkles", help: L("Explain with AI"), tint: Palette.violet, size: 11) {
                                        AppModel.current?.explainDiskMapNodeWithAI(child)
                                    }
                                    ActionIconButton(symbol: "eye", help: L("Quick Look"), size: 11) {
                                        QuickLookController.shared.preview(child.url)
                                    }
                                    ActionIconButton(symbol: "folder", help: L("Reveal in Finder"), size: 11) {
                                        FileSafety.revealInFinder(child.url)
                                    }
                                    if !child.isProtected {
                                        ActionIconButton(symbol: "trash", help: L("Move to Trash"), tint: Palette.coral, size: 11) {
                                            onTrashNode(child)
                                        }
                                    }
                                }
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 8).fill(isHovered ? color.opacity(scheme == .dark ? 0.18 : 0.11) : Color.clear))
                            .contentShape(Rectangle())
                            .onHover { over in hoveredNode = over ? child : (hoveredNode?.path == child.path ? nil : hoveredNode) }
                            .onTapGesture {
                                if child.isDirectory && !child.children.isEmpty && !child.isSyntheticGroup {
                                    withAnimation(.easeOut(duration: 0.16)) {
                                        activePath = child.path
                                        hoveredNode = nil
                                    }
                                }
                            }
                            if index < activeNode.children.count - 1 {
                                Divider().opacity(0.28)
                            }
                        }
                    }
                }
                .frame(maxHeight: 356)
            }
        }
        .card(padding: 14, radius: 16)
    }
}

// MARK: - Sunburst Canvas

private struct SunburstArc {
    var node: DiskMapNode
    var depth: Int
    var startAngle: Double
    var endAngle: Double
    var color: Color
}

private struct SunburstCanvas: View {
    var node: DiskMapNode
    var palette: [Color]
    var hoveredPath: String?
    var onHover: (DiskMapNode?) -> Void
    var onSelect: (DiskMapNode) -> Void
    var onGoUp: () -> Void
    @Environment(\.colorScheme) private var scheme

    private var arcs: [SunburstArc] {
        var result: [SunburstArc] = []
        guard node.size > 0 else { return result }
        func collect(_ parent: DiskMapNode, depth: Int, start: Double, span: Double, baseColor: Color?) {
            guard depth <= 3, parent.size > 0 else { return }
            var cursor = start
            for (idx, child) in parent.children.enumerated() {
                let frac = Double(child.size) / Double(parent.size)
                let sweep = span * frac
                if sweep < 0.018 { cursor += sweep; continue }
                let color = baseColor?.opacity(depth == 2 ? 0.78 : 0.58) ?? palette[idx % palette.count]
                result.append(SunburstArc(node: child, depth: depth, startAngle: cursor, endAngle: cursor + sweep, color: color))
                if !child.children.isEmpty {
                    collect(child, depth: depth + 1, start: cursor, span: sweep, baseColor: color)
                }
                cursor += sweep
            }
        }
        collect(node, depth: 1, start: -.pi / 2, span: .pi * 2, baseColor: nil)
        return result
    }

    var body: some View {
        let computedArcs = arcs
        GeometryReader { geo in
            let center = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
            let maxR = min(geo.size.width, geo.size.height) / 2 - 8
            let innerR = maxR * 0.30
            let ringW = (maxR - innerR) / 3.0

            ZStack {
                Canvas { context, _ in
                    for arc in computedArcs {
                        let r0 = innerR + CGFloat(arc.depth - 1) * ringW + 1.5
                        let r1 = r0 + ringW - 3.0
                        var path = Path()
                        path.addArc(center: center, radius: r1, startAngle: .radians(arc.startAngle), endAngle: .radians(arc.endAngle), clockwise: false)
                        path.addArc(center: center, radius: r0, startAngle: .radians(arc.endAngle), endAngle: .radians(arc.startAngle), clockwise: true)
                        path.closeSubpath()
                        let isHovered = hoveredPath == arc.node.path
                        context.fill(path, with: .color(isHovered ? arc.color : arc.color.opacity(0.86)))
                        context.stroke(path, with: .color(scheme == .dark ? Color.black.opacity(0.45) : Color.white.opacity(0.85)), lineWidth: isHovered ? 2 : 1)
                    }
                }
                VStack(spacing: 2) {
                    Text(Fmt.bytes(node.size))
                        .font(.system(size: 16, weight: .bold, design: .rounded).monospacedDigit())
                    Text(node.name)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .frame(maxWidth: innerR * 1.65)
                }
                .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let pt):
                    onHover(hitTest(pt, center: center, innerR: innerR, ringW: ringW, arcs: computedArcs))
                case .ended:
                    onHover(nil)
                }
            }
            .onTapGesture { pt in
                let dx = pt.x - center.x
                let dy = pt.y - center.y
                if hypot(dx, dy) < innerR {
                    onGoUp()
                } else if let hit = hitTest(pt, center: center, innerR: innerR, ringW: ringW, arcs: computedArcs) {
                    onSelect(hit)
                }
            }
        }
    }

    private func hitTest(_ point: CGPoint, center: CGPoint, innerR: CGFloat, ringW: CGFloat, arcs: [SunburstArc]) -> DiskMapNode? {
        let dx = point.x - center.x
        let dy = point.y - center.y
        let dist = hypot(dx, dy)
        guard dist >= innerR else { return nil }
        let depth = Int((dist - innerR) / ringW) + 1
        guard (1...3).contains(depth) else { return nil }
        var angle = atan2(dy, dx)
        if angle < -.pi / 2 { angle += .pi * 2 }
        return arcs.first { $0.depth == depth && angle >= $0.startAngle && angle <= $0.endAngle }?.node
    }
}

// MARK: - Treemap Canvas

private struct TreemapRect {
    var node: DiskMapNode
    var rect: CGRect
    var color: Color
}

private struct TreemapCanvas: View {
    var node: DiskMapNode
    var palette: [Color]
    var hoveredPath: String?
    var onHover: (DiskMapNode?) -> Void
    var onSelect: (DiskMapNode) -> Void
    @Environment(\.colorScheme) private var scheme

    private func layout(in bounds: CGRect) -> [TreemapRect] {
        let items = node.children.filter { $0.size > 0 }
        guard !items.isEmpty else { return [] }
        var remaining = bounds.insetBy(dx: 2, dy: 2)
        var remainingBytes = Double(items.reduce(Int64(0)) { $0 + $1.size })
        var rects: [TreemapRect] = []
        for (idx, item) in items.enumerated() {
            guard remainingBytes > 0, remaining.width > 4, remaining.height > 4 else { break }
            let fraction = min(1, Double(item.size) / remainingBytes)
            let horizontal = remaining.width >= remaining.height
            let slice: CGRect
            if horizontal {
                let w = remaining.width * CGFloat(fraction)
                slice = CGRect(x: remaining.minX, y: remaining.minY, width: w, height: remaining.height)
                remaining = CGRect(x: remaining.minX + w, y: remaining.minY, width: remaining.width - w, height: remaining.height)
            } else {
                let h = remaining.height * CGFloat(fraction)
                slice = CGRect(x: remaining.minX, y: remaining.minY, width: remaining.width, height: h)
                remaining = CGRect(x: remaining.minX, y: remaining.minY + h, width: remaining.width, height: remaining.height - h)
            }
            rects.append(TreemapRect(node: item, rect: slice.insetBy(dx: 1.5, dy: 1.5), color: palette[idx % palette.count]))
            remainingBytes -= Double(item.size)
        }
        return rects
    }

    var body: some View {
        GeometryReader { geo in
            let rects = layout(in: CGRect(origin: .zero, size: geo.size))
            ZStack(alignment: .topLeading) {
                Canvas { context, _ in
                    for item in rects {
                        let rounded = Path(roundedRect: item.rect, cornerRadius: 7)
                        let isHovered = hoveredPath == item.node.path
                        context.fill(rounded, with: .color(isHovered ? item.color : item.color.opacity(0.80)))
                        context.stroke(rounded, with: .color(isHovered ? Color.white : (scheme == .dark ? Color.black.opacity(0.35) : Color.white.opacity(0.75))), lineWidth: isHovered ? 2 : 1)
                    }
                }
                ForEach(rects, id: \.node.id) { item in
                    if item.rect.width > 56 && item.rect.height > 32 {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.node.name)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            Text(Fmt.bytes(item.node.size))
                                .font(.system(size: 9.5, weight: .medium).monospacedDigit())
                                .foregroundStyle(.white.opacity(0.86))
                                .lineLimit(1)
                        }
                        .padding(6)
                        .frame(width: item.rect.width, height: item.rect.height, alignment: .topLeading)
                        .offset(x: item.rect.minX, y: item.rect.minY)
                        .allowsHitTesting(false)
                    }
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let pt):
                    onHover(rects.first { $0.rect.contains(pt) }?.node)
                case .ended:
                    onHover(nil)
                }
            }
            .onTapGesture { pt in
                if let hit = rects.first(where: { $0.rect.contains(pt) })?.node {
                    onSelect(hit)
                }
            }
        }
    }
}
