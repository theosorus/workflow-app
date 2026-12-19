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
        case .loop: Palette.amber
        default: Palette.muted
        }
    }

    fileprivate var controlTitle: String {
        guard kind == .parallel else { return displayTitle }
        return children.count > 1
            ? AppLocalization.text("graph.parallelBranches", params: ["count": AppLocalization.number(children.count)])
            : AppLocalization.text("En parallèle")
    }

    fileprivate var decision: String? {
        guard kind == .loop || kind == .condition, let value = displayDetail?.trimmed,
              !value.isEmpty, value != AppLocalization.text("Répétitions selon le script") else { return nil }
        return value
    }

    fileprivate var indexTitle: String {
        let context = kind == .parallel ? displayDetail : decision
        return context.map { "\(controlTitle) · \($0)" } ?? controlTitle
    }

    fileprivate func details(harness: Harness?, source: String?) -> String {
        guard let agent else { return displayDetail ?? "" }
        let options = AgentParameters(source: source ?? "", agent: agent)
        let executor = agent.executor.map { Harness(scriptID: $0)?.title ?? $0 }
            ?? (options.computedExecutor ? AppLocalization.text("Harnais selon le script") : harness?.title)
        let model = agent.model ?? (options.computedModel && options.span(for: .model) != nil ? AppLocalization.text("modèle calculé") : nil)
        return [executor, model].compactMap { $0 }.joined(separator: " · ")
    }

    /// The harness this agent actually runs with, or nil when it is simulated
    /// or computed by the script.
    func visibleHarness(inheriting harness: Harness?, source: String?) -> Harness? {
        guard let agent else { return nil }
        let options = AgentParameters(source: source ?? "", agent: agent)
        guard let resolved = options.resolvedHarness(inheriting: harness ?? .fake) else { return nil }
        return resolved.isReal ? resolved : nil
    }

    fileprivate func access(source: String?, readOnly: Bool) -> (icon: String, title: String)? {
        guard let agent else { return nil }
        let options = AgentParameters(source: source ?? "", agent: agent)
        if readOnly || options.text(for: .mode) == "read-only" { return ("lock", AppLocalization.text("Lecture seule")) }
        if options.isExpression(.mode) { return ("curlybraces", AppLocalization.text("Accès calculé")) }
        return options.text(for: .isolation) == "worktree"
            ? ("arrow.triangle.branch", AppLocalization.text("Worktree isolé"))
            : ("pencil", AppLocalization.text("Peut écrire"))
    }
}

/// A run drawn over the script it came from.
struct GraphRun {
    let nodes: [String: NodeProgress]
    let active: Bool
    let phase: String?
}

/// Agent titles wrap exactly as they will be drawn, so a card never clips one.
private enum CardMetrics {
    static let font = NSFont.systemFont(ofSize: 13, weight: .semibold)
    nonisolated(unsafe) private static let cache = NSCache<NSString, NSNumber>()

    static func lines(_ title: String, width: CGFloat) -> Int {
        let key = "\(Int(width))|\(title)" as NSString
        if let known = cache.object(forKey: key) { return known.intValue }
        let box = (title as NSString).boundingRect(with: CGSize(width: width - 2, height: .greatestFiniteMagnitude),
                                                  options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font])
        let count = min(4, max(1, Int((box.height / 15.5).rounded())))
        cache.setObject(NSNumber(value: count), forKey: key)
        return count
    }
}

/// Natural sizes in points. The canvas scales the drawing and its hit areas together.
struct GraphLayout {
    struct Branch {
        let index: Int
        let count: Int
        var title: String { AppLocalization.text("graph.branch", params: ["index": AppLocalization.number(index)]) }
    }

    struct Card: Identifiable {
        let node: GraphNode
        var frame: CGRect
        var branch: Branch?
        var id: String { node.id }
    }

    var size: CGSize = .zero
    var cards: [Card] = []
    var tracks = Path()
    var loops = Path()
    var arrows = Path()

    init() {}

    init(nodes: [GraphNode], width: CGFloat) {
        let entry = GraphNode(id: "entry", kind: .phase, title: "Entrée", line: 0, children: [], detail: nil, agent: nil,
                              titleKey: "Entrée", detailKey: nil, params: nil)
        let exit = GraphNode(id: "exit", kind: .phase, title: "Résultat", line: 0, children: [], detail: nil, agent: nil,
                             titleKey: "Résultat", detailKey: nil, params: nil)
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
                if node.kind == .parallel, lane.kind == .lane,
                   lane.titleKey == "graph.branch" || lane.title == "Branche \(index + 1)" || lane.title == "Branch \(index + 1)",
                   !lane.children.isEmpty {
                    var column = sequence(lane.children, width: laneWidth)
                    let branch = Branch(index: index + 1, count: node.children.count)
                    for position in column.cards.indices where column.cards[position].branch == nil {
                        column.cards[position].branch = branch
                    }
                    return column
                }
                return block(lane, width: laneWidth)
            }, gap: gap)
        } else {
            children = sequence(node.children, width: width)
        }
        let card: CGSize
        switch node.kind {
        case .agent:
            let agentWidth = min(248, max(node.displayTitle.count > 55 ? 200 : 184, floor(width)))
            let lines = CardMetrics.lines(node.displayTitle, width: agentWidth - GraphCard.textInset)
            card = CGSize(width: agentWidth, height: 68 + 16 * CGFloat(lines))
        case .phase where node.line == 0: card = CGSize(width: 100, height: 22)
        case .phase: card = CGSize(width: min(320, max(210, width)), height: node.displayTitle.count > 30 ? 42 : 26)
        case .lane:
            let labelWidth = CGFloat(node.displayTitle.count) * 7.5 + 44
            card = CGSize(width: min(260, max(112, labelWidth)), height: 26)
        case .condition, .loop:
            if let detail = node.decision {
                let base: CGFloat = node.kind == .condition ? 126 : 103
                if detail.count <= 18 {
                    card = CGSize(width: base + 7.5 * CGFloat(detail.count), height: 28)
                } else {
                    card = CGSize(width: min(305, max(206, floor(width))), height: detail.count > 52 ? 76 : 60)
                }
            } else {
                card = CGSize(width: node.kind == .condition ? 138 : 108, height: 26)
            }
        default: card = CGSize(width: min(260, max(184, floor(width))), height: node.displayDetail == nil ? 26 : 48)
        }
        let loop = node.kind == .loop && children.size.height > 0
        var layout = GraphLayout()
        layout.size = CGSize(width: max(card.width, children.size.width) + (loop ? 44 : 0), height: card.height)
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
        cards += other.cards.map { Card(node: $0.node, frame: $0.frame.offsetBy(dx: x, dy: y), branch: $0.branch) }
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
    var run: GraphRun? = nil
    var readOnly: Set<Harness> = []
    /// Route an agent to another harness directly from its card.
    var route: ((GraphNode, Harness?) -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var manualZoom: CGFloat?
    @State private var overview = false
    @Namespace private var graphSpace
    @State private var diagramOrigin = CGPoint.zero
    @State private var pinchStart: ZoomPoint?
    @State private var zoomTarget: ZoomPoint?
    @State private var indexOpen = false
    private enum Control: Hashable {
        case index, node(String)
    }
    @FocusState private var focusedControl: Control?
    @AccessibilityFocusState private var accessibleControl: Control?
    @State private var focusRequest = 0
    @State private var zoomSteps = 0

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
                                .overlay {
                                    panning(layout, zoom: zoom, viewport: viewport, proxy: proxy, toolbar: false)
                                }
                                .accessibilityHidden(indexOpen)
                                .background {
                                    Color.clear.feedbackTarget("graph.viewport")
                                        .accessibilityHidden(true).allowsHitTesting(false)
                                }
                                .overlay(alignment: .bottomLeading) {
                                    if indexOpen { index(layout, viewport: viewport) }
                                }
                            Divider().overlay(Palette.line)
                            zoomControls(layout, zoom: zoom, viewport: viewport, proxy: proxy)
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
        .onChange(of: viewport, initial: true) { previous, current in
            resize(from: previous, to: current, layout: layout, zoom: zoom, proxy: proxy)
        }
        .onChange(of: focusRequest) {
            center(layout, zoom: zoom, viewport: viewport, proxy: proxy, animate: true)
        }
        .onChange(of: navigation) {
            if let selection { select(selection, reveal: true) }
        }
        .task {
            guard navigation > 0, let selection else { return }
            await Task.yield()
            if !Task.isCancelled { focus(.node(selection)) }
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

    /// Keep the place being read, even when it is far from the selected agent.
    /// Adjacent branches can change width and cards can wrap during a resize.
    private func resize(from previous: CGSize, to viewport: CGSize, layout: GraphLayout, zoom: CGFloat,
                        proxy: ScrollViewProxy) {
        guard !overview else { return }
        guard previous != viewport, previous.width > 0, previous.height > 0 else {
            center(layout, zoom: zoom, viewport: viewport, proxy: proxy, animate: false, initial: true)
            return
        }
        let previousLayout = GraphLayout(nodes: graph.nodes, width: (previous.width - 2 * inset) / readableZoom)
        let previousZoom = scale(for: previousLayout.size, in: previous)
        let middle = CGPoint(x: previous.width / 2, y: previous.height / 2)
        let reading = point(at: middle, zoom: previousZoom).position
        func distance(_ card: GraphLayout.Card) -> CGFloat {
            hypot(card.frame.midX - reading.x, card.frame.midY - reading.y)
        }
        guard let nearest = previousLayout.cards.min(by: { distance($0) < distance($1) }),
              let updated = layout.cards.first(where: { $0.id == nearest.id }) else { return }
        var position = CGPoint(x: reading.x + updated.frame.midX - nearest.frame.midX,
                               y: reading.y + updated.frame.midY - nearest.frame.midY)
        if diagramOrigin.y >= inset - 1 { position.y = 0 }
        if let selected = layout.cards.first(where: { $0.id == selection }),
           let old = previousLayout.cards.first(where: { $0.id == selection }),
           abs(old.frame.midX - reading.x) * previousZoom < middle.x,
           abs(old.frame.midY - reading.y) * previousZoom < middle.y {
            // Shrinking the canvas by opening the inspector must not hide its card.
            if (abs(selected.frame.midX - position.x) + selected.frame.width / 2) * zoom > viewport.width / 2 {
                position.x = selected.frame.midX
            }
        }
        let target = ZoomPoint(position: position, viewport: CGPoint(x: viewport.width / 2, y: viewport.height / 2), scale: zoom)
        pan(layout, zoom: zoom, viewport: viewport, proxy: proxy, target: target, animate: false)
    }

    private func center(_ layout: GraphLayout, zoom: CGFloat, viewport: CGSize, proxy: ScrollViewProxy,
                        animate: Bool, initial: Bool = false) {
        guard let card = layout.cards.first(where: { $0.id == selection }) else { return }
        // Preserve the entry and its top margin if the first agent already fits.
        let showEntry = initial && card.frame.maxY * zoom + 2 * inset <= viewport.height
            && layout.cards.first(where: { $0.node.kind == .agent })?.id == card.id
        let target = ZoomPoint(position: CGPoint(x: card.frame.midX, y: showEntry ? 0 : card.frame.midY),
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

    private func focus(_ control: Control) {
        focusedControl = control
        accessibleControl = control
    }

    private func select(_ id: String, reveal: Bool) {
        selection = id
        if reveal { focus(.node(id)) }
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

    private func closeIndex() {
        indexOpen = false
        // The list still owns the focus while it disappears.
        Task { focus(.index) }
    }

    private func index(_ layout: GraphLayout, viewport: CGSize) -> some View {
        ZStack(alignment: .bottomLeading) {
            Color.black.opacity(0.2).onTapGesture(perform: closeIndex).accessibilityHidden(true)
            GraphIndex(cards: layout.cards.filter { $0.node.line > 0 }, selection: selection,
                       harness: defaultHarness, source: graph.source, close: closeIndex) { node in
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

    @ViewBuilder
    private func panning(_ layout: GraphLayout, zoom: CGFloat, viewport: CGSize,
                         proxy: ScrollViewProxy, toolbar: Bool) -> some View {
        if !overview, layout.size.width * zoom + 2 * inset > viewport.width + 1, !toolbar || viewport.width >= 370 {
            GraphPanning(cards: layout.cards, viewport: viewport, width: layout.size.width,
                         inset: inset, zoom: zoom, origin: $diagramOrigin, toolbar: toolbar) { x in
                let middle = CGPoint(x: viewport.width / 2, y: viewport.height / 2)
                let y = point(at: middle, zoom: zoom).position.y
                let target = ZoomPoint(position: CGPoint(x: x, y: y), viewport: middle, scale: zoom)
                pan(layout, zoom: zoom, viewport: viewport, proxy: proxy, target: target, animate: true)
            }
            .disabled(indexOpen)
        }
    }

    private func zoomControls(_ layout: GraphLayout, zoom: CGFloat, viewport: CGSize, proxy: ScrollViewProxy) -> some View {
        let center = CGPoint(x: viewport.width / 2, y: viewport.height / 2)
        let count = layout.cards.filter { $0.node.kind == .agent }.count
        let title = count > 0 ? AppLocalization.plural("graph.agentCount", count: count) : AppLocalization.text("Étapes")
        return HStack(spacing: 4) {
            StudioKeyButton { indexOpen.toggle() } label: {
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
            .background {
                GraphIndexShortcut { indexOpen = true }.allowsHitTesting(false).accessibilityHidden(true)
            }
            .focused($focusedControl, equals: .index)
            .accessibilityFocused($accessibleControl, equals: .index)
            .localizedHelp("Retrouver une étape du graphe  ⇧⌘F")
            .accessibilityLabel(AppLocalization.text("graph.browseSteps", params: ["title": title]))
            .feedbackTarget("graph.index")
            Spacer(minLength: 0)
            panning(layout, zoom: zoom, viewport: viewport, proxy: proxy, toolbar: true)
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
            .help(AppLocalization.text(overview ? "Revenir au zoom de lecture" : "Afficher le graphe entier"))
            .localizedAccessibilityLabel("Vue d’ensemble")
            .accessibilityAddTraits(overview ? .isSelected : [])
            .feedbackTarget("graph.fit")
            Divider().overlay(Palette.line).frame(height: 14).padding(.horizontal, 3)
            HStack(spacing: 0) {
                Button { zoomSteps -= 1 } label: {
                    Image(systemName: "minus").frame(width: 28, height: 28)
                }
                .keyboardShortcut("-", modifiers: .command)
                .localizedHelp("Réduire le graphe  ⌘−")
                .localizedAccessibilityLabel("Réduire le graphe")
                .feedbackTarget("graph.zoom.out")
                .disabled(zoom <= minZoom)
                Button {
                    manualZoom = nil
                    overview = false
                    focusRequest += 1
                } label: {
                    Text(AppLocalization.text("graph.zoomValue", params: ["count": AppLocalization.number(Int((zoom * 100).rounded()))])).monospacedDigit().frame(width: 48, height: 28)
                }
                .keyboardShortcut("0", modifiers: .command)
                .localizedHelp("Rétablir le zoom de lecture  ⌘0")
                .localizedAccessibilityLabel("Rétablir le zoom de lecture")
                .accessibilityValue(AppLocalization.text("graph.zoomPercent", params: ["count": AppLocalization.number(Int((zoom * 100).rounded()))]))
                .feedbackTarget("graph.zoom.reset")
                Button { zoomSteps += 1 } label: {
                    Image(systemName: "plus").frame(width: 28, height: 28)
                }
                .keyboardShortcut("+", modifiers: .command)
                .localizedHelp("Agrandir le graphe  ⌘+")
                .localizedAccessibilityLabel("Agrandir le graphe")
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
        // AppKit can reuse the original shortcut action after a zoom or resize.
        // Use this render’s scale and viewport when consuming the step instead.
        .onChange(of: zoomSteps) { previous, current in
            setZoom(zoom + 0.1 * CGFloat(current - previous), preserving: point(at: center, zoom: zoom))
        }
    }

    @ViewBuilder
    private func harnessMenu(_ node: GraphNode, current: Harness?, route: @escaping (GraphNode, Harness?) -> Void) -> some View {
        Section(AppLocalization.text("graph.harnessSection", params: ["agent": node.displayTitle])) {
            ForEach(HarnessProfiles.supported) { harness in
                Button { route(node, harness) } label: {
                    Text(harness.title + (harness == current ? "  ✓" : ""))
                }
            }
            Button("Suivre le réglage du workflow") { route(node, nil) }
        }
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
                        let title = node.kind == .agent ? AppLocalization.text("graph.agentAccessibility", params: ["agent": node.displayTitle]) : node.controlTitle
                        let details = node.details(harness: defaultHarness, source: graph.source)
                        let harness = node.visibleHarness(inheriting: defaultHarness, source: graph.source)
                        let line = AppLocalization.text("runtime.lineNumber", params: ["line": AppLocalization.number(node.line)])
                        StudioKeyButton(inTabOrder: selection == node.id) { select(node.id, reveal: false) } label: {
                            GraphCard(node: node, selected: selection == node.id, details: details, harness: harness,
                                      access: node.access(source: graph.source, readOnly: harness.map(readOnly.contains) ?? false),
                                      run: run)
                                .equatable()
                                .frame(width: card.frame.width, height: card.frame.height)
                        }
                        .buttonStyle(.plain)
                        .help([node.controlTitle, details, line].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n"))
                        .focused($focusedControl, equals: .node(node.id))
                        .accessibilityFocused($accessibleControl, equals: .node(node.id))
                        .accessibilityLabel(title)
                        .accessibilityValue([details, line].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", "))
                        .accessibilityAddTraits(selection == node.id ? .isSelected : [])
                        .contextMenu { if node.kind == .agent, let route { harnessMenu(node, current: harness, route: route) } }
                        .feedbackTarget("graph.node.\(node.id)")
                    } else {
                        Label(node.displayTitle, systemImage: node.id == "entry" ? "arrow.down.to.line" : "arrow.down.circle")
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

private struct GraphCard: View, Equatable {
    static let textInset: CGFloat = 54

    let node: GraphNode
    let selected: Bool
    let details: String
    let harness: Harness?
    let access: (icon: String, title: String)?
    let run: GraphRun?
    @State private var hovered = false
    @Environment(\.colorSchemeContrast) private var contrast

    // A run refreshes the graph for every event. Only redraw the card it concerns.
    nonisolated static func == (a: GraphCard, b: GraphCard) -> Bool {
        MainActor.assumeIsolated {
            a.node.id == b.node.id && a.node.title == b.node.title && a.node.displayTitle == b.node.displayTitle
                && a.node.detail == b.node.detail && a.node.displayDetail == b.node.displayDetail && a.node.line == b.node.line
                && a.node.children.count == b.node.children.count
                && a.selected == b.selected && a.details == b.details && a.harness == b.harness && a.access?.title == b.access?.title
                && a.run?.active == b.run?.active && a.run?.phase == b.run?.phase
                && a.run?.nodes[a.node.id]?.signature == b.run?.nodes[b.node.id]?.signature
        }
    }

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

    private var progress: NodeProgress? { run?.nodes[node.id] }

    private var agent: some View {
        let failed = progress.map { $0.failed > 0 && $0.running == 0 } ?? false
        return VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 10) {
                HarnessLogo(harness: harness ?? .fake, size: 20).padding(.top, 1)
                VStack(alignment: .leading, spacing: 3) {
                    Text(node.displayTitle).font(Font(CardMetrics.font)).foregroundStyle(Palette.ink)
                        .lineLimit(4).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    Text(details).font(.system(size: 11.5)).foregroundStyle(Palette.muted)
                        .lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12).padding(.top, 10)
            Spacer(minLength: 0)
            Rectangle().fill(Color.white.opacity(0.09)).frame(height: 1)
            footer.font(.system(size: 11.5)).lineLimit(1).padding(.horizontal, 12).frame(height: 28)
        }
        .studioCard(tone: failed ? Palette.rose : nil, brand: harness?.tint, selected: selected, hovered: hovered)
        .shadow(color: selected ? .black.opacity(0.35) : .clear, radius: 10, y: 3)
        .opacity(run?.active == true && progress == nil ? 0.62 : 1)
    }

    @ViewBuilder private var footer: some View {
        if let progress {
            HStack(spacing: 6) {
                if progress.running > 0 {
                    WorkSpinner(size: 11)
                    Text(progress.latest?.headline ?? AppLocalization.text("Démarre")).truncationMode(.middle)
                        .foregroundStyle(progress.latest?.blocked == nil ? Palette.sky : Palette.amber)
                        .help(progress.latest?.blocked ?? "")
                } else if progress.failed > 0 {
                    Image(systemName: "exclamationmark.circle").foregroundStyle(Palette.rose)
                    Text(progress.calls.count == 1 ? AppLocalization.text("Échec")
                          : AppLocalization.plural("graph.failedSummary", count: progress.failed, params: [
                              "total": AppLocalization.number(progress.calls.count),
                          ]))
                        .foregroundStyle(Palette.rose)
                } else {
                    Image(systemName: "checkmark.circle").foregroundStyle(Palette.mint)
                    Text("Terminé").foregroundStyle(Palette.mint)
                }
                Spacer(minLength: 4)
                if progress.calls.count > 1 {
                    Text(AppLocalization.text("{done} / {count}", params: [
                        "done": AppLocalization.number(progress.done),
                        "count": AppLocalization.number(progress.calls.count),
                    ])).monospacedDigit().foregroundStyle(Palette.muted).fixedSize()
                } else if progress.running > 0, let start = progress.latest?.startedAt {
                    ElapsedTime(since: start).foregroundStyle(Palette.muted)
                } else if let duration = progress.latest?.durationMs {
                    Text(runDuration(duration)).monospacedDigit().foregroundStyle(Palette.muted).fixedSize()
                }
            }
        } else {
            HStack(spacing: 6) {
                if run?.active == true {
                    Image(systemName: "circle.dotted")
                    Text("À venir")
                } else if let access {
                    Image(systemName: access.icon)
                    Text(access.title)
                }
                Spacer(minLength: 4)
                Text(AppLocalization.text("L. {line}", params: ["line": AppLocalization.number(node.line)])).monospacedDigit().fixedSize()
            }
            .foregroundStyle(Palette.muted)
        }
    }

    private var phase: some View {
        HStack(spacing: 9) {
            Rectangle().fill(Palette.line).frame(height: 1)
            HStack(spacing: 6) {
                Image(systemName: node.icon).font(.system(size: 11))
                Text(node.displayTitle).lineLimit(2).font(.system(size: 13, weight: .semibold)).multilineTextAlignment(.center)
            }
            .foregroundStyle(run?.active == true && run?.phase == node.title ? Palette.sky : selected || hovered ? Palette.ink : Palette.muted)
            .padding(.horizontal, 7).frame(maxHeight: .infinity)
            .background(activeFill, in: RoundedRectangle(cornerRadius: 6))
            .layoutPriority(1)
            Rectangle().fill(Palette.line).frame(height: 1)
        }
    }

    private var activeFill: Color {
        node.tint.opacity(selected ? 0.22 : hovered ? 0.12 : 0)
    }

    @ViewBuilder
    private var control: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        if let detail = node.decision {
            let inline = detail.count <= 18
            let group = inline ? AnyLayout(HStackLayout(spacing: 7)) : AnyLayout(VStackLayout(spacing: 3))
            group {
                Label(node.controlTitle, systemImage: node.icon)
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(node.tint)
                if inline { Rectangle().fill(node.tint.opacity(0.4)).frame(width: 1, height: 12) }
                Text(detail).font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Palette.ink).multilineTextAlignment(.center)
                    .lineLimit(inline ? 1 : 3)
                    .feedbackTarget("graph.detail.\(node.id)")
            }
            .padding(.horizontal, 10).frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                shape.fill(Palette.background)
                shape.fill(node.tint.opacity(0.1))
                shape.fill(activeFill)
            }
            .overlay { shape.strokeBorder(node.tint.opacity(selected || hovered ? 0.9 : 0.28)) }
        } else {
            basicControl
        }
    }

    private var basicControl: some View {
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
            if node.kind != .loop, node.kind != .condition, let detail = node.displayDetail {
                Text(detail).font(.system(size: 11)).lineLimit(1).foregroundStyle(Palette.muted)
                    .feedbackTarget("graph.detail.\(node.id)")
            }
        }
    }
}

private struct GraphIndex: View {
    let cards: [GraphLayout.Card]
    let selection: String?
    let harness: Harness?
    let source: String?
    let close: () -> Void
    let choose: (GraphNode) -> Void
    @State private var query = ""
    @State private var cursor: String?
    @FocusState private var focused: Bool

    private var matches: [GraphLayout.Card] {
        let text = query.trimmed.lowercased()
        guard !text.isEmpty else { return cards }
        for prefix in ["ligne ", "l.", ":"] where text.hasPrefix(prefix) {
            if let line = Int(String(text.dropFirst(prefix.count)).trimmed) {
                return cards.filter { $0.node.line == line }
            }
        }
        var words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        var branch: Int?
        if let position = words.firstIndex(of: "branche"), position + 1 < words.count,
           let index = Int(words[position + 1]) {
            branch = index
            words.removeSubrange(position...position + 1)
        }
        return cards.filter { card in
            if let branch, card.branch?.index != branch { return false }
            let node = card.node
            if String(node.line) == text { return true }
            let label = node.indexTitle + " " + (card.branch?.title ?? "")
            let details = node.details(harness: harness, source: source)
            return words.allSatisfy { word in
                // “Synthèse 3” offers 3, 30, 31… before Enter can change the selection.
                if Int(word) != nil {
                    return node.indexTitle.split(whereSeparator: { !$0.isNumber }).contains { $0.hasPrefix(word) }
                }
                return label.localizedStandardContains(word) || details.localizedStandardContains(word)
            }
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
                        if let card = items.first(where: { $0.id == cursor }) ?? items.first { choose(card.node) }
                    }
                    .onKeyPress(.upArrow) { move(-1, in: items) }
                    .onKeyPress(.downArrow) { move(1, in: items) }
                    .onKeyPress(.escape) {
                        close()
                        return .handled
                    }
                if !query.isEmpty {
                    Text(AppLocalization.number(items.count)).monospacedDigit().font(.system(size: 11))
                        .foregroundStyle(Palette.muted).accessibilityLabel(AppLocalization.plural("graph.results", count: items.count))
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
                            ForEach(items) { card in
                                let node = card.node
                                Button { choose(node) } label: {
                                    HStack(spacing: 8) {
                                        if let nodeHarness = node.visibleHarness(inheriting: harness, source: source) {
                                            HarnessLogo(harness: nodeHarness, size: 18).frame(width: 18)
                                        } else {
                                            Image(systemName: node.icon).foregroundStyle(node.tint).frame(width: 18)
                                        }
                                        Text(node.indexTitle).lineLimit(3).multilineTextAlignment(.leading)
                                        Spacer(minLength: 4)
                                        if node.id == selection { Image(systemName: "checkmark") }
                                        VStack(alignment: .trailing, spacing: 2) {
                                            if let branch = card.branch { Text(branch.title) }
                                            Text(AppLocalization.text("L. {line}", params: ["line": "\(node.line)"]))
                                        }
                                        .font(.system(size: 11)).monospacedDigit().fixedSize()
                                    }
                                    .padding(.horizontal, 8).padding(.vertical, 6).frame(minHeight: 30)
                                }
                                .buttonStyle(StudioPlainButton(selected: node.id == cursor))
                                .help(AppLocalization.text("graph.nodeLine", params: ["node": node.indexTitle, "line": AppLocalization.number(node.line)]))
                                .accessibilityLabel([node.indexTitle, card.branch?.title, AppLocalization.text("runtime.lineNumber", params: ["line": AppLocalization.number(node.line)])].compactMap { $0 }.joined(separator: ", "))
                                .accessibilityAddTraits(node.id == selection ? .isSelected : [])
                                .feedbackTarget("graph.index.\(node.id)")
                            }
                        }
                    }
                    .onChange(of: cursor, initial: true) {
                        if let cursor { proxy.scrollTo(cursor, anchor: .center) }
                    }
                }
            }
        }
        .font(.system(size: 13))
        .padding(10)
        .onAppear {
            focused = true
            cursor = items.first(where: { $0.id == selection })?.id ?? items.first?.id
        }
        .onChange(of: query) { cursor = items.first?.id }
        .onExitCommand(perform: close)
    }

    private func move(_ offset: Int, in items: [GraphLayout.Card]) -> KeyPress.Result {
        guard let index = items.firstIndex(where: { $0.id == cursor }) else { return .ignored }
        cursor = items[min(items.count - 1, max(0, index + offset))].id
        return .handled
    }
}

// SwiftUI takes plain ⌘F for this shortcut as well on some layouts. Match the exact
// modifier set locally so that ⌘F still reaches the inspector’s native code editor.
private struct GraphIndexShortcut: NSViewRepresentable {
    var open: () -> Void

    func makeNSView(context: Context) -> Target { Target() }
    func updateNSView(_ view: Target, context: Context) { view.open = context.environment.isEnabled ? open : nil }

    final class Target: NSView {
        var open: (() -> Void)?

        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            guard let open, event.type == .keyDown,
                  event.modifierFlags.intersection([.command, .control, .option, .shift]) == [.command, .shift],
                  event.charactersIgnoringModifiers?.lowercased() == "f" else { return false }
            if !event.isARepeat { open() }
            return true
        }
    }
}
