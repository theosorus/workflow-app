import AppKit
import SwiftUI
#if STUDIO_TEST_HOST
@testable import WorkflowStudio
#endif

/// Run the actual workflow maintained in the sibling project, copied so
/// neither its files nor its journals change during this walkthrough.
@MainActor
func verifyProject(runtime: RuntimeSettings, storage: URL, output: URL, size: CGSize) async -> FeedbackRun {
    let resolution = "\(Int(size.width))x\(Int(size.height))"
    let name = "amelioration-" + resolution
    let trace = FeedbackTrace(output: output, relativeOutput: name, size: resolution)
    let root = storage.appendingPathComponent(name, isDirectory: true)
    let studio = Studio(storage: root)
    studio.configure(runtime)
    let host = FeedbackHost(content: ExecutionSurface(studio: studio), size: size)
    defer { host.close() }
    let names: Set<String> = ["Comportement", "Régressions"]
    let args = #"{"focus":"Parcours utilisateur","revision":"studio","paths":["src/cli","tests"]}"#
    do {
        try trace.setup()
        let original = URL(fileURLWithPath: runtime.cli).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("workflows/runtime-improvement.workflow.js")
        let file = root.appendingPathComponent(original.lastPathComponent)
        let bytes = try Data(contentsOf: original)
        try bytes.write(to: file, options: .withoutOverwriting)
        try await trace.record("graphe", expecting: "Le graphe situe l’appel calculé dans la branche parallèle", host: host) {
            guard studio.openScripts([file]) else { throw StudioError(studio.notice ?? "Script indisponible.") }
            try await wait("l’analyse de l’audit") { !studio.analyzing }
            guard let nodes = studio.graph?.nodes,
                  let fork = nodes.first(where: { $0.kind == .parallel }), fork.children.count == 1,
                  fork.children.first?.children.first?.kind == .agent,
                  nodes.contains(where: { $0.kind == .condition }), !nodes.contains(where: { $0.kind == .agent }),
                  studio.liveRun == nil else { throw StudioError(studio.graphError ?? "La structure statique de l’audit est incorrecte.") }
            return "Un seul appel dans la branche répétée, puis une contre-revue conditionnelle."
        }
        try await trace.record("consigne", expecting: "La contre-revue présente les instructions sans exécuter le script", host: host) {
            guard let review = studio.graph?.flattened.first(where: { $0.kind == .agent && $0.title == "Contre-revue" }),
                  let parts = review.agent?.promptPreview, review.agent?.prompt?.text == nil else {
                throw StudioError("Les lignes de la consigne calculée ne sont pas accessibles.")
            }
            try await host.searchSteps("Contre-revue", expected: review, usingKeyboard: false)
            try await host.click("graph.index." + review.id)
            try await wait("l’aperçu de la contre-revue") { studio.nodeID == review.id && host.isEnabled("agent.prompt.preview") }
            let text = parts.map { part in
                switch part {
                case .text(let value): value
                case .expression(let span): "‹" + span.contents(in: studio.source) + "›"
                }
            }.joined()
            guard text.hasPrefix("‹context›\nVérifie les constats"), text.hasSuffix("‹JSON.stringify(findings)›"),
                  !studio.dirty, studio.liveRun == nil else { throw StudioError("Une ligne ou une expression a disparu de la consigne.") }
            return "La consigne conserve le contexte et les constats sous forme d’expressions."
        }
        try await trace.record("expression", expecting: "L’expression JavaScript reste accessible sur place", host: host) {
            try await host.click("agent.prompt.toggle")
            try await wait("l’expression de la contre-revue") { host.isEnabled("agent.prompt.expression") }
            guard !studio.dirty, Data(studio.source.utf8) == bytes else { throw StudioError("Le code a changé.") }
            return "Le tableau de lignes et son séparateur restent intacts."
        }
        try await trace.record("arguments", expecting: "Les paramètres structurés restent accessibles en JSON", host: host) {
            try await host.click("workflow.launch")
            try await wait("la saisie JSON") { host.isEnabled("workflow.setup.args") }
            guard let editor = host.editableText(labeled: "Arguments JSON"), host.window.makeFirstResponder(editor) else {
                throw StudioError("L’éditeur JSON n’est pas accessible.")
            }
            try await host.replaceFocusedText(args)
            try await wait("le contenu du champ JSON") { editor.string == args }
            return "Le périmètre et les chemins sont renseignés dans l’éditeur natif."
        }
        try await trace.record("simulation", expecting: "L’activité distingue les deux branches réellement exécutées", host: host) {
            try await host.click("workflow.setup.submit")
            try await wait("le résultat de l’audit simulé") { studio.visibleRun != nil && !studio.running }
            guard let run = studio.visibleRun, run.status == "completed", run.harness == .fake, run.agents.count == 2,
                  Set(run.agents.map(\.call.label)) == names, run.agents.allSatisfy({ $0.call.executor == "fake" }),
                  let result = run.result, result.contains("Parcours utilisateur"),
                  let decoded = try JSONSerialization.jsonObject(with: Data(result.utf8)) as? [String: Any],
                  decoded["recommendation"] is NSNull
            else { throw StudioError(studio.liveRun?.error ?? "Nombre d’appels, paramètres ou bilan incorrects.") }
            return "Deux branches simulées, aucune contre-revue en l’absence de constat."
        }
        guard let run = studio.visibleRun, let id = run.id else { throw StudioError("Aucun identifiant d’audit.") }
        try await trace.record("replier", expecting: "La liste des revues se replie avec les deux résultats sans changer les données", host: host) {
            try await wait("les deux rapports détaillés") {
                host.isEnabled("run.copy-result.fields") && host.isEnabled("run.copy-result.group.3")
            }
            try await host.click("run.copy-result.group.2")
            try await wait("le repli de la liste") { host.rejectsMissingControl("run.copy-result.group.3") }
            guard studio.visibleRun?.result == run.result else { throw StudioError("Le contenu a changé.") }
            return "Une seule ligne représente les deux revues."
        }
        try await trace.record("json", expecting: "Le JSON brut reste lisible à la demande", host: host) {
            try await host.click("run.copy-result.toggle")
            try await wait("la vue brute") { host.isEnabled("run.copy-result.text") && !host.isEnabled("run.copy-result.fields") }
            return "Le résultat complet est accessible."
        }
        try await trace.record("lecture", expecting: "Le bouton Lecture restaure la liste des champs", host: host) {
            try await host.click("run.copy-result.toggle")
            try await wait("les champs") { host.isEnabled("run.copy-result.fields") && !host.isEnabled("run.copy-result.text") }
            return "Les sections du bilan sont de nouveau visibles."
        }
        for agent in run.agents {
            try await trace.record(agent.call.label, expecting: "La réponse de l’appel nommé reste consultable", host: host) {
                try await host.click("run.agent." + agent.id)
                try await wait("la réponse de l’audit") {
                    studio.liveAgentID == agent.id && studio.liveRun?.agent(agent.id)?.result?.contains("findings") == true
                }
                return "Le détail de « \(agent.call.label) » est associé à son appel."
            }
        }
        try await trace.record("historique", expecting: "Le journal contient les deux réponses de l’audit", host: host) {
            try await host.click("navigation.history")
            try await wait("le journal de l’audit") { studio.history.first?.id == id && !studio.loadingHistory }
            try await host.click("history.row." + id)
            try await wait("le détail de l’audit") { studio.inspection?.runId == id }
            try await wait("le résultat structuré du bilan enregistré") { host.isEnabled("history.copy-result.fields") }
            guard let inspection = studio.inspection, inspection.replayEntries.count == 2,
                  Set(inspection.replayEntries.map(\.label)) == names else { throw StudioError("Journal incomplet.") }
            return "Les deux appels figurent dans le journal, sans branche fictive."
        }
        try await trace.record("reprise", expecting: "La reprise retrouve les arguments et les deux résultats en cache", host: host) {
            try await host.click("history.resume")
            try await wait("le formulaire de reprise") { studio.resumeRun?.id == id && host.isEnabled("workflow.setup.submit") }
            try await host.click("workflow.setup.submit")
            try await wait("la nouvelle exécution") { studio.visibleRun?.executionID != run.executionID && !studio.running }
            guard let replay = studio.visibleRun, replay.id == id, replay.result == run.result,
                  replay.status == "completed", replay.reused == 2, replay.agents.count == 2,
                  try Data(contentsOf: file) == bytes, try Data(contentsOf: original) == bytes
            else { throw StudioError("Le bilan, le cache ou le script diffère après la reprise.") }
            return "Même bilan et même journal, deux résultats en cache, fichiers intacts."
        }
    } catch { trace.recordPreparationError(error) }
    return trace.result(scenario: "workflow.amelioration")
}
