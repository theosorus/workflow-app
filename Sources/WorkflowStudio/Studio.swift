import AppKit
import Foundation
import Observation
import UniformTypeIdentifiers

@MainActor
@Observable
final class Studio {
    enum Area: String {
        case library = "Tableau", workflow = "Workflow", builder = "Builder", history = "Historique"
        var title: String { AppLocalization.text(rawValue) }
    }

    /// Building the workflow, following its runs, then its source: the order of the tabs.
    enum Tab: String, CaseIterable {
        case graph, run, code
        var title: String {
            switch self {
            case .graph: AppLocalization.text("Conception")
            case .run: AppLocalization.text("Exécution")
            case .code: AppLocalization.text("Script")
            }
        }
        var icon: String {
            switch self {
            case .graph: "point.3.connected.trianglepath.dotted"
            case .code: "chevron.left.forwardslash.chevron.right"
            case .run: "waveform.path"
            }
        }
    }

    /// How the Exécution tab shows a run: the graph that was launched, or a board of agents.
    enum RunLayout: String, CaseIterable {
        case graph, board
        var title: String { AppLocalization.text(self == .graph ? "Graphe" : "Tableau des agents") }
        var icon: String { self == .graph ? "point.3.connected.trianglepath.dotted" : "rectangle.split.3x1" }
    }

    struct Library: Codable {
        var files: [WorkflowFile]
        var selected: String?
        var settings: RuntimeSettings
        var previousRuns: [String: RunSetup]? = nil
        var keepReceipts: Bool? = nil
        var language: AppLocalization.Preference? = nil
        /// Graph or board in the Exécution tab, as last chosen.
        var runLayout: String? = nil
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
    var runtime: RuntimeClient { RuntimeClient(settings: library.settings, language: AppLocalization.language) }
    private(set) var languageRevision = 0
    var languagePreference: AppLocalization.Preference { AppLocalization.preference }
    var language: AppLocalization.Language { AppLocalization.language }
    var selectedFile: WorkflowFile? { library.files.first { $0.id == library.selected } }
    var dirty: Bool { !agentDrafts.isEmpty || sourceChanged }
    private(set) var agentDrafts: [String: AgentDraft] = [:]
    private let draftReview = AgentDraftReview()
    var validatingAgentDrafts: Bool { draftReview.checking }
    var agentDraftError: String? { draftReview.error }
    var agentDraftIssue: StudioError? { draftReview.issue }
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
    private(set) var graphIssue: StudioError?
    var graphError: String? { graphIssue?.displayMessage }
    var graphErrorLine: Int?
    private(set) var graphNeedsRuntimeSetup = false
    var analyzing = false
    var revision = 0
    var nodeID: String?
    var nodeNavigation = 0
    var tab: Tab = .graph
    var runLayout: RunLayout {
        get { library.runLayout.flatMap(RunLayout.init(rawValue:)) ?? .board }
        set {
            guard newValue != runLayout else { return }
            library.runLayout = newValue.rawValue
            persist()
        }
    }
    /// The step of the launched graph whose agents the Exécution tab shows.
    var runNodeID: String?
    private(set) var area: Area = .library {
        didSet { if oldValue != area { pendingLaunch = nil } }
    }
    private(set) var returnArea: Area = .library
    var inHistory: Bool { area == .history }
    var inBuilder: Bool { area == .builder }
    var sidebarExpanded: Bool?
    var inspectorOpen = true
    var searchOpen = false
    private var noticeIssue: StudioError?
    var notice: String? {
        get { noticeIssue?.displayMessage }
        set { noticeIssue = newValue.map { StudioError($0) } }
    }
    var runSetup = false {
        didSet { if !runSetup { resumeRun = nil; resumesFailedAgents = false } }
    }
    private struct LaunchRequest {
        let path: String
        let resume: HistoryRun?
    }
    private var pendingLaunch: LaunchRequest?
    var workflowSettingsOpen = false
    private(set) var resumeRun: HistoryRun?
    /// Retrying an agent from its run means keeping what the others found.
    private(set) var resumesFailedAgents = false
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
    /// The most recent executions, for the board and the sidebar. The history
    /// screen keeps its own selection, filters and pagination.
    private(set) var recentRuns: [HistoryRun] = []
    @ObservationIgnored private var recentTask: Task<Void, Never>?
    @ObservationIgnored private var scriptProfiles: [String: (date: Date?, profile: ScriptProfile)] = [:]
    var liveRun: LiveRun?
    var liveRunPath: String?
    var visibleRun: LiveRun? { liveRunPath == selectedFile?.path ? liveRun : nil }
    private var liveRunSource: String?

    /// Progress can only be drawn over the exact script that was launched.
    var liveNodes: [String: NodeProgress] {
        guard let run = visibleRun, let liveRunSource, source.utf8.elementsEqual(liveRunSource.utf8) else { return [:] }
        return NodeProgress.byNode(run)
    }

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
    private(set) var liveResultsError: StudioError?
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
        catch { noticeIssue = StudioError(cause: error) }
        do {
            try FileManager.default.createDirectory(at: self.storage, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            let saved = try libraryArchive.load()
            if let saved { library = saved }
            AppLocalization.configure(library.language ?? .system)
            if let value = ProcessInfo.processInfo.environment["DW_VISUAL_LANG"] {
                guard let preference = AppLocalization.Preference(rawValue: value), preference != .system else {
                    throw StudioError("Langue de capture invalide: \(value).", key: "studio.invalidCaptureLanguage",
                                      params: ["value": value])
                }
                AppLocalization.configure(preference)
                library.language = preference
            }
            if saved == nil {
                library.language = .system
                let path = self.storage.appendingPathComponent("prise-en-main.js")
                if !FileManager.default.fileExists(atPath: path.path),
                   let sample = WorkflowTemplate.resource("prise-en-main", language: AppLocalization.language) {
                    try FileManager.default.copyItem(at: sample, to: path)
                }
                if FileManager.default.isReadableFile(atPath: path.path) {
                    library.files = [WorkflowFile(path: path.path, title: AppLocalization.text("Prise en main d’un projet"))]
                    library.selected = path.path
                }
                persist()
            }
            migrateLaunchSettings()
            if let selectedFile {
                // Only mark a document as active once its contents have loaded.
                library.selected = nil
                open(selectedFile)
            }
            if saved == nil { showLibrary() }
        } catch {
            noticeIssue = StudioError(cause: error)
        }
    }

    private func persist() {
        do { try libraryArchive.save(library) }
        catch { noticeIssue = StudioError(cause: error) }
    }

    func setLanguage(_ preference: AppLocalization.Preference) {
        AppLocalization.configure(preference)
        library.language = preference
        languageRevision += 1
        persist()
        modelCatalog.clear()
        switch area {
        case .library: refreshRecentRuns()
        case .workflow: if selectedFile != nil { analyze(immediate: true) }
        case .builder: builder.analyze(runtime: runtime)
        case .history: loadHistory()
        }
        prepareBuilderCatalogs()
    }

    func toggleLanguage() {
        setLanguage(AppLocalization.language == .fr ? .en : .fr)
    }

    func present(_ error: Error) {
        noticeIssue = StudioError(cause: error)
    }

    func showLibrary() {
        area = .library
        refreshRecentRuns()
    }

    func refreshRecentRuns() {
        recentTask?.cancel()
        let runtime = self.runtime, journal = self.journal
        guard runtime.pathIssue == nil, FileManager.default.fileExists(atPath: journal.path) else { return }
        recentTask = Task {
            guard let history = try? await runtime.json(RunHistory.self, ["runs", "--journal-dir", journal.path, "--limit", "80"]),
                  !Task.isCancelled else { return }
            recentRuns = history.runs
        }
    }

    func recentRuns(of file: WorkflowFile) -> [HistoryRun] {
        recentRuns.filter { library.previousRuns?[$0.id]?.path == file.path }
    }

    /// What a script asks for, without starting dw for every file of the library.
    func scriptProfile(_ file: WorkflowFile) -> ScriptProfile {
        let date = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date
        if let cached = scriptProfiles[file.path], cached.date == date { return cached.profile }
        let profile = ScriptProfile(source: (try? String(contentsOf: file.url, encoding: .utf8)) ?? "")
        scriptProfiles[file.path] = (date, profile)
        return profile
    }

    func harnesses(of file: WorkflowFile) -> [Harness] {
        let profile = scriptProfile(file)
        guard let launch = file.launch, launch.harness.isReal, profile.inherits else { return profile.harnesses }
        return HarnessProfiles.supported.filter { $0 == launch.harness || profile.harnesses.contains($0) }
    }

    private func navigate(to area: Area) {
        if self.area == .workflow || self.area == .library { returnArea = self.area }
        self.area = area
    }

    func goBack() {
        area = returnArea == .workflow && selectedFile != nil ? .workflow : .library
    }

    /// In the Exécution tab, going back first leaves the agent being read.
    var canLeaveAgent: Bool { area == .workflow && tab == .run && (liveAgentID != nil || runNodeID != nil) }

    func leaveAgent() {
        if runLayout == .graph, let node = runNodeID {
            // A step with several agents goes back to their list, a single agent closes the panel.
            let calls = liveNodes[node]?.calls.count ?? 0
            if liveAgentID != nil && calls > 1 { liveAgentID = nil } else { runNodeID = nil; liveAgentID = nil }
        } else {
            liveAgentID = nil
        }
    }

    /// Selecting a step of the run opens its agent directly when it has only one.
    func selectRunNode(_ id: String?) {
        runNodeID = id
        let calls = id.flatMap { liveNodes[$0]?.calls } ?? []
        liveAgentID = calls.count == 1 ? calls[0].id : nil
    }

    /// The graph can show the run only while the script is the one that was launched.
    var liveRunMatchesSource: Bool {
        guard visibleRun != nil, let liveRunSource else { return false }
        return source.utf8.elementsEqual(liveRunSource.utf8)
    }

    /// Steps of the launched graph that have not started yet.
    var upcomingNodes: [GraphNode] {
        guard liveRunMatchesSource, let run = visibleRun, run.status == "running" else { return [] }
        let started = Set(liveNodes.keys)
        return (graph?.flattened ?? []).filter { $0.agent != nil && !started.contains($0.id) }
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
            graphIssue = nil
            graphErrorLine = nil
            pendingLaunch = nil
            runSetup = false
            analyzing = false
            nodeID = nil
            runNodeID = nil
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
            runNodeID = nil
            graphIssue = nil
            graphErrorLine = nil
            pendingLaunch = nil
            runSetup = false
            tab = .graph
            editorLine = nil
            area = .workflow
            persist()
            analyze(immediate: true)
        } catch let issue as ScriptFileIssue {
            noticeIssue = issue.error(for: file)
        } catch { noticeIssue = StudioError(cause: error) }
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
        panel.title = AppLocalization.text("studio.saveScriptCopy")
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
            noticeIssue = StudioError("Impossible de créer « {name} ». Choisis un nouveau nom dans un dossier accessible.",
                                      key: "studio.createCopyFailed", params: ["name": url.lastPathComponent])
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
            noticeIssue = StudioError("Le script n’a pas pu être restauré. Enregistre une copie dans un dossier accessible.",
                                      key: "studio.restoreFailed")
        }
    }

    func openScript() {
        let panel = NSOpenPanel()
        panel.title = AppLocalization.text("studio.openWorkflows")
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
            noticeIssue = batch.warningIssue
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
        if noticeIssue == nil { noticeIssue = batch.warningIssue }
        return true
    }

    func createScript() {
        guard allowSwitch() else { return }
        let url: URL
        do { url = try WorkflowTemplate.destination(in: storage, named: AppLocalization.text("nouveau workflow")) }
        catch { noticeIssue = StudioError(cause: error); return }
        let name = JSONValue.literal(AppLocalization.text("Nouveau workflow"))
        let source = """
        export const meta = {
          name: \(name),
          description: \(JSONValue.literal(AppLocalization.text("Décris le but du workflow."))),
        };

        phase(\(JSONValue.literal(AppLocalization.text("Préparation"))));
        return await agent(\(JSONValue.literal(AppLocalization.text("Prépare une première synthèse."))), { label: \(JSONValue.literal(AppLocalization.text("Synthétiser"))) });
        """
        do {
            try Data((source + "\n").utf8).write(to: url, options: .withoutOverwriting)
            remember(url)
        } catch { noticeIssue = StudioError(cause: error) }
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
                let model = choice.model.flatMap { $0.isEmpty ? nil : $0 }
                guard model != nil || choice.providerID == nil else {
                    throw StudioError("Choisis le modèle du Builder pour cette connexion.", key: "builder.chooseConnectionModel")
                }
                author[choice.harness] = WorkflowHarness(providerID: choice.providerID, models: model.map { [$0] } ?? [], defaultModel: model)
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
                return AppLocalization.text("builder.authorizedContext", params: [
                    "harness": harness.rawValue,
                    "models": rule.models.joined(separator: ", "),
                    "skills": names,
                    "servers": servers,
                ])
            }
            let text = builder.conversation.messages.filter { $0.role == .user }.map(\.content).joined(separator: "\n") + "\n" + builder.input
            let chosen = builder.conversation.harnesses ?? []
            let named = chosen + HarnessMention.all(in: text).filter { !chosen.contains($0) }
            builder.send(runtime: runtime, environment: environment, authorization: authorization, context: context, harnesses: { [self] in
                if choice.harness.isReal { await loadCatalogs(for: named.filter { policy[$0]?.models.isEmpty != false }) }
                return HarnessProfiles.supported.map { harness in
                    let rule = policy[harness]
                    // The whole catalog, or nothing: a partial list would make dw reject a valid model.
                    let known = rule.flatMap { $0.models.isEmpty ? nil : $0.models }
                        ?? (named.contains(harness) ? modelCatalog.identifiers(for: catalogKey(harness, providerID: rule?.providerID)) : nil)
                    // The Builder's own model is known to work with this account: it settles an ambiguous name.
                    let builderModel = harness == choice.harness ? choice.model.flatMap { $0.isEmpty ? nil : $0 } : nil
                    return BuilderRequest.Executor(id: harness.rawValue, models: known, defaultModel: rule?.effectiveModel ?? builderModel)
                }
            }, retry: retry)
        } catch { builder.issue = StudioError(cause: error) }
    }

    func catalogKey(_ harness: Harness, providerID: UUID?) -> ModelCatalog.Key {
        ModelCatalog.Key(harness: harness, providerID: providerID, revision: profiles.revision, runtime: library.settings)
    }

    /// Catalogs load in the background so a model named in a prompt resolves to
    /// its exact id. Simulated conversations never start a harness.
    func prepareBuilderCatalogs() {
        guard builder.modelChoice.harness.isReal else { return }
        for harness in HarnessMention.all(in: builder.input) where runtime.executable(for: harness) != nil {
            modelCatalog.load(catalogKey(harness, providerID: nil), runtime: runtime, profiles: profiles)
        }
    }

    /// Give the catalogs a few seconds. The request is still useful without them.
    private func loadCatalogs(for harnesses: [Harness]) async {
        let keys = harnesses.filter { runtime.executable(for: $0) != nil }.map { catalogKey($0, providerID: nil) }
        for key in keys { modelCatalog.load(key, runtime: runtime, profiles: profiles) }
        let deadline = ContinuousClock.now.advanced(by: .seconds(6))
        while keys.contains(where: { modelCatalog.state(for: $0) == .loading }), ContinuousClock.now < deadline, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(80))
        }
    }

    func applyBuilderDraft(createNew: Bool) {
        let conversation = builder.conversation
        guard conversation.hasProposal, let source = conversation.draft,
              builder.graph != nil, !builder.analyzing, !builder.busy else { return }
        if createNew {
            let panel = NSSavePanel()
            panel.title = AppLocalization.text("studio.saveBuilderProposal")
            panel.allowedContentTypes = [.javaScript]
            panel.nameFieldStringValue = "workflow.js"
            guard panel.runModal() == .OK, let url = panel.url, allowSwitch() else { return }
            do {
                try saveBuilderProposal(to: url)
            } catch { noticeIssue = StudioError(cause: error) }
        } else {
            guard let file = library.files.first(where: { $0.path == conversation.origin }) else {
                noticeIssue = StudioError("Rouvre le script d’origine ou enregistre la proposition comme nouveau workflow.",
                                          key: "builder.originRequired")
                return
            }
            if selectedFile?.path != file.path {
                guard allowSwitch() else { return }
                open(file)
            }
            guard selectedFile?.path == file.path, agentDrafts.isEmpty,
                  conversation.originDigest == BuilderConversation.digest(self.source) else {
                noticeIssue = StudioError("Le script d’origine a changé. Enregistre la proposition comme nouveau workflow.",
                                          key: "builder.originChanged")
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
            throw StudioError("Attends une proposition de script valide avant de l’enregistrer.", key: "builder.validProposalRequired")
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
        } catch { noticeIssue = StudioError(cause: error) }
    }

    func createWorkflow(from template: WorkflowTemplate) {
        guard let resource = template.resource else {
            noticeIssue = StudioError("L’exemple « {title} » manque dans l’application. Relance la compilation du studio.",
                                      key: "studio.templateMissing", params: ["title": template.title])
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
        } catch { noticeIssue = StudioError(cause: error) }
    }

    private func rememberBuilderLaunch(_ proposal: BuilderConversation, graph: WorkflowGraph?, for file: WorkflowFile) {
        let initial = (file.launch ?? LaunchOptions(directory: file.url.deletingLastPathComponent().path))
            .migrated(using: profiles)
        var options = initial
        if file.launch == nil, let project = proposal.directory ?? proposal.namedDirectory ?? recentProjects.first { options.directory = project }
        if proposal.draftReadOnly == true { options.requestReadOnly() }
        defer { if options != initial { storeLaunch(options, for: file) } }
        guard let author = proposal.proposalAuthor, author.harness.isReal, let graph else { return }
        options.adopt(graph, profiles: profiles, author: author)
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
        // A plain unsaved edit is written silently: asking would only repeat
        // what the user already decided by moving on.
        guard fileIssue != nil else { return save() }
        let alert = NSAlert()
        alert.messageText = fileIssue?.title ?? AppLocalization.text("studio.fileChanged")
        alert.informativeText = AppLocalization.text("studio.keepCopyQuestion", params: [
            "title": selectedFile?.title ?? AppLocalization.text("studio.thisWorkflow"),
        ])
        alert.addButton(withTitle: AppLocalization.text("Enregistrer une copie…"))
        alert.addButton(withTitle: AppLocalization.text("studio.continueWithoutCopy"))
        alert.addButton(withTitle: AppLocalization.text("Annuler"))
        switch alert.runModal() {
        case .alertFirstButtonReturn: return saveCopy()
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
            noticeIssue = StudioError(cause: error)
            return false
        }
    }

    private func verifyDisk(_ file: WorkflowFile) throws {
        refreshDocument()
        if let issue = fileIssue { throw issue.error(for: file) }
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

    /// Project folders already used for a launch, latest first. The folders of
    /// the app itself only hold scripts.
    var recentProjects: [String] {
        let runs = recentRuns.compactMap { library.previousRuns?[$0.id]?.options.directory }
        let others = (library.previousRuns ?? [:]).values.map(\.options.directory) + library.files.compactMap { $0.launch?.directory }
        var seen: Set<String> = []
        return (runs + others.sorted()).filter { path in
            var directory: ObjCBool = false
            return !path.hasPrefix(storage.path) && FileManager.default.fileExists(atPath: path, isDirectory: &directory)
                && directory.boolValue && seen.insert(path).inserted
        }
    }

    var readOnlyHarnesses: Set<Harness> {
        Set((selectedFile?.launch?.rules ?? [:]).filter { $0.value.permissions == .readOnly }.map(\.key))
    }

    /// Change the harness of one agent in the script, right away. Other pending
    /// edits of the inspector stay pending.
    func route(_ node: GraphNode, to harness: Harness?) {
        guard node.agent != nil, !analyzing else { return }
        let alone = agentDrafts.isEmpty
        changeAgent(node.id) { $0.fields[.executor] = harness?.rawValue ?? "" }
        if let harness { allow(harness) }
        if alone, !agentDrafts.isEmpty { applyAgentDrafts() }
    }

    /// Picking a harness for an agent is also the decision to use it here.
    func allow(_ harness: Harness) {
        guard harness.isReal, let file = selectedFile else { return }
        var options = (file.launch ?? LaunchOptions(directory: file.url.deletingLastPathComponent().path)).migrated(using: profiles)
        guard options.rules[harness] == nil else { return }
        options.setEnabled(true, for: harness)
        storeLaunch(options, for: file)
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
                noticeIssue = agentDraftIssue ?? StudioError(
                    "La vérification des options est en cours. Attends sa fin avant de les appliquer.",
                    key: "agent.validationInProgress"
                )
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
            noticeIssue = StudioError(cause: error)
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
        graphIssue = nil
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
                graphIssue = issue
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

    private func historyRun(of run: LiveRun) -> HistoryRun? { recentRuns.first { $0.id == run.id } }

    func canRetry(_ agents: [LiveAgent]) -> Bool {
        guard !running, let run = visibleRun, let saved = historyRun(of: run) else { return false }
        return canResume(saved) && !agents.isEmpty && !dirty && fileIssue == nil
    }

    /// Their cards must still match the script that was launched.
    func canReroute(_ agents: [LiveAgent]) -> Bool {
        let nodes = liveNodes
        return visibleRun?.harness.isReal == true && !analyzing
            && agents.allSatisfy { agent in agent.call.node.map { nodes[$0] != nil } ?? false }
    }

    /// The change is a change of the script, like any other. dw then decides
    /// what can be reused: only these calls and what depends on them run again.
    func retry(_ agents: [LiveAgent], with harness: Harness?) {
        guard canRetry(agents), let run = visibleRun, let saved = historyRun(of: run) else { return }
        if let harness {
            guard canReroute(agents) else { return }
            allow(harness)
            for node in Set(agents.compactMap(\.call.node)) {
                changeAgent(node) { draft in
                    draft.fields[.executor] = harness.rawValue
                    // A model belongs to the harness it was chosen for.
                    if let agent = graph?.flattened.first(where: { $0.id == node })?.agent, agent.model != nil { draft.fields[.model] = "" }
                }
            }
            guard save() else { return }
        }
        resumesFailedAgents = true
        showResume(saved)
    }

    /// The workflow's own model for agents refused because of theirs, when it is a different one.
    func workflowModel(for agents: [LiveAgent]) -> String? {
        guard canReroute(agents), agents.allSatisfy({ $0.errorCode == "MODEL" }),
              let harness = agents.first?.call.harness, agents.allSatisfy({ $0.call.harness == harness }),
              let model = selectedFile?.launch?.rules[harness]?.effectiveModel,
              agents.contains(where: { ($0.actualModel ?? $0.call.model) != model }) else { return nil }
        return model
    }

    /// Removes the model written in these agents: they take the workflow's, then the run resumes.
    func retryWithWorkflowModel(_ agents: [LiveAgent]) {
        guard workflowModel(for: agents) != nil, let run = visibleRun, let saved = historyRun(of: run) else { return }
        for node in Set(agents.compactMap(\.call.node)) {
            changeAgent(node) { draft in draft.fields[.model] = "" }
        }
        guard save() else { return }
        resumesFailedAgents = true
        showResume(saved)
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

    func launch(_ configuration: LaunchOptions, acknowledgeUnconfirmed: Bool = false, trustReadOnly: Bool = false,
                simulateOnly: Bool = false) throws {
        guard !running, let file = selectedFile else { return }
        try verifyDisk(file)
        guard graph != nil, !analyzing, agentDrafts.isEmpty else {
            throw StudioError("Applique les modifications et attends la validation du script avant le lancement.",
                              key: "launch.applyChangesFirst")
        }
        let savedOptions = configuration.migrated(using: profiles)
        var options = savedOptions
        if simulateOnly && resumeRun == nil { options.harness = .fake }
        if let issue = options.validationIssue(profiles: profiles) { throw issue }
        if let resumeRun {
            guard let recorded = library.previousRuns?[resumeRun.id], recorded.path == file.path else {
                throw StudioError("La reprise doit utiliser le workflow d’origine. Rouvre-le depuis l’historique.",
                                  key: "launch.resumeOriginalWorkflow")
            }
            if (recorded.options.harness == .fake) != (options.harness == .fake) || simulateOnly {
                throw StudioError("La reprise utilise le mode d’origine. Lance une nouvelle exécution pour changer de mode.",
                                  key: "launch.resumeOriginalMode")
            }
        }
        let simulate = resumeRun.map { $0.simulated == true || library.previousRuns?[$0.id]?.simulated == true }
        let arguments = try options.command(for: file.url, journal: journal,
                                            resume: resumeRun?.id, simulate: simulate,
                                            acknowledgeUnconfirmed: acknowledgeUnconfirmed, trustReadOnly: trustReadOnly)
        let environment = try profiles.runtimeEnvironment(for: options.activeRules)
        guard save() else { throw noticeIssue ?? StudioError("Le script n’a pas été enregistré.", key: "studio.scriptNotSaved") }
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
        runNodeID = nil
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
                    catch {
                        let message = error.localizedDescription
                        liveRun?.appendWarning("Bilan local non enregistré. \(message)",
                                               descriptor: RuntimeError(message: message, messageKey: "receipt.localSaveFailed",
                                                                        params: ["message": .text(message)]))
                    }
                }
            }
            stopping = false
            runJob = nil
            readLiveResultsIfNeeded()
            refreshRecentRuns()
            if let run = liveRun { StudioNotifier.finished(run) }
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
                if !Task.isCancelled { liveResultsError = StudioError(cause: error) }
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
