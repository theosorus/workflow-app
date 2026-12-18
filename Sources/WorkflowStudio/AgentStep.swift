import Foundation

/// One readable line of an agent at work. Tool names and inputs differ from
/// one harness to another; this is the only place that knows about it.
struct AgentStep: Identifiable, Equatable {
    enum Kind { case text, tool, notice, waiting }

    let id: Int
    let kind: Kind
    let icon: String
    let title: String
    var target: String?
    var output: String?
    var ok: Bool?
    fileprivate var call: String?
    var localizationKey: String? = nil
    var descriptor: RuntimeError? = nil
    var outputDescriptor: RuntimeError? = nil

    var displayTitle: String {
        if let localizationKey { return AppLocalization.text(localizationKey) }
        return descriptor?.localizedDescription ?? title
    }
    var displayOutput: String? { outputDescriptor?.localizedDescription ?? output }
    var headline: String { [displayTitle, target].compactMap { $0 }.joined(separator: " ") }

    static func append(_ activity: RunEvent.Activity, to steps: inout [AgentStep]) {
        let next = (steps.last?.id ?? -1) + 1
        switch activity.kind {
        case "text":
            guard let text = activity.text?.trimmed, !text.isEmpty else { return }
            steps.append(AgentStep(id: next, kind: .text, icon: "text.alignleft", title: text))
        case "tool-call":
            let action = action(activity.tool ?? "", input: activity.input)
            steps.append(AgentStep(id: next, kind: .tool, icon: action.icon, title: action.verb, target: action.target,
                                   call: activity.id, localizationKey: action.verb))
        case "tool-result":
            let output = activity.output?.trimmed
            if let id = activity.id, let index = steps.lastIndex(where: { $0.call == id }) {
                steps[index].ok = activity.ok
                steps[index].output = output
            } else {
                let action = action(activity.tool ?? "", input: nil)
                steps.append(AgentStep(id: next, kind: .tool, icon: action.icon, title: action.verb, output: output,
                                       ok: activity.ok, call: nil, localizationKey: action.verb))
            }
        default:
            guard let message = activity.message?.trimmed, !message.isEmpty else { return }
            // A provider that throttles an agent looks exactly like work otherwise.
            if activity.code == "API_RETRY" {
                if steps.last?.kind == .waiting { steps.removeLast() }
                steps.append(AgentStep(id: next, kind: .waiting, icon: "hourglass", title: "En attente",
                                       output: message, call: nil, localizationKey: "En attente",
                                       outputDescriptor: activity.descriptor))
            } else if activity.code == "AGENT_STALLED" {
                // The runtime restarted a silent attempt from the same prompt.
                let title = "L’agent ne produisait plus rien : il repart du même prompt."
                steps.append(AgentStep(id: next, kind: .notice, icon: "arrow.clockwise", title: title,
                                       output: message, call: nil, localizationKey: title))
            } else {
                steps.append(AgentStep(id: next, kind: .notice, icon: activity.level == "warning" ? "exclamationmark.circle" : "info.circle",
                                       title: message, descriptor: activity.descriptor))
            }
        }
        if steps.count > 400 { steps.removeFirst(steps.count - 400) }
    }

    private static func action(_ tool: String, input: JSONValue?) -> (icon: String, verb: String, target: String?) {
        let name = tool.lowercased().replacingOccurrences(of: "_", with: "")
        func field(_ names: String...) -> String? {
            if case let .text(text)? = input { return line(text) }
            guard case let .object(fields)? = input else { return nil }
            for name in names {
                if case let .text(text)? = fields[name], !text.trimmed.isEmpty { return line(text) }
            }
            return nil
        }
        func file() -> String? {
            if case let .array(changes)? = input {
                let paths = changes.compactMap { change -> String? in
                    guard case let .object(fields) = change, case let .text(path)? = fields["path"] else { return nil }
                    return shortPath(path)
                }
                guard let first = paths.first else { return nil }
                return paths.count == 1 ? first : AppLocalization.text("agent.moreFiles", params: [
                    "file": first,
                    "count": AppLocalization.number(paths.count - 1),
                ])
            }
            return field("file_path", "filePath", "path", "notebook_path").map(shortPath)
        }
        switch name {
        case "read", "notebookread": return ("doc.text", "Lit", file())
        case "write": return ("square.and.pencil", "Écrit", file())
        case "edit", "multiedit", "patch", "applypatch", "notebookedit": return ("pencil", "Modifie", file())
        case "bash", "shell", "exec", "commandexecution": return ("terminal", "Exécute", field("command", "cmd"))
        case "grep", "glob", "find", "codesearch": return ("magnifyingglass", "Cherche", field("pattern", "query"))
        case "list", "ls": return ("folder", "Parcourt", file())
        case "websearch": return ("globe", "Recherche", field("query"))
        case "webfetch", "fetch": return ("globe", "Consulte", field("url"))
        case "task", "agent", "spawnagent": return ("person.2", "Délègue", field("description", "prompt"))
        case "todowrite", "todoread", "updateplan", "taskcreate", "taskupdate": return ("checklist", "Met à jour son plan", nil)
        case "structuredoutput": return ("tray.and.arrow.up", "Rend son résultat", nil)
        case "skill": return ("book", "Charge le skill", field("skill", "name", "command"))
        case "": return ("wrench", "Utilise un outil", nil)
        default: return ("wrench", "Utilise", tool)
        }
    }

    /// Full paths given to the writing tools. A shell command can change more.
    static func editedFiles(_ activity: RunEvent.Activity) -> [String] {
        guard activity.kind == "tool-call", let tool = activity.tool?.lowercased().replacingOccurrences(of: "_", with: ""),
              ["write", "edit", "multiedit", "patch", "applypatch", "notebookedit"].contains(tool) else { return [] }
        func path(_ value: JSONValue) -> String? {
            guard case let .object(fields) = value else { return nil }
            for name in ["file_path", "filePath", "path", "notebook_path"] {
                if case let .text(path)? = fields[name], !path.isEmpty { return path }
            }
            return nil
        }
        if case let .array(changes)? = activity.input { return changes.compactMap(path) }
        // apply_patch names its files inside the patch.
        if case let .object(fields)? = activity.input, case let .text(patch)? = fields["patchText"] {
            return patch.split(whereSeparator: \.isNewline).compactMap { line in
                ["*** Add File: ", "*** Update File: ", "*** Delete File: "].first(where: line.hasPrefix).map { String(line.dropFirst($0.count)).trimmed }
            }
        }
        return activity.input.flatMap(path).map { [$0] } ?? []
    }

    private static func line(_ text: String) -> String {
        let first = text.trimmed.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        return first.count > 120 ? first.prefix(119) + "…" : first
    }

    private static func shortPath(_ path: String) -> String {
        let parts = path.split(separator: "/")
        return parts.count > 2 ? parts.suffix(2).joined(separator: "/") : path
    }
}

extension LiveAgent {
    /// The latest thing worth showing on a card, never a wall of model text.
    var headline: String? {
        guard let step = steps.last(where: { $0.kind != .notice }) else { return nil }
        return step.kind == .text ? AppLocalization.text("Rédige sa réponse") : step.headline
    }

    /// The provider refuses or delays this agent right now.
    var blocked: String? {
        guard status == "running", let step = steps.last, step.kind == .waiting else { return nil }
        return step.displayOutput ?? step.displayTitle
    }
}

/// Every call a single node of the script issued: a loop or a fan-out can
/// start many agents from the same line.
struct NodeProgress {
    private(set) var calls: [LiveAgent] = []

    var running: Int { calls.lazy.filter { $0.status == "running" }.count }
    var done: Int { calls.lazy.filter { ["ok", "cached", "skipped"].contains($0.status) }.count }
    var failed: Int { calls.count - running - done }
    var latest: LiveAgent? { calls.last { $0.status == "running" } ?? calls.last }

    /// Everything a card displays, cheap to compare between two events.
    var signature: String {
        "\(latest?.blocked == nil ? "" : "!")\(calls.count)/\(running)/\(failed)/\(latest?.id ?? "")/\(latest?.headline ?? "")/\(latest?.durationMs ?? 0)"
    }

    static func byNode(_ run: LiveRun) -> [String: NodeProgress] {
        var nodes: [String: NodeProgress] = [:]
        for agent in run.agents {
            if let node = agent.call.node { nodes[node, default: NodeProgress()].calls.append(agent) }
        }
        return nodes
    }
}
