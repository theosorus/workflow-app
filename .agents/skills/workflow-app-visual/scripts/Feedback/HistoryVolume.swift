import AppKit
import SwiftUI
#if STUDIO_TEST_HOST
@testable import WorkflowStudio
#endif

// Heavy scenario, separate from the normal suite. All journals come from dw --simulate.
private struct VolumeIDs {
    let archive: String
    let failed: String
    let long: String
    let lyon: String
    let paris: String
    let corrupt: String
    let incomplete: String
}

private struct SimulatedID: Decodable {
    let runId: String
    let simulated: Bool
}

@MainActor
private func historySeed(_ runtime: RuntimeSettings, root: URL) async throws -> VolumeIDs {
    let studio = Studio(storage: root)
    studio.configure(runtime)
    try await wait("la préparation du Studio") { !studio.analyzing }
    func script(_ location: String, title: String, body: String) throws -> WorkflowFile {
        let url = root.appendingPathComponent(location).appendingPathComponent("revue.workflow.js")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let source = "export const meta = {name:\(JSONValue.literal(title)),description:'Hiérarchiser les revues.'};\n" + body
        try Data(source.utf8).write(to: url)
        return WorkflowFile(path: url.path, title: title)
    }
    func add(_ file: WorkflowFile, expected: String = "completed") async throws -> String {
        studio.library.files.append(file)
        studio.select(file)
        try await wait("le script \(file.title)") { !studio.analyzing }
        guard studio.graph != nil else { throw StudioError(studio.graphError ?? "Graphe absent.") }
        try studio.launch(LaunchOptions(directory: root.path))
        try await wait("la simulation de \(file.title)") { !studio.running }
        guard let run = studio.visibleRun, let id = run.id, run.status == expected else {
            throw StudioError(studio.visibleRun?.error ?? "Simulation absente pour \(file.title).")
        }
        return id
    }
    let archive = try await add(script("Zéphyr", title: "Ancienne livraison Zéphyr", body:
        #"return await agent("Préparer la clôture.", {label:"Bilan archivé"});"#))
    let failed = try await add(script("Échec", title: "Import impossible", body:
        #"throw new Error("Le fichier du client manque.");"#), expected: "failed")

    let filler = try script("Routine", title: "Contrôle quotidien", body:
        #"return await agent("Contrôler le projet.", {label:"État des tâches"});"#)
    let client = studio.runtime
    let arguments = ["run", filler.path, "--cwd", root.path, "--journal-dir", studio.journal.path, "--simulate"]
    @Sendable func runCLI() async throws -> String {
        let output = try await client.json(SimulatedID.self, arguments)
        guard output.simulated else { throw StudioError("La préparation doit rester en simulation.") }
        return output.runId
    }
    for _ in 0..<20 {
        async let one = runCLI()
        async let two = runCLI()
        async let three = runCLI()
        async let four = runCLI()
        _ = try await (one, two, three, four)
    }
    // A malformed final record is recoverable. A malformed record in the middle is not.
    let incomplete = try await runCLI()
    let corrupt = try await runCLI()
    for (id, records) in [(incomplete, "{incomplet}\n"), (corrupt, "{incomplet}\n{suite}\n")] {
        try Data(records.utf8).write(to: studio.journal.appendingPathComponent(id).appendingPathComponent("journal.jsonl"))
    }
    let long = try await add(script("Rapports", title: "Rapport annuel détaillé", body: """
        for (let index = 1; index <= 104; index++) {
          await agent("Relire le dossier " + index, {label:"Vérification du dossier " + index});
        }
        await agent("Relire le dernier dossier.", {
          label:"Vérification du dossier 105",
          schema:{type:"object", required:["analyse"], properties:{
            analyse:{type:"string", const:"Élément vérifié sans anomalie. ".repeat(400) + "Fin de l’analyse"}
          }}
        });
        return "Rapport général\\n" + "Étape terminée sans anomalie.\\n".repeat(2000) + "Fin du rapport";
        """))
    let lyon = try await add(script("Lyon", title: "Revue hebdomadaire", body:
        #"return await agent("Donne le statut.", {label:"Équipe de Lyon"});"#))
    let paris = try await add(script("Paris", title: "Revue hebdomadaire", body:
        #"return await agent("Donne le statut.", {label:"Équipe de Paris"});"#))
    return VolumeIDs(archive: archive, failed: failed, long: long, lyon: lyon, paris: paris, corrupt: corrupt, incomplete: incomplete)
}

@MainActor
func verifyHistoryVolume(runtime: RuntimeSettings, storage: URL, output: URL, size: CGSize) async -> FeedbackRun {
    let resolution = "\(Int(size.width))x\(Int(size.height))"
    let name = "volume-" + resolution
    let trace = FeedbackTrace(output: output, relativeOutput: name, size: resolution)
    let root = storage.appendingPathComponent(name, isDirectory: true)
    do {
        try trace.setup()
        let ids = try await historySeed(runtime, root: root)
        let studio = Studio(storage: root)
        let board = NSPasteboard.withUniqueName()
        let host = FeedbackHost(content: ExecutionSurface(studio: studio).environment(\.resultPasteboard, board.name.rawValue), size: size)
        defer {
            host.close()
            board.releaseGlobally()
        }
        try await trace.record("01-homonymes", expecting: "Afficher les 40 derniers journaux et distinguer les homonymes", host: host) {
            try await host.click("navigation.history")
            try await wait("la première page") {
                !studio.loadingHistory && studio.inspection?.runId == ids.paris && host.isEnabled("history.resume")
            }
            guard studio.history.count == 40 && studio.historyBrowser.hasMore else {
                throw StudioError("La première page ne compte pas 40 journaux.")
            }
            return "40 entrées affichées. Les deux dernières exécutions portent le même titre."
        }

        try await trace.record("02-pagination", expecting: "Charger quarante entrées supplémentaires sans écarter la sélection", host: host) {
            try await host.click("history.more")
            try await wait("la deuxième page") {
                !studio.loadingHistory && studio.history.count == 80 && studio.inspection?.runId == ids.paris
            }
            guard studio.historyBrowser.hasMore, host.isEnabled("history.project." + ids.paris),
                  host.isEnabled("history.project." + ids.lyon), studio.historyBrowser.receipt?.result?.contains("Paris") == true else {
                throw StudioError("Les deux projets ou le bilan choisi ne sont plus identifiables.")
            }
            return "80 exécutions affichées et la sélection de Paris est conservée."
        }
        try await trace.record("03-clavier", expecting: "⌘F puis une flèche changent le journal sélectionné", host: host) {
            try host.window.key(3, "f", modifiers: .command)
            try await host.replaceFocusedText("Revue hebdomadaire")
            try await wait("le filtre du clavier") { host.isEnabled("history.clear") && host.rejectsMissingControl("history.row." + ids.long) }
            try host.window.key(125, "\u{f701}")
            try await wait("la sélection lyonnaise") { studio.inspection?.runId == ids.lyon }
            try host.window.key(126, "\u{f700}")
            try await wait("le retour à Paris") { studio.inspection?.runId == ids.paris }
            try host.window.key(125, "\u{f701}")
            try await wait("le projet de Lyon") { studio.inspection?.runId == ids.lyon }
            return "Les flèches sélectionnent successivement Lyon, Paris et Lyon."
        }
        try await trace.record("04-ancien", expecting: "La recherche sans accent retrouve la dernière page sans autre clic", host: host) {
            try await host.enterText("zephyr", into: "history.search")
            try await wait("l’archive et son bilan") {
                !studio.loadingHistory && studio.inspection?.runId == ids.archive && host.isEnabled("history.copy-result")
            }
            guard !studio.historyBrowser.hasMore, studio.history.count > 80 else { throw StudioError("Recherche partielle.") }
            return "Le bilan archivé est retrouvé parmi \(studio.history.count) journaux."
        }
        try await trace.record("05-long", expecting: "Copier le rapport entier même si son aperçu est raccourci", host: host) {
            try await host.enterText("annuel", into: "history.search")
            try await wait("le bilan annuel") {
                host.isEnabled("history.copy-result") && studio.inspection?.runId == ids.long && host.isEnabled("history.calls")
            }
            try await host.click("history.copy-result")
            let value = board.string(forType: .string) ?? ""
            guard value.count > 60_000, value.hasSuffix("Fin du rapport"), value == studio.historyBrowser.receipt?.result,
                  studio.inspection?.replayEntries.count == 105 else {
                throw StudioError("La copie a tronqué le résultat ou le journal est incomplet.")
            }
            return "Le texte intégral de \(value.count) caractères est copié. Les 105 appels sont accessibles en haut du bilan."
        }
        try await trace.record("06-appels", expecting: "Trouver le dernier des 105 appels sans traverser le rapport", host: host) {
            try await host.click("history.calls")
            try await host.enterText("verification du dossier 105", into: "history.calls.search")
            guard let entries = studio.inspection?.replayEntries, let last = entries.last else {
                throw StudioError("Journal sans appel.")
            }
            try await wait("l’appel unique") {
                host.isEnabled("history.agent." + last.id)
            }
            try await host.click("history.agent." + last.id)
            try await wait("la réponse de l’appel") { host.isEnabled("history.copy-agent." + last.id) }
            // Opening the call scrolls the list to it.
            try await host.refreshFrames()
            try await host.click("history.copy-agent." + last.id)
            let expected = last.value?.formatted
            do {
                try await wait("la copie de la réponse") { board.string(forType: .string) == expected }
            } catch {
                throw StudioError("La copie a choisi une autre réponse : \(board.string(forType: .string)?.prefix(80) ?? "rien").")
            }
            guard let response = board.string(forType: .string), response.count > 12_000, response.contains("Fin de l’analyse") else {
                throw StudioError("La copie a choisi une autre réponse.")
            }
            return "Recherche sans accent et copie vérifiée sur le dernier agent."
        }
        try await trace.record("07-retour-bilan", expecting: "Un filtre vide ne conserve aucune réponse obsolète", host: host) {
            try await host.enterText("introuvable", into: "history.calls.search")
            try await wait("l’absence de réponse") { host.isEnabled("history.calls.empty") }
            try await host.click("history.overview")
            try await wait("le retour au bilan") { host.isEnabled("history.copy-result") }
            return "Le retour au rapport est direct."
        }
        try await trace.record("08-journal", expecting: "Détecter une corruption et désactiver la reprise", host: host) {
            try await host.enterText(ids.corrupt, into: "history.search")
            try await wait("le diagnostic du journal") {
                studio.historySelection?.id == ids.corrupt && studio.historyBrowser.inspectionError != nil
            }
            guard !host.isEnabled("history.resume"), !host.isEnabled("history.copy-result") else {
                throw StudioError("Le journal illisible conserve des actions obsolètes.")
            }
            return "Le diagnostic du moteur est conservé. Il est impossible de reprendre un journal illisible."
        }
        try await trace.record("08-reessayer", expecting: "Redimensionner la fenêtre et réessayer la lecture conserve le bon journal", host: host) {
            let alternate = size.width < 1_100 ? CGSize(width: 1_200, height: 780) : CGSize(width: 940, height: 570)
            host.resize(to: alternate)
            try await host.click("history.diagnostic")
            try await wait("les détails techniques") { host.isEnabled("history.diagnostic.message") }
            let changed = try host.control("history.retry").frame
            host.resize(to: size)
            try await wait("le rétablissement du panneau") {
                guard let retry = try? host.control("history.retry") else { return false }
                return host.bounds.contains(retry.frame) && abs(changed.midX - retry.frame.midX) > 20
            }
            try await host.click("history.retry")
            try await wait("le début de la relecture") { studio.loadingHistory }
            try await wait("le deuxième diagnostic") {
                !studio.loadingHistory && studio.historySelection?.id == ids.corrupt && studio.historyBrowser.inspectionError != nil
            }
            return "La relecture n’a pas changé de journal."
        }
        try await trace.record("09-filtre", expecting: "Le filtre de contrôle regroupe les erreurs et les journaux incomplets", host: host) {
            try await host.click("history.clear")
            try host.choose("À vérifier", inMenuContaining: "Simulations")
            try await wait("les trois problèmes") {
                [ids.corrupt, ids.incomplete, ids.failed].allSatisfy { host.isEnabled("history.row." + $0) }
            }
            try await host.click("history.row." + ids.failed)
            try await wait("le bilan d’échec") {
                studio.inspection?.runId == ids.failed && studio.historyBrowser.receipt?.error?.contains("fichier du client") == true
            }
            return "L’échec archivé est distinct du journal illisible et de la dernière ligne incomplète."
        }
        try await trace.record("10-mode", expecting: "Un journal sans génération n’est pas classé dans les exécutions réelles", host: host) {
            try host.choose("Réelles", inMenuContaining: "Simulations")
            try await wait("la liste vide") { host.isEnabled("history.reset") && !host.isEnabled("history.resume") }
            guard host.rejectsMissingControl("history.row." + ids.incomplete) else {
                throw StudioError("Un journal sans mode figure parmi les exécutions réelles.")
            }
            return "La liste des exécutions réelles reste vide."
        }
        try await trace.record("11-projet", expecting: "Retrouver le bon workflow après une réinitialisation et un rafraîchissement", host: host) {
            try await host.click("history.reset")
            try await host.enterText("lyon", into: "history.search")
            try await wait("le projet lyonnais") { studio.inspection?.runId == ids.lyon && host.isEnabled("history.resume") }
            try await host.click("history.refresh")
            try await wait("le journal après rafraîchissement") {
                !studio.loadingHistory && studio.inspection?.runId == ids.lyon && host.isEnabled("history.resume")
            }
            return "Le projet lyonnais est resté sélectionné."
        }
        try await trace.record("12-reprise", expecting: "Reprendre le bon journal en simulation", host: host) {
            try await host.click("history.resume")
            try await wait("la reprise du bon fichier") { studio.resumeRun?.id == ids.lyon && host.isEnabled("workflow.setup.submit") }
            try await host.click("workflow.setup.submit")
            try await wait("le résultat réutilisé") { !studio.running && studio.visibleRun?.id == ids.lyon }
            guard let run = studio.visibleRun, run.harness == .fake, run.reused == 1, run.result?.contains("Lyon") == true else {
                throw StudioError("La reprise n’a pas réutilisé le bon journal en simulation.")
            }
            return "L’unique agent de Lyon a été réutilisé."
        }
        try await trace.record("13-generations", expecting: "Déplier l’historique des reprises par le centre de la ligne", host: host) {
            try await host.click("navigation.history")
            try await wait("le journal repris") {
                !studio.loadingHistory && studio.inspection?.runId == ids.lyon && host.isEnabled("history.generations")
            }
            try await host.click("history.generations")
            try await wait("le détail des générations") { host.isEnabled("history.generations.details") }
            return "Le déroulé est ouvert par clic sur la ligne entière."
        }
        try await trace.record("14-ouvrir", expecting: "Ouvrir le bon fichier sans atteindre le bas de la page", host: host) {
            try await host.click("history.open")
            try await wait("l’ouverture du workflow de Lyon") {
                !studio.inHistory && studio.selectedFile?.url.deletingLastPathComponent().lastPathComponent == "Lyon"
            }
            return "Le projet de Lyon est ouvert dans l’éditeur."
        }
    } catch { trace.recordPreparationError(error) }
    return trace.result(scenario: "workflow.volume")
}
