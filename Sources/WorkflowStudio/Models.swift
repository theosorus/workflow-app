import Foundation

enum JSONValue: Codable {
    case null, boolean(Bool), number(Double), text(String), array([JSONValue]), object([String: JSONValue])

    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if value.decodeNil() { self = .null }
        else if let boolean = try? value.decode(Bool.self) { self = .boolean(boolean) }
        else if let number = try? value.decode(Double.self) { self = .number(number) }
        else if let text = try? value.decode(String.self) { self = .text(text) }
        else if let array = try? value.decode([JSONValue].self) { self = .array(array) }
        else { self = .object(try value.decode([String: JSONValue].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        switch self {
        case .null: try value.encodeNil()
        case let .boolean(boolean): try value.encode(boolean)
        case let .number(number): try value.encode(number)
        case let .text(text): try value.encode(text)
        case let .array(array): try value.encode(array)
        case let .object(object): try value.encode(object)
        }
    }

    var formatted: String {
        if case let .text(text) = self { return text }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    static func literal(_ text: String) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        return (try? encoder.encode(text)).map { String(decoding: $0, as: UTF8.self) } ?? "\"\""
    }
}

struct Failure: Decodable {
    let error: RuntimeError?
}

struct RuntimeError: Decodable {
    struct Issue: Decodable {
        let line: Int?
        let column: Int?
        let message: String
    }

    let message: String
    let issues: [Issue]?

    var description: String {
        guard let issues, !issues.isEmpty else { return message }
        return issues.map { issue in
            issue.line.map { "Ligne \($0) · \(issue.message)" } ?? issue.message
        }.joined(separator: "\n")
    }
}

struct WorkflowMeta: Decodable {
    let name: String
    let description: String
}

struct WorkflowGraph: Decodable {
    let version: Int
    let meta: WorkflowMeta
    let nodes: [GraphNode]

    var flattened: [GraphNode] {
        func flatten(_ nodes: [GraphNode]) -> [GraphNode] {
            nodes.flatMap { [$0] + flatten($0.children) }
        }
        return flatten(nodes)
    }
}

struct GraphNode: Decodable, Identifiable {
    enum Kind: String, Decodable {
        case agent, phase, parallel, pipeline, workflow, loop, condition, lane, function
    }

    let id: String
    let kind: Kind
    let title: String
    let line: Int
    let children: [GraphNode]
    let detail: String?
    let agent: AgentSource?
}

struct AgentSource: Decodable {
    let label: String?
    let model: String?
    let executor: String?
    let prompt: SourceSpan?
    let options: SourceSpan?
}

struct SourceSpan: Decodable {
    let start: Int
    let end: Int
    let text: String?
    let insert: Bool?

    func range(in source: String) -> NSRange? {
        guard start >= 0, end >= start, end <= source.utf16.count else { return nil }
        return NSRange(location: start, length: end - start)
    }

    func contents(in source: String) -> String {
        guard let range = range(in: source) else { return "" }
        return (source as NSString).substring(with: range)
    }
}

struct WorkflowFile: Codable, Identifiable {
    let path: String
    var title: String

    var id: String { path }
    var url: URL { URL(fileURLWithPath: path) }
}

struct RunUsage: Decodable {
    let input: Int
    let output: Int
}

struct AgentCall: Decodable {
    let callId: String
    let slot: String
    let label: String
    let executor: String
    let model: String?
    let phase: String?
}

struct RunEvent: Decodable {
    struct Activity: Decodable {
        let kind: String
        let text: String?
        let tool: String?
        let message: String?
        let output: String?
        let input: JSONValue?

        var summary: String {
            switch kind {
            case "text": return text ?? ""
            case "tool-call": return [tool ?? "Outil", input?.formatted].compactMap { $0 }.joined(separator: " · ")
            case "tool-result": return [tool ?? "Résultat d’outil", output].compactMap { $0 }.joined(separator: " · ")
            default: return message ?? kind
            }
        }
    }

    let version: Int
    let type: String
    let runId: String?
    let call: AgentCall?
    let usage: RunUsage?
    let status: String?
    let budget: Int?
    let title: String?
    let message: String?
    let activity: Activity?
    let error: RuntimeError?
    let result: JSONValue?
    let exitCode: Int?
    let issues: [RunIssue]?
}

struct RunIssue: Decodable {
    let error: RuntimeError?
}

struct RunHistory: Decodable {
    let runs: [HistoryRun]
}

struct HistoryRun: Decodable, Identifiable {
    let runId: String
    let workflow: String?
    let status: String
    let updatedAt: Double
    let error: String?

    var id: String { runId }
    var date: Date { Date(timeIntervalSince1970: updatedAt / 1_000) }
}

struct RunInspection: Decodable {
    struct Entry: Decodable, Identifiable {
        let callId: String
        let generation: Int
        let label: String
        let slot: String
        let executor: String
        let status: String
        let usage: RunUsage?
        let value: JSONValue?
        let error: RuntimeError?
        var id: String { "\(generation)/\(callId)" }
    }

    let runId: String
    let incompleteTail: Bool
    let replayEntries: [Entry]
}

enum Harness: String, CaseIterable, Identifiable, Codable {
    case fake, claude = "claude-code", codex, opencode
    var id: String { rawValue }
    var title: String {
        switch self {
        case .fake: "Simulation"
        case .claude: "Claude Code"
        case .codex: "Codex"
        case .opencode: "OpenCode"
        }
    }
}

struct LaunchOptions {
    struct ModelPolicy: Encodable {
        let enabled = true
        let models: [String]
        let defaultModel: String

    }

    var harness: Harness = .fake
    var additionalHarnesses: Set<Harness> = []
    var models: [Harness: String] = [:]
    var args = "{}"
    var budget = ""
    var concurrency = ""
    var directory: String

    func command(for file: URL, journal: URL) throws -> [String] {
        let data = Data(args.utf8)
        guard (try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)) != nil else {
            throw StudioError("Les arguments doivent être du JSON valide.")
        }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: directory, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw StudioError("Choisis un dossier de travail existant.")
        }
        let harnesses = [harness] + Harness.allCases.filter { $0 != harness && additionalHarnesses.contains($0) && $0 != .fake && harness != .fake }
        var arguments = ["run", file.path, "--cwd", directory, "--args=\(args)", "--journal-dir", journal.path,
                         "--format", "ndjson", "--fail-on-agent-error"]
        for harness in harnesses { arguments += ["--executor", harness.rawValue] }
        if harness != .fake {
            var policies: [String: ModelPolicy] = [:]
            for harness in harnesses {
                let allowed = (models[harness] ?? "").split(separator: ",")
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                guard let defaultModel = allowed.first else {
                    throw StudioError("Indique au moins un modèle autorisé pour \(harness.title).")
                }
                policies[harness.rawValue] = ModelPolicy(models: allowed, defaultModel: defaultModel)
            }
            let data = try JSONEncoder().encode(["executors": policies])
            arguments += ["--permissions", String(decoding: data, as: UTF8.self)]
        }
        for (flag, value) in [("--budget", budget), ("--concurrency", concurrency)] where !value.isEmpty {
            guard let number = Int(value), number > 0, number <= 9_007_199_254_740_991 else {
                throw StudioError(flag == "--budget" ? "Le budget doit être un entier positif." : "Le nombre d’agents simultanés doit être un entier positif.")
            }
            arguments += [flag, String(number)]
        }
        return arguments
    }
}
