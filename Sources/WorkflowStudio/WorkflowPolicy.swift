import Foundation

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

    var orderedHarnesses: [Harness] {
        [harness] + HarnessProfiles.supported.filter { $0 != harness && activeRules[$0] != nil }
    }

    mutating func setEnabled(_ value: Bool, for harness: Harness) {
        if value {
            if rules[harness] == nil { rules[harness] = WorkflowHarness() }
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

    func command(for file: URL, journal: URL, resume: String? = nil, simulate: Bool? = nil,
                 acknowledgeUnconfirmed: Bool = false) throws -> [String] {
        guard (try? JSONSerialization.jsonObject(with: Data(args.utf8), options: .fragmentsAllowed)) != nil else {
            throw StudioError("Les arguments doivent être du JSON valide.")
        }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: directory, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw StudioError("Choisis un dossier de travail existant.")
        }
        if harness != .fake && activeRules[harness] == nil {
            throw StudioError("Sélectionne un harnais par défaut dans les réglages du workflow.")
        }
        var arguments = (resume.map { ["resume", $0] } ?? ["run"]) + [file.path, "--cwd", directory, "--args=\(args)",
                         "--journal-dir", journal.path, "--format", "ndjson", "--fail-on-agent-error"]
        for harness in orderedHarnesses { arguments += ["--executor", harness.rawValue] }
        if simulate ?? (harness == .fake && resume == nil) { arguments.append("--simulate") }
        arguments += try WorkflowHarness.authorization(activeRules)
        if resume != nil && acknowledgeUnconfirmed { arguments.append("--acknowledge-unconfirmed") }
        for (flag, value, message) in [
            ("--budget", budget, "Le budget doit être un entier positif."),
            ("--concurrency", concurrency, "Le nombre d’agents simultanés doit être un entier positif."),
            ("--timeout-ms", timeoutMs, "La durée maximale doit être un entier positif en millisecondes.")
        ] where !value.isEmpty {
            guard let number = Int(value), number > 0, number <= 9_007_199_254_740_991 else { throw StudioError(message) }
            arguments += [flag, String(number)]
        }
        return arguments
    }
}
