import AppKit
import SwiftUI
#if STUDIO_TEST_HOST
@testable import WorkflowStudio
#endif

/// From a harness named in a sentence to the cards, the launch and the run.
@MainActor
func verifyHarnesses(runtime: RuntimeSettings, storage: URL, output: URL, size: CGSize) async -> FeedbackRun {
    let resolution = "\(Int(size.width))x\(Int(size.height))"
    let name = "harnais-" + resolution
    let trace = FeedbackTrace(output: output, relativeOutput: name, size: resolution)
    let studio = Studio(storage: storage.appendingPathComponent(name, isDirectory: true))
    studio.configure(runtime)
    let host = FeedbackHost(content: ExecutionSurface(studio: studio), size: size)
    defer { host.close() }
    func executors(_ graph: WorkflowGraph?) -> [String] { graph?.flattened.compactMap { $0.agent?.executor } ?? [] }

    do {
        try trace.setup()
        try await wait("l’exemple") { !studio.analyzing }
        let request = "Audite le README puis vérifie les tests."
        try await trace.record("01-imposer", expecting: "Un clic sur un logo impose le harnais sans toucher au texte", host: host) {
            try await host.click("library.create")
            studio.builder.updateBrief(clarify: false)
            studio.builder.input = request
            try await host.click("builder.request.codex")
            try await host.click("builder.request.claude-code")
            try await host.click("builder.request.opencode")
            try await host.click("builder.request.opencode")
            guard studio.builder.conversation.harnesses == [.codex, .claude], studio.builder.input == request else {
                throw StudioError("Choix \(studio.builder.conversation.harnesses ?? []), texte « \(studio.builder.input) ».")
            }
            return "Codex et Claude Code imposés, OpenCode retiré, texte inchangé."
        }
        try await trace.record("02-proposer", expecting: "La proposition n’utilise que les harnais imposés", host: host) {
            try await host.click("builder.send")
            try await wait("la proposition") { !studio.builder.busy && !studio.builder.analyzing && studio.builder.graph != nil }
            let found = executors(studio.builder.graph)
            guard Set(found) == ["claude-code", "codex"],
                  studio.builder.conversation.messages.first?.harnesses == [.codex, .claude],
                  studio.builder.conversation.messages.first?.content == request else {
                throw StudioError("Harnais obtenus : \(found)")
            }
            return found.joined(separator: ", ")
        }
        try await trace.record("03-creer", expecting: "Le workflow créé reste en simulation et propose de passer en réel", host: host) {
            try await host.click("builder.create")
            try await wait("le workflow") { studio.area == .workflow && !studio.analyzing }
            guard let file = studio.selectedFile, Set(studio.harnesses(of: file)) == [.claude, .codex] else { throw StudioError("Harnais de la carte incorrects.") }
            try await host.click("workflow.launch")
            try await wait("le passage en réel") { host.isEnabled("workflow.setup.real") && !host.isEnabled("workflow.setup.simulate") }
            return "Aucun lancement réel sans un clic explicite."
        }
        try await trace.record("04-simuler", expecting: "Les harnais du script suffisent au lancement réel, qui peut encore être simulé", host: host) {
            try await host.click("workflow.setup.real")
            try await wait("les harnais du script") { host.isEnabled("workflow.setup.simulate") && !host.isEnabled("workflow.setup.recover") }
            try await host.click("workflow.setup.simulate")
            try await wait("la simulation") { studio.visibleRun != nil && !studio.running }
            guard let run = studio.visibleRun, run.status == "completed", Set(run.harnesses) == [.claude, .codex],
                  studio.liveNodes.count == run.agents.count else {
                throw StudioError(studio.visibleRun?.error ?? "Les appels ne sont pas reliés à leurs cartes.")
            }
            guard studio.selectedFile?.launch?.harness.isReal == true,
                  studio.selectedFile?.launch?.rules.values.allSatisfy(\.automatic) == true else {
                throw StudioError("Le choix réel n’est pas mémorisé ou impose un modèle.")
            }
            return "\(run.agents.count) appels reliés au graphe, aucun modèle à cocher."
        }
        try await trace.record("05-confier", expecting: "Changer le harnais d’une carte modifie le script et autorise ce harnais", host: host) {
            studio.showTab(.graph)
            guard let node = studio.graph?.flattened.first(where: { $0.agent?.executor == "codex" }) else { throw StudioError("Agent Codex absent.") }
            studio.route(node, to: .opencode)
            try await wait("la nouvelle analyse") { !studio.analyzing && executors(studio.graph).contains("opencode") }
            guard !executors(studio.graph).contains("codex"), studio.agentDrafts.isEmpty, studio.liveNodes.isEmpty,
                  studio.selectedFile?.launch?.rules[.opencode] != nil else { throw StudioError("Script, suivi ou autorisation incohérents.") }
            return "Le suivi de l’ancien script disparaît des cartes."
        }
        try await trace.record("06-tableau", expecting: "La carte du tableau montre les harnais et la dernière simulation", host: host) {
            guard studio.save() else { throw StudioError(studio.notice ?? "Script non enregistré.") }
            try await host.click("sidebar.library")
            try await wait("la carte à jour") {
                studio.boardEntries.contains { $0.column == .ready && Set($0.harnesses) == [.claude, .opencode] && $0.status == "Simulation réussie" }
            }
            return "Claude Code et OpenCode, prêt à lancer."
        }
    } catch { trace.recordPreparationError(error) }
    return trace.result(scenario: "workflow.harnais")
}
