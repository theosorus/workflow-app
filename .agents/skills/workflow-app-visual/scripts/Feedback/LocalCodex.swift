import AppKit
import SwiftUI
#if STUDIO_TEST_HOST
@testable import WorkflowStudio
#endif

@MainActor
private extension FeedbackHost {
    func pickCodex() async throws {
        try await click("builder.model.harness.codex")
        try await wait("les connexions de Codex") { self.isEnabled("connection.codex") }
        try choose("Mon profil Codex", inMenuContaining: "Session locale de Codex")
    }
}

@MainActor
enum LocalCodexProof {
    private static let model = "dw-codex-local"

    static func run(runtime: RuntimeSettings, storage: URL, output: URL, size: CGSize, endpoint: String) async throws -> Bool {
        let environment = ProcessInfo.processInfo.environment
        guard environment["DW_CODEX_LOCAL_PROOF"] == "1", let url = URLComponents(string: endpoint),
              let port = url.port, endpoint == "http://127.0.0.1:\(port)/v1",
              environment["OPENAI_BASE_URL"] == "http://127.0.0.1:\(port)/unconfigured",
              environment["OPENAI_API_KEY"] == nil, runtime.cli == environment["WORKFLOW_DW"],
              storage.appendingPathComponent("home/.codex").path == environment["CODEX_HOME"] else {
            throw StudioError("Lance le parcours isolé avec scripts/local-codex.sh.")
        }
        let studio = Studio(storage: storage.appendingPathComponent("studio", isDirectory: true))
        studio.configure(runtime)
        let resolution = "\(Int(size.width))x\(Int(size.height))"
        let trace = FeedbackTrace(output: output, relativeOutput: "app", size: resolution)
        do {
            try trace.setup()
            try await wait("le workflow d’exemple") { !studio.analyzing }
            guard studio.graph != nil else { throw StudioError(studio.graphError ?? "Exemple impossible à analyser.") }
            let directory = storage.appendingPathComponent("project", isDirectory: true).path
            let original = try await exercise(studio, endpoint: endpoint, directory: directory, trace: trace, size: size)
            let restored = Studio(storage: studio.storage)
            try await replay(restored, original: original, endpoint: endpoint, directory: directory, trace: trace, size: size)
        } catch {
            trace.recordPreparationError(error)
        }
        let result = trace.result(scenario: "codex.local")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(result).write(to: output.appendingPathComponent("app.json"), options: .atomic)
        if result.passed {
            print("Parcours Mac vérifié. \(result.steps.count) étapes.")
        } else {
            print(result.steps.last?.observed ?? "Erreur de test")
        }
        return result.passed
    }

    private static func exercise(_ studio: Studio, endpoint: String, directory: String,
                                 trace: FeedbackTrace, size: CGSize) async throws -> LiveRun {
        do {
            let host = FeedbackHost(content: RuntimeSheet(studio: studio, initialHarness: .codex), size: size)
            defer { host.close() }
            try await trace.record("01-profil", expecting: "Créer un profil Codex sans clé avec le catalogue local", host: host) {
                try await host.click("connections.add")
                try await host.enterText(endpoint, into: "connections.base-url")
                try await wait("la modification du profil") { host.isEnabled("connections.pending") }
                return "Profil Codex prêt à tester sans compte ni clé."
            }
            try await trace.record("01-tester", expecting: "Le moteur découvre le modèle de démonstration avant l’enregistrement", host: host) {
                try await host.click("connections.test")
                try await wait("la découverte HTTP du modèle") { host.isEnabled("connections.check.success") }
                try await host.click("connections.save")
                try await wait("l’enregistrement du profil local") {
                    !studio.analyzing && studio.profiles[.codex].providers.first?.baseURL == endpoint
                }
                return "dw models a reçu le catalogue. Le profil de test est enregistré dans la bibliothèque temporaire."
            }
        }
        guard let provider = studio.profiles[.codex].providers.first, provider.baseURL == endpoint,
              !studio.profiles.keyConfigured(for: provider) else { throw StudioError("Le profil de démonstration est absent.") }

        let host = FeedbackHost(content: ExecutionSurface(studio: studio), size: size)
        defer { host.close() }
        try await trace.record("02-creer", expecting: "Démarrer une conversation vide en simulation", host: host) {
            try await host.click("library.create")
            try await wait("le Builder") { studio.inBuilder && host.isEnabled("builder.input") }
            guard studio.builder.modelChoice.harness == .fake else { throw StudioError("Le Builder ne démarre pas en simulation.") }
            return "Une conversation créée depuis la bibliothèque démarre en simulation."
        }

        do {
            let chooser = FeedbackHost(content: BuilderModelChooser(studio: studio), size: CGSize(width: 380, height: 308))
            defer { chooser.close() }
            try await trace.record("03-harnais", expecting: "Choisir le harnais et la connexion avec les contrôles natifs", host: chooser) {
                try await chooser.pickCodex()
                return "Les contrôles natifs ont sélectionné Codex et le profil local."
            }
            try await trace.record("03-modele", expecting: "Cliquer le modèle du catalogue dans le sélecteur du Builder", host: chooser) {
                try await chooser.click("builder.model.option.\(model)")
                try await wait("la sélection du modèle local") { studio.builder.modelChoice.model == model }
                guard studio.builder.modelChoice.providerID == provider.id else { throw StudioError("Le fournisseur ne correspond pas.") }
                return "Le catalogue a fourni \(model). Le modèle est sélectionné sur le profil local."
            }
        }
        try await trace.record("04-question", expecting: "Le tour Codex renvoie deux choix cliquables et signale ses limites", host: host) {
            let goal = "Prépare une revue locale de mon projet."
            try await host.enterText(goal, into: "builder.input")
            try await wait("la saisie du besoin") { studio.builder.input == goal && host.isEnabled("builder.send") }
            try await host.click("builder.send")
            try await wait("la première réponse Codex") { !studio.builder.busy && (studio.builder.error != nil || !studio.builder.questions.isEmpty) }
            guard let message = studio.builder.conversation.messages.last, message.author?.harness == .codex,
                  studio.builder.questions.first?.choices == ["Une checklist", "Un compte rendu"],
                  message.permissionWarnings?.count == 2, message.diagnostics?.isEmpty == true,
                  message.permissionWarnings?.allSatisfy({ !message.requestContent.contains($0) }) == true,
                  studio.builder.conversation.draft == nil else {
                throw StudioError(studio.builder.error ?? "Les choix ou les deux écarts de permissions sont absents.")
            }
            try await wait("les réponses cliquables") { host.isEnabled("builder.answer.0.0") && host.isEnabled("builder.answer.0.1") }
            return "Codex présente deux choix et deux limites de permissions sans écrire de script."
        }
        guard let message = studio.builder.conversation.messages.last else { throw StudioError("Message du Builder absent.") }
        let warnings = "builder.permissions.\(message.id)"
        try await trace.record("04-permissions", expecting: "Un clic sur le bandeau du Builder révèle les limites de permissions", host: host) {
            try await host.click(warnings)
            try await wait("les limites du Builder") { host.isEnabled(warnings + ".details") }
            return "Les deux avertissements sont lisibles séparément de la réponse de Codex."
        }
        try await trace.record("05-choix", expecting: "Le clic produit un workflow et ajoute Codex au seul agent sans harnais", host: host) {
            try await host.click(warnings)
            try await wait("le repli des avertissements") { !host.isEnabled(warnings + ".details") }
            try await host.click("builder.answer.0.0")
            try await wait("le deuxième tour du Builder") {
                !studio.builder.busy && !studio.builder.analyzing && (studio.builder.error != nil || studio.builder.graphError != nil || host.isEnabled("builder.create"))
            }
            let conversation = studio.builder.conversation
            guard conversation.messages.count == 4, conversation.messages[2].displayContent == "Une checklist",
                  conversation.proposalAuthor?.model == model, conversation.proposalAuthor?.providerID == provider.id,
                  conversation.outputTokens == 30, studio.builder.graph?.flattened.compactMap(\.agent).first?.executor == "codex" else {
                throw StudioError(studio.builder.error ?? studio.builder.graphError ?? "Le routage, la réponse ou la consommation de démonstration ne correspondent pas.")
            }
            return "Le script du fournisseur ne précisait aucun harnais. Le graphe relu par dw a Codex comme exécuteur."
        }
        try await trace.record("06-enregistrer", expecting: "Le profil et le modèle du Builder sont mémorisés pour l’exécution", host: host) {
            try await host.click("builder.create")
            try await wait("l’écriture du workflow") { !studio.inBuilder && !studio.analyzing && host.isEnabled("workflow.launch") }
            guard let file = studio.selectedFile, let launch = file.launch, launch.harness == .codex,
                  launch.rules[.codex]?.effectiveModel == model, launch.rules[.codex]?.providerID == provider.id,
                  try String(contentsOf: file.url, encoding: .utf8) == studio.source else {
                throw StudioError(studio.notice ?? "Routage du workflow non enregistré.")
            }
            return "Script et paramètres enregistrés avec le même harnais, modèle et profil local."
        }
        try await trace.record("07-preparer", expecting: "La feuille distingue le lancement avec Codex et la simulation ponctuelle", host: host) {
            try await host.click("workflow.launch")
            try await wait("la fiche d’exécution") {
                host.isEnabled("workflow.setup.submit") && host.isEnabled("workflow.setup.simulate") && host.isEnabled("workflow.setup.library-hint")
            }
            return "La feuille propose de lancer Codex et signale le répertoire interne."
        }
        try await trace.record("07-projet", expecting: "Remplacer le dossier de la bibliothèque par celui du projet", host: host) {
            try await host.enterText(directory, into: "workflow.setup.directory")
            try await wait("le dossier de projet") {
                host.isEnabled("workflow.setup.reset-directory") && host.rejectsMissingControl("workflow.setup.library-hint")
            }
            return "Le champ de dossier accepte le chemin du projet temporaire."
        }
        try await trace.record("08-lancer", expecting: "L’exécution réelle via Codex retourne le texte du serveur de démonstration", host: host) {
            try await host.click("workflow.setup.submit")
            try await wait("la fin de l’exécution Codex") { studio.visibleRun != nil && !studio.running }
            guard let run = studio.visibleRun, run.status == "completed", run.harness == .codex,
                  run.result?.contains("Documentation relue") == true, run.output == 15, run.reused == 0,
                  let agent = run.agents.first, agent.gaps.count == 2, agent.actualModel == model,
                  agent.call.executor == "codex" else {
                throw StudioError(studio.visibleRun?.error ?? "Bilan, usage ou écarts absents.")
            }
            try await wait("les actions du bilan") { host.isEnabled("run.copy-result") && host.isEnabled("run.permissions") }
            return "Bilan Codex confirmé. Le serveur local déclare 15 jetons fictifs et le moteur remonte deux écarts."
        }
        guard let original = studio.visibleRun, let agent = original.agents.first else {
            throw StudioError("Journal absent.")
        }
        try await trace.record("09-permissions", expecting: "Consulter les deux écarts du seul agent et relire sa réponse", host: host) {
            try await host.click("run.permissions")
            try await wait("les écarts et la réponse") {
                studio.liveAgentID == agent.id && host.isEnabled("run.copy-agent")
            }
            guard studio.liveRun?.agent(agent.id)?.result?.contains("Documentation relue") == true else {
                throw StudioError("La réponse de l’agent est absente.")
            }
            return "Les limites de lecture seule et des listes d’outils restent accessibles avec la réponse."
        }
        return original
    }

    private static func replay(_ studio: Studio, original: LiveRun, endpoint: String, directory: String,
                               trace: FeedbackTrace, size: CGSize) async throws {
        guard let runID = original.id else { throw StudioError("Journal absent.") }
        let host = FeedbackHost(content: ExecutionSurface(studio: studio), size: size)
        defer { host.close() }
        try await trace.record("10-rouvrir", expecting: "Rouvrir le workflow avec son projet, son modèle et sa connexion", host: host) {
            try await wait("la relecture du script") { !studio.analyzing }
            guard let launch = studio.selectedFile?.launch, launch.harness == .codex,
                  let provider = studio.profiles[.codex].providers.first, provider.baseURL == endpoint,
                  launch.rules[.codex]?.providerID == provider.id, launch.rules[.codex]?.effectiveModel == model,
                  launch.workingDirectory == directory, studio.library.previousRuns?[runID]?.options.workingDirectory == directory,
                  studio.graph?.flattened.compactMap(\.agent).first?.executor == "codex" else {
                throw StudioError(studio.graphError ?? "Le projet, le profil ou le modèle a changé au rechargement.")
            }
            return "Une nouvelle instance du Studio a retrouvé la sélection, le dossier et la configuration Codex."
        }
        try await trace.record("10-historique", expecting: "Retrouver le bon journal et son bilan après navigation", host: host) {
            try await host.click("navigation.history")
            try await wait("l’historique du workflow") { studio.inHistory && !studio.loadingHistory }
            try await host.click("history.row.\(runID)")
            try await wait("les détails du journal") { studio.inspection?.runId == runID && host.isEnabled("history.resume") }
            guard studio.history.first?.simulated != true,
                  studio.historyBrowser.receipt?.result == original.result,
                  studio.historyBrowser.receipt?.permissions.count == 2,
                  studio.inspection?.replayEntries.first?.executor == "codex" else {
                throw StudioError(studio.historyError ?? "Le journal relu ne contient pas le bon bilan.")
            }
            return "Historique réel avec un appel Codex. Le bilan enregistré contient les deux écarts."
        }
        try await trace.record("11-preparer-reprise", expecting: "La reprise conserve le mode Codex", host: host) {
            try await host.click("history.resume")
            try await wait("la reprise du même journal") { studio.runSetup && studio.resumeRun?.id == runID && host.isEnabled("workflow.setup.submit") }
            guard !host.isEnabled("workflow.setup.simulate") else { throw StudioError("La reprise autorise un changement de mode.") }
            return "Le modèle et le dossier d’origine sont proposés."
        }
        try await trace.record("12-reprendre", expecting: "L’appel est réutilisé sans nouvelle requête de génération", host: host) {
            try await host.click("workflow.setup.submit")
            try await wait("la fin de la reprise") { !studio.runSetup && !studio.running && !studio.inHistory }
            guard let run = studio.visibleRun, run.status == "completed", run.id == runID,
                  run.executionID != original.executionID, run.harness == .codex, run.reused == 1,
                  run.agents.first?.gaps.count == 2, run.input == 0, run.output == 0, run.result == original.result else {
                throw StudioError(studio.visibleRun?.error ?? "La reprise n’a pas conservé l’appel, le résultat ou les deux écarts de permissions.")
            }
            return "Même résultat et même journal, nouvelle génération, un appel réutilisé et zéro jeton supplémentaire."
        }
        try await trace.record("13-bilan-reprise", expecting: "L’historique conserve le résultat et les deux écarts sans nouvelle consommation", host: host) {
            try await host.click("navigation.history")
            try await wait("la relecture du dernier bilan") {
                !studio.loadingHistory && studio.inspection?.runId == runID && host.isEnabled("history.copy-result")
            }
            guard let receipt = studio.historyBrowser.receipt, receipt.executionID != original.executionID,
                  receipt.permissions.count == 2, receipt.input == 0, receipt.output == 0, receipt.result == original.result else {
                throw StudioError("Le bilan après reprise a perdu des informations sur la dernière génération.")
            }
            return "Le résultat est conservé et le dernier bilan affiche les deux écarts de permissions."
        }
    }
}
