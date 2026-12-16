import AppKit
import SwiftUI
#if STUDIO_TEST_HOST
@testable import WorkflowStudio
#endif

@MainActor
func verifyHistory(runtime: RuntimeSettings, storage: URL, output: URL, size: CGSize) async -> FeedbackRun {
    let resolution = "\(Int(size.width))x\(Int(size.height))"
    let name = "historique-\(resolution)"
    let trace = FeedbackTrace(output: output, relativeOutput: name, size: resolution)
    let root = storage.appendingPathComponent(name, isDirectory: true)
    let first = Studio(storage: root)
    first.configure(runtime)
    do {
        try trace.setup()
        try await wait("l’analyse du premier script") { !first.analyzing }
        let file = root.appendingPathComponent("projet.js")
        let source = """
        export const meta = {name:"Équipe Zéphyr", description:"Simulation du projet"};
        const info = await agent("Donne le statut du projet", {label:"Préparer le bilan"});
        return {info, equipe:"Zéphyr"};
        """
        try Data(source.utf8).write(to: file)
        let example = WorkflowFile(path: file.path, title: "Équipe Zéphyr")
        first.library.files.append(example)
        first.select(example)
        try await wait("l’analyse du projet") { !first.analyzing }
        try first.launch(LaunchOptions(directory: root.path))
        try await wait("l’enregistrement du premier bilan") { !first.running }
        guard let success = first.liveRun?.id, let result = first.liveRun?.result, result.contains("Zéphyr") else {
            throw StudioError("Bilan du projet absent.")
        }
        guard let other = first.library.files.first(where: { $0.path != file.path }) else {
            throw StudioError("Le deuxième script est introuvable.")
        }
        first.select(other)
        first.edit("""
            export const meta = {name:"Contrôle des pièces", description:"Vérifier les pièces jointes"};
            await agent("Vérifie les entrées.", {label:"Repérer les fichiers"});
            throw new Error("La pièce jointe est absente.");
            """)
        try await wait("l’analyse du contrôle") { !first.analyzing }
        try first.launch(LaunchOptions(directory: root.path))
        try await wait("l’enregistrement de l’échec") { !first.running }
        guard let failure = first.liveRun?.id, first.liveRun?.status == "failed" else {
            throw StudioError("Échec de test manquant.")
        }
        let studio = Studio(storage: root)
        let board = NSPasteboard.withUniqueName()
        let host = FeedbackHost(content: StudioView(studio: studio).environment(\.resultPasteboard, board.name.rawValue), size: size)
        defer {
            host.close()
            board.releaseGlobally()
        }
        try await trace.record("ouvrir-historique", expecting: "Le dernier échec est détaillé dès l’ouverture après redémarrage", host: host) {
            try await host.click("navigation.history")
            try await wait("la dernière erreur") {
                studio.inspection?.runId == failure && host.isEnabled("history.resume") && !studio.loadingHistory
            }
            guard studio.historyBrowser.receipt?.error?.contains("pièce jointe") == true,
                  !host.isEnabled("history.copy-result") else {
                throw StudioError("Le bilan local ne restitue pas l’erreur du script.")
            }
            return "L’erreur et le bouton Reprendre sont visibles."
        }
        try await trace.record("rechercher", expecting: "La recherche sans accents sélectionne uniquement le projet correspondant", host: host) {
            try await host.enterText("zephyr", into: "history.search")
            try await wait("le résultat sans accents") {
                studio.inspection?.runId == success && host.rejectsMissingControl("history.row." + failure)
                    && host.isEnabled("history.copy-result")
            }
            try await host.click("history.copy-result")
            try await wait("la copie du bilan enregistré") { board.string(forType: .string) == result }
            return "Le résultat copié est identique à celui du premier lancement."
        }
        try await trace.record("consulter-reponse", expecting: "Le journal permet d’ouvrir et copier une réponse individuelle", host: host) {
            guard let entry = studio.inspection?.replayEntries.first, let response = entry.value?.formatted else {
                throw StudioError("Réponse de l’agent absente.")
            }
            try await host.click("history.agent." + entry.id)
            try await wait("le bouton de copie de l’agent") {
                guard let control = try? host.control("history.copy-agent." + entry.id) else { return false }
                return control.isEnabled && control.frame.maxY < size.height
            }
            try await host.click("history.copy-agent." + entry.id)
            try await wait("la copie de la réponse du journal") { board.string(forType: .string) == response }
            return "La réponse de l’agent peut être copiée indépendamment du bilan."
        }
        try await trace.record("filtrer", expecting: "Une recherche incompatible ne laisse aucun détail périmé", host: host) {
            try host.choose("À vérifier", inMenuContaining: "Simulations")
            try await wait("le filtre vide") {
                host.isEnabled("history.reset") && !host.isEnabled("history.copy-result") && !host.isEnabled("history.resume")
            }
            return "L’ancienne sélection n’est plus proposée et les filtres peuvent être effacés."
        }
        try await trace.record("retablir", expecting: "Réinitialiser puis sélectionner un autre résultat ne perd pas le bon journal", host: host) {
            try await host.click("history.reset")
            try await wait("le retour de la liste") { studio.history.allSatisfy { host.isEnabled("history.row." + $0.id) } }
            try await host.click("history.row." + failure)
            try await host.click("history.row." + success)
            try await wait("la dernière sélection") { studio.inspection?.runId == success && host.isEnabled("history.copy-result") }
            try await host.click("history.refresh")
            try await wait("la conservation du journal sélectionné") {
                !studio.loadingHistory && studio.inspection?.runId == success && host.isEnabled("history.resume")
            }
            return "Le rafraîchissement a conservé le bon bilan."
        }
    } catch { trace.recordPreparationError(error) }
    return trace.result(scenario: "workflow.historique")
}
