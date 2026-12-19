import Foundation
import Security

struct HarnessProfiles: Codable, Equatable {
    static let supported: [Harness] = [.claude, .codex, .opencode]

    private var version = 1
    private(set) var revision = UUID().uuidString
    private var entries: [String: HarnessProfile] = [:]
    private var secretEdits: [UUID: SecretEdit] = [:]

    private enum CodingKeys: String, CodingKey { case version, revision, entries }
    private enum SecretEdit: Equatable { case replace(Data), remove }

    subscript(_ harness: Harness) -> HarnessProfile {
        get { entries[harness.rawValue] ?? HarnessProfile() }
        set { entries[harness.rawValue] = newValue }
    }

    static func load(from directory: URL) throws -> HarnessProfiles {
        let path = directory.appendingPathComponent("Profiles.json")
        guard FileManager.default.fileExists(atPath: path.path) else { return HarnessProfiles() }
        let profiles = try JSONDecoder().decode(HarnessProfiles.self, from: Data(contentsOf: path))
        guard profiles.version == 1 else {
            throw StudioError("Ce fichier de profils demande une version plus récente de l’app.", key: "profiles.unsupportedVersion")
        }
        return profiles
    }

    mutating func save(to directory: URL) throws {
        let old = try Self.load(from: directory)
        guard entries != old.entries || !secretEdits.isEmpty else {
            self = old
            return
        }
        for harness in Self.supported { try self[harness].validateEdits(from: old[harness], for: harness) }
        var prepared = self
        prepared.revision = UUID().uuidString
        var created = [UUID]()
        do {
            for harness in Self.supported {
                guard var profile = prepared.entries[harness.rawValue] else { continue }
                for index in profile.providers.indices {
                    let provider = profile.providers[index]
                    profile.providers[index].secret = try materializeSecret(for: provider.id, existing: provider.secret, created: &created)
                }
                for index in profile.mcpServers.indices {
                    let server = profile.mcpServers[index]
                    profile.mcpServers[index].secret = try materializeSecret(for: server.id, existing: server.secret, created: &created)
                }
                prepared[harness] = profile
            }
            prepared.secretEdits.removeAll()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            try encoder.encode(prepared).write(to: directory.appendingPathComponent("Profiles.json"), options: .atomic)
        } catch {
            for account in created { ProfileKeychain.discard(account) }
            throw error
        }
        self = prepared
        for account in old.secretReferences.subtracting(prepared.secretReferences) { ProfileKeychain.discard(account) }
    }

    func runtimeEnvironment(for rules: [Harness: WorkflowHarness], connectionsOnly: Bool = false) throws -> [String: String] {
        guard !rules.isEmpty else { return [:] }
        var executors: [String: [String: Any]] = [:]
        var credentialRevisions: [String] = []
        for (harness, rule) in rules {
            let profile = self[harness]
            var config: [String: Any] = [:]
            if let providerID = rule.providerID {
                guard let provider = profile.providers.first(where: { $0.id == providerID }) else {
                    throw StudioError("Le fournisseur de {harness} a été retiré. Choisis une connexion disponible.",
                                      key: "profiles.providerRemoved", params: ["harness": harness.title])
                }
                try provider.validate(for: harness)
                config["provider"] = try providerPayload(provider, models: rule.models, harness: harness)
                if let secret = provider.secret { credentialRevisions.append(secret.uuidString) }
            }
            if !connectionsOnly {
                var permissions: [String: Any] = [:]
                if rule.permissions == .readOnly { permissions["mode"] = rule.permissions.rawValue }
                var tools: [String: [String]] = [:]
                if let allowed = rule.allowedTools { tools["allow"] = Self.parseNames(allowed) }
                let denied = Self.parseNames(rule.deniedTools)
                if !denied.isEmpty { tools["deny"] = denied }
                if !tools.isEmpty { permissions["tools"] = tools }
                if !permissions.isEmpty { config["permissions"] = permissions }

                let skills = profile.skills.filter { rule.skills.contains($0.id) }
                guard skills.count == rule.skills.count else {
                    throw StudioError("Un skill de {harness} a été retiré. Vérifie les ressources du workflow.",
                                      key: "profiles.skillRemoved", params: ["harness": harness.title])
                }
                if !skills.isEmpty { config["skills"] = skills.map { ["name": $0.name.trimmed, "path": $0.path] } }

                if let selectedServers = rule.mcpServers {
                    let selected = profile.mcpServers.filter { selectedServers.contains($0.id) }
                    guard selected.count == selectedServers.count else {
                        throw StudioError("Un serveur MCP de {harness} a été retiré. Vérifie les ressources du workflow.",
                                          key: "profiles.serverRemoved", params: ["harness": harness.title])
                    }
                    var servers: [String: [String: Any]] = [:]
                    for server in selected {
                        var definition: [String: Any]
                        switch server.transport {
                        case .stdio:
                            definition = ["command": server.command.trimmed, "args": try server.arguments()]
                        case .http:
                            definition = ["url": server.url.trimmed]
                        }
                        let credentials = try mcpValues(for: server)
                        if !credentials.isEmpty { definition[server.transport == .stdio ? "env" : "headers"] = credentials }
                        if let secret = server.secret { credentialRevisions.append(secret.uuidString) }
                        servers[server.name.trimmed] = definition
                    }
                    config["mcpServers"] = servers
                }
            }
            executors[harness.rawValue] = config
        }
        var payload: [String: Any] = ["version": version, "executors": executors]
        if !credentialRevisions.isEmpty { payload["revision"] = credentialRevisions.sorted().joined(separator: ",") }
        let data = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys, .withoutEscapingSlashes])
        return ["DW_HARNESS_CONFIG": String(decoding: data, as: UTF8.self)]
    }

    func keyConfigured(for provider: HarnessProvider) -> Bool { hasSecret(provider.id, reference: provider.secret) }
    func mcpValuesConfigured(for server: HarnessMCPServer) -> Bool { hasSecret(server.id, reference: server.secret) }

    mutating func setKey(_ key: String?, for provider: HarnessProvider) {
        let key = key?.trimmed ?? ""
        secretEdits[provider.id] = key.isEmpty ? .remove : .replace(Data(key.utf8))
    }

    func mcpValues(for server: HarnessMCPServer) throws -> [String: String] {
        guard let data = try secret(for: server.id, reference: server.secret) else { return [:] }
        return try JSONDecoder().decode([String: String].self, from: data)
    }

    mutating func setMCPValues(_ values: [String: String], for server: HarnessMCPServer) throws {
        guard values.allSatisfy({ !$0.key.isEmpty && !$0.key.contains("\0") && !$0.value.contains("\0") }) else {
            throw StudioError("Les valeurs MCP doivent être des textes avec des noms non vides.", key: "profiles.invalidMCPValues")
        }
        secretEdits[server.id] = values.isEmpty ? .remove : .replace(try JSONEncoder().encode(values))
    }

    mutating func clearMCPValues(for server: HarnessMCPServer) { secretEdits[server.id] = .remove }

    mutating func forgetDraftSecret(for id: UUID) { secretEdits.removeValue(forKey: id) }

    static func parseNames(_ text: String) -> [String] {
        var seen = Set<String>()
        return text.split(whereSeparator: { $0 == "," || $0.isNewline })
            .map { String($0).trimmed }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    private func providerPayload(_ provider: HarnessProvider, models: [String], harness: Harness) throws -> [String: Any] {
        var payload: [String: Any] = [:]
        if !provider.name.trimmed.isEmpty { payload["name"] = provider.name.trimmed }
        if !provider.identifier.trimmed.isEmpty { payload["id"] = provider.identifier.trimmed }
        if !provider.baseURL.trimmed.isEmpty { payload["baseURL"] = provider.baseURL.trimmed }
        if let data = try secret(for: provider.id, reference: provider.secret) {
            payload["apiKey"] = String(decoding: data, as: UTF8.self)
        }
        if harness == .claude { payload["apiKeyMode"] = provider.apiKeyMode.rawValue }
        if harness == .opencode, !provider.baseURL.trimmed.isEmpty {
            payload["adapter"] = provider.adapter.rawValue
            let prefix = provider.identifier.trimmed + "/"
            let providerModels = models.filter { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) }
            if !providerModels.isEmpty { payload["models"] = providerModels }
        }
        return payload
    }

    private var secretReferences: Set<UUID> {
        Set(entries.values.flatMap { profile in
            profile.providers.compactMap(\.secret) + profile.mcpServers.compactMap(\.secret)
        })
    }

    private func hasSecret(_ id: UUID, reference: UUID?) -> Bool {
        switch secretEdits[id] {
        case .replace: true
        case .remove: false
        case nil: reference != nil
        }
    }

    private func secret(for id: UUID, reference: UUID?) throws -> Data? {
        switch secretEdits[id] {
        case let .replace(data): return data
        case .remove: return nil
        case nil: return try reference.map(ProfileKeychain.load)
        }
    }

    private func materializeSecret(for id: UUID, existing: UUID?, created: inout [UUID]) throws -> UUID? {
        switch secretEdits[id] {
        case let .replace(data):
            let reference = UUID()
            try ProfileKeychain.store(data, account: reference)
            created.append(reference)
            return reference
        case .remove:
            return nil
        case nil:
            return existing
        }
    }
}

struct ProfileIssue: LocalizedError, Equatable {
    enum Field: Hashable {
        case name(UUID), identifier(UUID), baseURL(UUID)
        case skill(UUID), server(UUID), command(UUID), arguments(UUID), url(UUID)
    }

    let harness: Harness
    let field: Field
    private let originalMessage: String
    private let key: String?
    private let params: [String: JSONValue]
    private let underlying: StudioError?

    var message: String {
        underlying?.displayMessage ?? AppLocalization.runtimeMessage(
            code: nil, key: key, params: params, localizedMessage: nil,
            locale: nil, origin: nil, original: originalMessage
        )
    }
    var errorDescription: String? { message }

    init(_ harness: Harness, _ field: Field, _ message: String, key: String? = nil,
         params: [String: JSONValue] = [:], underlying: StudioError? = nil) {
        self.harness = harness
        self.field = field
        self.originalMessage = message
        self.key = key
        self.params = params
        self.underlying = underlying
    }
}

struct HarnessProfile: Codable, Equatable {
    var enabled = false
    var modelNames = ""
    var defaultModel = ""
    var providers: [HarnessProvider] = []
    var activeProviderID: UUID?
    var permissionMode: ProfilePermissionMode = .inherit
    var restrictTools = false
    var allowedToolNames = ""
    var deniedToolNames = ""
    var skills: [HarnessSkill] = []
    var managesMCP: Bool? = nil
    var mcpServers: [HarnessMCPServer] = []

    var models: [String] { HarnessProfiles.parseNames(modelNames) }
    var effectiveModel: String? { models.contains(defaultModel) ? defaultModel : models.first }
    var activeProvider: HarnessProvider? { providers.first { $0.id == activeProviderID } }
    var manageMCP: Bool { managesMCP ?? !mcpServers.isEmpty }

    func validateEdits(from previous: Self, for harness: Harness) throws {
        for provider in providers where !previous.providers.contains(provider) {
            guard !provider.name.trimmed.isEmpty || !provider.identifier.trimmed.isEmpty else {
                throw ProfileIssue(harness, .name(provider.id), "Donne un nom au profil de {harness}.",
                                   key: "profiles.providerNameRequired", params: ["harness": .text(harness.title)])
            }
            try provider.validate(for: harness)
        }
        if skills != previous.skills {
            var names = Set<String>()
            for skill in skills where skill.name.trimmed.isEmpty || !names.insert(skill.name.trimmed).inserted {
                throw ProfileIssue(harness, .skill(skill.id), "Donne un nom unique à ce skill de {harness}.",
                                   key: "profiles.skillNameUnique", params: ["harness": .text(harness.title)])
            }
        }
        if mcpServers != previous.mcpServers {
            var names = Set<String>()
            for server in mcpServers where server.name.trimmed.isEmpty || !names.insert(server.name.trimmed).inserted {
                throw ProfileIssue(harness, .server(server.id), "Donne un nom unique à ce serveur MCP de {harness}.",
                                   key: "profiles.serverNameUnique", params: ["harness": .text(harness.title)])
            }
        }
        for server in mcpServers where !previous.mcpServers.contains(server) {
            guard server.name.trimmed.range(of: #"\A[A-Za-z0-9_-]+\z"#, options: .regularExpression) != nil else {
                throw ProfileIssue(harness, .server(server.id), "Utilise des lettres, des chiffres, des tirets ou des soulignements.",
                                   key: "profiles.invalidServerName")
            }
            switch server.transport {
            case .http:
                do {
                    try Self.checkHTTPURL(server.url) {
                        StudioError("Indique une URL HTTP ou HTTPS valide pour le serveur {name}.",
                                    key: "profiles.invalidServerURL", params: ["name": server.name])
                    }
                } catch {
                    let issue = error as? StudioError ?? StudioError(cause: error)
                    throw ProfileIssue(harness, .url(server.id), issue.message, underlying: issue)
                }
            case .stdio:
                guard !server.command.trimmed.isEmpty else {
                    throw ProfileIssue(harness, .command(server.id), "Renseigne la commande du serveur {name}.",
                                       key: "profiles.serverCommandRequired", params: ["name": .text(server.name)])
                }
                do { _ = try server.arguments() }
                catch {
                    let issue = error as? StudioError ?? StudioError(cause: error)
                    throw ProfileIssue(harness, .arguments(server.id), issue.message, underlying: issue)
                }
            }
        }
    }

    fileprivate static func checkHTTPURL(_ text: String, onInvalid: () -> StudioError) throws {
        guard let url = URLComponents(string: text.trimmed),
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil, url.fragment == nil else {
            throw onInvalid()
        }
    }
}

enum ProfilePermissionMode: String, Codable, CaseIterable, Identifiable {
    case inherit
    case readOnly = "read-only"
    var id: String { rawValue }
    var title: String {
        let key = switch self {
        case .inherit: "Selon le script"
        case .readOnly: "Lecture seule"
        }
        return AppLocalization.text(key)
    }
}

struct HarnessProvider: Codable, Equatable, Identifiable {
    var id = UUID()
    var name = AppLocalization.text("Nouveau fournisseur")
    var identifier = ""
    var baseURL = ""
    var adapter: ProviderAdapter = .openAICompatible
    var apiKeyMode: ProviderAPIKeyMode = .apiKey
    fileprivate var secret: UUID?

    fileprivate func validate(for harness: Harness) throws {
        let identifier = identifier.trimmed
        if harness == .opencode && identifier.isEmpty {
            throw ProfileIssue(harness, .identifier(id), "Renseigne l’identifiant du fournisseur OpenCode « {name} ».",
                               key: "profiles.openCodeIdentifierRequired", params: ["name": .text(name)])
        }
        if !identifier.isEmpty && identifier.range(of: #"\A[A-Za-z0-9_.-]+\z"#, options: .regularExpression) == nil {
            throw ProfileIssue(harness, .identifier(id), "Utilise des lettres, des chiffres, des points, des tirets ou des soulignements.",
                               key: "profiles.invalidProviderIdentifier")
        }
        if !baseURL.trimmed.isEmpty {
            do {
                try HarnessProfile.checkHTTPURL(baseURL) {
                    StudioError("Indique une URL HTTP ou HTTPS valide pour le fournisseur de {harness}.",
                                key: "profiles.invalidProviderURL", params: ["harness": harness.title])
                }
            } catch {
                let issue = error as? StudioError ?? StudioError(cause: error)
                throw ProfileIssue(harness, .baseURL(id), issue.message, underlying: issue)
            }
        }
    }
}

enum ProviderAdapter: String, Codable, CaseIterable, Identifiable {
    case openAICompatible = "openai-compatible"
    case openAI = "openai"
    case anthropic
    var id: String { rawValue }
    var title: String {
        let key = switch self {
        case .openAICompatible: "Compatible OpenAI"
        case .openAI: "OpenAI"
        case .anthropic: "Anthropic"
        }
        return AppLocalization.text(key)
    }
}

enum ProviderAPIKeyMode: String, Codable, CaseIterable, Identifiable {
    case apiKey = "api-key"
    case bearer
    var id: String { rawValue }
    var title: String { AppLocalization.text(self == .apiKey ? "Clé API" : "Jeton Bearer") }
}

struct HarnessSkill: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var path: String
}

struct HarnessMCPServer: Codable, Equatable, Identifiable {
    var id = UUID()
    var enabled = true
    var name = ""
    var transport: MCPTransport = .stdio
    var command = ""
    var argumentsJSON = "[]"
    var url = ""
    fileprivate var secret: UUID?

    func arguments() throws -> [String] {
        guard let result = try? JSONDecoder().decode([String].self, from: Data(argumentsJSON.utf8)) else {
            throw StudioError("Les arguments du serveur {name} doivent être un tableau JSON de chaînes.",
                              key: "profiles.invalidServerArguments", params: ["name": name])
        }
        return result
    }
}

enum MCPTransport: String, Codable, CaseIterable, Identifiable {
    case stdio
    case http
    var id: String { rawValue }
    var title: String { AppLocalization.text(self == .stdio ? "Commande locale" : "HTTP distant") }
}

private enum ProfileKeychain {
    private static let service = "local.dynamic-workflow.studio.harness-settings"

    static func load(_ account: UUID) throws -> Data {
        var query = attributes(account)
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else {
            let issue = status == errSecItemNotFound
                ? StudioError("Le secret référencé n’est plus dans le Trousseau. Remplace-le dans les réglages.",
                              key: "profiles.secretMissing")
                : StudioError("Impossible de lire un secret dans le Trousseau (\(status)).",
                              key: "profiles.secretReadFailed", params: ["status": String(status)])
            throw issue
        }
        return data
    }

    static func store(_ data: Data, account: UUID) throws {
        var query = attributes(account)
        query[kSecValueData as String] = data
        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw StudioError("Impossible d’enregistrer un secret dans le Trousseau (\(status)).",
                              key: "profiles.secretStoreFailed", params: ["status": String(status)])
        }
    }

    static func discard(_ account: UUID) { SecItemDelete(attributes(account) as CFDictionary) }

    private static func attributes(_ account: UUID) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account.uuidString]
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
