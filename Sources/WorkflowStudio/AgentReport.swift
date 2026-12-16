import SwiftUI

/// Parse small reports once. If a block cannot be represented faithfully,
/// show the original text, including destinations of links and images.
struct AgentReport {
    struct Block: Identifiable {
        enum Style { case heading(Int), paragraph, code, divider }
        let id: Int
        let style: Style
        let contents: AttributedString
        let quote: Bool
        let marker: String?
        let depth: Int
    }
    let blocks: [Block]

    init?(_ source: String) {
        guard !source.isEmpty, source.utf8.count <= ResultPreview.byteLimit,
              let value = try? AttributedString(markdown: source),
              !value.runs.contains(where: { $0.link != nil || $0.imageURL != nil || $0.inlinePresentationIntent?.contains(.inlineHTML) == true })
        else { return nil }
        var report: [Block] = []
        var hasFormatting = false
        var items: Set<Int> = []
        for (intent, range) in value.runs[\.presentationIntent] {
            guard let intent, report.count < ResultPreview.rowLimit else { return nil }
            var style = Block.Style.paragraph
            var marker: String?
            var quote = false
            var depth = 0
            var item: (index: Int, id: Int)?
            for component in intent.components {
                switch component.kind {
                case .header(let level): style = .heading(level)
                case .codeBlock: style = .code
                case .paragraph: continue
                case .blockQuote: quote = true
                case .thematicBreak: style = .divider
                case .listItem(let index):
                    if item == nil { item = (index, component.identity) }
                case .orderedList, .unorderedList:
                    if depth == 0, let item, items.insert(item.id).inserted {
                        marker = component.kind == .orderedList ? "\(item.index)." : "•"
                    }
                    depth += 1
                default:
                    return nil
                }
                hasFormatting = true
            }
            report.append(Block(id: report.count, style: style, contents: AttributedString(value[range]),
                                quote: quote, marker: marker, depth: min(depth, 4)))
        }
        guard hasFormatting else { return nil }
        blocks = report
    }
}

struct AgentReportView: View {
    let report: AgentReport

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(report.blocks) { block in
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    if block.depth > 0 {
                        Text(block.marker ?? "").foregroundStyle(Palette.accent)
                            .fontWeight(.semibold).frame(minWidth: 16, alignment: .trailing)
                    }
                    contents(block).frame(maxWidth: .infinity, alignment: .leading)
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, block.quote ? 12 : 0)
                .overlay(alignment: .leading) {
                    if block.quote { Capsule().fill(Palette.sky).frame(width: 3) }
                }
                .padding(.leading, CGFloat(max(0, block.depth - 1)) * 16)
                .padding(.top, block.id == 0 ? 0 : block.depth > 0 ? 6 : 12)
            }
        }
        .font(.system(size: 13)).lineSpacing(3)
        .textSelection(.enabled)
        .padding(14)
        .background(Palette.background, in: RoundedRectangle(cornerRadius: 9))
    }

    @ViewBuilder private func contents(_ block: AgentReport.Block) -> some View {
        switch block.style {
        case .heading(let level):
            Text(block.contents).font(.system(size: level == 1 ? 18 : level == 2 ? 16 : 14, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
        case .paragraph:
            Text(block.contents).foregroundStyle(block.quote ? Palette.muted : Palette.ink)
        case .code:
            Text(verbatim: String(block.contents.characters))
                .font(.system(size: 12, design: .monospaced))
                .padding(.horizontal, 11).padding(.top, 8).padding(.bottom, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Palette.card, in: RoundedRectangle(cornerRadius: 7))
        case .divider:
            Divider().overlay(Palette.line)
        }
    }
}
