import AppKit
import Foundation
import Observation
import UniformTypeIdentifiers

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
        var keepReceipts: Bool? = nil
    }

    struct RunSetup: Codable {
        let path: String
        let options: LaunchOptions
        var simulated: Bool? = nil
        var generation: Int? = nil
        var partial: Bool? = nil
    }

    let storage: URL
    private let libraryArchive: StudioArchive<Library>
    let builder: WorkflowBuilder
    let modelCatalog = ModelCatalog()
    var profiles = HarnessProfiles()
    var journal: URL { storage.appendingPathComponent("Runs", isDirectory: true) }
    var library = Library(files: [], selected: nil, settings: RuntimeSettings())
    var runtime: RuntimeClient { RuntimeClient(settings: library.settings) }
    var selectedFile: WorkflowFile? { library.files.first { $0.id == library.selected } }
    var dirty: Bool { !agentDrafts.isEmpty || sourceChanged }
    private(set) var agentDrafts: [String: AgentDraft] = [:]
    private let draftReview = AgentDraftReview()
    var validatingAgentDrafts: Bool { draftReview.checking }
    var agentDraftError: String? { draftReview.error }
    var agentDraftErrorID: String? { draftReview.errorID }
    private(set) var source = "" { didSet { updateSourceState() } }
    @ObservationIgnored private var savedData = Data() { didSet { updateSourceState() } }
    private var sourceChanged = false

    // Avoid encoding the document each time a button or the sidebar redraws.
    // Canonically equivalent Unicode strings can have different source offsets.
    private func updateSourceState() {
        sourceChanged = source.utf8.count != savedData.count || Data(source.utf8) != savedData
    }

    private let fileObserver = ScriptFileObserver()
    private(set) var fileIssue: ScriptFileIssue?
    private(set) var documentRevision = 0
    var documentID: String? { selectedFile.map { "\($0.id)#\(documentRevision)" } }
    var canLaunch: Bool {
        selectedFile != nil && graph != nil && !analyzing && !running && fileIssue == nil
            && !validatingAgentDrafts && agentDraftError == nil
    }
    var graph: WorkflowGraph?
    var graphError: String?
    var graphErrorLine: Int?
    private(set) var graphNeedsRuntimeSetup = false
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
    let historyBrowser = HistoryBrowser()
    var history: [HistoryRun] { historyBrowser.runs }
    var historySelection: HistoryRun? { historyBrowser.selection }
    var inspection: RunInspection? { historyBrowser.inspection }
    var historyError: String? { historyBrowser.error ?? historyBrowser.inspectionError }
    var loadingHistory: Bool { historyBrowser.loading }
    var keepReceipts: Bool {
        get { library.keepReceipts ?? true }
        set { library.keepReceipts = newValue; persist() }
    }
    var liveRun: LiveRun?
    var liveRunPath: String?
    var visibleRun: LiveRun? { liveRunPath == selectedFile?.path ? liveRun : nil }
    private var liveRunSource: String?

    /// The location describes the exact bytes submitted, never a subsequent edit.
    var runErrorLine: Int? {
        guard let run = visibleRun, run.status == "failed", let line = run.errorLine,
              let liveRunSource, fileIssue == nil, agentDrafts.isEmpty, source.utf8.elementsEqual(liveRunSource.utf8) else { return nil }
        return line
    }
    var liveAgentID: String? {
        didSet { if liveAgentID != oldValue { readLiveResultsIfNeeded() } }
    }
    private(set) var loadingLiveResults = false
    private(set) var liveResultsError: String?
    var editorLine: Int?
    var editorNavigation = 0
    var stopping = false
    var running: Bool { runJob != nil }

    @ObservationIgnored private var analysisTask: Task<Void, Never>?
    @ObservationIgnored private var liveResultsTask: Task<Void, Never>?
    private var runJob: RuntimeJob?

    init(storage: URL? = nil) {
        let custom = ProcessInfo.processInfo.environment["WORKFLOW_STUDIO_HOME"].map { URL(fileURLWithPath: $0) }
        self.storage = storage ?? custom ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Dynamic Workflow", isDirectory: true)
        libraryArchive = StudioArchive(directory: self.storage, filename: "Library.json")
        builder = WorkflowBuilder(storage: self.storage)
        do { profiles = try HarnessProfiles.load(from: self.storage) }
        catch { notice = error.localizedDescription }
        do {
            try FileManager.default.createDirectory(at: self.storage, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            let saved = try libraryArchive.load()
            if let saved {
                library = saved
            } else {
                let path = self.storage.appendingPathComponent("prise-en-main.js")
                if !FileManager.default.fileExists(atPath: path.path),
                   let sample = WorkflowTemplate.resource("prise-en-main") {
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
            if saved == nil { showLibrary() }
        } catch {
            notice = error.localizedDescription
        }
    }

    private func persist() {
        do { try libraryArchive.save(library) }
        catch { notice = error.localizedDescription }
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

    func showConnections(for harness: Harness? = nil, providerID: UUID? = nil, showRuntime: Bool = false) {
        settingsHarness = harness ?? (inBuilder ? builder.modelChoice.harness : selectedFile?.launch?.harness) ?? .claude
        if settingsHarness == .fake { settingsHarness = .claude }
        if harness != nil {
            settingsConnection = ConnectionSelection(providerID: providerID)
        } else if inBuilder, builder.modelChoice.harness == settingsHarness {
            settingsConnection = ConnectionSelection(providerID: builder.modelChoice.providerID)
        } else if area == .workflow, let rule = selectedFile?.launch?.rules[settingsHarness] {
            settingsConnection = ConnectionSelection(providerID: rule.providerID)
        } else {
            settingsConnection = .automatic
        }
        settingsShowsRuntime = showRuntime || (harness == nil && runtime.pathIssue != nil)
        settingsOpen = true
    }

    var settingsHarness: Harness = .claude
    var settingsConnection: ConnectionSelection = .automatic
    var settingsShowsRuntime = false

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
            refreshDocument()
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
        if library.selected == file.id {
            analysisTask?.cancel()
            fileObserver.stop()
            fileIssue = nil
            library.selected = nil
            draftReview.reset()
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
            if let replacement = library.files.first(where: { FileManager.default.isReadableFile(atPath: $0.path) }) {
                open(replacement)
            }
            if previousArea != .workflow { area = previousArea }
            if selectedFile == nil && area == .workflow { showLibrary() }
        }
        persist()
    }

    private func open(_ file: WorkflowFile, loaded: ScriptFile? = nil) {
        do {
            let document = try loaded ?? ScriptFile(at: file.url)
            library.selected = file.id
            documentRevision += 1
            draftReview.reset()
            agentDrafts.removeAll()
            savedData = document.data
            source = document.text
            fileIssue = nil
            observe(file)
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
        } catch let issue as ScriptFileIssue {
            notice = issue.message(for: file)
        } catch { notice = error.localizedDescription }
    }

    private func observe(_ file: WorkflowFile) {
        fileObserver.watch(file.url) { [weak self] in
            guard let self, selectedFile?.id == file.id else { return }
            refreshDocument()
        }
    }

    func refreshDocument() {
        guard let file = selectedFile else { return }
        do {
            let disk = try ScriptFile(at: file.url)
            fileIssue = disk.data == savedData ? nil : .modified
        } catch let issue as ScriptFileIssue {
            fileIssue = issue
        } catch {
            fileIssue = .unreadable
        }
        if fileIssue != nil { pendingLaunch = nil }
    }

    func reloadDocument(discardingChanges: Bool = false) {
        guard let file = selectedFile, !dirty || discardingChanges else { return }
        let previousTab = tab
        open(file)
        tab = previousTab
    }

    @discardableResult
    func saveCopy() -> Bool {
        guard let file = selectedFile else { return false }
        let panel = NSSavePanel()
        panel.title = "Enregistrer le script dans un nouveau fichier"
        panel.allowedContentTypes = [.javaScript]
        panel.nameFieldStringValue = file.url.deletingPathExtension().lastPathComponent + "-copie.js"
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        return saveCopy(to: url)
    }

    @discardableResult
    func saveCopy(to url: URL) -> Bool {
        guard selectedFile != nil, applyAgentDrafts() else { return false }
        do {
            try Data(source.utf8).write(to: url, options: .withoutOverwriting)
            remember(url)
            return selectedFile?.path == url.standardizedFileURL.resolvingSymlinksInPath().path
        } catch {
            notice = "Impossible de créer « \(url.lastPathComponent) ». Choisis un nouveau nom dans un dossier accessible."
            return false
        }
    }

    func restoreDocument() {
        guard fileIssue == .missing, let file = selectedFile, applyAgentDrafts() else { return }
        do {
            let data = Data(source.utf8)
            try data.write(to: file.url, options: .withoutOverwriting)
            savedData = data
            fileIssue = nil
            observe(file)
        } catch {
            refreshDocument()
            notice = "Le script n’a pas pu être restauré. Enregistre une copie dans un dossier accessible."
        }
    }

    func openScript() {
        let panel = NSOpenPanel()
        panel.title = "Ouvrir des workflows"
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = ScriptImport.extensions.compactMap { UTType(filenameExtension: $0) }
        if panel.runModal() == .OK { openScripts(panel.urls) }
    }

    /// Validate before offering to discard a draft. Opening the current file
    /// a second time must keep the inspector, caret and undo stack intact.
    @discardableResult
    func openScripts(_ urls: [URL]) -> Bool {
        let batch = ScriptImport(urls)
        guard let first = batch.files.first else {
            notice = batch.warning
            return false
        }
        let alreadyOpen = first.id == selectedFile?.id
        guard alreadyOpen || allowSwitch() else { return false }
        let known = Set(library.files.map(\.id))
        library.files.append(contentsOf: batch.files.filter { !known.contains($0.id) })
        if alreadyOpen {
            refreshDocument()
            area = .workflow
            persist()
        } else {
            open(first, loaded: batch.initialDocument)
            refreshDocument()
        }
        if notice == nil { notice = batch.warning }
        return true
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
        } catch { builder.issue = StudioError(cause: error) }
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
            rememberBuilderLaunch(conversation, graph: builder.graph, for: file)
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
            rememberBuilderLaunch(conversation, graph: builder.graph, for: file)
            builder.link(to: file.path, source: source)
        }
    }

    func createBuilderWorkflow() {
        guard let graph = builder.graph, builder.conversation.hasProposal, !builder.busy, !builder.analyzing,
              allowSwitch() else { return }
        do {
            try saveBuilderProposal(to: WorkflowTemplate.destination(in: storage, named: graph.meta.name))
        } catch { notice = error.localizedDescription }
    }

    func createWorkflow(from template: WorkflowTemplate) {
        guard let resource = template.resource else {
            notice = "L’exemple « \(template.title) » manque dans l’application. Relance la compilation du studio."
            return
        }
        guard allowSwitch() else { return }
        do {
            let url = try WorkflowTemplate.destination(in: storage, named: template.rawValue)
            try Data(contentsOf: resource).write(to: url, options: .withoutOverwriting)
            remember(url)
            guard let file = selectedFile, file.url.resolvingSymlinksInPath() == url.resolvingSymlinksInPath() else { return }
            var options = LaunchOptions(directory: file.url.deletingLastPathComponent().path)
            options.requestReadOnly()
            storeLaunch(options, for: file)
        } catch { notice = error.localizedDescription }
    }

    private func rememberBuilderLaunch(_ proposal: BuilderConversation, graph: WorkflowGraph?, for file: WorkflowFile) {
        let initial = (file.launch ?? LaunchOptions(directory: file.url.deletingLastPathComponent().path))
            .migrated(using: profiles)
        var options = initial
        if proposal.draftReadOnly == true { options.requestReadOnly() }
        defer { if options != initial { storeLaunch(options, for: file) } }
        guard let author = proposal.proposalAuthor, author.harness != .fake, let model = author.model, !model.isEmpty else { return }
        let agents = graph?.flattened.compactMap(\.agent) ?? []
        let routedToAuthor: (AgentSource) -> Bool = { agent in
            AgentParameters(source: graph?.source ?? "", agent: agent)
                .resolvedHarness(inheriting: author.harness) == author.harness
        }
        guard agents.contains(where: routedToAuthor) else { return }
        if var rule = options.rules[author.harness] {
            if rule.models.isEmpty {
                rule.selectProvider(author.providerID)
                rule.selectModel(model, selected: true)
                options.rules[author.harness] = rule
            }
        } else {
            options.rules[author.harness] = .fromProfile(profiles[author.harness], providerID: author.providerID,
                                                         models: [model], defaultModel: model)
            if options.defaultAccess == .readOnly { options.rules[author.harness]?.permissions = .readOnly }
        }
        if options.harness == .fake || agents.allSatisfy(routedToAuthor) { options.harness = author.harness }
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
        let followsSelection = !agentDrafts.isEmpty && graph?.flattened.first(where: { $0.id == nodeID })?.line == line
        guard applyAgentDrafts() else { return }
        // A validated multi-line expression can move the selected agent before
        // this tab is mounted. Follow its remapped ID in the accepted graph.
        editorLine = followsSelection ? graph?.flattened.first(where: { $0.id == nodeID })?.line ?? line : line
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
        refreshDocument()
        guard graphError == nil, fileIssue == nil else {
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
        guard selectedFile != nil else { return true }
        refreshDocument()
        guard dirty || fileIssue == .missing else { return true }
        let saveElsewhere = fileIssue != nil
        let alert = NSAlert()
        alert.messageText = saveElsewhere ? "Conserver une copie du script en mémoire ?" : "Enregistrer les modifications du script ?"
        alert.informativeText = selectedFile?.url.lastPathComponent ?? ""
        alert.addButton(withTitle: saveElsewhere ? "Enregistrer une copie…" : "Enregistrer")
        alert.addButton(withTitle: "Fermer sans enregistrer")
        alert.addButton(withTitle: "Annuler")
        switch alert.runModal() {
        case .alertFirstButtonReturn: return saveElsewhere ? saveCopy() : save()
        case .alertSecondButtonReturn: return true
        default: return false
        }
    }

    @discardableResult
    func save() -> Bool {
        guard let file = selectedFile else { return false }
        refreshDocument()
        guard fileIssue == nil else {
            area = .workflow
            return false
        }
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
        refreshDocument()
        if let issue = fileIssue { throw StudioError(issue.message(for: file)) }
    }

    func edit(_ source: String) {
        guard agentDrafts.isEmpty else { return }
        pendingLaunch = nil
        self.source = source
        analyze()
    }

    func changeAgent(_ id: String, _ change: (inout AgentDraft) -> Void) {
        guard !analyzing, graphError == nil, let graph, let file = selectedFile else { return }
        var draft = agentDrafts[id] ?? AgentDraft()
        change(&draft)
        agentDrafts[id] = draft.isEmpty ? nil : draft
        draftReview.schedule(agentDrafts, graph: graph, runtime: runtime, filename: file.url.lastPathComponent)
    }

    @discardableResult
    func applyAgentDrafts() -> Bool {
        guard !agentDrafts.isEmpty else { return true }
        guard !analyzing, let graph else { return false }
        if agentDrafts.values.contains(where: \.containsJavaScript) {
            guard let validated = draftReview.graph, let updated = validated.source else {
                if let id = agentDraftErrorID {
                    area = .workflow
                    tab = .graph
                    revealNode(id)
                }
                notice = agentDraftError ?? "La vérification des options est en cours. Attends sa fin avant de les appliquer."
                return false
            }
            agentDrafts.removeAll()
            draftReview.reset()
            source = updated
            acceptGraph(validated, preserving: graph.flattened)
            return true
        }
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
        draftReview.reset()
        guard let file = selectedFile else { return }
        let source = self.source
        let runtime = self.runtime
        // The CLI identifies a node by its UTF-16 offset. Edits to a preceding
        // agent can change all subsequent IDs without changing the structure.
        let previous = preservingNode ? graph?.flattened ?? [] : []
        analyzing = true
        graphError = nil
        graphErrorLine = nil
        graphNeedsRuntimeSetup = false
        analysisTask = Task {
            do {
                if !immediate { try await Task.sleep(for: .milliseconds(380)) }
                let latest = try await runtime.graph(of: source, filename: file.url.lastPathComponent)
                try Task.checkCancellation()
                acceptGraph(latest, preserving: previous)
                if !agentDrafts.isEmpty {
                    draftReview.schedule(agentDrafts, graph: latest, runtime: runtime, filename: file.url.lastPathComponent)
                }
                if let request = pendingLaunch, request.path == file.path, fileIssue == nil {
                    pendingLaunch = nil
                    resumeRun = request.resume
                    runSetup = true
                }
            } catch {
                guard !Task.isCancelled else { return }
                graph = nil
                let issue = StudioError(cause: error)
                graphError = issue.message
                graphErrorLine = issue.line
                graphNeedsRuntimeSetup = issue.needsRuntimeSetup
                if pendingLaunch?.path == file.path {
                    pendingLaunch = nil
                    area = .workflow
                    tab = .graph
                }
                analyzing = false
            }
        }
    }

    private func acceptGraph(_ latest: WorkflowGraph, preserving previous: [GraphNode]) {
        graph = latest
        if let index = library.files.firstIndex(where: { $0.id == library.selected }),
           latest.meta.name != library.files[index].title, !dirty {
            library.files[index].title = latest.meta.name
            persist()
        }
        let nodes = latest.flattened
        if let position = previous.firstIndex(where: { $0.id == nodeID }), previous.map(\.kind) == nodes.map(\.kind) {
            nodeID = nodes[position].id
            if tab == .code, editorLine == previous[position].line { editorLine = nodes[position].line }
        } else if !nodes.contains(where: { $0.id == nodeID }) {
            nodeID = nodes.first(where: { $0.kind == .agent })?.id
        }
        revision += 1
        analyzing = false
    }

    func rememberLaunch(_ options: LaunchOptions) throws {
        guard let file = selectedFile else { return }
        if let issue = options.validationIssue(profiles: profiles, simulateOnly: true) { throw issue }
        storeLaunch(options.migrated(using: profiles), for: file)
    }

    func showResume(_ run: HistoryRun) {
        guard !running, run.error == nil, let file = file(for: run) else { return }
        if selectedFile?.path != file.path {
            guard allowSwitch() else { return }
            open(file)
        }
        guard selectedFile?.path == file.path else { return }
        prepareLaunch(resuming: run)
    }

    func file(for run: HistoryRun) -> WorkflowFile? {
        guard let path = library.previousRuns?[run.id]?.path else { return nil }
        return library.files.first { $0.path == path }
    }

    func canResume(_ run: HistoryRun) -> Bool {
        guard run.error == nil, let file = file(for: run) else { return false }
        return FileManager.default.isReadableFile(atPath: file.path)
    }

    func displayedStatus(for run: HistoryRun) -> String {
        if running, liveRun?.id == run.id { return "running" }
        if run.status == "completed", let saved = library.previousRuns?[run.id],
           saved.generation == run.generation, saved.partial == true {
            return "partial"
        }
        return run.status
    }

    func launch(_ configuration: LaunchOptions, acknowledgeUnconfirmed: Bool = false, simulateOnly: Bool = false) throws {
        guard !running, let file = selectedFile else { return }
        try verifyDisk(file)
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
        liveResultsTask?.cancel()
        loadingLiveResults = false
        liveResultsError = nil
        runJob = job
        liveRunPath = file.path
        liveRunSource = source
        liveRun = LiveRun(workflow: graph?.meta.name ?? file.title, harness: options.harness,
                          budget: Int(options.budget), resuming: resumeRun?.id)
        liveAgentID = nil
        stopping = false
        area = .workflow
        tab = .run
        runSetup = false
        Task {
            for await record in job.records {
                guard runJob === job else { return }
                switch record {
                case let .line(line):
                    if let event = liveRun?.receive(line) {
                        if let call = event.call, call.callId == liveAgentID,
                           event.type == "agent.end" || event.type == "agent.cached" {
                            readLiveResultsIfNeeded()
                        }
                        if event.type == "run.start", let id = event.runId {
                            if library.previousRuns == nil { library.previousRuns = [:] }
                            library.previousRuns?[id] = RunSetup(path: file.path, options: options, simulated: event.simulated,
                                                                 generation: event.journal?.generation)
                            persist()
                        }
                    }
                case let .diagnostics(message): liveRun?.diagnostics = message
                case let .exit(status):
                    liveRun?.finish(exitCode: status, stopping: stopping)
                }
            }
            if let run = liveRun, let receipt = RunReceipt(run) {
                if run.status == "partial" {
                    library.previousRuns?[receipt.runID]?.partial = true
                    persist()
                }
                if keepReceipts {
                    do { try await receipt.save(in: storage) }
                    catch { liveRun?.warnings.append("Bilan local non enregistré. \(error.localizedDescription)") }
                }
            }
            stopping = false
            runJob = nil
            readLiveResultsIfNeeded()
            if inHistory { loadHistory() }
        }
    }

    func readLiveResultsIfNeeded() {
        guard let run = liveRun, let id = run.id, let executionID = run.executionID,
              let agent = run.agent(liveAgentID), agent.result == nil,
              agent.status == "ok" || agent.status == "cached" else { return }
        liveResultsTask?.cancel()
        loadingLiveResults = true
        liveResultsError = nil
        liveResultsTask = Task {
            defer { if !Task.isCancelled { loadingLiveResults = false } }
            do {
                let snapshot = try await runtime.inspection(of: id, journal: journal)
                try Task.checkCancellation()
                guard liveRun?.executionID == executionID else { return }
                liveRun?.attachResults(snapshot)
            } catch {
                if !Task.isCancelled { liveResultsError = error.localizedDescription }
            }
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
            RunSetup(path: $0.path, options: $0.options.migrated(using: profiles), simulated: $0.simulated,
                     generation: $0.generation, partial: $0.partial)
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

    func loadHistory(focusing id: String? = nil, more: Bool = false) {
        let target = id ?? (inHistory ? nil : liveRun?.id)
        let retain = inHistory
        navigate(to: .history)
        historyBrowser.load(runtime: runtime, storage: storage, journal: journal, focusing: target, retain: retain, more: more)
    }

    func inspect(_ run: HistoryRun) {
        historyBrowser.inspect(run, runtime: runtime, storage: storage, journal: journal)
    }
}
