import SwiftUI

/// The diagram may be several screens wider than the viewport. Track the
/// scroll offset here so reading it on every wheel event doesn't lay out all cards.
struct GraphPanning: View {
    let cards: [GraphLayout.Card]
    let viewport: CGSize
    let width: CGFloat
    let inset: CGFloat
    let zoom: CGFloat
    @Binding var origin: CGPoint
    let toolbar: Bool
    let move: (CGFloat) -> Void
    @State private var moves = 0

    private var visible: CGRect {
        CGRect(x: -origin.x / zoom, y: -origin.y / zoom,
               width: viewport.width / zoom, height: viewport.height / zoom)
    }

    private var row: [GraphLayout.Card] {
        let rect = visible
        return cards.filter { $0.frame.maxY > rect.minY && $0.frame.minY < rect.maxY }
    }

    private var branch: GraphLayout.Branch? {
        let window = visible
        return row.first(where: {
            $0.branch != nil && abs($0.frame.midX - window.midX) <= $0.frame.width / 2
                && abs($0.frame.midY - window.midY) <= $0.frame.height / 2 + 10
        })?.branch
    }

    var body: some View {
        if toolbar {
            let left = next(-1)
            let right = next(1)
            let current = branch
            HStack(spacing: 0) {
                Button { moves -= 1 } label: {
                    Image(systemName: "chevron.left").frame(width: 26, height: 28)
                }
                .localizedAccessibilityLabel("Déplacer le graphe vers les étapes à gauche")
                .localizedHelp("Afficher les étapes à gauche  ⌥⌘←")
                .keyboardShortcut(.leftArrow, modifiers: [.option, .command])
                .feedbackTarget("graph.pan.left")
                .disabled(left == nil || origin.x >= inset - 1)
                Button { move(width / 2) } label: {
                    Group {
                        if let current {
                            Text(AppLocalization.text("graph.branchPosition", params: [
                                "index": AppLocalization.number(current.index),
                                "count": AppLocalization.number(current.count),
                            ])).monospacedDigit().font(.system(size: 11))
                        } else {
                            Image(systemName: "align.horizontal.center")
                        }
                    }
                    .frame(minWidth: 34, minHeight: 28)
                }
                .localizedAccessibilityLabel("Recentrer le graphe horizontalement")
                .accessibilityValue(current.map {
                    AppLocalization.text("graph.centerValue", params: [
                        "title": $0.title,
                        "count": AppLocalization.number($0.count),
                    ])
                } ?? "")
                .help((current.map {
                    AppLocalization.text("graph.centerValue", params: [
                        "title": $0.title,
                        "count": AppLocalization.number($0.count),
                    ]) + " · "
                } ?? "") + AppLocalization.text("Recentrer horizontalement"))
                .feedbackTarget("graph.pan.center")
                .disabled(abs(visible.midX - width / 2) * zoom < 1)
                Button { moves += 1 } label: {
                    Image(systemName: "chevron.right").frame(width: 26, height: 28)
                }
                .localizedAccessibilityLabel("Déplacer le graphe vers les étapes à droite")
                .localizedHelp("Afficher les étapes à droite  ⌥⌘→")
                .keyboardShortcut(.rightArrow, modifiers: [.option, .command])
                .feedbackTarget("graph.pan.right")
                .disabled(right == nil || origin.x + width * zoom + inset <= viewport.width + 1)
            }
            .buttonStyle(StudioPlainButton())
            .background(Palette.card, in: RoundedRectangle(cornerRadius: 8))
            .fixedSize()
            // Resolve keyboard gestures against the current row and zoom.
            .onChange(of: moves) { previous, current in
                if let x = next(current > previous ? 1 : -1) { move(x) }
            }
        } else {
            let candidates = row.map(\.frame)
            let window = visible
            if !candidates.contains(where: { window.intersection($0).width > min(40, $0.width / 2) }),
               let nearest = candidates.min(by: { abs($0.midX - window.midX) < abs($1.midX - window.midX) }) {
                Button { move(nearest.midX) } label: {
                    Label("Retrouver les étapes", systemImage: nearest.midX < window.midX ? "arrow.left" : "arrow.right")
                }
                .buttonStyle(StudioButton())
                .localizedHelp("Afficher les étapes à cette hauteur sans modifier la sélection")
                .feedbackTarget("graph.pan.recover")
            }
        }
    }

    private func next(_ direction: CGFloat) -> CGFloat? {
        let window = visible
        let steps = row
        let agents = steps.filter { $0.node.kind == .agent }
        let frames = (agents.isEmpty ? steps : agents).map(\.frame)
        let distances = frames.map { ($0.midX - window.midX) * direction }
        if let distance = distances.filter({ $0 > 16 }).min() { return window.midX + distance * direction }
        // A single magnified card may be wider than the viewport.
        let clipped = frames.contains { direction < 0 ? $0.minX < window.minX : $0.maxX > window.maxX }
        return clipped ? window.midX + window.width * 0.5 * direction : nil
    }
}
