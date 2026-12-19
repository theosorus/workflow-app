import Foundation

enum JSONValue: Codable, Equatable {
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

    var isContainer: Bool {
        switch self {
        case .object, .array: true
        default: false
        }
    }

    static func literal(_ text: String) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        return (try? encoder.encode(text)).map { String(decoding: $0, as: UTF8.self) } ?? "\"\""
    }
}

// A workflow may deliberately return null. A missing result means it returned no value.
extension KeyedDecodingContainer {
    func decodeIfPresent(_ type: JSONValue.Type, forKey key: Key) throws -> JSONValue? {
        contains(key) ? try decode(type, forKey: key) : nil
    }
}

struct Failure: Decodable {
    let error: RuntimeError?
}

struct RuntimeError: Codable, Equatable {
    struct Issue: Codable, Equatable {
        let line: Int?
        let column: Int?
        let message: String
        let code: String?
        let localizedMessage: String?
        let messageKey: String?
        let params: [String: JSONValue]?
        let origin: String?
        let locale: String?
        var kind: String? = nil
        var retryable: Bool? = nil
        var resetsAt: Double? = nil

        func localized(parentCode: String?) -> String {
            AppLocalization.runtimeMessage(code: code ?? parentCode, key: messageKey, params: params,
                                           localizedMessage: localizedMessage, locale: locale,
                                           origin: origin, original: message)
        }
    }

    let code: String?
    let message: String
    let issues: [Issue]?
    let localizedMessage: String?
    let messageKey: String?
    let params: [String: JSONValue]?
    let origin: String?
    let locale: String?
    var name: String? = nil
    var kind: String? = nil
    var retryable: Bool? = nil
    var resetsAt: Double? = nil

    init(code: String? = nil, message: String, issues: [Issue]? = nil, localizedMessage: String? = nil,
         messageKey: String? = nil, params: [String: JSONValue]? = nil, origin: String? = nil, locale: String? = nil,
         name: String? = nil, kind: String? = nil, retryable: Bool? = nil, resetsAt: Double? = nil) {
        self.code = code
        self.message = message
        self.issues = issues
        self.localizedMessage = localizedMessage
        self.messageKey = messageKey
        self.params = params
        self.origin = origin
        self.locale = locale
        self.name = name
        self.kind = kind
        self.retryable = retryable
        self.resetsAt = resetsAt
    }

    var description: String {
        guard let issues, !issues.isEmpty else { return message }
        return issues.map { issue in
            issue.line.map { "\(AppLocalization.text("runtime.lineNumber", params: ["line": AppLocalization.number($0)])) · \(issue.message)" } ?? issue.message
        }.joined(separator: "\n")
    }

    var localizedDescription: String {
        guard let issues, !issues.isEmpty else {
            return AppLocalization.runtimeMessage(code: code, key: messageKey, params: params,
                                                  localizedMessage: localizedMessage, locale: locale,
                                                  origin: origin, original: message)
        }
        return issues.map { issue in
            let message = issue.localized(parentCode: code)
            return issue.line.map { AppLocalization.text("runtime.line", String($0), message) } ?? message
        }.joined(separator: "\n")
    }
}

struct RuntimeNotice: Codable {
    let error: RuntimeError

    init(_ error: RuntimeError) { self.error = error }

    init(from decoder: Decoder) throws {
        if let container = try? decoder.singleValueContainer(), let message = try? container.decode(String.self) {
            error = RuntimeError(message: message)
        } else {
            error = try RuntimeError(from: decoder)
        }
    }

    func encode(to encoder: Encoder) throws { try error.encode(to: encoder) }

    var displayMessage: String { error.localizedDescription }
}

struct WorkflowMeta: Decodable {
    let name: String
    let description: String
}

struct WorkflowGraph: Decodable {
    let version: Int
    var locale: String? = nil
    let meta: WorkflowMeta
    let nodes: [GraphNode]
    let inputs: [WorkflowInput]?
    // Keep the matching UTF-16 source for expressions omitted from the static graph.
    var source: String? = nil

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
    var originalTitle: String? = nil
    var originalDetail: String? = nil
    let titleKey: String?
    let detailKey: String?
    var titleParams: [String: JSONValue]? = nil
    var detailParams: [String: JSONValue]? = nil
    let params: [String: JSONValue]?
    var locale: String? = nil

    var displayTitle: String {
        guard let titleKey else { return title }
        let values = AppLocalization.parameters(titleParams ?? params)
        guard AppLocalization.has(titleKey, language: AppLocalization.language)
                || AppLocalization.has(titleKey, language: .fr) else {
            return AppLocalization.original(originalTitle ?? title)
        }
        return AppLocalization.text(titleKey, params: values)
    }

    var displayDetail: String? {
        guard let detailKey else { return detail }
        let values = AppLocalization.parameters(detailParams ?? params)
        guard AppLocalization.has(detailKey, language: AppLocalization.language)
                || AppLocalization.has(detailKey, language: .fr) else {
            return (originalDetail ?? detail).map(AppLocalization.original)
        }
        return AppLocalization.text(detailKey, params: values)
    }
}

struct AgentSource: Decodable {
    let label: String?
    let model: String?
    let executor: String?
    let prompt: SourceSpan?
    let promptPreview: [PromptPart]?
    let options: SourceSpan?
    let objects: [String: AgentObjectSource]?
    /// Literal isolation of the call, "worktree" for an isolated Git copy.
    var isolation: String? = nil
}

enum PromptPart: Decodable {
    case text(String)
    case expression(SourceSpan)

    private enum CodingKeys: String, CodingKey { case text }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        if let text = try fields.decodeIfPresent(String.self, forKey: .text) {
            self = .text(text)
        } else {
            self = .expression(try SourceSpan(from: decoder))
        }
    }
}

struct AgentObjectSource: Decodable {
    let fields: [String: SourceSpan]
    let appendAt: Int
    let hasFields: Bool
}

struct SourceSpan: Decodable {
    let start: Int
    let end: Int
    let text: String?
    let insert: Bool?
    var list: [String]? = nil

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
    var launch: LaunchOptions? = nil

    var id: String { path }
    var url: URL { URL(fileURLWithPath: path) }
}

struct RunUsage: Decodable {
    let input: Int
    let output: Int
    var cacheRead: Int?
    var cacheWrite: Int?
    /// What the harness says the call cost, when it says it.
    var costUsd: Double?
}

struct AgentCall: Decodable {
    let callId: String
    let slot: String
    let label: String
    let executor: String
    let requestedExecutor: String?
    let model: String?
    let phase: String?
    /// The node of `dw graph` that issued this call, when dw could locate it.
    var node: String? = nil

    var harness: Harness? { Harness(scriptID: requestedExecutor ?? executor) }
}

struct RuntimePermissionGap: Codable {
    let kind: String
    let message: String
    var tools: [String]? = nil
    let code: String?
    let localizedMessage: String?
    let messageKey: String?
    let params: [String: JSONValue]?
    let origin: String?
    let locale: String?

    var displayMessage: String {
        AppLocalization.runtimeMessage(code: code ?? "PERMISSION_GAP", key: messageKey, params: params,
                                       localizedMessage: localizedMessage, locale: locale,
                                       origin: origin, original: message)
    }
}

struct RunEvent: Decodable {
    struct Journal: Decodable { let generation: Int }
    struct Source: Decodable {
        let generation: Int
        let callId: String
    }
    struct Rerun: Decodable {
        let reason: String
        let effectsUncertain: Bool?
    }
    struct HarnessInfo: Decodable { let model: String? }
    struct Worktree: Decodable {
        let path: String
        let kept: Bool
    }

    struct Activity: Decodable {
        let kind: String
        var id: String? = nil
        var ok: Bool? = nil
        var level: String? = nil
        var code: String? = nil
        let text: String?
        let tool: String?
        let message: String?
        let output: String?
        let input: JSONValue?
        let localizedMessage: String?
        let messageKey: String?
        let params: [String: JSONValue]?
        let origin: String?
        let locale: String?

        var summary: String {
            switch kind {
            case "text": return text ?? ""
            case "tool-call": return [tool ?? AppLocalization.text("Outil"), input?.formatted].compactMap { $0 }.joined(separator: " · ")
            case "tool-result": return [tool ?? AppLocalization.text("Résultat d’outil"), output].compactMap { $0 }.joined(separator: " · ")
            default:
                return AppLocalization.runtimeMessage(code: code, key: messageKey, params: params,
                                                      localizedMessage: localizedMessage, locale: locale,
                                                      origin: origin, original: message ?? kind)
            }
        }

        var descriptor: RuntimeError? {
            guard message != nil || localizedMessage != nil || messageKey != nil else { return nil }
            return RuntimeError(code: code, message: message ?? kind, localizedMessage: localizedMessage,
                                messageKey: messageKey, params: params, origin: origin, locale: locale)
        }
    }

    let version: Int
    let type: String
    let simulated: Bool?
    let runId: String?
    let executionId: String?
    let journal: Journal?
    let ts: Double?
    let durationMs: Double?
    let source: Source?
    let originalPermissionGaps: [RuntimePermissionGap]?
    let rerun: Rerun?
    let harness: HarnessInfo?
    var worktree: Worktree? = nil
    var isolation: String? = nil
    let attempts: Int?
    let call: AgentCall?
    let usage: RunUsage?
    let status: String?
    let budget: Int?
    let title: String?
    let message: String?
    let code: String?
    let localizedMessage: String?
    let messageKey: String?
    let params: [String: JSONValue]?
    let origin: String?
    let locale: String?
    let retryable: Bool?
    let resetsAt: Double?
    let activity: Activity?
    let error: RuntimeError?
    let result: JSONValue?
    let exitCode: Int?
    let issues: [RunIssue]?

    var displayMessage: String? {
        message.map {
            AppLocalization.runtimeMessage(code: code, key: messageKey, params: params,
                                           localizedMessage: localizedMessage, locale: locale,
                                           origin: origin, original: $0)
        }
    }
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
    let simulated: Bool?
    let updatedAt: Double
    let error: String?
    let started: Int?
    let reused: Int?
    let generation: Int?
    let unfinishedWriters: Int?
    let incompleteTail: Bool?
    var diagnostic: RuntimeError? = nil
    var failure: RuntimeError? = nil
    var executors: [String]? = nil
    var durationMs: Double? = nil
    var usage: RunUsage? = nil

    var harnesses: [Harness] {
        let known = Set((executors ?? []).compactMap(Harness.init(scriptID:)))
        return HarnessProfiles.supported.filter(known.contains)
    }

    var id: String { runId }
    var date: Date { Date(timeIntervalSince1970: updatedAt / 1_000) }
    var displayError: String? {
        (failure ?? diagnostic)?.localizedDescription ?? error.map(AppLocalization.original)
    }
}

struct RunInspection: Decodable {
    struct Generation: Decodable {
        let generation: Int
        let executionId: String?
        let started: Int
        let reused: Int
        let status: String?
        let unconfirmed: Bool?
        var failure: RuntimeError? = nil
        var durationMs: Double? = nil
    }

    struct Entry: Decodable, Identifiable {
        let callId: String
        let generation: Int
        let label: String
        let slot: String
        let executor: String
        let requestedExecutor: String?
        let status: String
        let usage: RunUsage?
        let value: JSONValue?
        let error: RuntimeError?
        let permissionGaps: [RuntimePermissionGap]?
        var id: String { "\(generation)/\(callId)" }
    }

    let runId: String
    let incompleteTail: Bool
    let generations: [Generation]
    let replayEntries: [Entry]
}

enum Harness: String, CaseIterable, Identifiable, Codable {
    case fake, claude = "claude-code", codex, opencode
    var id: String { rawValue }
    var title: String {
        switch self {
        case .fake: AppLocalization.text("Simulation")
        case .claude: "Claude Code"
        case .codex: "Codex"
        case .opencode: "OpenCode"
        }
    }
}
