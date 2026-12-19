import Foundation
import Observation

struct CatalogModel: Decodable, Identifiable, Equatable {
    let id: String
    let name: String?
    let description: String?
    let provider: String?
    let isDefault: Bool?

    var title: String { name?.isEmpty == false ? name ?? id : id }

    init(id: String, name: String? = nil, description: String? = nil, provider: String? = nil, isDefault: Bool? = nil) {
        self.id = id
        self.name = name
        self.description = description
        self.provider = provider
        self.isDefault = isDefault
    }
}

@MainActor
@Observable
final class ModelCatalog {
    struct Key: Hashable {
        let harness: Harness
        let providerID: UUID?
        let revision: String
        let runtime: RuntimeSettings
        let language: AppLocalization.Language

        init(harness: Harness, providerID: UUID?, revision: String, runtime: RuntimeSettings,
             language: AppLocalization.Language = AppLocalization.language) {
            self.harness = harness
            self.providerID = providerID
            self.revision = revision
            self.runtime = runtime
            self.language = language
        }
    }

    enum State: Equatable {
        case loading
        case loaded([CatalogModel])
        case failed(StudioError)
    }

    private struct Payload: Decodable {
        let version: Int
        let executor: String
        let models: [CatalogModel]
    }

    private var entries: [Key: State] = [:]
    @ObservationIgnored private var requests: [Key: Task<Void, Never>] = [:]

    func state(for key: Key) -> State? { entries[key] }

    func model(_ id: String, for key: Key) -> CatalogModel? {
        guard case let .loaded(models) = entries[key] else { return nil }
        return models.first { $0.id == id }
    }

    func identifiers(for key: Key) -> [String]? {
        guard case let .loaded(models) = entries[key], !models.isEmpty else { return nil }
        return models.map(\.id)
    }

    func load(_ key: Key, runtime: RuntimeClient, profiles: HarnessProfiles, reload: Bool = false) {
        guard key.harness != .fake, requests[key] == nil, reload || entries[key] == nil else { return }
        entries[key] = .loading
        requests[key] = Task {
            // A cancelled request must not unregister a newer lookup for the same key.
            defer { if !Task.isCancelled { requests[key] = nil } }
            do {
                let unique = try await Self.fetch(key, runtime: runtime, profiles: profiles)
                try Task.checkCancellation()
                entries[key] = .loaded(unique)
            } catch {
                guard !Task.isCancelled else { return }
                entries[key] = .failed(StudioError(cause: error))
            }
        }
    }

    /// Explicit tests can inspect unsaved drafts without populating a workflow’s shared cache.
    static func fetch(_ key: Key, runtime: RuntimeClient, profiles: HarnessProfiles) async throws -> [CatalogModel] {
        try Task.checkCancellation()
        let environment = try profiles.runtimeEnvironment(for: [key.harness: WorkflowHarness(providerID: key.providerID)],
                                                            connectionsOnly: true)
        let response = try await runtime.json(Payload.self, ["models", "--executor", key.harness.rawValue],
                                              environment: environment)
        try Task.checkCancellation()
        guard response.version == 1, response.executor == key.harness.rawValue else {
            throw StudioError("Le catalogue de modèles demande une version compatible de dw.",
                              key: "model.compatibleVersionRequired")
        }
        var seen: Set<String> = []
        return response.models.filter { !$0.id.isEmpty && seen.insert($0.id).inserted }
    }

    func clear() {
        for task in requests.values { task.cancel() }
        entries.removeAll()
        requests.removeAll()
    }
}
