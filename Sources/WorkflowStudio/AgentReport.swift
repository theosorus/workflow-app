import SwiftUI

/// Parse small reports once. If a block cannot be represented faithfully,
/// show the original text, including destinations of links and images.
struct AgentReport {
    struct Block: Identifiable {
        enum Style { case heading(Int), paragraph, code, diff, divider, table([[AttributedString]]) }
        let id: Int
        let style: Style
        let contents: AttributedString
        let quote: Bool
        let marker: String?
        let depth: Int
    }
    let blocks: [Block]

    init?(_ source: String) {
        // Agents often return a raw diff. Read as Markdown, its lines merge and its "-" become bullets.
        if source.utf8.count <= ResultPreview.byteLimit, Self.isDiff(source) {
            blocks = [Block(id: 0, style: .diff, contents: Self.coloredDiff(source.trimmingCharacters(in: .newlines)), quote: false, marker: nil, depth: 0)]
            return
        }
        guard !source.isEmpty, source.utf8.count <= ResultPreview.byteLimit,
              var value = try? AttributedString(markdown: source),
              !value.runs.contains(where: { $0.imageURL != nil || $0.inlinePresentationIntent?.contains(.inlineHTML) == true })
        else { return nil }
        Self.revealLinks(in: &value)
        var report: [Block] = []
        var hasFormatting = false
        var items: Set<Int> = []
        var table: (id: Int, rows: [[AttributedString]])?
        func closeTable() {
            guard let finished = table else { return }
            report.append(Block(id: report.count, style: .table(finished.rows), contents: AttributedString(), quote: false, marker: nil, depth: 0))
            table = nil
        }
        for (intent, range) in value.runs[\.presentationIntent] {
            guard let intent, report.count < ResultPreview.rowLimit else { return nil }
            var style = Block.Style.paragraph
            var marker: String?
            var quote = false
            var depth = 0
            var item: (index: Int, id: Int)?
            if let cell = Self.cell(intent) {
                hasFormatting = true
                if table?.id != cell.table {
                    closeTable()
                    table = (cell.table, [])
                }
                while table!.rows.count <= cell.row { table!.rows.append(Array(repeating: AttributedString(), count: cell.columns)) }
                if cell.column < cell.columns { table!.rows[cell.row][cell.column] = AttributedString(value[range]) }
                continue
            }
            closeTable()
            for component in intent.components {
                switch component.kind {
                case .header(let level): style = .heading(level)
                case .codeBlock(let language): style = language?.lowercased() == "diff" ? .diff : .code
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
            var contents = AttributedString(value[range])
            if case .diff = style { contents = Self.coloredDiff(String(contents.characters).trimmingCharacters(in: .newlines)) }
            report.append(Block(id: report.count, style: style, contents: contents,
                                quote: quote, marker: marker, depth: min(depth, 4)))
        }
        closeTable()
        guard hasFormatting else { return nil }
        blocks = report
    }

    private static func isDiff(_ source: String) -> Bool {
        let lines = source.split(separator: "\n", maxSplits: 40, omittingEmptySubsequences: true)
        guard let first = lines.first, ["diff --git ", "--- ", "@@ -", "Index: "].contains(where: first.hasPrefix) else { return false }
        return lines.contains { $0.hasPrefix("@@ -") }
    }

    private static func coloredDiff(_ source: String) -> AttributedString {
        var result = AttributedString()
        for (index, line) in source.components(separatedBy: "\n").enumerated() {
            var text = AttributedString((index == 0 ? "" : "\n") + line)
            text.foregroundColor = ["+++", "---", "diff ", "index "].contains(where: line.hasPrefix) ? Palette.muted
                : line.hasPrefix("@@") ? Palette.sky : line.hasPrefix("+") ? Palette.mint : line.hasPrefix("-") ? Palette.rose : Palette.ink
            result.append(text)
        }
        return result
    }

    private static func cell(_ intent: PresentationIntent) -> (table: Int, columns: Int, row: Int, column: Int)? {
        var table: (Int, Int)?, row: Int?, column: Int?
        for component in intent.components {
            switch component.kind {
            case .table(let columns): table = (component.identity, columns.count)
            case .tableHeaderRow: row = 0
            case .tableRow(let index): row = index
            case .tableCell(let index): column = index
            default: break
            }
        }
        guard let table, let row, let column else { return nil }
        return (table.0, table.1, row, column)
    }

    /// Never hide where a link written by an agent leads. Only web links open.
    private static func revealLinks(in text: inout AttributedString) {
        let links = text.runs.compactMap { run in run.link.map { (range: run.range, url: $0) } }
        for link in links.reversed() {
            let label = String(text[link.range].characters)
            let address = link.url.absoluteString
            if !["http", "https"].contains(link.url.scheme?.lowercased()) { text[link.range].link = nil }
            guard label != address, "http://" + label != address, "https://" + label != address else { continue }
            var suffix = AttributedString(" (\(address))")
            suffix.presentationIntent = text[link.range].runs.first?.presentationIntent
            suffix.foregroundColor = Palette.muted
            text.insert(suffix, at: link.range.upperBound)
        }
    }
}

struct AgentReportView: View {
    let report: AgentReport

    var body: some View {
        AgentReportBlocks(report: report)
            .padding(14)
            .background(Palette.background, in: RoundedRectangle(cornerRadius: 9))
    }
}

struct AgentReportBlocks: View {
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
    }

    private func grid(_ rows: [[AttributedString]]) -> some View {
        Grid(alignment: .topLeading, horizontalSpacing: 16, verticalSpacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                GridRow {
                    ForEach(Array(row.enumerated()), id: \.offset) { cell in
                        Text(cell.element).font(.system(size: 12.5, weight: index == 0 ? .semibold : .regular))
                            .foregroundStyle(index == 0 ? Palette.muted : Palette.ink)
                            .fixedSize(horizontal: false, vertical: true).padding(.vertical, 8)
                            // Give the spare width to the columns that hold sentences.
                            .frame(maxWidth: rows.contains { $0.indices.contains(cell.offset) && $0[cell.offset].characters.count > 24 } ? .infinity : nil,
                                   alignment: .leading)
                    }
                }
                if index < rows.count - 1 { Divider().overlay(Palette.line).gridCellUnsizedAxes(.horizontal) }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 2)
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.line) }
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
        case .diff:
            Text(block.contents)
                .font(.system(size: 12, design: .monospaced)).lineSpacing(2)
                .padding(.horizontal, 11).padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Palette.card, in: RoundedRectangle(cornerRadius: 7))
        case .divider:
            Divider().overlay(Palette.line)
        case .table(let rows): grid(rows)
        }
    }
}
