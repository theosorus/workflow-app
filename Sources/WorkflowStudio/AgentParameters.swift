import Foundation

/// Holds only unsaved input. Source ranges still belong to the most recently
/// validated JavaScript, never to the mutable text of another inspector.
struct AgentDraft: Equatable {
    var prompt: String?
    var rawOptions: String?
    var fields: [AgentField: String] = [:]
    var isEmpty: Bool { prompt == nil && rawOptions == nil && fields.isEmpty }

    static func applying(_ drafts: [String: AgentDraft], to source: String, graph: WorkflowGraph) throws -> String {
        let stale = StudioError("Le script a changé. Rouvre l’agent pour vérifier ses paramètres.")
        var edits: [(NSRange, String)] = []
        var remaining = drafts
        for node in graph.flattened {
            guard let draft = remaining.removeValue(forKey: node.id) else { continue }
            guard let agent = node.agent else { throw stale }
            if let prompt = draft.prompt {
                guard let span = agent.prompt, span.text != nil, let range = span.range(in: source) else { throw stale }
                edits.append((range, JSONValue.literal(prompt)))
            }
            if draft.rawOptions != nil || !draft.fields.isEmpty {
                guard let span = agent.options, let range = span.range(in: source) else { throw stale }
                let parameters = AgentParameters(source: source, agent: agent)
                let value = try draft.rawOptions ?? parameters.options(changes: draft.fields)
                if value == span.contents(in: source) { continue }
                guard !value.trimmed.isEmpty else {
                    throw StudioError("Pour retirer les options de « \(node.title) », modifie l’appel dans le script.")
                }
                edits.append((range, (span.insert == true ? ", " : "") + value.trimmed))
            }
        }
        guard remaining.isEmpty else { throw stale }
        let updated = NSMutableString(string: source)
        var nextLocation = updated.length
        for (range, text) in edits.sorted(by: { $0.0.location > $1.0.location }) {
            guard NSMaxRange(range) <= nextLocation else {
                throw StudioError("Deux modifications concernent la même partie du script. Applique-les séparément.")
            }
            updated.replaceCharacters(in: range, with: text)
            nextLocation = range.location
        }
        return updated as String
    }
}

enum AgentField: String, CaseIterable {
    case label
    case model
    case agentType
    case effort
    case schema
    case isolation
    case executor = "dw.executor"
    case skillNames = "dw.skills"
    case mcpNames = "dw.mcpServers"
    case mode = "dw.permissions.mode"
    case allow = "dw.permissions.tools.allow"
    case deny = "dw.permissions.tools.deny"

    var title: String {
        switch self {
        case .label: "Nom"
        case .model: "Modèle"
        case .agentType: "Type d’agent"
        case .effort: "Effort"
        case .schema: "Schéma de sortie"
        case .isolation: "Isolation"
        case .executor: "Harnais"
        case .skillNames: "Skills"
        case .mcpNames: "Serveurs MCP"
        case .mode: "Mode"
        case .allow: "Outils autorisés"
        case .deny: "Outils refusés"
        }
    }

    // "undefined" can be shadowed by a local variable in a workflow.
    static let unset = "void 0"

    var isList: Bool { [.skillNames, .mcpNames, .allow, .deny].contains(self) }

    func display(_ span: SourceSpan, in source: String) -> String {
        if isList {
            return span.list.map { $0.isEmpty ? "[]" : $0.joined(separator: ", ") } ?? ""
        }
        if self == .schema { return span.contents(in: source) }
        if self == .effort { return span.text ?? span.contents(in: source) }
        return span.text ?? ""
    }

    func encode(_ value: String) throws -> String {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return Self.unset }
        if isList {
            let values = text == "[]" ? [] : HarnessProfiles.parseNames(text)
            return String(decoding: try JSONEncoder().encode(values), as: UTF8.self)
        }
        if self == .schema || (self == .effort && Int(text) != nil) { return text }
        if self == .effort && !["low", "medium", "high", "xhigh", "max"].contains(text) {
            throw StudioError("L’effort accepte low, medium, high, xhigh, max ou un entier.")
        }
        return JSONValue.literal(text)
    }
}

struct AgentParameters {
    let source: String
    let agent: AgentSource

    private var objects: [String: AgentObjectSource] { agent.objects ?? [:] }
    var available: Bool { agent.options?.insert == true || objects[""] != nil }

    static func settingDefaultExecutor(_ harness: Harness, in source: String, graph: WorkflowGraph) -> String {
        let literal = JSONValue.literal(harness.rawValue)
        let insertions = graph.flattened.compactMap { node -> (Int, String)? in
            guard let agent = node.agent, agent.executor == nil else { return nil }
            if let options = agent.options, options.insert == true {
                return (options.start, ", { dw: { executor: \(literal) } }")
            }
            guard let root = agent.objects?[""] else { return nil }
            if let dw = agent.objects?["dw"] {
                guard dw.fields["executor"] == nil else { return nil }
                return (dw.appendAt, (dw.hasFields ? ", " : "") + "executor: \(literal)")
            }
            guard root.fields["dw"] == nil else { return nil }
            return (root.appendAt, (root.hasFields ? ", " : "") + "dw: { executor: \(literal) }")
        }
        let routed = NSMutableString(string: source)
        for (index, text) in insertions.sorted(by: { $0.0 > $1.0 }) {
            guard index >= 0, index <= source.utf16.count else { continue }
            routed.insert(text, at: index)
        }
        return routed as String
    }

    func canEdit(_ field: AgentField) -> Bool {
        guard available else { return false }
        var path = ""
        for segment in field.rawValue.split(separator: ".").dropLast() {
            let parent = objects[path]
            path = path.isEmpty ? String(segment) : path + "." + segment
            if parent?.fields[String(segment)] != nil && objects[path] == nil { return false }
        }
        return true
    }

    func span(for field: AgentField) -> SourceSpan? {
        let parts = field.rawValue.split(separator: ".")
        let path = parts.dropLast().joined(separator: ".")
        return parts.last.flatMap { objects[path]?.fields[String($0)] }
    }

    func text(for field: AgentField) -> String {
        guard let span = span(for: field) else { return "" }
        if span.text == nil, span.contents(in: source) == AgentField.unset { return "" }
        return field.display(span, in: source)
    }

    // A missing literal can mean either inheritance or a computed JavaScript value.
    // A spread may expose a known literal even when the options cannot be edited.
    var computedExecutor: Bool { agent.executor == nil && isExpression(.executor) }
    var computedModel: Bool { agent.model == nil && isExpression(.model) }

    func isExpression(_ field: AgentField) -> Bool {
        guard canEdit(field) else { return true }
        guard let span = span(for: field), span.text == nil, span.list == nil else { return false }
        return span.contents(in: source) != AgentField.unset
    }

    func resolvedHarness(inheriting fallback: Harness, edit: String? = nil) -> Harness? {
        if let edit { return edit.isEmpty ? fallback : Harness(rawValue: edit) }
        if let executor = agent.executor { return Harness(rawValue: executor) }
        return computedExecutor ? nil : fallback
    }

    func options(changes: [AgentField: String]) throws -> String {
        guard let options = agent.options else { return "" }
        let values = try AgentField.allCases.compactMap { field -> (path: String, text: String)? in
            guard canEdit(field), let value = changes[field], value != text(for: field) else { return nil }
            return (field.rawValue, try field.encode(value))
        }
        let original = options.contents(in: source)
        guard !values.isEmpty else { return original }
        if options.insert == true { return literal(values) }
        let result = NSMutableString(string: original)
        for (range, text) in edits(at: "", values: values, offset: options.start).sorted(by: { $0.0.location > $1.0.location }) {
            guard range.location >= 0, NSMaxRange(range) <= result.length else {
                throw StudioError("Le script a changé. Rouvre l’inspecteur de l’agent.")
            }
            result.replaceCharacters(in: range, with: text)
        }
        return result as String
    }

    private func edits(at path: String, values: [(path: String, text: String)], offset: Int) -> [(NSRange, String)] {
        guard let object = objects[path] else { return [] }
        var result: [(NSRange, String)] = []
        var added: [String] = []
        for group in grouped(values) {
            let child = path.isEmpty ? group.key : path + "." + group.key
            if group.values[0].path.isEmpty {
                let value = group.values[0].text
                if let range = object.fields[group.key] {
                    result.append((NSRange(location: range.start - offset, length: range.end - range.start), value))
                } else if value != AgentField.unset {
                    added.append("\(group.key): \(value)")
                }
            } else if objects[child] != nil {
                result += edits(at: child, values: group.values, offset: offset)
            } else if group.values.contains(where: { $0.text != AgentField.unset }) {
                added.append("\(group.key): \(literal(group.values))")
            }
        }
        if !added.isEmpty {
            result.append((NSRange(location: object.appendAt - offset, length: 0),
                           (object.hasFields ? ", " : "") + added.joined(separator: ", ")))
        }
        return result
    }

    private func literal(_ values: [(path: String, text: String)]) -> String {
        let fields = grouped(values.filter { $0.text != AgentField.unset }).map { group in
            let value = group.values[0].path.isEmpty ? group.values[0].text : literal(group.values)
            return "\(group.key): \(value)"
        }
        return "{ " + fields.joined(separator: ", ") + " }"
    }

    private func grouped(_ values: [(path: String, text: String)]) -> [(key: String, values: [(path: String, text: String)])] {
        var order: [String] = []
        var groups: [String: [(path: String, text: String)]] = [:]
        for (path, text) in values {
            let parts = path.split(separator: ".", maxSplits: 1).map(String.init)
            guard let key = parts.first else { continue }
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append((parts.count == 2 ? parts[1] : "", text))
        }
        return order.map { ($0, groups[$0] ?? []) }
    }
}
