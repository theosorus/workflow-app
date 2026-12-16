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
    }

    let storage: URL
    var journal: URL { storage.appendingPathComponent("Runs", isDirectory: true) }
    var library = Library(files: [], selected: nil, settings: RuntimeSettings())
    var runtime: RuntimeClient { RuntimeClient(settings: library.settings) }
    var selectedFile: WorkflowFile? { library.files.first { $0.id == library.selected } }
    var dirty: Bool { Data(source.utf8) != savedData }
    var source = ""
    private var savedData = Data()
    var graph: WorkflowGraph?
    var graphError: String?
    var analyzing = false
    var revision = 0
    var nodeID: String?
    var tab: Tab = .graph
    var inHistory = false
    var notice: String?
    var runSetup = false
    var settingsOpen = false
    var history: [HistoryRun] = []
    var historySelection: HistoryRun?
    var inspection: RunInspection?
    var historyError: String?
    var loadingHistory = false
    var liveRun: LiveRun?
    var liveAgentID: String?
    var stopping = false
    var running: Bool { runJob != nil }

    @ObservationIgnored private var analysisTask: Task<Void, Never>?
    @ObservationIgnored private var inspectionTask: Task<Void, Never>?
    private var runJob: RuntimeJob?

    init(storage: URL? = nil) {
        let custom = ProcessInfo.processInfo.environment["WORKFLOW_STUDIO_HOME"].map { URL(fileURLWithPath: $0) }
        self.storage = storage ?? custom ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Dynamic Workflow", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: self.storage, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: libraryURL.path) {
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
            if let selectedFile { open(selectedFile) }
        } catch {
            notice = error.localizedDescription
        }
    }

    private var libraryURL: URL { storage.appendingPathComponent("Library.json") }

    private func persist() {
        do { try JSONEncoder().encode(library).write(to: libraryURL, options: .atomic) }
        catch { notice = error.localizedDescription }
    }

    func select(_ file: WorkflowFile) {
        inHistory = false
        guard selectedFile?.id != file.id else { return }
        guard allowSwitch() else { return }
        open(file)
    }

    private func open(_ file: WorkflowFile) {
        do {
            let data = try Data(contentsOf: file.url)
            guard let text = String(data: data, encoding: .utf8) else { throw StudioError("Le fichier doit être encodé en UTF-8.") }
            library.selected = file.id
            savedData = data
            source = text
            graph = nil
            nodeID = nil
            graphError = nil
            tab = .graph
            inHistory = false
            persist()
            analyze(immediate: true)
        } catch { notice = error.localizedDescription }
    }

    func openScript() {
        guard allowSwitch() else { return }
        let panel = NSOpenPanel()
        panel.title = "Ouvrir un workflow"
        panel.allowedContentTypes = ["js", "mjs", "cjs"].compactMap { UTType(filenameExtension: $0) }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        remember(url)
    }

    func createScript() {
        guard allowSwitch() else { return }
        let panel = NSSavePanel()
        panel.title = "Créer un workflow"
        panel.allowedContentTypes = [.javaScript]
        panel.nameFieldStringValue = "workflow.js"
        guard panel.runModal() == .OK, let url = panel.url else { return }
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

    private func remember(_ url: URL) {
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path
        let file = library.files.first { $0.id == path }
            ?? WorkflowFile(path: path, title: url.deletingPathExtension().lastPathComponent)
        if !library.files.contains(where: { $0.id == path }) { library.files.append(file) }
        open(file)
        persist()
    }

    func revealScript() {
        if let file = selectedFile { NSWorkspace.shared.activateFileViewerSelecting([file.url]) }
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
        self.source = source
        analyze()
    }

    func applyAgentEdits(node: GraphNode, prompt: String, options: String) {
        guard !analyzing, graphError == nil, let agent = node.agent else { return }
        var edits: [(NSRange, String)] = []
        if let span = agent.prompt, let original = span.text, original != prompt, let range = span.range(in: source) {
            edits.append((range, JSONValue.literal(prompt)))
        }
        if let span = agent.options, options != span.contents(in: source), let range = span.range(in: source) {
            let trimmed = options.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                let replacement = span.insert == true ? ", " + trimmed : trimmed
                edits.append((range, replacement))
            } else if span.insert != true {
                notice = "Pour retirer le deuxième argument, modifie l’appel dans le script."
                return
            }
        }
        guard !edits.isEmpty else { return }
        let updated = NSMutableString(string: source)
        for (range, text) in edits.sorted(by: { $0.0.location > $1.0.location }) {
            updated.replaceCharacters(in: range, with: text)
        }
        edit(updated as String)
    }

    func configure(_ settings: RuntimeSettings) {
        library.settings = settings
        persist()
        if selectedFile != nil { analyze(immediate: true) }
        if inHistory { loadHistory() }
    }

    func analyze(immediate: Bool = false) {
        analysisTask?.cancel()
        guard let file = selectedFile else { return }
        let source = self.source
        let runtime = self.runtime
        analyzing = true
        graphError = nil
        analysisTask = Task {
            do {
                if !immediate { try await Task.sleep(for: .milliseconds(380)) }
                let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
                try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: false,
                                                        attributes: [.posixPermissions: 0o700])
                defer { try? FileManager.default.removeItem(at: temporary) }
                let snapshot = temporary.appendingPathComponent(file.url.lastPathComponent)
                try Data(source.utf8).write(to: snapshot)
                let latest = try await runtime.json(WorkflowGraph.self, ["graph", snapshot.path])
                try Task.checkCancellation()
                guard latest.version == 1 else { throw StudioError("Cette version du graphe demande une mise à jour de l’application.") }
                graph = latest
                if let index = library.files.firstIndex(where: { $0.id == file.id }),
                   latest.meta.name != library.files[index].title, !dirty {
                    library.files[index].title = latest.meta.name
                    persist()
                }
                let nodes = latest.flattened
                if !nodes.contains(where: { $0.id == nodeID }) {
                    nodeID = nodes.first(where: { $0.kind == .agent })?.id
                }
                revision += 1
                analyzing = false
            } catch {
                guard !Task.isCancelled else { return }
                graph = nil
                graphError = error.localizedDescription
                analyzing = false
            }
        }
    }

    func launch(_ options: LaunchOptions) throws {
        guard !running, let file = selectedFile else { return }
        guard graph != nil, !analyzing else { throw StudioError("Attends la validation du script avant le lancement.") }
        let arguments = try options.command(for: file.url, journal: journal)
        guard save() else { throw StudioError(notice ?? "Le script n’a pas été enregistré.") }
        try verifyDisk(file)
        let job = try runtime.start(arguments)
        runJob = job
        liveRun = LiveRun(workflow: graph?.meta.name ?? file.title, harness: options.harness, budget: Int(options.budget))
        liveAgentID = nil
        stopping = false
        inHistory = false
        tab = .run
        runSetup = false
        Task {
            for await record in job.records {
                switch record {
                case let .line(line):
                    if let event = try? JSONDecoder().decode(RunEvent.self, from: line), event.version == 1 {
                        liveRun?.consume(event)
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

    func stop() {
        guard let runJob, !stopping else { return }
        stopping = true
        runJob.stop()
    }

    func loadHistory() {
        inHistory = true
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
