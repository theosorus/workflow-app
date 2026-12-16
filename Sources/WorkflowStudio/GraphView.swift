import SwiftUI

extension GraphNode {
    var icon: String {
        switch kind {
        case .agent: "sparkles"
        case .phase: "flag"
        case .parallel: "arrow.triangle.branch"
        case .pipeline: "arrow.right.arrow.left"
        case .workflow: "square.on.square"
        case .loop: "arrow.clockwise"
        case .condition: "diamond"
        case .lane: "arrow.down"
        case .function: "function"
        }
    }

    var tint: Color {
        switch kind {
        case .agent: Palette.sky
        case .parallel, .pipeline, .condition, .workflow: Palette.violet
        case .loop: Palette.amber
        case .phase: Palette.accent
        default: Palette.muted
        }
    }

    fileprivate var controlTitle: String {
        guard kind == .parallel else { return title }
        return children.count > 1 ? "En parallèle · \(children.count) branches" : "En parallèle"
    }

    fileprivate func details(harness: Harness?, source: String?) -> String {
        guard let agent else { return detail ?? "" }
        let options = AgentParameters(source: source ?? "", agent: agent)
        let executor = agent.executor.map { Harness(rawValue: $0)?.title ?? $0 }
            ?? (options.computedExecutor ? "Selon le script" : harness?.title)
        let model = agent.model ?? (options.computedModel && options.span(for: .model) != nil ? "Modèle calculé" : "Ligne \(line)")
        return [executor, model].compactMap { $0 }.joined(separator: " · ")
    }
}

/// Natural sizes in points. The canvas scales the drawing and its hit areas together.
private struct GraphLayout {
    struct Card: Identifiable {
        let node: GraphNode
        var frame: CGRect
        var id: String { node.id }
    }

    var size: CGSize = .zero
    var cards: [Card] = []
    var tracks = Path()
    var loops = Path()
    var arrows = Path()

    init() {}

    init(nodes: [GraphNode], width: CGFloat) {
        let entry = GraphNode(id: "entry", kind: .phase, title: "Entrée", line: 0, children: [], detail: nil, agent: nil)
        let exit = GraphNode(id: "exit", kind: .phase, title: "Résultat", line: 0, children: [], detail: nil, agent: nil)
        self = Self.sequence([entry] + nodes + [exit], width: width)
    }

    private static func sequence(_ nodes: [GraphNode], width: CGFloat) -> GraphLayout {
        let blocks = nodes.map { block($0, width: width) }
        var layout = GraphLayout()
        layout.size.width = blocks.map(\.size.width).max() ?? 0
        for (index, block) in blocks.enumerated() {
            if index > 0 { layout.connect(height: 15) }
            layout.place(block, x: (layout.size.width - block.size.width) / 2, y: layout.size.height)
            layout.size.height += block.size.height
        }
        return layout
    }

    private static func block(_ node: GraphNode, width: CGFloat) -> GraphLayout {
        let children: GraphLayout
        if node.kind == .parallel || node.kind == .condition {
            let count = CGFloat(max(1, node.children.count))
            let gap: CGFloat = 18
            let laneWidth = (width - (count - 1) * gap) / count
            children = columns(node.children.enumerated().map { index, lane in
                // A numbered lane duplicates the fork. Keep explicit condition labels and empty lanes.
                if node.kind == .parallel, lane.kind == .lane, lane.title == "Branche \(index + 1)", !lane.children.isEmpty {
                    return sequence(lane.children, width: laneWidth)
                }
                return block(lane, width: laneWidth)
            }, gap: gap)
        } else {
            children = sequence(node.children, width: width)
        }
        let card: CGSize
        switch node.kind {
        case .agent:
            let agentWidth = min(238, max(172, floor(width)))
            let tall = agentWidth < 216 || node.title.count > 40 || node.title.contains("\n")
            card = CGSize(width: agentWidth, height: tall ? 82 : 66)
        case .phase where node.line == 0: card = CGSize(width: 100, height: 22)
        case .phase: card = CGSize(width: min(320, max(210, width)), height: node.title.count > 30 ? 42 : 26)
        case .lane: card = CGSize(width: 112, height: 22)
        case .loop: card = CGSize(width: 108, height: 26)
        default: card = CGSize(width: min(260, max(184, floor(width))), height: node.detail == nil ? 26 : 48)
        }
        let loop = node.kind == .loop && children.size.height > 0
        var layout = GraphLayout()
        layout.size = CGSize(width: max(card.width, children.size.width) + (loop ? 68 : 0), height: card.height)
        let center = layout.size.width / 2
        let frame = CGRect(origin: CGPoint(x: center - card.width / 2, y: 0), size: card)
        layout.cards.append(Card(node: node, frame: frame))
        if children.size.height > 0 {
            if node.kind != .parallel && node.kind != .condition { layout.connect(height: 14) }
            layout.place(children, x: center - children.size.width / 2, y: layout.size.height)
            layout.size.height += children.size.height
            if loop {
                layout.connect(height: 15)
                let right = layout.size.width - 6
                let bottom = layout.size.height
                let tip = CGPoint(x: frame.maxX, y: frame.midY)
                layout.loops.move(to: CGPoint(x: center, y: bottom))
                layout.loops.addArc(tangent1End: CGPoint(x: right, y: bottom),
                                    tangent2End: CGPoint(x: right, y: tip.y), radius: 10)
                layout.loops.addArc(tangent1End: CGPoint(x: right, y: tip.y), tangent2End: tip, radius: 10)
                layout.loops.addLine(to: tip)
                let mid = (bottom + tip.y) / 2
                layout.arrows.move(to: CGPoint(x: right - 4, y: mid + 2))
                layout.arrows.addLine(to: CGPoint(x: right, y: mid - 3))
                layout.arrows.addLine(to: CGPoint(x: right + 4, y: mid + 2))
            }
        }
        return layout
    }

    private static func columns(_ blocks: [GraphLayout], gap: CGFloat) -> GraphLayout {
        var layout = GraphLayout()
        guard let tallest = blocks.map(\.size.height).max() else { return layout }
        let width = blocks.reduce(CGFloat.zero) { $0 + $1.size.width } + CGFloat(blocks.count - 1) * gap
        let top: CGFloat = 26
        let join = top + tallest + 15
        layout.size = CGSize(width: width, height: join)
        layout.tracks.move(to: CGPoint(x: width / 2, y: 0))
        layout.tracks.addLine(to: CGPoint(x: width / 2, y: 11))
        let peers = blocks.allSatisfy { $0.cards.count == 1 && $0.cards.first?.node.kind == .agent }
        var left: CGFloat = 0
        for var block in blocks {
            if peers {
                block.size.height = tallest
                block.cards[0].frame.size.height = tallest
            }
            let x = left + block.size.width / 2
            let radius = min(9, abs(x - width / 2))
            layout.tracks.move(to: CGPoint(x: width / 2, y: 11))
            layout.tracks.addArc(tangent1End: CGPoint(x: x, y: 11), tangent2End: CGPoint(x: x, y: top), radius: radius)
            layout.tracks.addLine(to: CGPoint(x: x, y: top))
            layout.place(block, x: left, y: top)
            layout.tracks.move(to: CGPoint(x: x, y: top + block.size.height))
            layout.tracks.addArc(tangent1End: CGPoint(x: x, y: join), tangent2End: CGPoint(x: width / 2, y: join), radius: radius)
            layout.tracks.addLine(to: CGPoint(x: width / 2, y: join))
            left += block.size.width + gap
        }
        return layout
    }

    private mutating func place(_ other: GraphLayout, x: CGFloat, y: CGFloat) {
        let offset = CGAffineTransform(translationX: x, y: y)
        cards += other.cards.map { Card(node: $0.node, frame: $0.frame.offsetBy(dx: x, dy: y)) }
        tracks.addPath(other.tracks, transform: offset)
        loops.addPath(other.loops, transform: offset)
        arrows.addPath(other.arrows, transform: offset)
    }

    private mutating func connect(height: CGFloat) {
        let x = size.width / 2
        tracks.move(to: CGPoint(x: x, y: size.height))
        size.height += height
        tracks.addLine(to: CGPoint(x: x, y: size.height))
    }
}

struct WorkflowCanvas: View {
    let graph: WorkflowGraph
    @Binding var selection: String?
    var defaultHarness: Harness? = nil
    var openScript: (() -> Void)? = nil
    var navigation = 0

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var manualZoom: CGFloat?
    @State private var overview = false
    @Namespace private var graphSpace
    @State private var diagramOrigin = CGPoint.zero
    @State private var pinchStart: ZoomPoint?
    @State private var zoomTarget: ZoomPoint?
    @State private var indexOpen = false
    @State private var focusRequest = 0

    private struct ZoomPoint {
        let position: CGPoint
        let viewport: CGPoint
        let scale: CGFloat
    }

    private let readableZoom: CGFloat = 0.88
    private let inset: CGFloat = 16
    private let minZoom: CGFloat = 0.25
    private let maxZoom: CGFloat = 2

    var body: some View {
        Group {
            if graph.nodes.isEmpty {
                VStack(spacing: 0) {
                    EmptyPanel(icon: "curlybraces", title: "Aucun agent détecté",
                               message: "Ajoute une phase ou un appel à agent() dans le script pour afficher une première étape.")
                    if let openScript {
                        Button("Voir le script", action: openScript).buttonStyle(StudioButton())
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    GeometryReader { bounds in
                        let viewport = CGSize(width: bounds.size.width, height: max(0, bounds.size.height - 41))
                        let layout = GraphLayout(nodes: graph.nodes, width: (viewport.width - 2 * inset) / readableZoom)
                        let zoom = scale(for: layout.size, in: viewport)
                        VStack(spacing: 0) {
                            surface(layout, zoom: zoom, viewport: viewport, proxy: proxy)
                                .accessibilityHidden(indexOpen)
                                .overlay(alignment: .bottomLeading) {
                                    if indexOpen { index(layout, viewport: viewport) }
                                }
                            Divider().overlay(Palette.line)
                            zoomControls(layout, zoom: zoom, viewport: viewport)
                                .frame(height: 40).background(Palette.panel)
                        }
                    }
                }
            }
        }
        .background(Palette.background)
    }

    private func scale(for content: CGSize, in viewport: CGSize) -> CGFloat {
        let width = max(1, viewport.width - 2 * inset)
        let height = max(1, viewport.height - 2 * inset)
        if overview { return min(1, width / content.width, height / content.height) }
        return manualZoom ?? min(1, max(readableZoom, width / content.width))
    }

    private func surface(_ layout: GraphLayout, zoom: CGFloat, viewport: CGSize, proxy: ScrollViewProxy) -> some View {
        ScrollView([.horizontal, .vertical]) {
            diagram(layout, zoom: zoom)
                .background {
                    GeometryReader { geometry in
                        let origin = geometry.frame(in: .named(graphSpace)).origin
                        Color.clear.onChange(of: origin, initial: true) { diagramOrigin = origin }
                    }
                }
                .padding(inset)
                .frame(minWidth: viewport.width, minHeight: viewport.height)
                .id("diagram")
        }
        .coordinateSpace(name: graphSpace)
        .defaultScrollAnchor(.top)
        .background { grid }
        .simultaneousGesture(MagnifyGesture()
            .onChanged { value in
                magnify(value.magnification, at: value.startLocation, zoom: zoom)
            }
            .onEnded { _ in pinchStart = nil })
        .onChange(of: manualZoom) {
            if let target = zoomTarget, manualZoom != nil {
                pan(layout, zoom: zoom, viewport: viewport, proxy: proxy, target: target, animate: false)
            }
            zoomTarget = nil
        }
        .onChange(of: viewport.width, initial: true) {
            if !overview {
                center(layout, zoom: zoom, viewport: viewport, proxy: proxy, animate: false)
            }
        }
        .onChange(of: focusRequest) {
            center(layout, zoom: zoom, viewport: viewport, proxy: proxy, animate: true)
        }
        .onChange(of: navigation) {
            if let selection { select(selection, reveal: true) }
        }
    }

    private var grid: some View {
        Canvas { context, size in
            var dots = Path()
            for x in stride(from: CGFloat(12), to: size.width, by: 24) {
                for y in stride(from: CGFloat(12), to: size.height, by: 24) {
                    dots.addEllipse(in: CGRect(x: x, y: y, width: 1.6, height: 1.6))
                }
            }
            context.fill(dots, with: .color(Palette.muted.opacity(0.16)))
        }
        .accessibilityHidden(true)
    }

    private func point(at location: CGPoint, zoom: CGFloat) -> ZoomPoint {
        let position = CGPoint(x: (location.x - diagramOrigin.x) / zoom, y: (location.y - diagramOrigin.y) / zoom)
        return ZoomPoint(position: position, viewport: location, scale: zoom)
    }

    private func center(_ layout: GraphLayout, zoom: CGFloat, viewport: CGSize, proxy: ScrollViewProxy, animate: Bool) {
        guard let card = layout.cards.first(where: { $0.id == selection }) else { return }
        let target = ZoomPoint(position: CGPoint(x: card.frame.midX, y: card.frame.midY),
                               viewport: CGPoint(x: viewport.width / 2, y: viewport.height / 2), scale: zoom)
        pan(layout, zoom: zoom, viewport: viewport, proxy: proxy, target: target, animate: animate)
    }

    // A positioned card has the whole canvas as its scroll target. Instead, compute the fraction
    // of the scrollable range that puts a natural diagram coordinate at the desired screen point.
    private func pan(_ layout: GraphLayout, zoom: CGFloat, viewport: CGSize, proxy: ScrollViewProxy,
                     target: ZoomPoint, animate: Bool) {
        func anchor(_ position: CGFloat, at location: CGFloat, length: CGFloat, visible: CGFloat) -> CGFloat {
            let range = length * zoom + 2 * inset - visible
            guard range > 0 else { return 0.5 }
            return min(1, max(0, (position * zoom + inset - location) / range))
        }
        let point = UnitPoint(
            x: anchor(target.position.x, at: target.viewport.x, length: layout.size.width, visible: viewport.width),
            y: anchor(target.position.y, at: target.viewport.y, length: layout.size.height, visible: viewport.height)
        )
        DispatchQueue.main.async {
            withAnimation(animate && !reduceMotion ? .easeInOut(duration: 0.2) : nil) {
                proxy.scrollTo("diagram", anchor: point)
            }
        }
    }

    private func select(_ id: String, reveal: Bool) {
        selection = id
        if reveal || overview {
            overview = false
            if (manualZoom ?? 1) < 0.8 { manualZoom = nil }
            focusRequest += 1
        }
    }

    private func magnify(_ factor: CGFloat, at location: CGPoint, zoom: CGFloat) {
        let start = pinchStart ?? point(at: location, zoom: zoom)
        if pinchStart == nil { pinchStart = start }
        setZoom(start.scale * factor, preserving: start)
    }

    private func setZoom(_ value: CGFloat, preserving target: ZoomPoint) {
        let scale = max(min(minZoom, target.scale), min(maxZoom, value))
        guard overview || manualZoom != scale else { return }
        overview = false
        zoomTarget = target
        manualZoom = scale
    }

    private func index(_ layout: GraphLayout, viewport: CGSize) -> some View {
        ZStack(alignment: .bottomLeading) {
            Color.black.opacity(0.2).onTapGesture { indexOpen = false }.accessibilityHidden(true)
            GraphIndex(nodes: layout.cards.map(\.node).filter { $0.line > 0 }, selection: selection,
                       harness: defaultHarness, source: graph.source, close: { indexOpen = false }) { node in
                indexOpen = false
                select(node.id, reveal: true)
            }
            .frame(width: min(320, max(1, viewport.width - 20)), height: min(360, max(1, viewport.height - 20)))
            .background(Palette.panel, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.line) }
            .shadow(color: .black.opacity(0.25), radius: 12, y: 3)
            .padding(10)
        }
    }

    private func zoomControls(_ layout: GraphLayout, zoom: CGFloat, viewport: CGSize) -> some View {
        let center = CGPoint(x: viewport.width / 2, y: viewport.height / 2)
        let count = layout.cards.filter { $0.node.kind == .agent }.count
        let title = count > 0 ? "\(count) agent\(count > 1 ? "s" : "")" : "Étapes"
        return HStack(spacing: 4) {
            Button { indexOpen.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "list.bullet")
                    if viewport.width > 265 {
                        Text(title).fixedSize()
                        Image(systemName: indexOpen ? "chevron.down" : "chevron.up").font(.system(size: 9, weight: .semibold))
                    }
                }
                .padding(.horizontal, 8).frame(height: 28)
            }
            .buttonStyle(StudioPlainButton(selected: indexOpen))
            .layoutPriority(1)
            .help("Retrouver une étape du graphe")
            .accessibilityLabel("Parcourir les étapes du graphe, \(title)")
            .feedbackTarget("graph.index")
            Spacer(minLength: 0)
            Button {
                overview.toggle()
                if !overview { focusRequest += 1 }
            } label: {
                ViewThatFits(in: .horizontal) {
                    Label("Vue d’ensemble", systemImage: "viewfinder").fixedSize().padding(.horizontal, 8)
                    Image(systemName: "viewfinder").frame(width: 28)
                }
                .frame(height: 28)
            }
            .buttonStyle(StudioPlainButton(selected: overview))
            .help(overview ? "Revenir au zoom de lecture" : "Afficher le graphe entier")
            .accessibilityLabel("Vue d’ensemble")
            .accessibilityAddTraits(overview ? .isSelected : [])
            .feedbackTarget("graph.fit")
            Divider().overlay(Palette.line).frame(height: 14).padding(.horizontal, 3)
            HStack(spacing: 0) {
                Button { setZoom(zoom - 0.1, preserving: point(at: center, zoom: zoom)) } label: {
                    Image(systemName: "minus").frame(width: 28, height: 28)
                }
                .help("Réduire le graphe")
                .accessibilityLabel("Réduire le graphe")
                .feedbackTarget("graph.zoom.out")
                .disabled(zoom <= minZoom)
                Button {
                    manualZoom = nil
                    overview = false
                    focusRequest += 1
                } label: {
                    Text("\(Int((zoom * 100).rounded())) %").monospacedDigit().frame(width: 48, height: 28)
                }
                .help("Rétablir le zoom de lecture")
                .accessibilityLabel("Rétablir le zoom de lecture")
                .accessibilityValue("\(Int((zoom * 100).rounded())) pour cent")
                .feedbackTarget("graph.zoom.reset")
                Button { setZoom(zoom + 0.1, preserving: point(at: center, zoom: zoom)) } label: {
                    Image(systemName: "plus").frame(width: 28, height: 28)
                }
                .help("Agrandir le graphe")
                .accessibilityLabel("Agrandir le graphe")
                .feedbackTarget("graph.zoom.in")
                .disabled(zoom >= maxZoom)
            }
            .buttonStyle(StudioPlainButton())
            .layoutPriority(1)
            .background(Palette.card, in: RoundedRectangle(cornerRadius: 8))
        }
        .font(.system(size: 12, weight: .medium))
        .lineLimit(1)
        .padding(.horizontal, 8)
        .frame(maxHeight: .infinity)
    }

    private func diagram(_ layout: GraphLayout, zoom: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            Canvas { context, _ in
                context.scaleBy(x: zoom, y: zoom)
                let width = max(1.4, 1 / zoom)
                let tint = Palette.muted.opacity(contrast == .increased ? 0.95 : 0.52)
                context.stroke(layout.tracks, with: .color(tint), style: StrokeStyle(lineWidth: width, lineCap: .round))
                context.stroke(layout.loops, with: .color(Palette.amber.opacity(0.85)),
                               style: StrokeStyle(lineWidth: width, lineCap: .round, dash: [4, 5]))
                context.stroke(layout.arrows, with: .color(Palette.amber),
                               style: StrokeStyle(lineWidth: max(width, 2), lineCap: .round, lineJoin: .round))
            }
            .accessibilityHidden(true)
            ForEach(layout.cards) { card in
                let node = card.node
                Group {
                    if node.line > 0 {
                        let title = node.kind == .agent ? "Agent, \(node.title)" : node.controlTitle
                        let details = node.details(harness: defaultHarness, source: graph.source)
                        let line = node.agent != nil && node.agent?.model == nil ? nil : "Ligne \(node.line)"
                        Button { select(node.id, reveal: false) } label: {
                            GraphCard(node: node, selected: selection == node.id, details: details, compact: card.frame.width < 216)
                                .frame(width: card.frame.width, height: card.frame.height)
                        }
                        .buttonStyle(.plain)
                        .help([node.controlTitle, details, line].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n"))
                        .accessibilityLabel(title)
                        .accessibilityValue([details, line].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", "))
                        .accessibilityAddTraits(selection == node.id ? .isSelected : [])
                        .feedbackTarget("graph.node.\(node.id)")
                    } else {
                        Label(node.title, systemImage: node.id == "entry" ? "arrow.down.to.line" : "arrow.down.circle")
                            .font(.system(size: 12, weight: .medium)).foregroundStyle(Palette.muted)
                            .frame(width: card.frame.width, height: card.frame.height)
                    }
                }
                .scaleEffect(zoom)
                .frame(width: card.frame.width * zoom, height: card.frame.height * zoom)
                .position(x: card.frame.midX * zoom, y: card.frame.midY * zoom)
            }
        }
        .frame(width: layout.size.width * zoom, height: layout.size.height * zoom)
    }
}

private struct GraphCard: View {
    let node: GraphNode
    let selected: Bool
    let details: String
    let compact: Bool
    @State private var hovered = false
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Group {
            switch node.kind {
            case .agent: agent
            case .phase: phase
            default: control
            }
        }
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
    }

    private var agent: some View {
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        let edge = selected ? node.tint : hovered || contrast == .increased ? Palette.muted : Palette.line
        return HStack(spacing: 10) {
            if !compact {
                Image(systemName: node.icon)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(selected ? Palette.background : node.tint)
                    .frame(width: 32, height: 32)
                    .background(selected ? node.tint : node.tint.opacity(0.11),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(node.title).font(.system(size: 13, weight: .semibold)).lineLimit(3)
                    .foregroundStyle(Palette.ink)
                HStack(spacing: 5) {
                    if compact { Image(systemName: node.icon).foregroundStyle(node.tint) }
                    Text(details).lineLimit(1)
                        .foregroundStyle(selected ? node.tint : Palette.muted)
                }
                .font(.system(size: 11))
            }
        }
        .padding(.horizontal, compact ? 10 : 11)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background {
            shape.fill(hovered ? Palette.elevated : Palette.card)
            if selected { shape.fill(node.tint.opacity(0.09)) }
        }
        .overlay { shape.strokeBorder(edge, lineWidth: selected ? 1.5 : 1) }
        .shadow(color: selected ? node.tint.opacity(0.08) : .clear, radius: 10)
    }

    private var phase: some View {
        HStack(spacing: 9) {
            Rectangle().fill(Palette.accent.opacity(0.3)).frame(height: 1)
            HStack(spacing: 6) {
                Image(systemName: node.icon).font(.system(size: 11))
                Text(node.title).lineLimit(2).font(.system(size: 13, weight: .semibold)).multilineTextAlignment(.center)
            }
            .foregroundStyle(selected || hovered ? Palette.ink : Palette.accent)
            .padding(.horizontal, 7).frame(maxHeight: .infinity)
            .background(activeFill, in: RoundedRectangle(cornerRadius: 6))
            .layoutPriority(1)
            Rectangle().fill(Palette.accent.opacity(0.3)).frame(height: 1)
        }
    }

    private var activeFill: Color {
        node.tint.opacity(selected ? 0.22 : hovered ? 0.12 : 0)
    }

    private var control: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return VStack(spacing: 2) {
            HStack(spacing: 6) {
                Image(systemName: node.icon).font(.system(size: 11, weight: .semibold))
                Text(node.controlTitle).lineLimit(1).font(.system(size: 12, weight: .medium))
            }
            .padding(.horizontal, 10).frame(maxWidth: node.kind == .loop ? .infinity : nil).frame(height: 26)
            .foregroundStyle(node.tint)
            .background {
                shape.fill(Palette.background)
                shape.fill(node.tint.opacity(0.1))
                shape.fill(activeFill)
            }
            .overlay { shape.strokeBorder(node.tint.opacity(selected || hovered ? 0.9 : 0.2)) }
            if node.kind != .loop, let detail = node.detail {
                Text(detail).font(.system(size: 11)).lineLimit(1).foregroundStyle(Palette.muted)
            }
        }
    }
}

private struct GraphIndex: View {
    let nodes: [GraphNode]
    let selection: String?
    let harness: Harness?
    let source: String?
    let close: () -> Void
    let choose: (GraphNode) -> Void
    @State private var query = ""
    @State private var cursor: String?
    @FocusState private var focused: Bool

    private var matches: [GraphNode] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nodes }
        return nodes.filter { node in
            [node.title, node.details(harness: harness, source: source), String(node.line)].contains { $0.localizedStandardContains(text) }
        }
    }

    var body: some View {
        let items = matches
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(Palette.muted).accessibilityHidden(true)
                TextField("Rechercher une étape", text: $query)
                    .textFieldStyle(.plain).focused($focused)
                    .feedbackTarget("graph.index.query")
                    .onSubmit {
                        if let node = items.first(where: { $0.id == cursor }) ?? items.first { choose(node) }
                    }
                    .onKeyPress(.upArrow) { move(-1, in: items) }
                    .onKeyPress(.downArrow) { move(1, in: items) }
                    .onKeyPress(.escape) {
                        close()
                        return .handled
                    }
                StudioIconButton(icon: "xmark", label: "Fermer la liste des étapes", action: close)
            }
            .padding(.leading, 8)
            Divider().overlay(Palette.line)
            if items.isEmpty {
                Text("Aucune étape trouvée").foregroundStyle(Palette.muted).padding()
                Spacer()
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 2) {
                            ForEach(items) { node in
                                Button { choose(node) } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: node.icon).foregroundStyle(node.tint).frame(width: 18)
                                        Text(node.title).lineLimit(2).multilineTextAlignment(.leading)
                                        Spacer(minLength: 4)
                                        if node.id == selection { Image(systemName: "checkmark") }
                                        Text("L. \(node.line)").font(.system(size: 11)).monospacedDigit()
                                    }
                                    .padding(.horizontal, 8).padding(.vertical, 6).frame(minHeight: 30)
                                }
                                .buttonStyle(StudioPlainButton(selected: node.id == cursor))
                                .help("\(node.title) · Ligne \(node.line)")
                                .accessibilityLabel("\(node.title), ligne \(node.line)")
                                .accessibilityAddTraits(node.id == selection ? .isSelected : [])
                                .feedbackTarget("graph.index.\(node.id)")
                            }
                        }
                    }
                    .onChange(of: cursor, initial: true) {
                        if let cursor { proxy.scrollTo(cursor) }
                    }
                }
            }
        }
        .font(.system(size: 13))
        .padding(10)
        .onAppear {
            focused = true
            cursor = selection ?? items.first?.id
        }
        .onChange(of: query) { cursor = items.first?.id }
        .onExitCommand(perform: close)
    }

    private func move(_ offset: Int, in items: [GraphNode]) -> KeyPress.Result {
        guard let index = items.firstIndex(where: { $0.id == cursor }) else { return .ignored }
        cursor = items[min(items.count - 1, max(0, index + offset))].id
        return .handled
    }
}
