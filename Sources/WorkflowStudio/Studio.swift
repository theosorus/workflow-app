import AppKit
import Foundation
import Observation
import UniformTypeIdentifiers

struct LiveAgent: Identifiable {
    let call: AgentCall
    var status = "running"
    var output = 0
    var activity: [String] = []
    var gaps: [String] = []
    var id: String { call.callId }
}

struct LiveRun {
    let workflow: String
    let harness: Harness
    var id: String?
    var agents: [LiveAgent] = []
    var phase: String?
    var status = "running"
    var budget: Int?
    var output = 0
    var finalUsage = false
    var result: String?
    var error: String?
    var diagnostics = ""
    var warnings: [String] = []
    var logs: [String] = []

    mutating func consume(_ event: RunEvent) {
        if let runId = event.runId { id = runId }
        switch event.type {
        case "run.start": budget = event.budget
        case "phase": phase = event.title
        case "log":
            if let message = event.message {
                if logs.count >= 400 { logs.removeFirst() }
                logs.append(message)
            }
        case "run.end":
            if let usage = event.usage {
                output = usage.output
                finalUsage = true
            }
        case "run.result":
            status = event.status ?? "failed"
            result = event.result?.formatted
            error = event.error?.description
            warnings = (event.issues ?? []).compactMap { $0.error?.description }
            if event.exitCode != 0 && status == "completed" { status = "partial" }
            if let usage = event.usage {
                output = usage.output
                finalUsage = true
            }
        default: break
        }

        guard let call = event.call else { return }
        let index: Int
        if let existing = agents.firstIndex(where: { $0.id == call.callId }) {
            index = existing
        } else {
            index = agents.endIndex
            agents.append(LiveAgent(call: call))
        }
        switch event.type {
        case "agent.cached": agents[index].status = "cached"
        case "agent.end": agents[index].status = event.status ?? "ok"
        case "agent.error":
            agents[index].status = "error"
            if let error = event.error { agents[index].activity.append(error.description) }
        case "agent.activity":
            if let activity = event.activity?.summary, !activity.isEmpty {
                if agents[index].activity.count >= 400 { agents[index].activity.removeFirst() }
                agents[index].activity.append(String(activity.prefix(16_000)))
            }
        case "permission.gap":
            if let message = event.message { agents[index].gaps.append(message) }
        default: break
        }
        if let usage = event.usage {
            agents[index].output = usage.output
            if !finalUsage { output = agents.reduce(0) { $0 + $1.output } }
        }
    }
}

@MainActor
@Observable
final class Studio {
    enum Area: String {
        case library = "Bibliothèque", workflow = "Workflow", builder = "Builder", history = "Historique"
    }

    enum Tab: String, CaseIterable {
        case graph = "Graphe", code = "Script", run = "Activité"
        var icon: String {
            switch self {
            case .graph: "point.3.connected.trianglepath.dotted"
            case .code: "chevron.left.forwardslash.chevron.right"
            case .run: "waveform.path"
            }
        }
    }

    struct Library: Codable {
        var files: [WorkflowFile]
        var selected: String?
        var settings: RuntimeSettings
        var previousRuns: [String: RunSetup]? = nil
    }

    struct RunSetup: Codable {
        let path: String
        let options: LaunchOptions
        var simulated: Bool? = nil
    }

    let storage: URL
    let builder: WorkflowBuilder
    let modelCatalog = ModelCatalog()
    var profiles = HarnessProfiles()
    var journal: URL { storage.appendingPathComponent("Runs", isDirectory: true) }
    var library = Library(files: [], selected: nil, settings: RuntimeSettings())
    var runtime: RuntimeClient { RuntimeClient(settings: library.settings) }
    var selectedFile: WorkflowFile? { library.files.first { $0.id == library.selected } }
    var dirty: Bool { !agentDrafts.isEmpty || Data(source.utf8) != savedData }
    private(set) var agentDrafts: [String: AgentDraft] = [:]
    var source = ""
    private var savedData = Data()
    var graph: WorkflowGraph?
    var graphError: String?
    var graphErrorLine: Int?
    var analyzing = false
    var revision = 0
    var nodeID: String?
    var nodeNavigation = 0
    var tab: Tab = .graph
    private(set) var area: Area = .library {
        didSet { if oldValue != area { pendingLaunch = nil } }
    }
    private(set) var returnArea: Area = .library
    var inHistory: Bool { area == .history }
    var inBuilder: Bool { area == .builder }
    var sidebarExpanded: Bool?
    var inspectorOpen = true
    var searchOpen = false
    var notice: String?
    var runSetup = false {
        didSet { if !runSetup { resumeRun = nil } }
    }
    private struct LaunchRequest {
        let path: String
        let resume: HistoryRun?
    }
    private var pendingLaunch: LaunchRequest?
    var workflowSettingsOpen = false
    private(set) var resumeRun: HistoryRun?
    var settingsOpen = false
    var history: [HistoryRun] = []
    var historySelection: HistoryRun?
    var inspection: RunInspection?
    var historyError: String?
    var loadingHistory = false
    var liveRun: LiveRun?
    var liveRunPath: String?
    var visibleRun: LiveRun? { liveRunPath == selectedFile?.path ? liveRun : nil }
    var liveAgentID: String?
    var editorLine: Int?
    var editorNavigation = 0
    var stopping = false
    var running: Bool { runJob != nil }

    @ObservationIgnored private var analysisTask: Task<Void, Never>?
    @ObservationIgnored private var inspectionTask: Task<Void, Never>?
    private var runJob: RuntimeJob?

    init(storage: URL? = nil) {
        let custom = ProcessInfo.processInfo.environment["WORKFLOW_STUDIO_HOME"].map { URL(fileURLWithPath: $0) }
        self.storage = storage ?? custom ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Dynamic Workflow", isDirectory: true)
        builder = WorkflowBuilder(storage: self.storage)
        do { profiles = try HarnessProfiles.load(from: self.storage) }
        catch { notice = error.localizedDescription }
        do {
            try FileManager.default.createDirectory(at: self.storage, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            let firstVisit = !FileManager.default.fileExists(atPath: libraryURL.path)
            if !firstVisit {
                library = try JSONDecoder().decode(Library.self, from: Data(contentsOf: libraryURL))
            } else {
                let path = self.storage.appendingPathComponent("prise-en-main.js")
                if !FileManager.default.fileExists(atPath: path.path),
                   let sample = Bundle.main.url(forResource: "prise-en-main", withExtension: "js")
                       ?? Bundle.module.url(forResource: "prise-en-main", withExtension: "js", subdirectory: "Resources") {
                    try FileManager.default.copyItem(at: sample, to: path)
                }
                if FileManager.default.isReadableFile(atPath: path.path) {
                    library.files = [WorkflowFile(path: path.path, title: "Prise en main d’un projet")]
                    library.selected = path.path
                    persist()
                }
            }
            migrateLaunchSettings()
            if let selectedFile {
                // Only mark a document as active once its contents have loaded.
                library.selected = nil
                open(selectedFile)
            }
            if firstVisit { showLibrary() }
        } catch {
            notice = error.localizedDescription
        }
    }

    private var libraryURL: URL { storage.appendingPathComponent("Library.json") }

    private func persist() {
        do {
            try JSONEncoder().encode(library).write(to: libraryURL, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: libraryURL.path)
        } catch { notice = error.localizedDescription }
    }

    func showLibrary() {
        area = .library
    }

    private func navigate(to area: Area) {
        if self.area == .workflow || self.area == .library { returnArea = self.area }
        self.area = area
    }

    func goBack() {
        area = returnArea == .workflow && selectedFile != nil ? .workflow : .library
    }

    func showConnections(for harness: Harness? = nil) {
        settingsHarness = harness ?? (inBuilder ? builder.modelChoice.harness : selectedFile?.launch?.harness) ?? .claude
        if settingsHarness == .fake { settingsHarness = .claude }
        settingsOpen = true
    }

    var settingsHarness: Harness = .claude

    func selectNode(_ id: String?) {
        nodeID = id
        if id != nil { inspectorOpen = true }
    }

    func revealNode(_ id: String) {
        selectNode(id)
        nodeNavigation += 1
    }

    func select(_ file: WorkflowFile) {
        if selectedFile?.id == file.id {
            area = .workflow
            return
        }
        guard allowSwitch() else { return }
        open(file)
    }

    func removeFromLibrary(_ file: WorkflowFile) {
        guard !running || liveRunPath != file.path else { return }
        let selected = selectedFile?.id == file.id
        if selected && !allowSwitch() { return }
        library.files.removeAll { $0.id == file.id }
        if selected {
            analysisTask?.cancel()
            library.selected = nil
            agentDrafts.removeAll()
            savedData = Data()
            source = ""
            graph = nil
            graphError = nil
            graphErrorLine = nil
            pendingLaunch = nil
            runSetup = false
            analyzing = false
            nodeID = nil
            let previousArea = area
            if let replacement = library.files.first { open(replacement) }
            if previousArea != .workflow { area = previousArea }
            if selectedFile == nil && area == .workflow { showLibrary() }
        }
        persist()
    }

    private func open(_ file: WorkflowFile) {
        do {
            let data = try Data(contentsOf: file.url)
            guard let text = String(data: data, encoding: .utf8) else { throw StudioError("Le fichier doit être encodé en UTF-8.") }
            library.selected = file.id
            agentDrafts.removeAll()
            savedData = data
            source = text
            graph = nil
            nodeID = nil
            graphError = nil
            graphErrorLine = nil
            pendingLaunch = nil
            runSetup = false
            tab = .graph
            editorLine = nil
            area = .workflow
            persist()
            analyze(immediate: true)
        } catch { notice = error.localizedDescription }
    }

    func openScript() {
        let panel = NSOpenPanel()
        panel.title = "Ouvrir un workflow"
        panel.allowedContentTypes = ["js", "mjs", "cjs"].compactMap { UTType(filenameExtension: $0) }
        guard panel.runModal() == .OK, let url = panel.url, allowSwitch() else { return }
        remember(url)
    }

    func createScript() {
        let panel = NSSavePanel()
        panel.title = "Créer un workflow"
        panel.allowedContentTypes = [.javaScript]
        panel.nameFieldStringValue = "workflow.js"
        guard panel.runModal() == .OK, let url = panel.url, allowSwitch() else { return }
        let name = JSONValue.literal(url.deletingPathExtension().lastPathComponent)
        let source = """
        export const meta = {
          name: \(name),
          description: "Décris le but du workflow.",
        };

        phase("Préparation");
        return await agent("Prépare une première synthèse.", { label: "Synthétiser" });
        """
        do {
            try Data((source + "\n").utf8).write(to: url, options: .withoutOverwriting)
            remember(url)
        } catch { notice = error.localizedDescription }
    }

    func showBuilder(usingCurrentScript: Bool = false) {
        if usingCurrentScript, let file = selectedFile {
            guard !builder.busy, applyAgentDrafts() else { return }
            let digest = BuilderConversation.digest(source)
            if let existing = builder.conversations.first(where: { $0.origin == file.path && $0.originDigest == digest }) {
                if existing.id != builder.selectedID { builder.select(existing.id, runtime: runtime) }
            } else {
                builder.create(runtime: runtime, origin: file.path, source: source)
            }
        }
        if builder.graph == nil && !builder.analyzing { builder.analyze(runtime: runtime) }
        navigate(to: .builder)
    }

    func newBuilder() {
        guard !builder.busy else { showBuilder(); return }
        builder.create(runtime: runtime)
        showBuilder()
    }

    func sendToBuilder(retry: Bool = false) {
        do {
            let choice = builder.modelChoice
            var author: [Harness: WorkflowHarness] = [:]
            if choice.harness != .fake {
                guard let model = choice.model, !model.isEmpty else { throw StudioError("Choisis le modèle du builder.") }
                author[choice.harness] = WorkflowHarness(providerID: choice.providerID, models: [model], defaultModel: model)
            }
            let authorization = try WorkflowHarness.authorization(author)
            let environment = try profiles.runtimeEnvironment(for: author, connectionsOnly: true)
            let sourceWorkflow = library.files.first { $0.path == builder.conversation.origin }
            let policy = sourceWorkflow?.launch?.rules ?? [:]
            let context = HarnessProfiles.supported.compactMap { harness -> String? in
                guard let rule = policy[harness] else { return nil }
                let profile = profiles[harness]
                let names = profile.skills.filter { rule.skills.contains($0.id) }.map(\.name).joined(separator: ", ")
                let servers = profile.mcpServers.filter { rule.mcpServers?.contains($0.id) == true }.map(\.name).joined(separator: ", ")
                return "Harnais autorisé pour l’exécution de ce workflow \(harness.rawValue). Modèles autorisés \(rule.models.joined(separator: ", ")). Skills sélectionnables \(names). Serveurs MCP sélectionnables \(servers)."
            }
            builder.send(runtime: runtime, environment: environment, authorization: authorization, context: context, retry: retry)
        } catch { builder.error = error.localizedDescription }
    }

    func applyBuilderDraft(createNew: Bool) {
        let conversation = builder.conversation
        guard conversation.hasProposal, let source = conversation.draft,
              builder.graph != nil, !builder.analyzing, !builder.busy else { return }
        if createNew {
            let panel = NSSavePanel()
            panel.title = "Enregistrer la proposition du builder"
            panel.allowedContentTypes = [.javaScript]
            panel.nameFieldStringValue = "workflow.js"
            guard panel.runModal() == .OK, let url = panel.url, allowSwitch() else { return }
            do {
                try saveBuilderProposal(to: url)
            } catch { notice = error.localizedDescription }
        } else {
            guard let file = library.files.first(where: { $0.path == conversation.origin }) else {
                notice = "Rouvre le script d’origine ou enregistre la proposition comme nouveau workflow."
                return
            }
            if selectedFile?.path != file.path {
                guard allowSwitch() else { return }
                open(file)
            }
            guard selectedFile?.path == file.path, agentDrafts.isEmpty,
                  conversation.originDigest == BuilderConversation.digest(self.source) else {
                notice = "Le script d’origine a changé. Enregistre la proposition comme nouveau workflow."
                return
            }
            area = .workflow
            tab = .graph
            edit(source)
            rememberBuilderLaunch(conversation.proposalAuthor, graph: builder.graph, for: file)
            builder.link(to: file.path, source: source)
        }
    }

    func saveBuilderProposal(to url: URL) throws {
        let conversation = builder.conversation
        guard conversation.hasProposal, let source = conversation.draft,
              builder.graph != nil, !builder.analyzing, !builder.busy else {
            throw StudioError("Attends une proposition de script valide avant de l’enregistrer.")
        }
        try Data(source.utf8).write(to: url, options: .withoutOverwriting)
        remember(url)
        if let file = selectedFile, file.url.resolvingSymlinksInPath() == url.resolvingSymlinksInPath() {
            rememberBuilderLaunch(conversation.proposalAuthor, graph: builder.graph, for: file)
            builder.link(to: file.path, source: source)
        }
    }

    func createBuilderWorkflow() {
        guard let graph = builder.graph, builder.conversation.hasProposal, !builder.busy, !builder.analyzing,
              allowSwitch() else { return }
        let directory = storage.appendingPathComponent("Workflows", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            let words = graph.meta.name.lowercased().split { !$0.isLetter && !$0.isNumber }
            let stem = String(words.joined(separator: "-").prefix(48))
            let name = stem.isEmpty || stem.utf8.count > 200 ? "workflow" : stem
            var url = directory.appendingPathComponent(name + ".workflow.js")
            var suffix = 2
            while FileManager.default.fileExists(atPath: url.path) {
                url = directory.appendingPathComponent("\(name)-\(suffix).workflow.js")
                suffix += 1
            }
            try saveBuilderProposal(to: url)
        } catch { notice = error.localizedDescription }
    }

    private func rememberBuilderLaunch(_ author: BuilderModel?, graph: WorkflowGraph?, for file: WorkflowFile) {
        guard let author, author.harness != .fake, let model = author.model, !model.isEmpty else { return }
        let agents = graph?.flattened.compactMap(\.agent) ?? []
        let routedToAuthor: (AgentSource) -> Bool = { $0.executor == nil || $0.executor == author.harness.rawValue }
        guard agents.contains(where: routedToAuthor) else { return }
        var options = (file.launch ?? LaunchOptions(directory: file.url.deletingLastPathComponent().path))
            .migrated(using: profiles)
        if var rule = options.rules[author.harness] {
            if rule.models.isEmpty {
                rule.selectProvider(author.providerID)
                rule.selectModel(model, selected: true)
                options.rules[author.harness] = rule
            }
        } else {
            options.rules[author.harness] = .fromProfile(profiles[author.harness], providerID: author.providerID,
                                                         models: [model], defaultModel: model)
        }
        if options.harness == .fake || agents.allSatisfy(routedToAuthor) { options.harness = author.harness }
        storeLaunch(options, for: file)
    }

    private func remember(_ url: URL) {
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path
        let file = library.files.first { $0.id == path }
            ?? WorkflowFile(path: path, title: url.deletingPathExtension().lastPathComponent)
        if !library.files.contains(where: { $0.id == path }) { library.files.append(file) }
        open(file)
        persist()
    }

    func revealScript(_ file: WorkflowFile? = nil) {
        if let file = file ?? selectedFile { NSWorkspace.shared.activateFileViewerSelecting([file.url]) }
    }

    func revealAgentSource(line: Int) {
        guard applyAgentDrafts() else { return }
        editorLine = line
        editorNavigation += 1
        tab = .code
    }

    func showTab(_ next: Tab) {
        guard next != .code || applyAgentDrafts() else { return }
        tab = next
    }

    func prepareLaunch() {
        prepareLaunch(resuming: nil)
    }

    private func prepareLaunch(resuming run: HistoryRun?) {
        guard !running, !runSetup, let file = selectedFile else { return }
        pendingLaunch = nil
        guard graphError == nil else {
            area = .workflow
            tab = .graph
            return
        }
        guard applyAgentDrafts() else { return }
        if analyzing {
            pendingLaunch = LaunchRequest(path: file.path, resume: run)
        } else if graph != nil {
            resumeRun = run
            runSetup = true
        }
    }

    func availableModels(for harness: Harness?) -> [String] {
        guard let launch = selectedFile?.launch else { return [] }
        return launch.rules[harness ?? launch.harness]?.models ?? []
    }

    func showWorkflowSettings() {
        guard selectedFile != nil else { return }
        workflowSettingsOpen = true
    }

    func showActiveRun() {
        guard let liveRunPath, let file = library.files.first(where: { $0.path == liveRunPath }) else { return }
        if selectedFile?.path != file.path {
            guard allowSwitch() else { return }
            open(file)
        }
        guard selectedFile?.path == file.path else { return }
        area = .workflow
        tab = .run
    }

    func allowSwitch() -> Bool {
        guard dirty else { return true }
        let alert = NSAlert()
        alert.messageText = "Enregistrer les modifications du script ?"
        alert.informativeText = selectedFile?.url.lastPathComponent ?? ""
        alert.addButton(withTitle: "Enregistrer")
        alert.addButton(withTitle: "Ignorer")
        alert.addButton(withTitle: "Annuler")
        switch alert.runModal() {
        case .alertFirstButtonReturn: return save()
        case .alertSecondButtonReturn: return true
        default: return false
        }
    }

    @discardableResult
    func save() -> Bool {
        guard let file = selectedFile else { return false }
        guard dirty else { return true }
        guard applyAgentDrafts() else { return false }
        do {
            try verifyDisk(file)
            let data = Data(source.utf8)
            try data.write(to: file.url, options: .atomic)
            savedData = data
            if !analyzing, let name = graph?.meta.name, let index = library.files.firstIndex(where: { $0.id == file.id }) {
                library.files[index].title = name
                persist()
            }
            return true
        } catch {
            notice = error.localizedDescription
            return false
        }
    }

    private func verifyDisk(_ file: WorkflowFile) throws {
        if try Data(contentsOf: file.url) != savedData {
            throw StudioError("Le fichier a été modifié dans une autre application. Rouvre-le pour charger sa version actuelle.")
        }
    }

    func edit(_ source: String) {
        guard agentDrafts.isEmpty else { return }
        pendingLaunch = nil
        self.source = source
        analyze()
    }

    func changeAgent(_ id: String, _ change: (inout AgentDraft) -> Void) {
        guard !analyzing, graphError == nil else { return }
        var draft = agentDrafts[id] ?? AgentDraft()
        change(&draft)
        agentDrafts[id] = draft.isEmpty ? nil : draft
    }

    @discardableResult
    func applyAgentDrafts() -> Bool {
        guard !agentDrafts.isEmpty else { return true }
        guard !analyzing, let graph else { return false }
        do {
            let updated = try AgentDraft.applying(agentDrafts, to: source, graph: graph)
            agentDrafts.removeAll()
            source = updated
            analyze(immediate: true, preservingNode: true)
            return true
        } catch {
            notice = error.localizedDescription
            return false
        }
    }

    func configure(_ settings: RuntimeSettings) {
        if library.settings != settings { modelCatalog.clear() }
        library.settings = settings
        persist()
        if selectedFile != nil { analyze(immediate: true) }
        if inBuilder { builder.analyze(runtime: runtime) }
        if inHistory { loadHistory() }
    }

    func analyze(immediate: Bool = false, preservingNode: Bool = false) {
        analysisTask?.cancel()
        guard let file = selectedFile else { return }
        let source = self.source
        let runtime = self.runtime
        // The CLI identifies a node by its UTF-16 offset. Edits to a preceding
        // agent can change all subsequent IDs without changing the structure.
        let previous = preservingNode ? graph?.flattened ?? [] : []
        let position = previous.firstIndex { $0.id == nodeID }
        analyzing = true
        graphError = nil
        graphErrorLine = nil
        analysisTask = Task {
            do {
                if !immediate { try await Task.sleep(for: .milliseconds(380)) }
                let latest = try await runtime.graph(of: source, filename: file.url.lastPathComponent)
                try Task.checkCancellation()
                graph = latest
                if let index = library.files.firstIndex(where: { $0.id == file.id }),
                   latest.meta.name != library.files[index].title, !dirty {
                    library.files[index].title = latest.meta.name
                    persist()
                }
                let nodes = latest.flattened
                if let position, previous.map(\.kind) == nodes.map(\.kind) {
                    nodeID = nodes[position].id
                    if tab == .code, editorLine == previous[position].line { editorLine = nodes[position].line }
                } else if !nodes.contains(where: { $0.id == nodeID }) {
                    nodeID = nodes.first(where: { $0.kind == .agent })?.id
                }
                revision += 1
                analyzing = false
                if let request = pendingLaunch, request.path == file.path {
                    pendingLaunch = nil
                    resumeRun = request.resume
                    runSetup = true
                }
            } catch {
                guard !Task.isCancelled else { return }
                graph = nil
                graphError = error.localizedDescription
                graphErrorLine = (error as? StudioError)?.line
                if pendingLaunch?.path == file.path {
                    pendingLaunch = nil
                    area = .workflow
                    tab = .graph
                }
                analyzing = false
            }
        }
    }

    func rememberLaunch(_ options: LaunchOptions) throws {
        guard let file = selectedFile else { return }
        if let issue = options.validationIssue(profiles: profiles, simulateOnly: true) { throw issue }
        storeLaunch(options.migrated(using: profiles), for: file)
    }

    func showResume(_ run: HistoryRun) {
        guard !running, let setup = library.previousRuns?[run.id],
              let file = library.files.first(where: { $0.path == setup.path }) else { return }
        if selectedFile?.path != file.path {
            guard allowSwitch() else { return }
            open(file)
        }
        guard selectedFile?.path == setup.path else { return }
        prepareLaunch(resuming: run)
    }

    func canResume(_ run: HistoryRun) -> Bool {
        guard let path = library.previousRuns?[run.id]?.path else { return false }
        return library.files.contains { $0.path == path }
    }

    func launch(_ configuration: LaunchOptions, acknowledgeUnconfirmed: Bool = false, simulateOnly: Bool = false) throws {
        guard !running, let file = selectedFile else { return }
        guard graph != nil, !analyzing, agentDrafts.isEmpty else { throw StudioError("Applique les modifications et attends la validation du script avant le lancement.") }
        let savedOptions = configuration.migrated(using: profiles)
        var options = savedOptions
        if simulateOnly && resumeRun == nil { options.harness = .fake }
        if let issue = options.validationIssue(profiles: profiles) { throw issue }
        if let resumeRun {
            guard let recorded = library.previousRuns?[resumeRun.id], recorded.path == file.path else {
                throw StudioError("La reprise doit utiliser le workflow d’origine. Rouvre-le depuis l’historique.")
            }
            if (recorded.options.harness == .fake) != (options.harness == .fake) || simulateOnly {
                throw StudioError("La reprise utilise le mode d’origine. Lance une nouvelle exécution pour changer de mode.")
            }
        }
        let simulate = resumeRun.map { $0.simulated == true || library.previousRuns?[$0.id]?.simulated == true }
        let arguments = try options.command(for: file.url, journal: journal,
                                            resume: resumeRun?.id, simulate: simulate,
                                            acknowledgeUnconfirmed: acknowledgeUnconfirmed)
        let environment = try profiles.runtimeEnvironment(for: options.activeRules)
        guard save() else { throw StudioError(notice ?? "Le script n’a pas été enregistré.") }
        try verifyDisk(file)
        let job = try runtime.start(arguments, environment: environment)
        if resumeRun == nil { storeLaunch(savedOptions, for: file) }
        runJob = job
        liveRunPath = file.path
        liveRun = LiveRun(workflow: graph?.meta.name ?? file.title, harness: options.harness, budget: Int(options.budget))
        liveAgentID = nil
        stopping = false
        area = .workflow
        tab = .run
        runSetup = false
        Task {
            for await record in job.records {
                switch record {
                case let .line(line):
                    if let event = try? JSONDecoder().decode(RunEvent.self, from: line), event.version == 1 {
                        liveRun?.consume(event)
                        if event.type == "run.start", let id = event.runId {
                            if library.previousRuns == nil { library.previousRuns = [:] }
                            library.previousRuns?[id] = RunSetup(path: file.path, options: options, simulated: event.simulated)
                            persist()
                        }
                    }
                case let .diagnostics(message): liveRun?.diagnostics = message
                case let .exit(status):
                    if liveRun?.status == "running" {
                        liveRun?.status = stopping ? "aborted" : "failed"
                        if !stopping { liveRun?.error = "Le runtime s’est arrêté avant le résultat final (code \(status))." }
                    }
                }
            }
            stopping = false
            runJob = nil
            if inHistory { loadHistory() }
        }
    }

    private func storeLaunch(_ options: LaunchOptions, for file: WorkflowFile) {
        guard let index = library.files.firstIndex(where: { $0.id == file.id }) else { return }
        library.files[index].launch = options
        persist()
    }

    private func migrateLaunchSettings() {
        let files = library.files
        let runs = library.previousRuns
        for index in library.files.indices {
            library.files[index].launch = files[index].launch?.migrated(using: profiles)
        }
        library.previousRuns = runs?.mapValues {
            RunSetup(path: $0.path, options: $0.options.migrated(using: profiles), simulated: $0.simulated)
        }
        let filesChanged = zip(files, library.files).contains { $0.0.launch != $0.1.launch }
        let runsChanged = runs?.contains { library.previousRuns?[$0.key]?.options != $0.value.options } ?? false
        if filesChanged || runsChanged { persist() }
    }

    func stop() {
        guard let runJob, !stopping else { return }
        stopping = true
        runJob.stop()
    }

    func loadHistory() {
        navigate(to: .history)
        loadingHistory = true
        historyError = nil
        Task {
            do {
                let response = try await runtime.json(RunHistory.self, ["runs", "--journal-dir", journal.path, "--limit", "40"])
                history = response.runs
            } catch { historyError = error.localizedDescription }
            loadingHistory = false
        }
    }

    func inspect(_ run: HistoryRun) {
        inspectionTask?.cancel()
        historySelection = run
        inspection = nil
        historyError = run.error
        guard run.error == nil else { return }
        inspectionTask = Task {
            do {
                let snapshot = try await runtime.json(RunInspection.self, ["inspect", run.runId, "--journal-dir", journal.path, "--results"])
                try Task.checkCancellation()
                inspection = snapshot
            } catch {
                if !Task.isCancelled { historyError = error.localizedDescription }
            }
        }
    }
}
