import Foundation
import Observation

enum WorkflowSize: String, Codable, CaseIterable, Identifiable {
    case unrestricted, small, medium, large
    var id: String { rawValue }
    var title: String {
        let key = switch self {
        case .unrestricted: "Libre"
        case .small: "Petit"
        case .medium: "Moyen"
        case .large: "Grand"
        }
        return AppLocalization.text(key)
    }
}

enum BuilderConstraint: String, Codable, CaseIterable, Identifiable {
    case inputs, verification, readOnly
    var id: String { rawValue }
    var title: String {
        let key = switch self {
        case .inputs: "Paramétrer les entrées"
        case .verification: "Prévoir une vérification"
        case .readOnly: "Lecture seule"
        }
        return AppLocalization.text(key)
    }
    var instruction: String {
        let key = switch self {
        case .inputs: "Utiliser args pour les paramètres fournis au lancement."
        case .verification: "Ajouter une étape de vérification du résultat avant de le retourner."
        case .readOnly: "Tous les agents doivent demander la lecture seule via dw.permissions.mode."
        }
        return AppLocalization.text(key)
    }
}

struct BuilderLookup: Codable, Equatable {
    enum Kind: String, Codable { case read, search, list, browse }

    let kind: Kind
    let target: String
    let location: String?

    var display: String {
        let location = location.map { AppLocalization.text("builder.lookup.in", params: ["path": $0]) } ?? ""
        switch kind {
        case .read: return AppLocalization.text("builder.lookup.read", params: ["path": target])
        case .search: return AppLocalization.text("builder.lookup.search", params: ["pattern": target, "location": location])
        case .list: return AppLocalization.text("builder.lookup.list", params: ["pattern": target, "location": location])
        case .browse: return AppLocalization.text("builder.lookup.browse", params: ["path": target])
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
    var diagnosticIssues: [RuntimeError.Issue]? = nil
    var permissionWarningDescriptors: [RuntimeError]? = nil
    var displayContent: String? = nil
    /// What the Builder read or searched in the project folder for this reply.
    var consulted: [String]? = nil
    var consultedLookups: [BuilderLookup]? = nil
    /// Harnesses imposed with the buttons when this request was sent.
    var harnesses: [Harness]? = nil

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
        if harness == .fake { return AppLocalization.text("Simulation") }
        return providerID == nil
            ? AppLocalization.text("builder.defaultModel", params: ["harness": harness.title])
            : AppLocalization.text("builder.chooseModel", params: ["harness": harness.title])
    }
}

struct BuilderRequest: Encodable {
    struct Turn: Encodable {
        let role: BuilderMessage.Role
        let content: String
    }

    struct Executor: Encodable {
        let id: String
        let models: [String]?
        let defaultModel: String?
    }

    let messages: [Turn]
    let harnesses: [Executor]
    let script: String?
    let size: WorkflowSize
    let clarify: Bool
    let readOnly: Bool
    let constraints: [String]
    /// Chosen with the buttons, not written in the text: dw checks every agent against it.
    var allowedHarnesses: [String]? = nil
}

struct BuilderEvent: Decodable {
    let type: String
    let attempt: Int?
    let activity: RunEvent.Activity?

    /// A read or a search in the project folder, said relative to its root.
    func lookup(root: String?) -> BuilderLookup? {
        guard type == "builder.activity", let activity, activity.kind == "tool-call",
              let tool = activity.tool?.lowercased() else { return nil }
        func text(_ names: String...) -> String? {
            if case let .text(value)? = activity.input { return value.trimmed.isEmpty ? nil : value.trimmed }
            guard case let .object(fields)? = activity.input else { return nil }
            for name in names { if case let .text(value)? = fields[name], !value.trimmed.isEmpty { return value.trimmed } }
            return nil
        }
        func relative(_ path: String) -> String {
            guard let root else { return path }
            for prefix in [root, "/private" + root] {
                if path == prefix { return "." }
                if path.hasPrefix(prefix + "/") { return String(path.dropFirst(prefix.count + 1)) }
            }
            return path
        }
        func location() -> String? { text("path").map(relative) }
        switch tool {
        case "read":
            guard let target = text("file_path", "filePath", "path").map(relative) else { return nil }
            return BuilderLookup(kind: .read, target: target, location: nil)
        case "grep":
            guard let target = text("pattern") else { return nil }
            return BuilderLookup(kind: .search, target: target, location: location())
        case "glob":
            guard let target = text("pattern") else { return nil }
            return BuilderLookup(kind: .list, target: target, location: location())
        case "list", "ls":
            return BuilderLookup(kind: .browse, target: location() ?? ".", location: nil)
        default: return nil
        }
    }

    /// With a project folder the Builder reads files. Its activity is otherwise the script being written.
    var summary: String? {
        switch type {
        case "builder.repair": return AppLocalization.text("builder.lookup.repair")
        case "builder.activity":
            var steps: [AgentStep] = []
            if let activity { AgentStep.append(activity, to: &steps) }
            guard let step = steps.first, step.kind != .notice else { return nil }
            if step.kind == .waiting { return AppLocalization.text("En attente du fournisseur", params: ["message": step.displayOutput ?? ""]) }
            return step.kind == .text ? AppLocalization.text("Écrit sa réponse") : step.headline
        default: return nil
        }
    }
}

struct BuilderReply: Decodable {
    let version: Int
    let message: String
    let script: String?
    let usage: RunUsage?
    let issues: [RuntimeError.Issue]?
    let warnings: [RuntimeNotice]?
    let questions: [BuilderQuestion]?
    var model: String? = nil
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
    /// Project folder the Builder may read and where the workflow's agents will work.
    var directory: String?
    /// Harnesses imposed on the workflow with the buttons of the request.
    var harnesses: [Harness]? = nil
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
        return AppLocalization.text("Nouvelle conversation")
    }

    /// A folder written in the request is where the agents should work.
    var namedDirectory: String? {
        for message in messages.reversed() where message.role == .user {
            let words = message.content.components(separatedBy: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"'`«»()")))
            for word in words where word.hasPrefix("/") || word.hasPrefix("~/") {
                let path = NSString(string: word.trimmingCharacters(in: CharacterSet(charactersIn: ",;:.!?"))).expandingTildeInPath
                var directory: ObjCBool = false
                guard path.count > 1, FileManager.default.fileExists(atPath: path, isDirectory: &directory) else { continue }
                return directory.boolValue ? path : Self.project(containing: URL(fileURLWithPath: path))
            }
        }
        return nil
    }

    /// The agents need the project, not only the folder of the file that was named.
    static func project(containing file: URL) -> String {
        let parent = file.deletingLastPathComponent()
        let markers = [".git", "package.json", "Package.swift", "pyproject.toml", "Cargo.toml", "go.mod", "README.md"]
        var folder = parent
        for _ in 0..<8 where folder.path.count > 1 {
            if markers.contains(where: { FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path) }) { return folder.path }
            folder.deleteLastPathComponent()
        }
        return parent.path
    }

    var isBlank: Bool {
        messages.isEmpty && draft == nil && origin == nil && unsentText?.isEmpty != false
            && constraints.isEmpty && clarify && size == .unrestricted && directory == nil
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
    var issue: StudioError?
    private(set) var graphIssue: StudioError?
    var error: String? { issue?.displayMessage }
    var graphError: String? { graphIssue?.displayMessage }
    var graph: WorkflowGraph?
    var analyzing = false
    var busy: Bool { requestTask != nil }

    private var requestTask: Task<Void, Never>?
    private var lookups: [BuilderLookup] = []
    private(set) var requestStarted: Date?
    private(set) var progress: String?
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
            issue = StudioError(cause: error)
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
        // Start where the user left off. Choosing the same model again for each
        // conversation, or sending a request to the simulation by mistake, helps no one.
        let usual = archive.conversations.first { $0.modelChoice != nil && !$0.messages.isEmpty }?.modelChoice
        let conversation = BuilderConversation(draft: source, origin: origin, originDigest: source.map(BuilderConversation.digest),
                                               modelChoice: usual)
        archive.conversations.removeAll(where: \.isBlank)
        archive.conversations.insert(conversation, at: 0)
        select(conversation.id, runtime: runtime)
    }

    func select(_ id: UUID, runtime: RuntimeClient) {
        guard !busy, archive.conversations.contains(where: { $0.id == id }) else { return }
        archive.selected = id
        issue = nil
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

    /// A click imposes the harness on the workflow, a second click lifts it.
    func toggleHarness(_ harness: Harness) {
        guard !busy, harness.isReal else { return }
        update { conversation in
            var chosen = conversation.harnesses ?? []
            if let index = chosen.firstIndex(of: harness) { chosen.remove(at: index) } else { chosen.append(harness) }
            conversation.harnesses = chosen.isEmpty ? nil : chosen
        }
    }

    func setDirectory(_ path: String?) {
        update { $0.directory = path }
        // A missing folder was the reason the last send stopped.
        if !busy, conversation.messages.last?.role != .user { issue = nil }
    }

    func link(to path: String, source: String) {
        update {
            $0.origin = path
            $0.originDigest = BuilderConversation.digest(source)
        }
    }

    func send(runtime: RuntimeClient, environment: [String: String], authorization: [String],
              context: [String] = [], harnesses: @escaping @MainActor () async -> [BuilderRequest.Executor] = { [] }, retry: Bool = false) {
        guard !busy else { return }
        if let path = conversation.directory, !Self.isFolder(path) {
            issue = StudioError("Le dossier « {name} » est introuvable. Choisis-le à nouveau ou retire-le du Builder.",
                                key: "builder.folderMissing",
                                params: ["name": URL(fileURLWithPath: path).lastPathComponent])
            return
        }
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
                $0.messages.append(BuilderMessage(role: .user, content: text, displayContent: display,
                                                  harnesses: $0.harnesses?.isEmpty == false ? $0.harnesses : nil))
            }
        } else if !canRetry { return }

        issue = nil
        let conversation = self.conversation
        let makeRequest = { (harnesses: [BuilderRequest.Executor]) in BuilderRequest(
            messages: conversation.messages.map { .init(role: $0.role, content: $0.requestContent) },
            harnesses: harnesses,
            script: conversation.draft,
            size: conversation.size,
            clarify: conversation.clarify,
            readOnly: conversation.constraints.contains(.readOnly),
            constraints: BuilderConstraint.allCases.filter { conversation.constraints.contains($0) }.map(\.instruction) + context,
            allowedHarnesses: conversation.harnesses.flatMap { $0.isEmpty ? nil : $0.map(\.rawValue) }
        ) }
        let author = modelChoice
        let project = conversation.directory.flatMap { Self.isFolder($0) ? $0 : nil }
        lookups = []
        let arguments = ["--executor", author.harness.rawValue] + (author.model.map { ["--model", $0] } ?? []) + authorization
            + (project.map { ["--cwd", $0] } ?? [])

        requestStarted = Date()
        requestTask = Task {
            defer { requestTask = nil; requestStarted = nil; progress = nil }
            do {
                let request = makeRequest(await harnesses())
                let reply = try await withTemporaryFile("conversation.json", contents: try JSONEncoder().encode(request)) { file in
                    // Groups the turns of this conversation in the trace viewer.
                    try await runtime.builderTurn(["--request", "@\(file.path)"] + arguments,
                                                  environment: environment.merging(["DW_TRACES_SESSION": conversation.id.uuidString]) { _, session in session },
                                                  harness: author.harness) { event in
                        if let summary = event.summary { progress = summary }
                        if let lookup = event.lookup(root: project), !lookups.contains(lookup) { lookups.append(lookup) }                    }
                }
                try Task.checkCancellation()
                let diagnostics = (reply.issues ?? []).map { issue in
                    issue.line.map { "Ligne \($0) · \(issue.message)" } ?? issue.message
                }
                update { active in
                    active.messages.append(BuilderMessage(role: .assistant, content: reply.message, author: author,
                                                          questions: reply.questions, diagnostics: diagnostics,
                                                          permissionWarnings: reply.warnings?.map { $0.error.message },
                                                          diagnosticIssues: reply.issues,
                                                          permissionWarningDescriptors: reply.warnings?.map(\.error),
                                                          consulted: lookups.isEmpty ? nil : lookups.map(\.display),
                                                          consultedLookups: lookups.isEmpty ? nil : lookups))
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
                StudioNotifier.builderReplied(title: self.conversation.title, proposal: reply.script != nil)
            } catch is CancellationError {
                issue = StudioError("Réponse interrompue.", key: "builder.responseInterrupted")
            } catch {
                issue = StudioError(cause: error)
            }
        }
    }

    func stop() { requestTask?.cancel() }

    static func isFolder(_ path: String) -> Bool {
        var folder: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &folder) && folder.boolValue
    }

    /// A dropped folder, or the project that holds a dropped file.
    func adopt(dropped url: URL) -> Bool {
        guard !busy, url.isFileURL else { return false }
        let path = url.standardizedFileURL.path
        setDirectory(Self.isFolder(path) ? path : BuilderConversation.project(containing: url))
        return true
    }

    func analyze(runtime: RuntimeClient) {
        analysisTask?.cancel()
        graphIssue = nil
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
                graphIssue = StudioError(cause: error)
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
            issue = StudioError("Impossible d’enregistrer l’historique du builder. {message}",
                                key: "builder.archiveSaveFailed", params: ["message": error.localizedDescription])
        }
    }
}
