import AppKit
import SwiftUI
#if STUDIO_TEST_HOST
@testable import WorkflowStudio
#endif

// Keep modal content in the transparent test window so no native sheet appears on the user's desktop.
@MainActor
struct ExecutionSurface: View {
    let studio: Studio

    var body: some View {
        if let file = studio.selectedFile, studio.runSetup || studio.workflowSettingsOpen {
            LaunchSheet(studio: studio, file: file, resume: studio.resumeRun, configureOnly: studio.workflowSettingsOpen)
        } else {
            StudioView(studio: studio)
        }
    }
}

@MainActor
func verifyExecution(runtime: RuntimeSettings, storage: URL, output: URL, size: CGSize) async -> FeedbackRun {
    let resolution = "\(Int(size.width))x\(Int(size.height))"
    let name = "execution-\(resolution)"
    let trace = FeedbackTrace(output: output, relativeOutput: name, size: resolution)
    let studio = Studio(storage: storage.appendingPathComponent(name, isDirectory: true))
    studio.configure(runtime)
    do {
        try trace.setup()
        try await wait("l’analyse du workflow à exécuter") { !studio.analyzing }
        guard let file = studio.selectedFile, studio.graph != nil else {
            throw StudioError(studio.graphError ?? "Workflow à simuler absent.")
        }
        var provider = HarnessProvider()
        provider.name = "Connexion de démonstration"
        provider.baseURL = "http://127.0.0.1:1234/v1"
        studio.profiles[.codex].providers = [provider]
        var options = LaunchOptions(directory: studio.storage.path)
        options.rules[.codex] = WorkflowHarness(providerID: provider.id, models: ["dw-fast"], defaultModel: "dw-fast")
        options.args = #"{"sujet":"Bilan du projet"}"#
        options.budget = "500"
        try studio.rememberLaunch(options)

        do {
            let host = FeedbackHost(content: ExecutionSurface(studio: studio), size: size)
            defer { host.close() }
            try await trace.record("regler-modele", expecting: "Le workflow autorise les deux modèles choisis et utilise Codex au lancement", host: host) {
                try await host.click("library.file.\(file.id)")
                try await host.click("workflow.settings")
                try await host.click("workflow.harness.codex")
                let key = ModelCatalog.Key(harness: .codex, providerID: provider.id, revision: studio.profiles.revision, runtime: studio.library.settings)
                try await wait("le catalogue de démonstration de Codex") {
                    studio.modelCatalog.model("dw-balanced", for: key) != nil
                }
                try await host.click("workflow.model.dw-balanced")
                try await host.click("workflow.default.codex")
                try await host.click("workflow.setup.submit")
                try await wait("le choix de Codex pour ce workflow") {
                    studio.selectedFile?.launch?.harness == .codex
                }
                guard let rule = studio.selectedFile?.launch?.rules[.codex], rule.providerID == provider.id,
                      Set(rule.models) == Set(["dw-fast", "dw-balanced"]) else {
                    throw StudioError("La connexion ou les modèles sélectionnés n’ont pas été conservés.")
                }
                return "La connexion de démonstration et les deux modèles sont enregistrés pour Codex."
            }
        }
        // The inline settings view does not have SwiftUI's native sheet dismissal binding.
        studio.workflowSettingsOpen = false
        let pasteboard = NSPasteboard.withUniqueName()
        let host = FeedbackHost(content: ExecutionSurface(studio: studio).environment(\.resultPasteboard, pasteboard.name.rawValue), size: size)
        defer {
            host.close()
            pasteboard.releaseGlobally()
        }
        try await trace.record("ouvrir-lancement", expecting: "Une simulation ponctuelle est proposée pour le profil Codex", host: host) {
            try await host.click("workflow.launch")
            try await wait("les deux actions de lancement") {
                studio.runSetup && host.isEnabled("workflow.setup.simulate") && host.isEnabled("workflow.setup.submit")
            }
            guard host.isEnabled("workflow.setup.library-hint") else {
                throw StudioError("Le dossier interne de la bibliothèque n’est pas signalé avant le lancement réel.")
            }
            return "La feuille distingue les deux actions et invite à choisir le dossier du projet local."
        }
        try await trace.record("simuler", expecting: "La simulation renvoie un résultat copiable et conserve le profil Codex", host: host) {
            try await host.click("workflow.setup.simulate")
            try await wait("la fin de la simulation") { studio.visibleRun != nil && !studio.running }
            guard let run = studio.visibleRun, run.status == "completed", run.harness == .fake,
                  run.agents.count == 4, run.agents.allSatisfy({ $0.call.executor == "fake" }),
                  run.budget == 500, run.result?.contains("Bilan du projet") == true,
                  studio.selectedFile?.launch?.harness == .codex else {
                throw StudioError(studio.visibleRun?.error ?? "Les agents, le résultat ou le profil du workflow diffèrent.")
            }
            try await wait("l’action de copie du résultat") { host.isEnabled("run.copy-result") }
            try await host.click("run.copy-result")
            try await wait("la copie du bilan dans le presse-papiers privé") {
                pasteboard.string(forType: .string) == run.result
            }
            return "Le résultat des quatre appels simulés est copié. Le profil Codex reste actif."
        }
        guard let runID = studio.visibleRun?.id, let agent = studio.visibleRun?.agents.first else {
            throw StudioError("La simulation n’a pas d’identifiant ou d’agent.")
        }
        try await trace.record("ouvrir-agent", expecting: "Cliquer sur un agent affiche ses détails", host: host) {
            try await host.click("run.agent.\(agent.id)")
            try await wait("l’activité de l’agent") {
                studio.liveAgentID == agent.id && !host.isEnabled("run.copy-result")
            }
            try await wait("la réponse de l’agent") { host.isEnabled("run.copy-agent") }
            try await host.click("run.copy-agent")
            try await wait("la copie de la bonne réponse") {
                guard let response = studio.liveRun?.agent(agent.id)?.result else { return false }
                return response != studio.liveRun?.result && pasteboard.string(forType: .string) == response
            }
            return "La réponse de « \(agent.call.label) » est affichée et copiée."
        }
        try await trace.record("retour-bilan", expecting: "Le bilan réaffiche le résultat de la simulation", host: host) {
            try await host.click("run.summary")
            try await wait("le retour au bilan") { studio.liveAgentID == nil && host.isEnabled("run.copy-result") }
            return "Le résultat de la simulation est de nouveau accessible."
        }
        try await trace.record("suivre-encart", expecting: "L’encart de suivi résume agents, durée, jetons, coût et budget", host: host) {
            for cell in ["agents", "duration", "tokens", "cost", "budget"] where !host.isEnabled("run.overview.\(cell)") {
                throw StudioError("La case « \(cell) » manque dans l’encart de suivi.")
            }
            guard let run = studio.visibleRun, run.agents.count == 4, studio.upcomingNodes.isEmpty, run.budget == 500 else {
                throw StudioError("L’encart ne repose pas sur les quatre agents terminés et le budget de 500 jetons.")
            }
            return "Agents 4 / 4, durée, jetons, coût de simulation et budget de 500 jetons sont affichés."
        }
        try await trace.record("graphe-execution", expecting: "La vue Graphe de l’exécution ouvre l’agent d’une étape, puis Retour rend le bilan", host: host) {
            try await host.click("run.layout.graph")
            try await wait("la vue graphe de l’exécution") { studio.runLayout == .graph && host.isEnabled("graph.viewport") }
            let nodes = studio.liveNodes
            guard let agent = studio.visibleRun?.agents.first(where: { $0.call.node.flatMap { nodes[$0]?.calls.count } == 1 }),
                  let node = agent.call.node else {
                throw StudioError("Aucune étape du graphe n’a lancé un seul agent.")
            }
            try await host.click("graph.node.\(node)")
            try await wait("le détail de l’agent à côté du graphe") {
                studio.runNodeID == node && studio.liveAgentID == agent.id && host.isEnabled("run.back")
            }
            try await host.click("run.back")
            try await wait("la fermeture du panneau") {
                studio.runNodeID == nil && studio.liveAgentID == nil && host.isEnabled("run.copy-result")
            }
            return "« \(agent.call.label) » s’ouvre depuis son étape ; Retour rend le graphe et le bilan."
        }
        try await trace.record("retour-tableau", expecting: "Dans le tableau, Retour et ⌘[ quittent l’agent sans quitter l’exécution", host: host) {
            try await host.click("run.layout.board")
            guard let agent = studio.visibleRun?.agents.first else { throw StudioError("Agent absent du tableau.") }
            try await host.click("run.agent.\(agent.id)")
            try await wait("l’agent ouvert") { studio.liveAgentID == agent.id && host.isEnabled("run.back") }
            try await host.click("run.back")
            try await wait("le retour au bilan") { studio.liveAgentID == nil && host.isEnabled("run.copy-result") }
            try await host.click("run.agent.\(agent.id)")
            try await wait("l’agent rouvert") { studio.liveAgentID == agent.id }
            try await host.click("navigation.back")
            try await wait("le retour depuis la barre de titre") {
                studio.liveAgentID == nil && studio.area == .workflow && studio.tab == .run
            }
            return "Retour et le bouton de la barre de titre ramènent au bilan ; l’exécution reste affichée."
        }
        try await trace.record("ouvrir-historique", expecting: "L’historique relate les quatre appels du bon workflow", host: host) {
            try await host.click("navigation.history")
            try await wait("l’historique de la simulation") { studio.inHistory && !studio.loadingHistory }
            guard studio.history.first?.id == runID, studio.history.first?.simulated == true else {
                throw StudioError(studio.historyError ?? "La simulation est absente de l’historique.")
            }
            try await host.click("history.row.\(runID)")
            try await wait("l’inspection de la simulation") {
                studio.inspection?.runId == runID || studio.historyError != nil
            }
            guard studio.inspection?.replayEntries.count == 4 else {
                throw StudioError(studio.historyError ?? "Le journal est incomplet.")
            }
            return "Le journal de la simulation contient quatre appels."
        }
        try await trace.record("preparer-reprise", expecting: "La reprise rappelle les paramètres de simulation", host: host) {
            try await host.click("history.resume")
            try await wait("le formulaire de reprise") { studio.runSetup && host.isEnabled("workflow.setup.submit") }
            guard studio.resumeRun?.id == runID, studio.library.previousRuns?[runID]?.options.harness == .fake,
                  studio.selectedFile?.id == file.id, host.rejectsMissingControl("workflow.setup.library-hint") else {
                throw StudioError("Le mode ou le fichier de la reprise diffère de la simulation initiale.")
            }
            return "Le formulaire reprend la simulation et le fichier d’origine."
        }
        try await trace.record("reprendre", expecting: "La reprise utilise le même journal et les quatre appels mis en cache", host: host) {
            try await host.click("workflow.setup.submit")
            try await wait("la fin de la reprise") { !studio.runSetup && !studio.running && !studio.inHistory }
            guard let resumed = studio.visibleRun, resumed.id == runID, resumed.harness == .fake,
                  resumed.status == "completed", resumed.agents.count == 4,
                  resumed.agents.allSatisfy({ $0.status == "cached" && $0.call.executor == "fake" }),
                  resumed.result?.contains("Bilan du projet") == true, studio.selectedFile?.launch?.harness == .codex else {
                throw StudioError(studio.visibleRun?.error ?? "La reprise a changé de mode, de résultat ou de journal.")
            }
            return "Le résultat est identique. Les quatre appels sont réutilisés et le workflow conserve Codex."
        }
    } catch {
        trace.recordPreparationError(error)
    }
    return trace.result(scenario: "workflow.execution")
}

@MainActor
extension FeedbackHost {
    func pressReturn(_ modifiers: NSEvent.ModifierFlags = []) throws {
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                                           timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: window.windowNumber, context: nil,
                                           characters: "\r", charactersIgnoringModifiers: "\r",
                                           isARepeat: false, keyCode: 36) else {
            throw StudioError("Impossible de produire la touche Entrée.")
        }
        if !window.performKeyEquivalent(with: event) { window.sendEvent(event) }
    }
}

@MainActor
func verifyLaunchRecovery(runtime: RuntimeSettings, storage: URL, output: URL) async -> FeedbackRun {
    let trace = FeedbackTrace(output: output, relativeOutput: "correction", size: "940x570")
    let studio = Studio(storage: storage.appendingPathComponent("correction", isDirectory: true))
    studio.configure(runtime)
    do {
        try trace.setup()
        try await wait("l’analyse de l’exemple") { !studio.analyzing }
        guard let index = studio.library.files.firstIndex(where: { $0.id == studio.selectedFile?.id }) else {
            throw StudioError("Le workflow à corriger est absent.")
        }

        // Emulate a file with invalid saved inputs from an earlier version of the app.
        var legacy = LaunchOptions(directory: studio.storage.path)
        legacy.harness = .codex
        // A custom endpoint has no default model, unlike the local session.
        var gateway = HarnessProvider()
        gateway.name = "Passerelle"
        gateway.baseURL = "http://127.0.0.1:9"
        studio.profiles[.codex].providers = [gateway]
        legacy.rules[.codex] = WorkflowHarness(providerID: gateway.id)
        legacy.args = #"{"sujet":"Relecture",}"#
        studio.library.files[index].launch = legacy
        studio.runSetup = true
        let host = FeedbackHost(content: ExecutionSurface(studio: studio), size: CGSize(width: 940, height: 570))
        defer { host.close() }

        try await trace.record("json-invalide", expecting: "Le JSON invalide est refusé sans lancement", host: host) {
            try await host.click("workflow.setup.submit")
            try await wait("la proposition de correction") { host.isEnabled("workflow.setup.recover") }
            guard studio.liveRun == nil && host.isEnabled("workflow.setup.args") else {
                throw StudioError("Le profil invalide a quitté la fiche d’exécution.")
            }
            return "Le champ JSON est disponible pour correction."
        }
        try await trace.record("corriger-modele", expecting: "Après correction du JSON, la recherche permet de sélectionner le modèle manquant", host: host) {
            try await host.click("workflow.setup.recover")
            try await host.replaceFocusedText(#"{"sujet":"Relecture"}"#)
            try await wait("la validation du JSON") { !host.isEnabled("workflow.setup.recover") }
            try await host.click("workflow.setup.submit")
            try await wait("les modèles de Codex") { host.isEnabled("workflow.harness.codex") }
            try await host.click("workflow.setup.recover")
            try await host.replaceFocusedText("polyvalent")
            try await wait("le filtrage du catalogue") {
                host.isEnabled("workflow.model.dw-balanced") && !host.isEnabled("workflow.model.dw-fast")
            }
            try await host.click("workflow.model.dw-balanced")
            try await wait("la sélection du modèle") { !host.isEnabled("workflow.setup.recover") }
            return "Le modèle polyvalent est sélectionné après correction des arguments."
        }
        try await trace.record("entree-recherche", expecting: "Entrée seule dans la recherche ne lance aucune exécution", host: host) {
            try host.pressReturn()
            await Task.yield()
            guard studio.liveRun == nil, studio.runSetup, studio.selectedFile?.launch == legacy else {
                throw StudioError("La touche Entrée a envoyé le formulaire pendant la recherche.")
            }
            return "La feuille est encore ouverte. Le workflow n’a pas démarré."
        }
        try await trace.record("simuler-clavier", expecting: "⌘Entrée lance la simulation en conservant le modèle autorisé", host: host) {
            try await host.click("workflow.default.fake")
            try await host.click("workflow.setup.run")
            try await wait("le retour aux arguments") { host.isEnabled("workflow.setup.args") }
            try host.pressReturn(.command)
            try await wait("la simulation au clavier") { studio.visibleRun != nil && !studio.running }
            guard studio.visibleRun?.status == "completed", studio.visibleRun?.harness == .fake,
                  studio.visibleRun?.result?.contains("Relecture") == true, studio.selectedFile?.launch?.harness == .fake,
                  studio.selectedFile?.launch?.rules[.codex]?.effectiveModel == "dw-balanced" else {
                throw StudioError(studio.visibleRun?.error ?? "Le choix du modèle ou les arguments ont été perdus.")
            }
            return "Le résultat utilise les arguments corrigés. La simulation conserve le choix de modèle Codex."
        }
    } catch {
        trace.recordPreparationError(error)
    }
    return trace.result(scenario: "workflow.correction")
}

enum LiveScenario: String, CaseIterable {
    case failure = "echec-execution"
    case stop = "arreter"
}

@MainActor
func verifyLiveWorkflow(runtime: RuntimeSettings, storage: URL, output: URL,
                                size: CGSize, action: LiveScenario) async -> FeedbackRun {
    let resolution = "\(Int(size.width))x\(Int(size.height))"
    let name = "\(action.rawValue)-\(resolution)"
    let trace = FeedbackTrace(output: output, relativeOutput: name, size: resolution)
    let studio = Studio(storage: storage.appendingPathComponent(name, isDirectory: true))
    studio.configure(runtime)
    do {
        try trace.setup()
        try await wait("l’analyse du fichier") { !studio.analyzing }
        guard let file = studio.selectedFile else { throw StudioError("Workflow absent.") }
        let alternateURL = studio.storage.appendingPathComponent("independant.js")
        try Data(#"export const meta = {name:"Autre workflow",description:"Fichier indépendant"}; return "indépendant";"#.utf8)
            .write(to: alternateURL)
        let alternate = WorkflowFile(path: alternateURL.path, title: "Autre workflow")
        studio.library.files.append(alternate)
        let source: String
        if action == .failure {
            source = """
            export const meta = { name: "Vérifier le projet", description: "Erreur du script après un appel d'agent" };
            phase("Préparation");
            const description = await agent("Décris le projet", {label:"Décrire le projet"});
            if (!args?.valide) throw new Error("Choisis un dossier valide pour le projet.");
            return description;
            """
        } else {
            // Pause deterministically between two stages while the host changes documents.
            // An explicit runtime deadline also bounds the simulation if the test host exits.
            source = """
            export const meta = { name: "Relire le projet", description: "Interruption après le premier appel" };
            phase("Relecture");
            await agent("Relis la première section", { label: "Relire la première section" });
            phase("Attente");
            if (!args?.continuer) await new Promise(() => {});
            return "Relecture terminée";
            """
        }
        studio.select(file)
        studio.edit(source)
        try await wait("l’analyse du workflow") { !studio.analyzing }
        guard studio.graph != nil, studio.save() else { throw StudioError(studio.graphError ?? "Échec de l’enregistrement.") }
        var options = LaunchOptions(directory: studio.storage.path)
        options.timeoutMs = "15000"
        try studio.rememberLaunch(options)
        let host = FeedbackHost(content: ExecutionSurface(studio: studio), size: size)
        defer { host.close() }
        try await host.click("workflow.launch")
        try await host.click("workflow.setup.submit")
        if action == .failure {
            try await trace.record("erreur-script", expecting: "Le bilan affiche le message du script sans résultat copiable", host: host) {
                try await wait("l’échec du script") { studio.visibleRun != nil && !studio.running }
                guard let run = studio.visibleRun, run.status == "failed",
                      run.error?.contains("Choisis un dossier valide") == true, !host.isEnabled("run.copy-result") else {
                    throw StudioError(studio.visibleRun?.error ?? "Une erreur requise n’a pas été affichée.")
                }
                return "Le bilan contient l’erreur attendue et une tentative."
            }
            try await trace.record("consulter-agent", expecting: "L’appel ayant précédé l’erreur reste accessible", host: host) {
                guard let agent = studio.liveRun?.agents.first else { throw StudioError("L’appel est introuvable.") }
                try await host.click("run.agent.\(agent.id)")
                try await wait("le détail de l’agent") { studio.liveAgentID == agent.id }
                return "L’agent terminé est accessible."
            }
            try await trace.record("corriger", expecting: "Le bilan permet de corriger la ligne précise dans le bon fichier", host: host) {
                try await host.click("run.summary")
                try await host.click("run.script")
                let offset = (source as NSString).range(of: "if (!args").location
                try await wait("le curseur de correction") {
                    guard let editor = host.codeEditor else { return false }
                    return host.window.firstResponder === editor && editor.selectedRange().location == offset &&
                        studio.runErrorLine == 4 && host.isEnabled("script.error")
                }
                return "La ligne 4 du script est sélectionnée et le message reste visible."
            }
            try await trace.record("modifier", expecting: "Un correctif efface le repère périmé sans effacer le bilan", host: host) {
                guard let editor = host.codeEditor else { throw StudioError("Éditeur absent.") }
                editor.insertText("// ", replacementRange: editor.selectedRange())
                editor.breakUndoCoalescing()
                try await wait("la validation de la correction") {
                    studio.dirty && !studio.analyzing && studio.runErrorLine == nil && !host.isEnabled("script.error")
                }
                guard studio.visibleRun?.status == "failed", studio.graph != nil, studio.save() else {
                    throw StudioError("Le bilan précédent ou le nouveau script est introuvable.")
                }
                return "Le bilan précédent reste consultable et l’erreur ne marque plus le script corrigé."
            }
        } else {
            try await trace.record("ouvrir-activite", expecting: "Cliquer sur un agent pendant une exécution ouvre son détail", host: host) {
                try await wait("les premiers appels") { studio.running && studio.visibleRun?.agents.isEmpty == false }
                guard let agent = studio.liveRun?.agents.first else { throw StudioError("Le premier appel est introuvable.") }
                try await host.click("run.agent.\(agent.id)")
                try await wait("l’ouverture de l’agent") { studio.liveAgentID == agent.id }
                guard studio.running else { throw StudioError("L’exécution a fini avant l’ouverture de l’agent.") }
                return "Agent sélectionné avant la fin réelle du workflow."
            }
            try await trace.record("changer-fichier", expecting: "Un autre fichier ne reprend pas l’activité du premier", host: host) {
                if !host.isEnabled("sidebar.file.\(alternate.id)") { try await host.click("sidebar.toggle") }
                try await host.click("sidebar.file.\(alternate.id)")
                try await wait("l’analyse de l’autre fichier") { studio.selectedFile?.id == alternate.id && !studio.analyzing }
                guard studio.running, studio.visibleRun == nil, host.isEnabled("run.open"), host.isEnabled("run.stop") else {
                    throw StudioError("Le workflow actif ou ses commandes n’ont pas suivi la navigation.")
                }
                return "Les commandes du workflow actif restent disponibles dans l’autre fichier."
            }
            try await trace.record("retrouver-activite", expecting: "En cours ramène au bon workflow et à son activité", host: host) {
                try await host.click("run.open")
                try await wait("le retour à l’exécution active") {
                    studio.selectedFile?.id == file.id && studio.visibleRun != nil && !studio.analyzing && studio.tab == .run
                }
                guard studio.running else { throw StudioError("Exécution déjà terminée au retour à l’activité.") }
                return "Retour à l’exécution du premier workflow."
            }
            try await trace.record("arreter", expecting: "La demande d’arrêt est acquittée par le runtime", host: host) {
                try await host.click("run.stop")
                try await wait("la fin de l’arrêt") { !studio.running && !studio.stopping }
                guard let run = studio.visibleRun, run.status == "aborted",
                      run.agents.count == 1 else {
                    throw StudioError("État d’arrêt inattendu \(studio.visibleRun?.status ?? "absent") et \(studio.visibleRun?.agents.count ?? 0) appels.")
                }
                return "Arrêt confirmé après le premier appel."
            }
        }

        try await trace.record("historique", expecting: "Le journal garde l’état final et la possibilité de reprise", host: host) {
            guard let id = studio.visibleRun?.id else { throw StudioError("Journal absent.") }
            try await host.click("navigation.history")
            try await wait("le journal") { studio.inHistory && !studio.loadingHistory }
            guard let run = studio.history.first, run.id == id, run.status == (action == .failure ? "failed" : "aborted") else {
                throw StudioError(studio.historyError ?? "L’historique a un état différent de l’exécution.")
            }
            try await host.click("history.row.\(id)")
            try await wait("la lecture du journal") { studio.inspection?.runId == id && host.isEnabled("history.resume") }
            return "Le journal de l’exécution reste accessible et permet la reprise."
        }
    } catch {
        if studio.running {
            studio.stop()
            try? await wait("la fin de l’exécution interrompue") { !studio.running }
        }
        trace.recordPreparationError(error)
    }
    return trace.result(scenario: "workflow.\(action.rawValue)")
}
