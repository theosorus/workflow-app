import Foundation
import Observation

enum WorkflowSize: String, Codable, CaseIterable, Identifiable {
    case unrestricted, small, medium, large
    var id: String { rawValue }
    var title: String {
        switch self {
        case .unrestricted: "Libre"
        case .small: "Petit"
        case .medium: "Moyen"
        case .large: "Grand"
        }
    }
}

enum BuilderConstraint: String, Codable, CaseIterable, Identifiable {
    case inputs, verification, readOnly
    var id: String { rawValue }
    var title: String {
        switch self {
        case .inputs: "Paramétrer les entrées"
        case .verification: "Prévoir une vérification"
        case .readOnly: "Lecture seule"
        }
    }
    var instruction: String {
        switch self {
        case .inputs: "Utiliser args pour les paramètres fournis au lancement."
        case .verification: "Ajouter une étape de vérification du résultat avant de le retourner."
        case .readOnly: "Tous les agents doivent demander la lecture seule via dw.permissions.mode."
        }
    }
}

struct BuilderMessage: Codable, Identifiable {
    enum Role: String, Codable { case user, assistant }
    var id = UUID()
    let role: Role
    let content: String
    var author: BuilderModel? = nil
    var questions: [BuilderQuestion]? = nil
    var diagnostics: [String]? = nil
    var permissionWarnings: [String]? = nil
    var displayContent: String? = nil

    var requestContent: String {
        let prompts = (questions ?? []).map { "\($0.prompt)\n\($0.choices.joined(separator: " · "))" }
        return ([content] + prompts).joined(separator: "\n\n")
    }
}

struct BuilderQuestion: Codable {
    let prompt: String
    let choices: [String]
}

struct BuilderModel: Codable, Equatable {
    var harness: Harness = .fake
    var providerID: UUID?
    var model: String?

    var title: String {
        if let model { return "\(harness.title) · \(model)" }
        return harness == .fake ? "Simulation" : "\(harness.title) · Choisir un modèle"
    }
}

struct BuilderRequest: Encodable {
    struct Turn: Encodable {
        let role: BuilderMessage.Role
        let content: String
    }

    let messages: [Turn]
    let script: String?
    let size: WorkflowSize
    let clarify: Bool
    let readOnly: Bool
    let constraints: [String]
}

struct BuilderReply: Decodable {
    let version: Int
    let message: String
    let script: String?
    let usage: RunUsage?
    let issues: [RuntimeError.Issue]?
    let warnings: [String]?
    let questions: [BuilderQuestion]?
}

struct BuilderConversation: Codable, Identifiable {
    var id = UUID()
    var messages: [BuilderMessage] = []
    var draft: String?
    var origin: String?
    var originDigest: String?
    var size: WorkflowSize = .unrestricted
    var clarify = true
    var constraints: Set<BuilderConstraint> = []
    var outputTokens = 0
    var modelChoice: BuilderModel? = nil
    var draftAuthor: BuilderModel? = nil
    // As with the author, changes to the next request cannot alter an existing proposal.
    var draftReadOnly: Bool?
    // Optional so conversations from earlier versions can still be opened.
    var unsentText: String?
    var unsentAnswers: [Int: String]?

    var hasProposal: Bool {
        draft.map { Self.digest($0) != originDigest } ?? false
    }

    var proposalAuthor: BuilderModel? {
        draftAuthor ?? messages.last(where: { $0.role == .assistant })?.author
    }

    var title: String {
        if let message = messages.first(where: { $0.role == .user }) {
            return String(message.content.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(58))
        }
        if let origin { return URL(fileURLWithPath: origin).lastPathComponent }
        if let text = unsentText?.trimmed, !text.isEmpty { return String(text.prefix(58)) }
        return "Nouvelle conversation"
    }

    var isBlank: Bool {
        messages.isEmpty && draft == nil && origin == nil && unsentText?.isEmpty != false
            && modelChoice == nil && constraints.isEmpty && clarify && size == .unrestricted
    }

    static func digest(_ source: String) -> String {
        LocalStorage.digest(source)
    }
}

@MainActor
@Observable
final class WorkflowBuilder {
    struct Archive: Codable {
        var conversations: [BuilderConversation]
        var selected: UUID
    }

    private let file: StudioArchive<Archive>
    private var archive: Archive
    var input: String {
        get { conversation.unsentText ?? "" }
        set {
            guard newValue != input else { return }
            update(deferred: true) { $0.unsentText = newValue.isEmpty ? nil : newValue }
        }
    }
    var selectedAnswers: [Int: String] { conversation.unsentAnswers ?? [:] }
    var error: String?
    var graphError: String?
    var graph: WorkflowGraph?
    var analyzing = false
    var busy: Bool { requestTask != nil }

    private var requestTask: Task<Void, Never>?
    @ObservationIgnored private var analysisTask: Task<Void, Never>?
    @ObservationIgnored private var persistTask: Task<Void, Never>?

    init(storage: URL) {
        file = StudioArchive(directory: storage, filename: "Builder.json")
        let initial = BuilderConversation()
        archive = Archive(conversations: [initial], selected: initial.id)
        do {
            guard var loaded = try file.load(), let first = loaded.conversations.first else { return }
            if !loaded.conversations.contains(where: { $0.id == loaded.selected }) { loaded.selected = first.id }
            archive = loaded
        } catch {
            self.error = error.localizedDescription
        }
    }

    var conversations: [BuilderConversation] { archive.conversations }
    var selectedID: UUID { archive.selected }
    var conversation: BuilderConversation {
        archive.conversations.first(where: { $0.id == archive.selected }) ?? BuilderConversation()
    }

    var canRetry: Bool { conversation.messages.last?.role == .user && !busy }
    var modelChoice: BuilderModel { conversation.modelChoice ?? BuilderModel() }
    var questions: [BuilderQuestion] { conversation.messages.last?.questions ?? [] }
    var canSend: Bool {
        !busy && (!input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                  || (!questions.isEmpty && questions.indices.allSatisfy { selectedAnswers[$0] != nil }))
    }

    func chooseAnswer(_ value: String, to index: Int) {
        guard !busy, questions.indices.contains(index), questions[index].choices.contains(value) else { return }
        var answers = selectedAnswers
        answers[index] = answers[index] == value && questions.count > 1 ? nil : value
        update { $0.unsentAnswers = answers.isEmpty ? nil : answers }
    }

    func chooseModel(_ model: BuilderModel) {
        guard !busy else { return }
        update { $0.modelChoice = model }
    }

    func create(runtime: RuntimeClient, origin: String? = nil, source: String? = nil) {
        guard !busy else { return }
        let conversation = BuilderConversation(draft: source, origin: origin, originDigest: source.map(BuilderConversation.digest))
        archive.conversations.removeAll(where: \.isBlank)
        archive.conversations.insert(conversation, at: 0)
        select(conversation.id, runtime: runtime)
    }

    func select(_ id: UUID, runtime: RuntimeClient) {
        guard !busy, archive.conversations.contains(where: { $0.id == id }) else { return }
        archive.selected = id
        error = nil
        graph = nil
        persist()
        analyze(runtime: runtime)
    }

    func updateBrief(size: WorkflowSize? = nil, clarify: Bool? = nil, constraint: BuilderConstraint? = nil) {
        update { conversation in
            if let size { conversation.size = size }
            if let clarify { conversation.clarify = clarify }
            if let constraint {
                if conversation.constraints.contains(constraint) { conversation.constraints.remove(constraint) }
                else { conversation.constraints.insert(constraint) }
            }
        }
    }

    func link(to path: String, source: String) {
        update {
            $0.origin = path
            $0.originDigest = BuilderConversation.digest(source)
        }
    }

    func send(runtime: RuntimeClient, environment: [String: String], authorization: [String],
              context: [String] = [], retry: Bool = false) {
        guard !busy else { return }
        if !retry {
            guard canSend else { return }
            let answers = questions.enumerated().compactMap { index, question in
                selectedAnswers[index].map { choice in
                    (request: "\(question.prompt)\n\(choice)", display: questions.count == 1 ? choice : "\(index + 1). \(choice)")
                }
            }
            let text = (answers.map(\.request) + [input.trimmed]).filter { !$0.isEmpty }.joined(separator: "\n\n")
            let display = answers.isEmpty ? nil : [answers.map(\.display).joined(separator: "\n"), input.trimmed]
                .filter { !$0.isEmpty }.joined(separator: "\n\n")
            update {
                $0.unsentText = nil
                $0.unsentAnswers = nil
                $0.messages.append(BuilderMessage(role: .user, content: text, displayContent: display))
            }
        } else if !canRetry { return }

        error = nil
        let conversation = self.conversation
        let request = BuilderRequest(
            messages: conversation.messages.map { .init(role: $0.role, content: $0.requestContent) },
            script: conversation.draft,
            size: conversation.size,
            clarify: conversation.clarify,
            readOnly: conversation.constraints.contains(.readOnly),
            constraints: BuilderConstraint.allCases.filter { conversation.constraints.contains($0) }.map(\.instruction) + context
        )
        let author = modelChoice
        let arguments = ["--executor", author.harness.rawValue] + (author.model.map { ["--model", $0] } ?? []) + authorization

        requestTask = Task {
            defer { requestTask = nil }
            do {
                let reply = try await withTemporaryFile("conversation.json", contents: try JSONEncoder().encode(request)) { file in
                    try await runtime.json(BuilderReply.self, ["builder", "--request", "@\(file.path)"] + arguments, environment: environment)
                }
                try Task.checkCancellation()
                guard reply.version == 1 else { throw StudioError("La réponse du builder demande une mise à jour de l’application.") }
                let diagnostics = (reply.issues ?? []).map { issue in
                    issue.line.map { "Ligne \($0) · \(issue.message)" } ?? issue.message
                }
                update { active in
                    active.messages.append(BuilderMessage(role: .assistant, content: reply.message, author: author,
                                                          questions: reply.questions, diagnostics: diagnostics,
                                                          permissionWarnings: reply.warnings))
                    if let script = reply.script {
                        active.draft = script
                        active.draftAuthor = author
                        active.draftReadOnly = request.readOnly
                    }
                    active.outputTokens += reply.usage?.output ?? 0
                }
                if reply.script != nil {
                    graph = nil
                    analyze(runtime: runtime)
                }
            } catch is CancellationError {
                self.error = "Réponse interrompue."
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    func stop() { requestTask?.cancel() }

    func analyze(runtime: RuntimeClient) {
        analysisTask?.cancel()
        graphError = nil
        guard let draft = conversation.draft else { analyzing = false; return }
        let author = conversation.hasProposal ? conversation.proposalAuthor : nil
        analyzing = true
        analysisTask = Task {
            do {
                var result = try await runtime.graph(of: draft)
                if let author, author.harness != .fake {
                    let routed = AgentParameters.settingDefaultExecutor(author.harness, in: draft, graph: result)
                    if routed != draft {
                        result = try await runtime.graph(of: routed)
                        try Task.checkCancellation()
                        update {
                            $0.draft = routed
                            $0.draftAuthor = author
                        }
                    }
                }
                try Task.checkCancellation()
                graph = result
                analyzing = false
            } catch {
                guard !Task.isCancelled else { return }
                graph = nil
                graphError = error.localizedDescription
                analyzing = false
            }
        }
    }

    private func update(deferred: Bool = false, _ change: (inout BuilderConversation) -> Void) {
        guard let index = archive.conversations.firstIndex(where: { $0.id == archive.selected }) else { return }
        change(&archive.conversations[index])
        if deferred {
            persistTask?.cancel()
            persistTask = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
                self?.persist()
            }
        } else { persist() }
    }

    func flushInput() {
        if persistTask != nil { persist() }
    }

    private func persist() {
        persistTask?.cancel()
        persistTask = nil
        do {
            try file.save(archive)
        } catch {
            self.error = "Impossible d’enregistrer l’historique du builder. \(error.localizedDescription)"
        }
    }
}
