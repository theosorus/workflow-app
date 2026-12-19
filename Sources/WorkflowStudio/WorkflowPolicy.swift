import Foundation

struct LaunchIssue: LocalizedError, Equatable {
    enum Field: Hashable {
        case directory, args, input(String), budget, concurrency, timeoutMs, models(Harness), connection(Harness), resources(Harness), script
    }

    let field: Field
    private let originalMessage: String
    private let key: String?
    private let params: [String: JSONValue]

    var message: String {
        AppLocalization.runtimeMessage(code: nil, key: key, params: params, localizedMessage: nil,
                                       locale: nil, origin: nil, original: originalMessage)
    }
    var errorDescription: String? { message }

    init(field: Field, message: String, key: String? = nil, params: [String: JSONValue] = [:]) {
        self.field = field
        self.originalMessage = message
        self.key = key
        self.params = params
    }
}

/// Present a saved CLI timeout in the largest lossless whole unit. The
/// stored preference and the wire format both remain milliseconds.
struct WorkflowTimeout: Equatable {
    static let maximum = 2_147_483_647

    enum Unit: String, CaseIterable {
        case minutes = "min", seconds = "s", milliseconds = "ms"

        var name: String {
            let key = switch self {
            case .minutes: "minutes"
            case .seconds: "secondes"
            case .milliseconds: "millisecondes"
            }
            return AppLocalization.text(key)
        }

        var factor: Int {
            switch self {
            case .minutes: 60_000
            case .seconds: 1_000
            case .milliseconds: 1
            }
        }
    }

    var amount = ""
    var unit = Unit.minutes

    init(milliseconds: String) {
        let value = milliseconds.trimmed
        guard !value.isEmpty else { return }
        guard let number = Int(value), (1...Self.maximum).contains(number) else {
            amount = value
            unit = .milliseconds
            return
        }
        unit = Unit.allCases.first { number.isMultiple(of: $0.factor) } ?? .milliseconds
        amount = String(number / unit.factor)
    }

    func milliseconds() throws -> String {
        let text = amount.trimmed
        guard !text.isEmpty else { return "" }
        let max = Self.maximum / unit.factor
        guard let number = Int(text), (1...max).contains(number) else {
            throw LaunchIssue(field: .timeoutMs, message: "Indique un nombre entier de 1 à {max} {unit}, ou laisse le délai vide.",
                              key: "validation.timeoutRange.\(unit.rawValue)", params: [
                "max": .number(Double(max)),
            ])
        }
        return String(number * unit.factor)
    }
}

struct WorkflowHarness: Codable, Equatable {
    var providerID: UUID?
    var models: [String] = []
    var defaultModel: String?
    var permissions: ProfilePermissionMode = .inherit
    var allowedTools: String?
    var deniedTools = ""
    var skills: Set<UUID> = []
    var mcpServers: Set<UUID>? = nil

    var effectiveModel: String? {
        if let defaultModel, models.contains(defaultModel) { return defaultModel }
        return models.first
    }

    /// No selection means no restriction: each agent uses the model configured
    /// in the harness itself. A custom endpoint has no such default.
    var automatic: Bool { models.isEmpty && providerID == nil }

    func allows(_ model: String) -> Bool { automatic || models.contains(model) }

    mutating func selectModel(_ model: String, selected: Bool) {
        if selected && !models.contains(model) {
            models.append(model)
        } else if !selected {
            models.removeAll { $0 == model }
        }
        defaultModel = effectiveModel
    }

    mutating func selectProvider(_ provider: UUID?) {
        guard provider != providerID else { return }
        providerID = provider
        models = []
        defaultModel = nil
    }

    static func fromProfile(_ profile: HarnessProfile, providerID: UUID?, models: [String], defaultModel: String?) -> Self {
        WorkflowHarness(
            providerID: providerID, models: models, defaultModel: defaultModel,
            permissions: profile.permissionMode, allowedTools: profile.restrictTools ? profile.allowedToolNames : nil,
            deniedTools: profile.deniedToolNames, skills: Set(profile.skills.map(\.id)),
            mcpServers: profile.manageMCP ? Set(profile.mcpServers.filter(\.enabled).map(\.id)) : nil
        )
    }

    static func authorization(_ harnesses: [Harness: Self]) throws -> [String] {
        struct Rule: Encodable {
            let models: [String]
            let defaultModel: String?
            private enum Key: String, CodingKey { case enabled, models, defaultModel }

            func encode(to encoder: Encoder) throws {
                var fields = encoder.container(keyedBy: Key.self)
                try fields.encode(true, forKey: .enabled)
                if models.isEmpty { try fields.encode("*", forKey: .models) }
                else { try fields.encode(models, forKey: .models) }
                try fields.encodeIfPresent(defaultModel, forKey: .defaultModel)
            }
        }
        guard !harnesses.isEmpty else { return [] }
        var rules: [String: Rule] = [:]
        for (harness, policy) in harnesses {
            guard policy.automatic || policy.effectiveModel != nil else {
                throw StudioError("Choisis au moins un modèle pour {harness}.",
                                  key: "validation.modelRequired", params: ["harness": harness.title])
            }
            rules[harness.rawValue] = Rule(models: policy.models, defaultModel: policy.effectiveModel)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let data = try encoder.encode(["executors": rules])
        return ["--permissions", String(decoding: data, as: UTF8.self)]
    }
}

struct LaunchOptions: Codable, Equatable {
    var harness: Harness = .fake
    // These two keys preserve run preferences saved before workflow policies.
    private var additionalHarnesses: Set<Harness> = []
    private var models: [Harness: String] = [:]
    private(set) var policy: [Harness: WorkflowHarness]?
    private(set) var defaultAccess: ProfilePermissionMode?
    var args = "{}"
    var budget = ""
    var concurrency = ""
    var timeoutMs = ""
    var directory: String

    init(directory: String) { self.directory = directory }

    var rules: [Harness: WorkflowHarness] {
        get { policy ?? [:] }
        set { policy = newValue }
    }

    var activeRules: [Harness: WorkflowHarness] { harness == .fake ? [:] : rules }

    var initialRule: WorkflowHarness { WorkflowHarness(permissions: defaultAccess ?? .inherit) }

    /// Apply the requested ceiling even to agents with computed JS options.
    /// Keep it for the first real model chosen after a simulation.
    mutating func requestReadOnly() {
        defaultAccess = .readOnly
        rules = rules.mapValues { rule in
            var copy = rule
            copy.permissions = .readOnly
            return copy
        }
    }

    var orderedHarnesses: [Harness] {
        [harness] + HarnessProfiles.supported.filter { $0 != harness && activeRules[$0] != nil }
    }

    mutating func setEnabled(_ value: Bool, for harness: Harness) {
        if value {
            if rules[harness] == nil { rules[harness] = initialRule }
        } else {
            rules.removeValue(forKey: harness)
            if self.harness == harness { self.harness = .fake }
        }
    }

    /// Enable every harness the script names, so that choosing one in a prompt
    /// or on a card is enough to launch it. Existing rules are never relaxed,
    /// except for a model that an agent of this same script asks for.
    mutating func adopt(_ graph: WorkflowGraph, profiles: HarnessProfiles, author: BuilderModel? = nil) {
        var usage: [Harness: Int] = [:]
        for agent in graph.flattened.compactMap(\.agent) {
            let parameters = AgentParameters(source: graph.source ?? "", agent: agent)
            guard let harness = parameters.resolvedHarness(inheriting: author?.harness ?? .fake), harness.isReal else { continue }
            usage[harness, default: 0] += 1
            let written = author?.harness == harness ? author : nil
            if rules[harness] == nil {
                var rule = WorkflowHarness.fromProfile(profiles[harness], providerID: written?.providerID, models: [], defaultModel: nil)
                if let model = written?.model { rule.selectModel(model, selected: true) }
                if defaultAccess == .readOnly { rule.permissions = .readOnly }
                rules[harness] = rule
            } else if let written, let model = written.model, rules[harness]?.models.isEmpty == true {
                rules[harness]?.selectProvider(written.providerID)
                rules[harness]?.selectModel(model, selected: true)
            }
            if let model = agent.model, rules[harness]?.allows(model) == false {
                rules[harness]?.selectModel(model, selected: true)
            }
        }
        guard let preferred = usage.max(by: { ($0.value, $1.key.rawValue) < ($1.value, $0.key.rawValue) })?.key else { return }
        if harness == .fake || usage[harness] == nil {
            harness = author.flatMap { usage[$0.harness] == nil ? nil : $0.harness } ?? preferred
        }
    }

    func migrated(using profiles: HarnessProfiles) -> Self {
        guard policy == nil else { return self }
        var migrated = self
        let savedHarnesses = additionalHarnesses.union([harness])
        migrated.rules = Dictionary(uniqueKeysWithValues: HarnessProfiles.supported.compactMap { harness in
            guard savedHarnesses.contains(harness) else { return nil }
            let profile = profiles[harness]
            let model = models[harness] ?? profile.effectiveModel
            var allowed = profile.models
            if let model, !allowed.contains(model) { allowed.append(model) }
            return (harness, WorkflowHarness.fromProfile(profile, providerID: profile.activeProviderID, models: allowed, defaultModel: model))
        })
        migrated.additionalHarnesses = []
        migrated.models = [:]
        return migrated
    }

    private var limits: [(LaunchIssue.Field, String, String, String)] {
        [
            (.budget, "--budget", budget, "validation.budget"),
            (.concurrency, "--concurrency", concurrency, "validation.concurrency"),
            (.timeoutMs, "--timeout-ms", timeoutMs, "validation.timeoutMilliseconds")
        ]
    }

    var workingDirectory: String { NSString(string: directory).expandingTildeInPath }

    /// Foundation accepts a comma before a closing bracket, unlike dw's JSON.parse.
    static func validArguments(_ args: String, flatKeyCount: Int? = nil) -> Bool {
        guard (try? JSONSerialization.jsonObject(with: Data(args.utf8), options: .fragmentsAllowed)) != nil else { return false }
        var quoted = false, escaped = false, comma = false
        var fields = 0
        for char in args.unicodeScalars {
            if quoted {
                if escaped { escaped = false }
                else if char == "\\" { escaped = true }
                else if char == "\"" { quoted = false }
            } else if !char.properties.isWhitespace {
                if comma && (char == "]" || char == "}") { return false }
                if char == ":" { fields += 1 }
                quoted = char == "\""
                comma = char == ","
            }
        }
        // Repeated keys must not be collapsed when switching to a form.
        return flatKeyCount.map { $0 == fields } ?? true
    }

    private var inputIssue: LaunchIssue? {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: workingDirectory, isDirectory: &isDirectory), isDirectory.boolValue else {
            return LaunchIssue(field: .directory, message: "Choisis un dossier de travail existant.", key: "validation.directory")
        }
        guard Self.validArguments(args) else {
            return LaunchIssue(field: .args, message: "Les arguments doivent être du JSON valide. Utilise {} si tu n’as rien à transmettre.",
                               key: "validation.arguments")
        }
        for (field, _, value, key) in limits where !value.trimmed.isEmpty {
            let max = field == .timeoutMs ? WorkflowTimeout.maximum : 9_007_199_254_740_991
            guard let number = Int(value.trimmed), (1...max).contains(number) else {
                return LaunchIssue(field: field, message: key, key: key)
            }
        }
        return nil
    }

    func validationIssue(profiles: HarnessProfiles, simulateOnly: Bool = false) -> LaunchIssue? {
        if let issue = inputIssue { return issue }
        guard harness != .fake, !simulateOnly else { return nil }
        for executor in orderedHarnesses {
            guard let rule = activeRules[executor], rule.automatic || rule.effectiveModel != nil else {
                return LaunchIssue(field: .models(executor), message: "Choisis au moins un modèle pour {harness}.",
                                   key: "validation.modelRequired", params: ["harness": .text(executor.title)])
            }
            let profile = profiles[executor]
            if let id = rule.providerID, !profile.providers.contains(where: { $0.id == id }) {
                return LaunchIssue(field: .connection(executor), message: "La connexion de {harness} a été retirée. Choisis-en une autre.",
                                   key: "validation.connectionRemoved", params: ["harness": .text(executor.title)])
            }
            if !rule.skills.isSubset(of: profile.skills.map(\.id))
                || !(rule.mcpServers ?? []).isSubset(of: profile.mcpServers.map(\.id)) {
                return LaunchIssue(field: .resources(executor), message: "Un skill ou serveur MCP de {harness} a été retiré. Vérifie les permissions du workflow.",
                                   key: "validation.resourceRemoved", params: ["harness": .text(executor.title)])
            }
        }
        return nil
    }

    /// The static graph also contains conditional paths. A warning can guide
    /// the user, but only the runtime knows which agents will actually run.
    /// A worktree needs a Git repository. Said before the run, not after minutes of work.
    func isolationWarning(in graph: WorkflowGraph?) -> LaunchIssue? {
        guard let graph, let agent = graph.flattened.first(where: { $0.agent?.isolation == "worktree" }),
              !Self.insideGitRepository(directory) else { return nil }
        let name = URL(fileURLWithPath: directory).lastPathComponent
        return LaunchIssue(field: .directory, message: "L’agent « {agent} » demande un worktree, mais « {name} » n’est pas un dépôt Git.",
                           key: "validation.worktree", params: [
            "agent": .text(agent.displayTitle),
            "name": .text(name),
        ])
    }

    static func insideGitRepository(_ path: String) -> Bool {
        guard !path.isEmpty else { return false }
        var folder = URL(fileURLWithPath: path).standardizedFileURL
        while true {
            if FileManager.default.fileExists(atPath: folder.appendingPathComponent(".git").path) { return true }
            let parent = folder.deletingLastPathComponent()
            if parent.path == folder.path { return false }
            folder = parent
        }
    }

    func routingWarning(in graph: WorkflowGraph?) -> LaunchIssue? {
        guard harness != .fake, let graph else { return nil }
        for node in graph.flattened {
            guard let agent = node.agent else { continue }
            let options = AgentParameters(source: graph.source ?? "", agent: agent)
            guard let executor = options.resolvedHarness(inheriting: harness) else { continue }
            guard let rule = activeRules[executor] else {
                return LaunchIssue(field: .models(executor), message: "« {agent} » demande {harness}, désactivé pour ce workflow.",
                                   key: "validation.harnessDisabled", params: [
                    "agent": .text(node.displayTitle),
                    "harness": .text(executor.title),
                ])
            }
            if let model = agent.model, !rule.allows(model) {
                return LaunchIssue(field: .models(executor), message: "« {agent} » demande {model}, hors des modèles autorisés de {harness}.",
                                   key: "validation.modelNotAllowed", params: [
                    "agent": .text(node.displayTitle),
                    "model": .text(model),
                    "harness": .text(executor.title),
                ])
            }
        }
        return nil
    }

    func command(for file: URL, journal: URL, resume: String? = nil, simulate: Bool? = nil,
                 acknowledgeUnconfirmed: Bool = false, trustReadOnly: Bool = false) throws -> [String] {
        if let inputIssue { throw inputIssue }
        if harness != .fake && activeRules[harness] == nil {
            throw StudioError("Sélectionne un harnais par défaut dans les réglages du workflow.", key: "validation.defaultHarness")
        }
        var arguments = (resume.map { ["resume", $0] } ?? ["run"]) + [file.path, "--cwd", workingDirectory, "--args=\(args)",
                         "--journal-dir", journal.path, "--format", "ndjson", "--fail-on-agent-error"]
        for harness in orderedHarnesses { arguments += ["--executor", harness.rawValue] }
        if simulate ?? (harness == .fake && resume == nil) { arguments.append("--simulate") }
        arguments += try WorkflowHarness.authorization(activeRules)
        if resume != nil && acknowledgeUnconfirmed { arguments.append("--acknowledge-unconfirmed") }
        if resume != nil && trustReadOnly { arguments.append("--trust-read-only") }
        for (_, flag, value, _) in limits where !value.trimmed.isEmpty {
            guard let number = Int(value.trimmed) else { continue }
            arguments += [flag, String(number)]
        }
        return arguments
    }
}
