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
    }

    let rows: [Row]

    init?(value: String, structured: Bool) {
        guard structured, value.utf8.count <= ResultPreview.byteLimit,
              let root = try? JSONDecoder().decode(JSONValue.self, from: Data(value.utf8)),
              root.isContainer else { return nil }
        var list: [Row] = []
        func append(_ item: JSONValue, key: String, parents: [Int]) -> Bool {
            guard parents.count < 5, list.count < ResultPreview.rowLimit else { return false }
            let id = list.count
            func row(_ text: String, group: Bool = false, secondary: Bool = false) {
                list.append(Row(id: id, parents: parents, key: key, text: text, group: group, secondary: secondary))
            }
            switch item {
            case .null: row("Aucune valeur", secondary: true)
            case .boolean(let value): row(value ? "Oui" : "Non")
            case .number: row(item.formatted)
            case .text(let value): row(value.isEmpty ? "Texte vide" : value, secondary: value.isEmpty)
            case .array(let items):
                guard !items.isEmpty else { row("Liste vide", secondary: true); return true }
                if !key.isEmpty { row(items.count == 1 ? "1 élément" : "\(items.count) éléments", group: true) }
                let path = key.isEmpty ? parents : parents + [id]
                for (index, child) in items.enumerated() {
                    let label = Self.itemName(child).map { " · \($0)" } ?? ""
                    guard append(child, key: "№ \(index + 1)" + label, parents: path) else { return false }
                }
            case .object(let fields):
                guard !fields.isEmpty else { row("Objet vide", secondary: true); return true }
                if !key.isEmpty { row(fields.count == 1 ? "1 champ" : "\(fields.count) champs", group: true) }
                let path = key.isEmpty ? parents : parents + [id]
                for (name, child) in fields.sorted(by: { $0.key < $1.key }) {
                    guard append(child, key: name.isEmpty ? "\"\"" : name, parents: path) else { return false }
                }
            }
            return true
        }
        guard append(root, key: "", parents: []) else { return nil }
        rows = list
    }

    private static func itemName(_ value: JSONValue) -> String? {
        guard case .object(let fields) = value else { return nil }
        for field in ["title", "titre", "label", "name", "nom", "lane"] {
            if case .text(let name) = fields[field], !name.trimmed.isEmpty, name.count <= 64, !name.contains("\n") {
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
                                Text(row.text).font(.system(size: 11)).foregroundStyle(Palette.muted)
                            }
                            .padding(.vertical, 7).contentShape(Rectangle())
                        }
                        .buttonStyle(StudioPlainButton())
                        .accessibilityValue(collapsed.contains(row.id) ? "Replié" : "Déplié")
                        .feedbackTarget(target + ".group." + String(row.id))
                    } else {
                        HStack(alignment: .firstTextBaseline, spacing: 11) {
                            if !row.key.isEmpty {
                                Text(verbatim: row.key)
                                    .font(.system(size: 12, weight: .medium)).foregroundStyle(Palette.muted)
                                    .frame(width: 104, alignment: .leading)
                            }
                            Text(verbatim: row.text)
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
