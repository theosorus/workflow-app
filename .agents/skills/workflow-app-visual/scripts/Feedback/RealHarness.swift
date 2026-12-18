import AppKit
import SwiftUI
#if STUDIO_TEST_HOST
@testable import WorkflowStudio
#endif

/// The whole journey with real harnesses, from a sentence to a result. It uses
/// the accounts configured on this Mac and is never part of another suite.
@MainActor
enum RealHarnessJourney {
    static func run(runtime: RuntimeSettings, storage: URL, output: URL, size: CGSize) async throws -> Bool {
        let environment = ProcessInfo.processInfo.environment
        guard let request = environment["DW_REAL_REQUEST"], let project = environment["DW_REAL_PROJECT"],
              let author = environment["DW_REAL_BUILDER"].flatMap(Harness.init(scriptID:)) else {
            throw StudioError("Indique DW_REAL_REQUEST, DW_REAL_PROJECT et DW_REAL_BUILDER.")
        }
        let model = environment["DW_REAL_MODEL"]
        let trace = FeedbackTrace(output: output, relativeOutput: "reel", size: "\(Int(size.width))x\(Int(size.height))")
        let studio = Studio(storage: storage.appendingPathComponent("reel", isDirectory: true))
        studio.configure(runtime)
        let host = FeedbackHost(studio: studio, size: size)
        defer { host.close() }

        func patiently(_ step: String, seconds: Double = 170, _ condition: () -> Bool) async throws {
            let deadline = SuspendingClock().now.advanced(by: .seconds(seconds))
            while !condition() {
                guard SuspendingClock().now < deadline else { throw StudioError("Délai dépassé pour \(step).") }
                try await Task.sleep(for: .milliseconds(150))
            }
        }

        do {
            try trace.setup()
            try await wait("l’exemple") { !studio.analyzing }
            try await trace.record("1-demande", expecting: "La demande part avec les harnais imposés par les boutons", host: host) {
                try await host.click("library.create")
                studio.builder.chooseModel(BuilderModel(harness: author, model: model))
                studio.builder.updateBrief(clarify: false)
                studio.builder.setDirectory(project)
                studio.builder.input = request
                // DW_REAL_HARNESSES=opencode,claude-code imposes them like the buttons do.
                for id in (environment["DW_REAL_HARNESSES"] ?? "").split(separator: ",") {
                    if let harness = Harness(scriptID: String(id)) { studio.builder.toggleHarness(harness) }
                }
                try await wait("la demande") { host.isEnabled("builder.send") }
                return "Imposés : " + (studio.builder.conversation.harnesses ?? []).map(\.title).joined(separator: ", ")
            }
            try await trace.record("2-attente", expecting: "Le Builder montre qui travaille et depuis quand", host: host) {
                try await host.click("builder.send")
                try await patiently("le début de la réponse", seconds: 60) { studio.builder.busy }
                try await Task.sleep(for: .seconds(4))
                return studio.builder.progress ?? "En préparation"
            }
            try await trace.record("3-proposition", expecting: "Chaque agent porte le harnais demandé", host: host) {
                try await patiently("la proposition") { !studio.builder.busy && !studio.builder.analyzing }
                guard let graph = studio.builder.graph else {
                    throw StudioError(studio.builder.error ?? studio.builder.graphError ?? "Aucune proposition.")
                }
                let consulted = studio.builder.conversation.messages.last?.consulted ?? []
                return "Structure explorée : \(consulted.joined(separator: ", ")). "
                    + graph.flattened.compactMap { node in node.agent.map { "\(node.title) → \($0.executor ?? "défaut")" } }.joined(separator: " ; ")
            }
            try await trace.record("4-workflow", expecting: "Le workflow créé est prêt à lancer avec ses harnais", host: host) {
                try await host.click("builder.create")
                try await wait("le workflow") { studio.area == .workflow && !studio.analyzing }
                guard let launch = studio.selectedFile?.launch, launch.harness.isReal else { throw StudioError("Le workflow est resté en simulation.") }
                return "Défaut \(launch.harness.title), autorisés " + launch.rules.keys.map(\.title).sorted().joined(separator: ", ")
            }
            try await trace.record("5-lancement", expecting: "La feuille de lancement liste les harnais, sans choix bloquant", host: host) {
                try await host.click("workflow.launch")
                try await wait("la feuille") { studio.runSetup }
                return "Dossier proposé : \(studio.selectedFile?.launch?.directory ?? "")"
            }
            try await trace.record("6-tableau", expecting: "Les agents réels apparaissent sur le tableau", host: host) {
                studio.runSetup = false
                guard var options = studio.selectedFile?.launch else { throw StudioError("Réglages absents.") }
                options.directory = project
                if let model { options.rules[author]?.selectModel(model, selected: true) }
                try await wait("la fermeture de la feuille") { host.window.attachedSheet == nil }
                try studio.launch(options)
                try await patiently("le premier appel d’outil", seconds: 60) {
                    studio.liveRun?.agents.contains { !$0.steps.isEmpty } == true || !studio.running
                }
                return studio.liveRun?.agents.map { "\($0.call.label) · \($0.headline ?? "Démarre")" }.joined(separator: " ; ") ?? ""
            }
            try await trace.record("7-graphe", expecting: "Le graphe montre l’avancement sur les mêmes cartes", host: host) {
                studio.showTab(.graph)
                studio.inspectorOpen = false
                guard !studio.liveNodes.isEmpty else { throw StudioError("Aucun appel n’est relié au graphe.") }
                return "\(studio.liveNodes.count) cartes suivies."
            }
            try await trace.record("8-resultat", expecting: "Le résultat se lit à la fin", host: host) {
                try await patiently("la fin du workflow") { !studio.running }
                studio.showTab(.run)
                guard let run = studio.liveRun else { throw StudioError("Bilan absent.") }
                return "\(run.status), \(run.agents.map { "\($0.call.label) \($0.status)" }.joined(separator: " ; ")), \(run.output) jetons"
            }
            try await trace.record("9-agent", expecting: "Le déroulé d’un agent est lisible", host: host) {
                studio.liveAgentID = studio.liveRun?.agents.first?.id
                try await patiently("la réponse", seconds: 10) { !studio.loadingLiveResults }
                return "\(studio.liveRun?.agents.first?.steps.count ?? 0) étapes."
            }
            if let failed = studio.liveRun?.agents.filter({ $0.error != nil }), !failed.isEmpty,
               let other = environment["DW_REAL_FALLBACK"]?.split(separator: "/", maxSplits: 1).map(String.init), other.count == 2,
               let harness = Harness(scriptID: other[0]) {
                let finished = Set(studio.liveRun?.agents.filter { $0.status == "ok" }.map(\.call.label) ?? [])
                try await trace.record("9b-echec", expecting: "L’échec propose de changer de harnais", host: host) {
                    studio.liveAgentID = nil
                    try await wait("les exécutions récentes") { host.isEnabled("run.retry.\(harness.rawValue)") }
                    return failed.compactMap(\.error).first ?? ""
                }
                try await trace.record("9c-reprise", expecting: "La reprise est prête avec le nouveau harnais", host: host) {
                    try await host.click("run.retry.\(harness.rawValue)")
                    try await patiently("la feuille de reprise", seconds: 10) { studio.runSetup && studio.resumeRun != nil }
                    return studio.source.components(separatedBy: "\n").filter { $0.contains(harness.rawValue) }.joined(separator: " ").trimmed
                }
                try await trace.record("9d-termine", expecting: "Seuls les agents concernés repartent", host: host) {
                    guard let id = studio.resumeRun?.id, var options = studio.library.previousRuns?[id]?.options, let graph = studio.graph else {
                        throw StudioError("Reprise illisible.")
                    }
                    options.adopt(graph, profiles: studio.profiles)
                    options.rules[harness]?.selectModel(other[1], selected: true)
                    try studio.launch(options, trustReadOnly: studio.resumesFailedAgents)
                    try await patiently("la fin de la reprise") { !studio.running }
                    guard let run = studio.liveRun, run.status == "completed" else { throw StudioError(studio.liveRun?.error ?? "Reprise incomplète.") }
                    let reused = run.agents.filter { $0.status == "cached" }.map(\.call.label)
                    return "Réutilisés : \(reused.joined(separator: ", ")) sur \(finished.sorted().joined(separator: ", "))"
                }
            }
            try await trace.record("10-accueil", expecting: "Le tableau range le workflow selon son résultat", host: host) {
                studio.showLibrary()
                try await wait("les exécutions récentes") { !studio.recentRuns.isEmpty }
                return studio.boardEntries.map { "\($0.title) : \($0.status)" }.joined(separator: " ; ")
            }
        } catch { trace.recordPreparationError(error) }
        let result = trace.result(scenario: "reel")
        for step in result.steps { print(step.passed ? "OK  " : "FAIL", step.id, "|", step.observed) }
        return result.passed
    }
}
