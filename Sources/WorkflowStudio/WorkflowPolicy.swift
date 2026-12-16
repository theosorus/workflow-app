import Foundation

struct LaunchIssue: LocalizedError {
    enum Field: Hashable {
        case directory, args, input(String), budget, concurrency, timeoutMs, models(Harness), connection(Harness), resources(Harness), script
    }

    let field: Field
    let message: String
    var errorDescription: String? { message }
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
            let enabled = true
            let models: [String]
            let defaultModel: String
        }
        guard !harnesses.isEmpty else { return [] }
        var rules: [String: Rule] = [:]
        for (harness, policy) in harnesses {
            guard let model = policy.effectiveModel else {
                throw StudioError("Coche au moins un modèle pour \(harness.title).")
            }
            rules[harness.rawValue] = Rule(models: policy.models, defaultModel: model)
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
            (.budget, "--budget", budget, "Le budget doit être un nombre entier de jetons supérieur à zéro."),
            (.concurrency, "--concurrency", concurrency, "Le nombre d’agents simultanés doit être un entier supérieur à zéro."),
            (.timeoutMs, "--timeout-ms", timeoutMs, "Le délai doit être compris entre 1 et 2 147 483 647 millisecondes.")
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
            return LaunchIssue(field: .directory, message: "Choisis un dossier de travail existant.")
        }
        guard Self.validArguments(args) else {
            return LaunchIssue(field: .args, message: "Les arguments doivent être du JSON valide. Utilise {} si tu n’as rien à transmettre.")
        }
        for (field, _, value, message) in limits where !value.trimmed.isEmpty {
            let max = field == .timeoutMs ? 2_147_483_647 : 9_007_199_254_740_991
            guard let number = Int(value.trimmed), (1...max).contains(number) else {
                return LaunchIssue(field: field, message: message)
            }
        }
        return nil
    }

    func validationIssue(profiles: HarnessProfiles, simulateOnly: Bool = false) -> LaunchIssue? {
        if let issue = inputIssue { return issue }
        guard harness != .fake, !simulateOnly else { return nil }
        for executor in orderedHarnesses {
            guard let rule = activeRules[executor], rule.effectiveModel != nil else {
                return LaunchIssue(field: .models(executor), message: "Choisis au moins un modèle pour \(executor.title).")
            }
            let profile = profiles[executor]
            if let id = rule.providerID, !profile.providers.contains(where: { $0.id == id }) {
                return LaunchIssue(field: .connection(executor), message: "La connexion de \(executor.title) a été retirée. Choisis-en une autre.")
            }
            if !rule.skills.isSubset(of: profile.skills.map(\.id))
                || !(rule.mcpServers ?? []).isSubset(of: profile.mcpServers.map(\.id)) {
                return LaunchIssue(field: .resources(executor),
                                   message: "Un skill ou serveur MCP de \(executor.title) a été retiré. Vérifie les permissions du workflow.")
            }
        }
        return nil
    }

    /// The static graph also contains conditional paths. A warning can guide
    /// the user, but only the runtime knows which agents will actually run.
    func routingWarning(in graph: WorkflowGraph?) -> LaunchIssue? {
        guard harness != .fake, let graph else { return nil }
        for node in graph.flattened {
            guard let agent = node.agent else { continue }
            let options = AgentParameters(source: graph.source ?? "", agent: agent)
            guard let executor = options.resolvedHarness(inheriting: harness) else { continue }
            guard let rule = activeRules[executor] else {
                return LaunchIssue(field: .models(executor), message: "« \(node.title) » demande \(executor.title), désactivé pour ce workflow.")
            }
            if let model = agent.model, !rule.models.contains(model) {
                return LaunchIssue(field: .models(executor), message: "« \(node.title) » demande \(model), hors des modèles autorisés de \(executor.title).")
            }
        }
        return nil
    }

    func command(for file: URL, journal: URL, resume: String? = nil, simulate: Bool? = nil,
                 acknowledgeUnconfirmed: Bool = false) throws -> [String] {
        if let inputIssue { throw inputIssue }
        if harness != .fake && activeRules[harness] == nil {
            throw StudioError("Sélectionne un harnais par défaut dans les réglages du workflow.")
        }
        var arguments = (resume.map { ["resume", $0] } ?? ["run"]) + [file.path, "--cwd", workingDirectory, "--args=\(args)",
                         "--journal-dir", journal.path, "--format", "ndjson", "--fail-on-agent-error"]
        for harness in orderedHarnesses { arguments += ["--executor", harness.rawValue] }
        if simulate ?? (harness == .fake && resume == nil) { arguments.append("--simulate") }
        arguments += try WorkflowHarness.authorization(activeRules)
        if resume != nil && acknowledgeUnconfirmed { arguments.append("--acknowledge-unconfirmed") }
        for (_, flag, value, _) in limits where !value.trimmed.isEmpty {
            guard let number = Int(value.trimmed) else { continue }
            arguments += [flag, String(number)]
        }
        return arguments
    }
}
