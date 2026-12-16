import AppKit
import SwiftUI
#if STUDIO_TEST_HOST
@testable import WorkflowStudio
#endif

// Keep modal content in the transparent test window so no native sheet appears on the user's desktop.
@MainActor
private struct ExecutionSurface: View {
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
        let host = FeedbackHost(content: ExecutionSurface(studio: studio), size: size)
        defer { host.close() }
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
            return "Les quatre appels sont simulés. Bilan et copie disponibles. Le profil Codex reste actif."
        }
        guard let runID = studio.visibleRun?.id, let agent = studio.visibleRun?.agents.first else {
            throw StudioError("La simulation n’a pas d’identifiant ou d’agent.")
        }
        try await trace.record("ouvrir-agent", expecting: "Cliquer sur un agent affiche ses détails", host: host) {
            try await host.click("run.agent.\(agent.id)")
            try await wait("l’activité de l’agent") {
                studio.liveAgentID == agent.id && !host.isEnabled("run.copy-result")
            }
            return "L’activité de « \(agent.call.label) » est sélectionnée."
        }
        try await trace.record("retour-bilan", expecting: "Le bilan réaffiche le résultat de la simulation", host: host) {
            try await host.click("run.summary")
            try await wait("le retour au bilan") { studio.liveAgentID == nil && host.isEnabled("run.copy-result") }
            return "Le résultat de la simulation est de nouveau accessible."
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
private extension FeedbackHost {
    func replaceFocusedText(_ text: String) async throws {
        try await wait("le champ à corriger") { self.window.firstResponder is NSTextView }
        guard let editor = window.firstResponder as? NSTextView else {
            throw StudioError("Le contrôle actif n’est pas un éditeur de texte.")
        }
        editor.insertText(text, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
    }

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
        legacy.rules[.codex] = WorkflowHarness()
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
