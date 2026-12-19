import SwiftUI

/// The original text remains authoritative for copy and raw display. Only
/// render a tree for a known JSON container that fits the preview budget.
struct ResultOutline {
    struct Row: Identifiable {
        let id: Int
        let parents: [Int]
        let key: String
        let text: String
        let group: Bool
        let secondary: Bool
        let localizationKey: String?
        let params: [String: String]
        var displayText: String {
            guard let localizationKey else { return text }
            return AppLocalization.text(localizationKey, params: params)
        }
        /// Agents answer in Markdown, including inside structured results.
        var report: AgentReport? = nil
        var long: Bool { report != nil || text.count > 160 || text.contains("\n") }
    }

    let rows: [Row]

    init?(value: String, structured: Bool) {
        guard structured, value.utf8.count <= ResultPreview.byteLimit,
              let root = OrderedJSON(Data(value.utf8)), root.isContainer else { return nil }
        var list: [Row] = []
        func append(_ item: OrderedJSON, key: String, parents: [Int]) -> Bool {
            guard parents.count < 5, list.count < ResultPreview.rowLimit else { return false }
            let id = list.count
            func row(_ text: String, group: Bool = false, secondary: Bool = false, report: AgentReport? = nil,
                     localizationKey: String? = nil, params: [String: String] = [:]) {
                list.append(Row(id: id, parents: parents, key: key, text: text, group: group, secondary: secondary,
                                localizationKey: localizationKey, params: params, report: report))
            }
            switch item {
            case .null: row("Aucune valeur", secondary: true, localizationKey: "Aucune valeur")
            case .boolean(let value): row(value ? "Oui" : "Non", localizationKey: value ? "Oui" : "Non")
            case .number(let value): row(value)
            case .text(let value, _):
                row(value.isEmpty ? "Texte vide" : value, secondary: value.isEmpty, report: AgentReport(value),
                    localizationKey: value.isEmpty ? "Texte vide" : nil)
            case .array(let items):
                guard !items.isEmpty else { row("Liste vide", secondary: true, localizationKey: "Liste vide"); return true }
                if !key.isEmpty {
                    row(items.count == 1 ? "1 élément" : "\(items.count) éléments", group: true,
                        localizationKey: "result.items.\(items.count == 1 ? "one" : "other")",
                        params: ["count": AppLocalization.number(items.count)])
                }
                let path = key.isEmpty ? parents : parents + [id]
                for (index, child) in items.enumerated() {
                    let label = Self.itemName(child).map { " · \($0)" } ?? ""
                    guard append(child, key: "№ \(index + 1)" + label, parents: path) else { return false }
                }
            case .object(let fields):
                guard !fields.isEmpty else { row("Objet vide", secondary: true, localizationKey: "Objet vide"); return true }
                if !key.isEmpty {
                    row(fields.count == 1 ? "1 champ" : "\(fields.count) champs", group: true,
                        localizationKey: "result.fields.\(fields.count == 1 ? "one" : "other")",
                        params: ["count": AppLocalization.number(fields.count)])
                }
                let path = key.isEmpty ? parents : parents + [id]
                for (name, _, child) in fields {
                    guard append(child, key: name.isEmpty ? "\"\"" : name, parents: path) else { return false }
                }
            }
            return true
        }
        guard append(root, key: "", parents: []) else { return nil }
        rows = list
    }

    private static func itemName(_ value: OrderedJSON) -> String? {
        for field in ["title", "titre", "label", "name", "nom", "lane"] {
            if case .text(let name, _)? = value[field], !name.trimmed.isEmpty, name.count <= 64, !name.contains("\n") {
                return name
            }
        }
        return nil
    }
}

struct ResultTree: View {
    let outline: ResultOutline
    let target: String
    @State private var collapsed: Set<Int> = []
    @State private var unfolded: Set<Int> = []
    /// A field this long is read through its beginning. Copy and export keep all of it.
    private static let fieldExcerpt = 1_500

    var body: some View {
        let visible = outline.rows.filter { !$0.parents.contains(where: collapsed.contains) }
        VStack(alignment: .leading, spacing: 0) {
            ForEach(visible) { row in
                Group {
                    if row.group {
                        Button {
                            if !collapsed.insert(row.id).inserted { collapsed.remove(row.id) }
                        } label: {
                            HStack(spacing: 7) {
                                Image(systemName: collapsed.contains(row.id) ? "chevron.right" : "chevron.down")
                                    .font(.system(size: 10, weight: .semibold))
                                    .frame(width: 12)
                                    .foregroundStyle(Palette.accent)
                                Text(verbatim: row.key).fontWeight(.semibold).foregroundStyle(Palette.ink)
                                Spacer(minLength: 8)
                                Text(row.displayText).font(.system(size: 11)).foregroundStyle(Palette.muted)
                            }
                            .padding(.vertical, 7).contentShape(Rectangle())
                        }
                        .buttonStyle(StudioPlainButton())
                        .accessibilityValue(AppLocalization.text(collapsed.contains(row.id) ? "Replié" : "Déplié"))
                        .feedbackTarget(target + ".group." + String(row.id))
                    } else if row.long {
                        VStack(alignment: .leading, spacing: 8) {
                            if !row.key.isEmpty {
                                Text(verbatim: row.key).font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.ink)
                            }
                            let folded = row.report == nil && row.text.count > Self.fieldExcerpt && !unfolded.contains(row.id)
                            if let report = row.report { AgentReportBlocks(report: report) }
                            else {
                                AgentProse(text: folded ? String(row.text.prefix(Self.fieldExcerpt)) + "…" : row.text)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            if row.report == nil && row.text.count > Self.fieldExcerpt {
                                Button(folded
                                    ? AppLocalization.text("result.showAllCharacters", params: ["count": AppLocalization.number(row.text.count)])
                                    : AppLocalization.text("Réduire")) {
                                    if !unfolded.insert(row.id).inserted { unfolded.remove(row.id) }
                                }
                                .buttonStyle(StudioButton())
                                .feedbackTarget(target + ".field." + String(row.id))
                            }
                        }
                        .padding(.vertical, 12)
                    } else {
                        HStack(alignment: .firstTextBaseline, spacing: 11) {
                            if !row.key.isEmpty {
                                Text(verbatim: row.key)
                                    .font(.system(size: 12, weight: .medium)).foregroundStyle(Palette.muted)
                                    .frame(width: 104, alignment: .leading)
                            }
                            Text(verbatim: row.displayText)
                                .textSelection(.enabled).lineSpacing(2)
                                .foregroundStyle(row.secondary ? Palette.muted : Palette.ink)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.vertical, 7)
                        .accessibilityElement(children: .combine)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, CGFloat(row.parents.count) * 15)
                if row.id != visible.last?.id { Divider().overlay(Palette.line.opacity(0.5)) }
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 12).padding(.vertical, 4)
        .background(Palette.background, in: RoundedRectangle(cornerRadius: 9))
        .background { Color.clear.feedbackTarget(target + ".fields").accessibilityHidden(true) }
    }
}
