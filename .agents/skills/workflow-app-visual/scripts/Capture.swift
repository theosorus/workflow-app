import AppKit
import SwiftUI
#if STUDIO_TEST_HOST
@testable import WorkflowStudio
#endif

@main
@MainActor
struct Capture {
    enum Screen: String, CaseIterable {
        case library, empty, search, welcome, invalid, inspectorClosed = "inspector-closed"
        case graph, script, builder, settings, engine, workflow, launch, builderModels = "builder-models", activity, history
        case board, harnesses, live, liveGraph = "live-graph", liveAgent = "live-agent"
    }

    static func main() async {
        do {
            try await capture()
        } catch {
            FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
            exit(1)
        }
    }

    private static var captureLanguage: AppLocalization.Preference?

    private static func capture() async throws {
        let arguments = CommandLine.arguments
        guard arguments.count == 6 else { throw StudioError("Lance la capture avec capture.sh.") }
        let runtime = RuntimeSettings(cli: arguments[1])
        let scratch = URL(fileURLWithPath: arguments[2], isDirectory: true)
        let output = URL(fileURLWithPath: arguments[3], isDirectory: true)
        let dimensions = arguments[4].split(separator: "x")
        guard dimensions.count == 2, let width = Int(dimensions[0]), let height = Int(dimensions[1]),
              width > 0, height > 0 else {
            throw StudioError("Dimensions de capture invalides.")
        }
        let size = CGSize(width: width, height: height)
        let screens: [Screen]
        if arguments[5] == "all" {
            screens = Screen.allCases
        } else {
            screens = try arguments[5].split(separator: ",", omittingEmptySubsequences: false).map { name in
                guard let screen = Screen(rawValue: String(name)) else {
                    throw StudioError("Vue de capture inconnue « \(name) ».")
                }
                return screen
            }
        }
        _ = NSApplication.shared
        let environment = ProcessInfo.processInfo.environment
        if let value = environment["DW_CAPTURE_LANG"] {
            guard let language = AppLocalization.Preference(rawValue: value), language != .system else {
                throw StudioError("DW_CAPTURE_LANG attend fr ou en.")
            }
            captureLanguage = language
        }

        for screen in screens {
            let storage = scratch.appendingPathComponent(screen.rawValue, isDirectory: true)
            let studio = Studio(storage: storage)
            if let language = captureLanguage { studio.setLanguage(language) }
            if [.harnesses, .live, .liveGraph, .liveAgent, .board].contains(screen) {
                guard let fixture = ProcessInfo.processInfo.environment["DW_VISUAL_LIVE_FIXTURE"],
                      let script = ProcessInfo.processInfo.environment["DW_VISUAL_DEMO_SCRIPT"] else {
                    throw StudioError("Démonstration absente. Lance la capture depuis capture.sh.")
                }
                studio.configure(RuntimeSettings(cli: fixture))
                let copy = storage.appendingPathComponent("inscription.js")
                try FileManager.default.copyItem(atPath: script, toPath: copy.path)
                studio.openScripts([copy])
            } else if screen == .workflow || screen == .builderModels {
                guard let fixture = ProcessInfo.processInfo.environment["DW_VISUAL_CATALOG_FIXTURE"] else {
                    throw StudioError("Catalogue de démonstration absent. Lance la capture depuis capture.sh.")
                }
                studio.configure(RuntimeSettings(cli: fixture))
            } else {
                studio.configure(runtime)
            }
            try await wait("l’analyse du workflow exemple") { !studio.analyzing }
            guard studio.graph != nil else { throw StudioError(studio.graphError ?? "Graphe de l’exemple absent.") }
            let destination = output.appendingPathComponent(screen.rawValue + ".png")
            switch screen {
            case .search:
                try await export(StudioSearch(studio: studio), size: CGSize(width: 570, height: 400), to: destination)
            case .settings:
                configureExampleProvider(studio)
                try await export(RuntimeSheet(studio: studio), size: CGSize(width: 760, height: 530), to: destination)
            case .engine:
                // Connexions > Moteur local, traces switched on to show their address.
                studio.library.settings.tracesEnabled = true
                try await export(RuntimeSheet(studio: studio, initialShowRuntime: true), size: CGSize(width: 760, height: 530), to: destination)
            case .workflow:
                let provider = configureExampleProvider(studio)
                var options = LaunchOptions(directory: studio.storage.path)
                options.harness = .claude
                options.rules[.claude] = WorkflowHarness(providerID: provider.id, models: ["dw-fast", "dw-balanced"], defaultModel: "dw-balanced")
                try studio.rememberLaunch(options)
                try await loadCatalog(studio, provider: provider)
                guard let file = studio.selectedFile else { throw StudioError("Workflow d’exemple absent.") }
                try await export(LaunchSheet(studio: studio, file: file, configureOnly: true),
                                 size: CGSize(width: 760, height: 530), to: destination)
            case .launch:
                var options = LaunchOptions(directory: studio.storage.path)
                options.harness = .codex
                options.rules[.codex] = WorkflowHarness(models: ["gpt-6.1-terra"], defaultModel: "gpt-6.1-terra")
                try studio.rememberLaunch(options)
                guard let file = studio.selectedFile else { throw StudioError("Workflow d’exemple absent.") }
                try await export(LaunchSheet(studio: studio, file: file),
                                 size: CGSize(width: 760, height: 530), to: destination)
            case .builderModels:
                let provider = configureExampleProvider(studio)
                studio.builder.chooseModel(BuilderModel(harness: .claude, providerID: provider.id, model: "dw-balanced"))
                try await loadCatalog(studio, provider: provider)
                try await export(BuilderModelChooser(studio: studio), size: CGSize(width: 380, height: 308), to: destination)
            default:
                try await prepare(screen, in: studio)
                try await export(StudioView(studio: studio), size: size, to: destination)
            }
            studio.stop()
            print(destination.path)
        }
    }

    private static func prepare(_ screen: Screen, in studio: Studio) async throws {
        if let file = studio.selectedFile { studio.select(file) }
        switch screen {
        case .empty:
            if let example = studio.selectedFile { studio.removeFromLibrary(example) }
        case .library: studio.showLibrary()
        case .welcome: studio.newBuilder()
        case .invalid:
            studio.edit(studio.source + "\nconst invalid = ;")
            try await wait("le diagnostic de syntaxe") { !studio.analyzing }
        case .inspectorClosed: studio.inspectorOpen = false
        case .search: break
        case .harnesses: break
        case .live, .liveGraph, .liveAgent, .board:
            var options = LaunchOptions(directory: studio.storage.path)
            guard let graph = studio.graph, let demo = studio.selectedFile else { throw StudioError("Démonstration illisible.") }
            if screen == .board {
                try studio.launch(options, simulateOnly: true)
                try await wait("la simulation de la démonstration") { !studio.running }
                for template in WorkflowTemplate.allCases {
                    studio.createWorkflow(from: template)
                    try await wait("la copie de l’exemple") { !studio.analyzing }
                    if template == .notes { break }
                    try studio.launch(options, simulateOnly: true)
                    try await wait("la simulation de l’exemple") { !studio.running }
                }
                studio.library.files.append(WorkflowFile(path: "/dossier/absent/migration.js", title: "Migration des composants"))
                studio.select(demo)
                try await wait("la démonstration") { !studio.analyzing }
            }
            options.adopt(graph, profiles: studio.profiles)
            try studio.launch(options)
            try await wait("les agents de démonstration") { (studio.liveRun?.agents.count ?? 0) == 4 && studio.liveRun?.agents[2].status == "error" }
            if screen == .liveGraph { studio.showTab(.graph); studio.inspectorOpen = false }
            if screen == .liveAgent { studio.liveAgentID = "a1" }
            if screen == .board {
                studio.showLibrary()
                try await wait("les exécutions récentes") { studio.recentRuns.count > 2 }
            }
        case .graph, .settings, .engine, .workflow, .launch, .builderModels:
            break
        case .script:
            studio.tab = .code
        case .builder:
            studio.showBuilder(usingCurrentScript: true)
            studio.builder.input = "Ajoute une étape de vérification de la checklist."
            studio.sendToBuilder()
            try await wait("la réponse du builder simulé") { !studio.builder.busy && !studio.builder.analyzing }
            guard studio.builder.conversation.messages.last?.role == .assistant, studio.builder.graph != nil else {
                throw StudioError(studio.builder.error ?? studio.builder.graphError ?? "Réponse du builder absente.")
            }
        case .activity, .history:
            var options = LaunchOptions(directory: studio.storage.path)
            options.budget = "500"
            try studio.launch(options)
            try await wait("le run simulé") { !studio.running }
            guard studio.liveRun?.status == "completed" else {
                throw StudioError(studio.liveRun?.error ?? "Échec du run simulé.")
            }
            if screen == .history {
                studio.loadHistory()
                try await wait("l’historique du run simulé") { !studio.loadingHistory }
                guard let run = studio.history.first else {
                    throw StudioError(studio.historyError ?? "Run simulé absent de l’historique.")
                }
                studio.inspect(run)
                try await wait("la lecture du journal") { studio.inspection != nil || studio.historyError != nil }
                if let error = studio.historyError { throw StudioError(error) }
            }
        }
    }

    @discardableResult
    private static func configureExampleProvider(_ studio: Studio) -> HarnessProvider {
        var provider = HarnessProvider()
        provider.name = "Passerelle de développement"
        provider.baseURL = "http://127.0.0.1:1234"
        studio.profiles[.claude].providers = [provider]
        return provider
    }

    private static func loadCatalog(_ studio: Studio, provider: HarnessProvider) async throws {
        let key = ModelCatalog.Key(harness: .claude, providerID: provider.id, revision: studio.profiles.revision,
                                   runtime: studio.library.settings)
        studio.modelCatalog.load(key, runtime: studio.runtime, profiles: studio.profiles)
        try await wait("le catalogue de démonstration") { studio.modelCatalog.state(for: key) != .loading }
        guard studio.modelCatalog.model("dw-balanced", for: key) != nil else {
            throw StudioError("Catalogue de démonstration indisponible.")
        }
    }

    private static func export<Content: View>(_ content: Content, size: CGSize, to destination: URL) async throws {
        let bounds = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: bounds, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.alphaValue = 0
        defer {
            window.orderOut(nil)
            window.close()
        }

        let view = NSHostingView(rootView: content.frame(width: size.width, height: size.height)
            .background(Color(nsColor: .windowBackgroundColor))
            .environment(\.colorScheme, .dark))
        window.contentView = view
        // Hosting in a window lets AppKit lay out scroll views and native controls.
        window.orderBack(nil)
        view.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(350))
        view.layoutSubtreeIfNeeded()

        guard let pixels = view.bitmapImageRepForCachingDisplay(in: bounds) else {
            throw StudioError("AppKit ne peut pas capturer la vue hors écran.")
        }
        view.cacheDisplay(in: bounds, to: pixels)
        guard let png = pixels.representation(using: .png, properties: [:]) else {
            throw StudioError("AppKit n’a pas produit de PNG.")
        }
        try png.write(to: destination, options: .atomic)
    }

    private static func wait(_ operation: String, until condition: () -> Bool) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(10))
        while !condition() && clock.now < deadline { try await Task.sleep(for: .milliseconds(30)) }
        if !condition() { throw StudioError("Délai dépassé pour \(operation).") }
    }
}
