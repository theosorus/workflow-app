import AppKit
import SwiftUI
#if STUDIO_TEST_HOST
@testable import WorkflowStudio
#endif

struct FeedbackStep: Encodable {
    let id: String
    let expected: String
    let observed: String
    let passed: Bool
    let screenshot: String?
}

struct FeedbackRun: Encodable {
    let scenario: String
    let size: String
    let passed: Bool
    let steps: [FeedbackStep]
}

private struct FeedbackReport: Encodable {
    let version = 1
    let input = "Messages de test et catalogue simulé. Les boutons sont actionnés dans les vues SwiftUI."
    let passed: Bool
    let runs: [FeedbackRun]
}

@MainActor
private final class FeedbackFrames {
    var controls: [String: [FeedbackControl]] = [:]
}

@MainActor
final class FeedbackHost {
    let view: NSHostingView<AnyView>
    let window: NSWindow
    private let frames = FeedbackFrames()
    private(set) var bounds: CGRect
    private var eventNumber = 0

    convenience init(studio: Studio, size: CGSize) {
        self.init(content: StudioView(studio: studio), size: size)
    }

    init<Content: View>(content: Content, size: CGSize) {
        bounds = CGRect(origin: .zero, size: size)
        window = FeedbackWindow(contentRect: bounds, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.alphaValue = 0
        let frames = self.frames
        view = NSHostingView(rootView: AnyView(
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .environment(\.locale, AppLocalization.locale)
                .environment(\.colorScheme, .dark)
                .collectFeedbackControls { frames.controls = $0 }
        ))
        view.sizingOptions = []
        window.contentView = view
        window.orderBack(nil)
    }

    func resize(to size: CGSize) {
        bounds = CGRect(origin: .zero, size: size)
        window.setContentSize(size)
        view.layoutSubtreeIfNeeded()
    }

    func close() {
        window.orderOut(nil)
        window.close()
    }

    var controlIDs: [String] { Array(frames.controls.keys) }

    func isEnabled(_ identifier: String) -> Bool {
        (try? control(identifier).isEnabled) == true
    }

    func click(_ identifier: String) async throws {
        var element: FeedbackControl?
        do {
            try await wait("le contrôle \(identifier)") {
                guard let control = try? self.control(identifier), control.isEnabled else { return false }
                element = control
                return true
            }
        } catch {
            element = try control(identifier)
        }
        guard let element, element.isEnabled else {
            throw StudioError("Le contrôle \(identifier) est désactivé.")
        }
        let frame = element.frame
        let point = CGPoint(x: frame.midX, y: bounds.height - frame.midY)
        guard bounds.insetBy(dx: -1, dy: -1).contains(frame), !frame.isEmpty else {
            throw StudioError("Le contrôle \(identifier) sort de la fenêtre. Cadre \(frame).")
        }
        // A native NSSwitch tracks mouse-up synchronously. Use its AppKit
        // action without posting synthetic events on the user's event queue.
        if let toggle = view.hitTest(point) as? NSSwitch {
            guard toggle.isEnabled else { throw StudioError("L’interrupteur \(identifier) est désactivé.") }
            toggle.performClick(nil)
            return
        }
        eventNumber += 1
        for kind: NSEvent.EventType in [.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(
                with: kind,
                location: point,
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber,
                context: nil,
                eventNumber: eventNumber,
                clickCount: 1,
                pressure: kind == .leftMouseDown ? 1 : 0
            ) else { throw StudioError("Impossible de créer le clic pour \(identifier).") }
            window.sendEvent(event)
        }
    }

    /// A list that scrolls itself (ScrollViewReader) does not report the new
    /// positions of its controls. A one-point resize makes SwiftUI measure again.
    func refreshFrames() async throws {
        let size = window.contentLayoutRect.size
        window.setContentSize(CGSize(width: size.width, height: size.height + 1))
        try await Task.sleep(for: .milliseconds(120))
        window.setContentSize(size)
        try await Task.sleep(for: .milliseconds(120))
    }

    func rejectsMissingControl(_ identifier: String) -> Bool {
        frames.controls[identifier] == nil && (try? control(identifier)) == nil
    }

    func containsAccessibilityText(_ text: String) -> Bool {
        var visited: Set<ObjectIdentifier> = []
        func visit(_ item: AnyObject) -> Bool {
            guard visited.insert(ObjectIdentifier(item)).inserted else { return false }
            let labels = [item.accessibilityLabel?(), item.accessibilityTitle?(), item.accessibilityValue?()].compactMap { $0 }
            if labels.contains(where: { $0.contains(text) }) { return true }
            return (item.accessibilityChildren?() ?? []).contains { visit($0 as AnyObject) }
        }
        return visit(window.attachedSheet?.contentView ?? view)
    }

    func control(_ identifier: String) throws -> FeedbackControl {
        guard let candidates = frames.controls[identifier], candidates.count == 1, let control = candidates.first else {
            let count = frames.controls[identifier]?.count ?? 0
            throw StudioError("Le contrôle \(identifier) est attendu une fois, \(count) trouvé.")
        }
        return control
    }

    func screenshot(to url: URL) async throws {
        view.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(240))
        let view = window.attachedSheet?.contentView ?? self.view
        let bounds = view.bounds
        view.layoutSubtreeIfNeeded()
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: bounds) else {
            throw StudioError("AppKit ne peut pas capturer le parcours.")
        }
        view.cacheDisplay(in: bounds, to: bitmap)
        guard let png = bitmap.representation(using: .png, properties: [:]) else {
            throw StudioError("AppKit n’a pas produit de PNG.")
        }
        try png.write(to: url, options: .atomic)
    }
}

@MainActor
func wait(_ operation: String, until condition: () -> Bool) async throws {
    // Nothing in this in-process UI can progress while macOS is asleep.
    let clock = SuspendingClock()
    let deadline = clock.now.advanced(by: .seconds(8))
    while !condition() && clock.now < deadline {
        try await Task.sleep(for: .milliseconds(40))
    }
    if !condition() { throw StudioError("Délai dépassé pour \(operation).") }
}

@MainActor
final class FeedbackTrace {
    let output: URL
    private let relativeOutput: String
    private let size: String
    private var steps: [FeedbackStep] = []

    init(output: URL, relativeOutput: String, size: String) {
        self.output = output.appendingPathComponent(relativeOutput, isDirectory: true)
        self.relativeOutput = relativeOutput
        self.size = size
    }

    func setup() throws {
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
    }

    func recordPreparationError(_ error: Error) {
        if !steps.contains(where: { !$0.passed }) {
            steps.append(FeedbackStep(id: "préparer", expected: "L’exemple et le runtime sont disponibles",
                                      observed: error.localizedDescription, passed: false, screenshot: nil))
        }
    }

    func record(_ id: String, expecting expected: String, host: FeedbackHost,
                _ check: () async throws -> String) async throws {
        let image = "\(id).png"
        let location = output.appendingPathComponent(image)
        let screenshot = "\(relativeOutput)/\(image)"
        do {
            let observed = try await check()
            try await host.screenshot(to: location)
            steps.append(FeedbackStep(id: id, expected: expected, observed: observed, passed: true, screenshot: screenshot))
        } catch {
            let captured = (try? await host.screenshot(to: location)) != nil
            steps.append(FeedbackStep(id: id, expected: expected, observed: error.localizedDescription,
                                      passed: false, screenshot: captured ? screenshot : nil))
            throw error
        }
    }

    func result(scenario: String) -> FeedbackRun {
        FeedbackRun(scenario: scenario, size: size, passed: steps.allSatisfy(\.passed), steps: steps)
    }
}

@MainActor
private final class IterationScenario {
    private let studio: Studio
    private let host: FeedbackHost
    private let trace: FeedbackTrace

    init(runtime: RuntimeSettings, storage: URL, output: URL, size: CGSize) {
        let resolution = "\(Int(size.width))x\(Int(size.height))"
        trace = FeedbackTrace(output: output, relativeOutput: resolution, size: resolution)
        let studio = Studio(storage: storage.appendingPathComponent(resolution, isDirectory: true))
        self.studio = studio
        studio.configure(runtime)
        host = FeedbackHost(studio: studio, size: size)
    }

    func run() async -> FeedbackRun {
        defer { host.close() }
        do {
            try trace.setup()
            try await scenario()
        } catch {
            trace.recordPreparationError(error)
        }
        return trace.result(scenario: "builder.iteration")
    }

    private func scenario() async throws {
        let original = try await prepareWorkflow()
        guard let script = studio.selectedFile?.url else { throw StudioError("Script de l’exemple absent.") }

        try await step("ouvrir-builder", expecting: "Itérer ouvre le Builder lié au fichier sélectionné") {
            guard host.rejectsMissingControl("feedback.cible-inexistante") else {
                throw StudioError("Le contrôle négatif n’a pas rejeté la cible absente.")
            }
            try await host.click("workflow.iterate")
            try await wait("l’ouverture du Builder") { self.studio.inBuilder && !self.studio.builder.analyzing }
            guard studio.builder.conversation.origin == script.path,
                  studio.builder.conversation.draft == original,
                  studio.builder.modelChoice.harness == .fake else {
                throw StudioError("La conversation n’est pas liée à l’exemple en simulation.")
            }
            guard !host.isEnabled("builder.apply") else {
                throw StudioError("Appliquer est actif avant la première proposition.")
            }
            return "Builder ouvert sur l’exemple. Appliquer est inactif. La cible absente est rejetée."
        }
        try await step("envoyer-demande", expecting: "Envoyer transmet la demande et affiche une question du Builder") {
            studio.builder.input = "Ajoute une étape de vérification de la checklist."
            try await host.click("builder.send")
            try await wait("la question du Builder") {
                !self.studio.builder.busy && self.studio.builder.conversation.messages.count == 2
            }
            guard studio.builder.conversation.messages.last?.role == .assistant,
                  studio.builder.conversation.draft == original else {
                throw StudioError(studio.builder.error ?? "Le Builder a modifié le brouillon avant la réponse de cadrage.")
            }
            guard !host.isEnabled("builder.apply") else { throw StudioError("Appliquer est actif après une simple question.") }
            guard host.isEnabled("builder.answer.0.0") else { throw StudioError("Aucune réponse cliquable n’est disponible.") }
            return "Une question avec des réponses cliquables est affichée. Le brouillon d’origine est intact."
        }
        try await step("recevoir-proposition", expecting: "Cliquer sur une réponse envoie le choix et affiche une proposition") {
            try await host.click("builder.answer.0.0")
            try await wait("la proposition du Builder") {
                !self.studio.builder.busy && !self.studio.builder.analyzing
                    && self.studio.builder.conversation.messages.count == 4
                    && self.studio.builder.conversation.draft != original
            }
            guard studio.builder.conversation.messages[2].content.contains("Une checklist à suivre"),
                  studio.builder.conversation.draft != nil, studio.builder.graph != nil, studio.source == original,
                  try String(contentsOf: script, encoding: .utf8) == original else {
                throw StudioError(studio.builder.error ?? studio.builder.graphError ?? "Le script en cours ou le fichier a changé avant Appliquer.")
            }
            return "Une proposition analysée est affichée. Le script en cours et le fichier gardent leur contenu d’origine."
        }
        let proposal = studio.builder.conversation.draft
        try await step("appliquer-proposition", expecting: "Appliquer revient au workflow avec le script proposé") {
            try await host.click("builder.apply")
            try await wait("la mise à jour du workflow") { !self.studio.inBuilder && !self.studio.analyzing }
            guard studio.source == proposal, studio.graph != nil else {
                throw StudioError(studio.graphError ?? "Le script appliqué ne correspond pas à la proposition.")
            }
            return "Retour sur le graphe. Le script correspond à la proposition validée."
        }
        try await step("enregistrer-script", expecting: "Le fichier conserve la version appliquée après sauvegarde") {
            if studio.dirty { try await host.click("workflow.save") }
            try await wait("l’enregistrement du fichier") { !self.studio.dirty }
            guard try String(contentsOf: script, encoding: .utf8) == proposal else {
                throw StudioError("Le fichier enregistré ne correspond pas à la proposition appliquée.")
            }
            return "Le JavaScript enregistré correspond à la version appliquée."
        }
    }

    private func prepareWorkflow() async throws -> String {
        try await step("ouvrir-exemple", expecting: "L’exemple affiche son graphe dans la bibliothèque") {
            try await wait("l’analyse du graphe") { !self.studio.analyzing }
            guard let title = studio.graph?.meta.name else { throw StudioError(studio.graphError ?? "Graphe absent.") }
            guard let sample = studio.selectedFile, studio.area == .library else {
                throw StudioError("La première ouverture doit afficher la bibliothèque.")
            }
            try await host.click("library.file.\(sample.id)")
            try await wait("le document de référence") { self.studio.area == .workflow && self.host.isEnabled("workflow.iterate") }
            return "Graphe affiché pour « \(title) »."
        }
        return studio.source
    }

    private func step(_ id: String, expecting expected: String, _ check: () async throws -> String) async throws {
        try await trace.record(id, expecting: expected, host: host, check)
    }
}

@MainActor
private final class WorkflowPolicyScenario {
    private let studio: Studio
    private let trace: FeedbackTrace
    private let size = CGSize(width: 760, height: 530)
    private let modelID = "dw-fast"

    init(runtime: RuntimeSettings, storage: URL, output: URL) {
        studio = Studio(storage: storage.appendingPathComponent("politique", isDirectory: true))
        studio.configure(runtime)
        trace = FeedbackTrace(output: output, relativeOutput: "politique", size: "760x530")
    }

    func run() async -> FeedbackRun {
        do {
            try trace.setup()
            try await scenario()
        } catch {
            trace.recordPreparationError(error)
        }
        return trace.result(scenario: "workflow.politique")
    }

    private func scenario() async throws {
        try await wait("l’analyse du premier workflow") { !self.studio.analyzing }
        guard let first = studio.selectedFile else { throw StudioError("Premier workflow absent.") }
        try await configure(first)

        let secondURL = studio.storage.appendingPathComponent("relecture.js")
        let secondSource = """
        export const meta = { name: "Organiser une relecture", description: "Workflow de test indépendant" };
        return "relecture";
        """
        try Data(secondSource.utf8).write(to: secondURL)
        let second = WorkflowFile(path: secondURL.path, title: "Organiser une relecture")
        studio.library.files.append(second)
        studio.select(second)
        try await wait("l’analyse du second workflow") { !self.studio.analyzing }
        try await verifyIsolation(first: first, second: second)
    }

    private func configure(_ file: WorkflowFile) async throws {
        let host = FeedbackHost(content: LaunchSheet(studio: studio, file: file, configureOnly: true), size: size)
        defer { host.close() }
        try await trace.record("sélectionner-modèle", expecting: "Le catalogue de test permet de cocher un modèle", host: host) {
            try await host.click("workflow.model.\(modelID)")
            return "Modèle sélectionné dans la liste."
        }
        try await trace.record("mémoriser-politique", expecting: "Le premier workflow enregistre sa sélection en gardant la simulation", host: host) {
            try await host.click("workflow.setup.submit")
            try await wait("la sauvegarde de la politique") { self.studio.selectedFile?.launch != nil }
            guard studio.selectedFile?.launch?.rules[.claude]?.models == [modelID],
                  studio.selectedFile?.launch?.harness == .fake else {
                throw StudioError("Le modèle ou le harnais de lancement enregistré diffère du choix attendu.")
            }
            return "Le modèle choisi est associé au premier workflow. La simulation reste active."
        }
    }

    private func verifyIsolation(first: WorkflowFile, second: WorkflowFile) async throws {
        let host = FeedbackHost(content: LaunchSheet(studio: studio, file: second, configureOnly: true), size: size)
        defer { host.close() }
        try await trace.record("isoler-second-workflow", expecting: "Le second workflow conserve sa politique sans reprendre le modèle du premier", host: host) {
            try await wait("le catalogue dans le second workflow") { host.isEnabled("workflow.model.\(self.modelID)") }
            try await host.click("workflow.setup.submit")
            try await wait("la sauvegarde du second workflow") { self.studio.selectedFile?.launch != nil }
            let firstPolicy = studio.library.files.first { $0.id == first.id }?.launch
            guard studio.selectedFile?.id == second.id,
                  studio.selectedFile?.launch?.rules.isEmpty == true,
                  firstPolicy?.rules[.claude]?.models == [modelID] else {
                throw StudioError("Les deux workflows ne conservent pas des sélections indépendantes.")
            }
            return "Le catalogue est visible dans les deux cas. Seul le premier workflow autorise le modèle."
        }
    }
}

@MainActor
private func verifyBuilderModel(runtime: RuntimeSettings, storage: URL, output: URL) async -> FeedbackRun {
    let trace = FeedbackTrace(output: output, relativeOutput: "modele-builder", size: "380x308")
    let studio = Studio(storage: storage.appendingPathComponent("modele-builder", isDirectory: true))
    studio.configure(runtime)
    studio.showBuilder(usingCurrentScript: true)
    studio.builder.chooseModel(BuilderModel(harness: .claude, model: "dw-fast"))
    let initialConversation = studio.builder.selectedID
    let host = FeedbackHost(content: BuilderModelChooser(studio: studio), size: CGSize(width: 380, height: 308))
    defer { host.close() }
    do {
        try trace.setup()
        try await trace.record("choisir-modele", expecting: "Le sélecteur associe le modèle choisi à la conversation", host: host) {
            try await host.click("builder.model.option.dw-balanced")
            try await wait("la sélection du modèle") { studio.builder.modelChoice.model == "dw-balanced" }
            guard studio.builder.modelChoice.harness == .claude else {
                throw StudioError("Le choix du modèle n’a pas conservé son harnais.")
            }
            return "Le contrôle du catalogue a sélectionné dw-balanced sur Claude Code."
        }
        try await trace.record("retrouver-modele", expecting: "Le choix d’une conversation sans échange reste propre à cette conversation", host: host) {
            studio.builder.create(runtime: studio.runtime)
            guard studio.builder.modelChoice.harness == .fake else {
                throw StudioError("Le choix du premier échange s’est propagé à l’autre conversation.")
            }
            studio.builder.select(initialConversation, runtime: studio.runtime)
            guard studio.builder.modelChoice.model == "dw-balanced" else {
                throw StudioError("La conversation a perdu son modèle.")
            }
            return "La nouvelle conversation utilise Simulation. L’ancienne conserve dw-balanced."
        }
    } catch {
        trace.recordPreparationError(error)
    }
    return trace.result(scenario: "builder.modele")
}

@MainActor
private func verifyLocalization(runtime: RuntimeSettings, storage: URL, output: URL, size: CGSize) async -> FeedbackRun {
    let resolution = "\(Int(size.width))x\(Int(size.height))"
    let trace = FeedbackTrace(output: output, relativeOutput: "\(resolution)/localization", size: resolution)
    let directory = storage.appendingPathComponent("localization-\(resolution)", isDirectory: true)
    let studio = Studio(storage: directory)
    studio.configure(runtime)
    studio.setLanguage(.fr)
    let host = FeedbackHost(content: StudioView(studio: studio).environment(\.accessibilityEnabled, true), size: size)
    defer { host.close() }
    do {
        try trace.setup()
        try await wait("l’exemple avant la bascule") { !studio.analyzing && studio.graph != nil }
        if let file = studio.selectedFile { studio.removeFromLibrary(file) }
        try await wait("l’accueil français") { host.containsAccessibilityText("Décris ce que tes agents doivent faire") }
        try await trace.record("langue-fr", expecting: "L’interface française et son bouton sont visibles", host: host) {
            guard studio.language == .fr, host.containsAccessibilityText("Décris ce que tes agents doivent faire"),
                  !host.rejectsMissingControl("language.toggle") else {
                throw StudioError("La langue française ou le bouton FR / EN est absent.")
            }
            return "fr · textes et bouton présents"
        }
        try await trace.record("bascule-en", expecting: "La bascule est immédiate et conserve les vues ouvertes", host: host) {
            try await host.click("language.toggle")
            try await wait("la langue anglaise") { studio.language == .en }
            try await host.refreshFrames()
            guard studio.languagePreference == .en, host.containsAccessibilityText("Describe what your agents should do"),
                  !host.containsAccessibilityText("Décris ce que tes agents doivent faire"),
                  !host.rejectsMissingControl("language.toggle") else {
                throw StudioError("La bascule anglaise n’a pas actualisé les textes de la vue.")
            }
            studio.setLanguage(.fr)
            studio.showConnections()
            try await wait("les réglages français") {
                host.window.attachedSheet != nil && host.containsAccessibilityText("Partagées entre tes workflows et le Builder.")
            }
            studio.toggleLanguage()
            try await wait("les réglages anglais") {
                host.containsAccessibilityText("Shared between your workflows and Builder.")
            }
            guard studio.language == .en else { throw StudioError("La feuille ouverte n’a pas changé de langue.") }
            return "en · vue et feuille ouverte actualisées"
        }
        let reopened = Studio(storage: directory)
        try await trace.record("langue-persistee", expecting: "Le choix anglais est relu dans Library.json", host: host) {
            guard reopened.languagePreference == .en && reopened.language == .en else {
                throw StudioError("La préférence anglaise n’a pas été persistée.")
            }
            return "en · préférence relue"
        }
    } catch {
        trace.recordPreparationError(error)
    }
    return trace.result(scenario: "interface.localization")
}

@main
@MainActor
struct Feedback {
    static func main() async {
        do {
            if try await run() == false { exit(1) }
        } catch {
            FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
            exit(1)
        }
    }

    private static func run() async throws -> Bool {
        let arguments = CommandLine.arguments
        guard arguments.count == 7 else { throw StudioError("Lance le parcours avec feedback.sh.") }
        let suite = arguments[6]
        func enabled(_ name: String) -> Bool { suite == "all" || suite == name }
        let runtime = RuntimeSettings(cli: arguments[1])
        let work = URL(fileURLWithPath: arguments[2], isDirectory: true)
        let output = URL(fileURLWithPath: arguments[3], isDirectory: true)
        let sizes: [CGSize]
        if arguments[4] == "all" {
            sizes = [CGSize(width: 940, height: 570), CGSize(width: 1200, height: 780)]
        } else {
            let dimensions = arguments[4].split(separator: "x")
            guard dimensions.count == 2, let width = Int(dimensions[0]), let height = Int(dimensions[1]),
                  width > 0, height > 0 else { throw StudioError("Dimensions de fenêtre invalides.") }
            sizes = [CGSize(width: width, height: height)]
        }

        _ = NSApplication.shared
        NSApplication.shared.setActivationPolicy(.prohibited)
        // Optional isolated integration. Never run it as part of the simulation suites.
        if suite == "codex-local" {
            return try await LocalCodexProof.run(runtime: runtime, storage: work, output: output, size: sizes[0], endpoint: arguments[5])
        }
        // Real accounts and real credits. Only ever on explicit request.
        if suite == "real" {
            return try await RealHarnessJourney.run(runtime: runtime, storage: work, output: output, size: sizes[0])
        }
        var runs: [FeedbackRun] = []
        let fixture = RuntimeSettings(cli: arguments[5])
        for size in sizes {
            if enabled("report") {
                runs.append(await verifyReport(runtime: runtime, storage: work, output: output, size: size))
            }
            if suite == "project" {
                runs.append(await verifyProject(runtime: runtime, storage: work, output: output, size: size))
            }
            if enabled("library") {
                runs.append(await verifyLibrary(runtime: runtime, storage: work, output: output, size: size))
            }
            if enabled("harnesses") {
                runs.append(await verifyHarnesses(runtime: runtime, storage: work, output: output, size: size))
            }
            if enabled("accessibility") {
                runs.append(await verifyAccessibility(runtime: fixture, storage: work, output: output, size: size))
            }
            if enabled("navigation") {
                runs.append(await verifyLocalization(runtime: fixture, storage: work, output: output, size: size))
                runs.append(await verifyNavigation(runtime: fixture, storage: work, output: output, size: size))
            }
            if enabled("documents") {
                runs.append(await verifyDocuments(runtime: runtime, storage: work, output: output, size: size))
            }
            if enabled("builder") {
                let scenario = IterationScenario(runtime: runtime, storage: work, output: output, size: size)
                runs.append(await scenario.run())
                runs.append(await verifyCreation(runtime: runtime, storage: work, output: output, size: size))
                runs.append(await multiQuestions(runtime: runtime, storage: work, output: output, size: size))
                runs.append(await resumeComposer(runtime: runtime, storage: work, output: output, size: size))
                runs.append(await recover(runtime: runtime, storage: work, output: output, size: size))
                runs.append(await builderFolder(runtime: runtime, storage: work, output: output, size: size))
            }
            if enabled("inspector") {
                runs.append(await verifyInspector(runtime: runtime, storage: work, output: output, size: size))
            }
            if enabled("script") {
                runs.append(await verifyScript(runtime: runtime, storage: work, output: output, size: size))
            }
            if enabled("graph") {
                runs.append(await verifyGraph(runtime: runtime, storage: work, output: output, size: size))
            }
            if suite == "runtime-errors" {
                runs.append(await verifyRuntimeErrors(runtime: runtime, storage: work, output: output, size: size))
            }
            if suite == "history-volume" {
                runs.append(await verifyHistoryVolume(runtime: runtime, storage: work, output: output, size: size))
            }
            if enabled("history") {
                runs.append(await verifyHistory(runtime: runtime, storage: work, output: output, size: size))
            }
            if enabled("models") {
                runs.append(await verifyConnections(runtime: fixture, storage: work, output: output, size: size))
            }
            if enabled("execution") {
                runs.append(await verifyExecution(runtime: fixture, storage: work, output: output, size: size))
                for action in LiveScenario.allCases {
                    runs.append(await verifyLiveWorkflow(runtime: runtime, storage: work, output: output, size: size, action: action))
                }
            }
            if enabled("execution") || enabled("arguments") {
                runs.append(await verifyArguments(runtime: runtime, storage: work, output: output, size: size))
            }
        }
        if enabled("script") {
            runs.append(await verifyScriptPreview(output: output))
        }
        if enabled("graph") {
            runs.append(await verifyGraphNavigation(runtime: runtime, storage: work, output: output))
            runs.append(await verifyWideGraph(runtime: runtime, storage: work, output: output))
            runs.append(await verifyAgentRouting(runtime: runtime, storage: work, output: output))
        }
        if enabled("execution") || enabled("arguments") {
            runs.append(await verifyLaunchRecovery(runtime: fixture, storage: work, output: output))
        }
        if enabled("models") {
            let policy = WorkflowPolicyScenario(runtime: fixture, storage: work, output: output)
            runs.append(await policy.run())
            runs.append(await verifyBuilderModel(runtime: fixture, storage: work, output: output))
            runs.append(await verifyBuilderSessions(runtime: fixture, storage: work, output: output))
            runs.append(await verifyProfileJourneys(runtime: fixture, storage: work, output: output))
            runs.append(await verifyCatalogRecovery(runtime: fixture, storage: work, output: output))
        }
        guard !runs.isEmpty else { throw StudioError("Groupe de scénarios inconnu. Consulte feedback.sh --help.") }
        let passed = runs.allSatisfy(\.passed)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let url = output.appendingPathComponent("feedback.json")
        try encoder.encode(FeedbackReport(passed: passed, runs: runs)).write(to: url, options: .atomic)
        print(url.path)
        return passed
    }
}
