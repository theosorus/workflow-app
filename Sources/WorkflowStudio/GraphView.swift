import SwiftUI

enum Palette {
    static let background = Color(red: 0.055, green: 0.070, blue: 0.085)
    static let sidebar = Color(red: 0.075, green: 0.091, blue: 0.110)
    static let panel = Color(red: 0.088, green: 0.107, blue: 0.127)
    static let card = Color(red: 0.105, green: 0.130, blue: 0.155)
    static let line = Color(red: 0.17, green: 0.21, blue: 0.25)
    static let muted = Color(red: 0.57, green: 0.65, blue: 0.72)
    static let ink = Color(red: 0.89, green: 0.93, blue: 0.95)
    static let mint = Color(red: 0.56, green: 0.92, blue: 0.77)
    static let violet = Color(red: 0.72, green: 0.68, blue: 0.96)
    static let amber = Color(red: 0.96, green: 0.76, blue: 0.46)
    static let rose = Color(red: 0.97, green: 0.56, blue: 0.59)
}

extension GraphNode {
    var icon: String {
        switch kind {
        case .agent: "sparkle"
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
        case .agent: Palette.mint
        case .parallel, .pipeline, .condition, .workflow: Palette.violet
        case .loop: Palette.amber
        default: Palette.muted
        }
    }
}

private struct GraphLayout {
    struct Card: Identifiable {
        let node: GraphNode
        var frame: CGRect
        var id: String { node.id }
    }

    struct Wire {
        var points: [CGPoint]
        var returns = false
    }

    var size: CGSize = .zero
    var cards: [Card] = []
    var wires: [Wire] = []

    init() {}

    init(nodes: [GraphNode]) {
        let entry = GraphNode(id: "entry", kind: .phase, title: "Entrée", line: 0, children: [], detail: nil, agent: nil)
        let exit = GraphNode(id: "exit", kind: .phase, title: "Résultat", line: 0, children: [], detail: nil, agent: nil)
        self = Self.sequence([entry] + nodes + [exit])
    }

    private static func sequence(_ nodes: [GraphNode]) -> GraphLayout {
        let blocks = nodes.map(block)
        var layout = GraphLayout()
        layout.size.width = blocks.map(\.size.width).max() ?? 0
        for (index, block) in blocks.enumerated() {
            if index > 0 {
                let center = layout.size.width / 2
                layout.line(center, layout.size.height, center, layout.size.height + 22)
                layout.size.height += 22
            }
            layout.place(block, x: (layout.size.width - block.size.width) / 2, y: layout.size.height)
            layout.size.height += block.size.height
        }
        return layout
    }

    private static func block(_ node: GraphNode) -> GraphLayout {
        let children: GraphLayout
        if node.kind == .parallel || node.kind == .condition {
            children = columns(node.children.map(block))
        } else {
            children = sequence(node.children)
        }
        let width: CGFloat = node.kind == .agent ? 212 : (node.line == 0 ? 116 : 172)
        let height: CGFloat = node.kind == .agent ? 54 : (node.detail == nil ? 32 : 44)
        let loopRoom: CGFloat = node.kind == .loop && children.size.height > 0 ? 56 : 0
        var layout = GraphLayout()
        layout.size = CGSize(width: max(width, children.size.width) + loopRoom, height: height)
        let center = layout.size.width / 2
        layout.cards.append(Card(node: node, frame: CGRect(x: center - width / 2, y: 0, width: width, height: height)))
        if children.size.height > 0 {
            let top = height + 22
            layout.line(center, height, center, top)
            layout.place(children, x: center - children.size.width / 2, y: top)
            layout.size.height = top + children.size.height
            if node.kind == .loop {
                let right = layout.size.width - 8
                let bottom = layout.size.height + 12
                layout.line(center, layout.size.height, center, bottom)
                layout.wires.append(Wire(points: [CGPoint(x: center, y: bottom), CGPoint(x: right, y: bottom),
                                                  CGPoint(x: right, y: height / 2), CGPoint(x: center + width / 2, y: height / 2)],
                                         returns: true))
                layout.size.height = bottom
            }
        }
        return layout
    }

    private static func columns(_ blocks: [GraphLayout]) -> GraphLayout {
        var layout = GraphLayout()
        guard let tallest = blocks.map(\.size.height).max() else { return layout }
        let gap: CGFloat = 24
        let top: CGFloat = 18
        let bottom = top + tallest + 18
        let width = blocks.reduce(CGFloat.zero) { $0 + $1.size.width } + (CGFloat(blocks.count) - 1) * gap
        layout.size = CGSize(width: width, height: bottom + 8)
        layout.line(width / 2, 0, width / 2, 6)
        layout.line(width / 2, bottom, width / 2, layout.size.height)
        var left: CGFloat = 0
        for block in blocks {
            let center = left + block.size.width / 2
            layout.wires.append(Wire(points: [CGPoint(x: width / 2, y: 6), CGPoint(x: center, y: 6), CGPoint(x: center, y: top)]))
            layout.place(block, x: left, y: top)
            layout.wires.append(Wire(points: [CGPoint(x: center, y: top + block.size.height),
                                              CGPoint(x: center, y: bottom), CGPoint(x: width / 2, y: bottom)]))
            left += block.size.width + gap
        }
        return layout
    }

    private mutating func place(_ other: GraphLayout, x: CGFloat, y: CGFloat) {
        cards += other.cards.map { Card(node: $0.node, frame: $0.frame.offsetBy(dx: x, dy: y)) }
        wires += other.wires.map { wire in
            Wire(points: wire.points.map { CGPoint(x: $0.x + x, y: $0.y + y) }, returns: wire.returns)
        }
    }

    private mutating func line(_ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat) {
        wires.append(Wire(points: [CGPoint(x: x1, y: y1), CGPoint(x: x2, y: y2)]))
    }
}

struct WorkflowCanvas: View {
    let graph: WorkflowGraph
    @Binding var selection: String?
    @State private var zoom: CGFloat = 0.92

    var body: some View {
        let layout = GraphLayout(nodes: graph.nodes)
        GeometryReader { viewport in
            ScrollView([.horizontal, .vertical]) {
                ZStack(alignment: .top) {
                    diagram(layout)
                        .scaleEffect(zoom, anchor: .top)
                        .frame(width: layout.size.width * zoom, height: layout.size.height * zoom, alignment: .top)
                        .padding(.top, 34)
                }
                .frame(width: max(viewport.size.width, layout.size.width * zoom + 56),
                       height: max(viewport.size.height, layout.size.height * zoom + 72))
            }
            .defaultScrollAnchor(UnitPoint(x: 0.5, y: 0))
        }
        .background {
            Canvas { context, size in
                var dots = Path()
                for x in stride(from: CGFloat(10), to: size.width, by: 19) {
                    for y in stride(from: CGFloat(10), to: size.height, by: 19) {
                        dots.addEllipse(in: CGRect(x: x, y: y, width: 1.5, height: 1.5))
                    }
                }
                context.fill(dots, with: .color(Palette.line.opacity(0.69)))
            }
            .accessibilityHidden(true)
        }
        .background(Palette.background)
        .overlay(alignment: .bottomTrailing) {
            HStack(spacing: 12) {
                Button { zoom = max(0.5, zoom - 0.1) } label: { Image(systemName: "minus") }
                    .accessibilityLabel("Réduire le graphe")
                Button { zoom = 0.92 } label: {
                    Text("\(Int((zoom * 100).rounded())) %").monospacedDigit().frame(width: 46)
                }
                .accessibilityLabel("Réinitialiser le zoom")
                Button { zoom = min(1.5, zoom + 0.1) } label: { Image(systemName: "plus") }
                    .accessibilityLabel("Agrandir le graphe")
            }
            .buttonStyle(.plain)
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 12)
            .frame(height: 34)
            .background(Palette.panel, in: RoundedRectangle(cornerRadius: 8))
            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.line) }
            .padding(15)
        }
    }

    private func diagram(_ layout: GraphLayout) -> some View {
        ZStack(alignment: .topLeading) {
            Canvas { context, _ in
                for wire in layout.wires {
                    guard let first = wire.points.first else { continue }
                    var path = Path()
                    path.move(to: first)
                    for point in wire.points.dropFirst() { path.addLine(to: point) }
                    context.stroke(path, with: .color(wire.returns ? Palette.amber.opacity(0.65) : Palette.muted.opacity(0.52)),
                                   style: StrokeStyle(lineWidth: 1.3, lineCap: .round, lineJoin: .round,
                                                      dash: wire.returns ? [4, 4] : []))
                }
            }
            .accessibilityHidden(true)
            ForEach(layout.cards) { card in
                let node = card.node
                Group {
                    if node.line > 0 {
                        Button { selection = node.id } label: { cardContent(node) }
                            .buttonStyle(.plain)
                    } else {
                        cardContent(node)
                    }
                }
                .frame(width: card.frame.width, height: card.frame.height)
                .position(x: card.frame.midX, y: card.frame.midY)
            }
        }
        .frame(width: layout.size.width, height: layout.size.height)
    }

    private func cardContent(_ node: GraphNode) -> some View {
        let selected = node.id == selection
        let isAgent = node.kind == .agent
        return HStack(spacing: isAgent ? 10 : 7) {
            Image(systemName: node.id == "entry" ? "arrow.down.to.line" : node.id == "exit" ? "checkmark.circle" : node.icon)
                .font(.system(size: isAgent ? 14 : 11, weight: .semibold))
                .frame(width: isAgent ? 30 : 16, height: isAgent ? 30 : 16)
                .foregroundStyle(node.tint)
                .background(isAgent ? node.tint.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 7))
            VStack(alignment: .leading, spacing: 3) {
                Text(node.title).font(.system(size: isAgent ? 13 : 12, weight: .semibold))
                    .lineLimit(1)
                if isAgent {
                    Text(node.agent?.model ?? node.agent?.executor ?? "Agent")
                        .font(.system(size: 10)).foregroundStyle(Palette.muted).lineLimit(1)
                } else if let detail = node.detail {
                    Text(detail).font(.system(size: 9)).foregroundStyle(Palette.muted).lineLimit(1)
                }
            }
            if isAgent { Spacer(minLength: 0) }
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            RoundedRectangle(cornerRadius: 9).fill(Palette.card)
            if selected { RoundedRectangle(cornerRadius: 9).fill(node.tint.opacity(0.10)) }
        }
        .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(selected ? node.tint.opacity(0.86) : Palette.line) }
        .contentShape(Rectangle())
    }
}
