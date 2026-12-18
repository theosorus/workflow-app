import AppKit
import SwiftUI
#if STUDIO_TEST_HOST
@testable import WorkflowStudio
#endif

@MainActor
private struct RuntimeProblemSurface: View {
    let studio: Studio
    var body: some View {
        if studio.settingsOpen {
            RuntimeSheet(studio: studio, initialHarness: studio.settingsHarness,
                         initialConnection: studio.settingsConnection, initialShowRuntime: studio.settingsShowsRuntime)
        } else {
            ExecutionSurface(studio: studio)
        }
    }
}

@MainActor
func verifyRuntimeErrors(runtime: RuntimeSettings, storage: URL, output: URL, size: CGSize) async -> FeedbackRun {
    let resolution = "\(Int(size.width))x\(Int(size.height))"
    let name = "moteur-" + resolution
    let trace = FeedbackTrace(output: output, relativeOutput: name, size: resolution)
    let root = storage.appendingPathComponent(name, isDirectory: true)
    let studio = Studio(storage: root)
    let file = root.appendingPathComponent("fixture.mjs")
    let settings = RuntimeSettings(cli: file.path)
    func setMode(_ value: String) throws {
        try Data(value.utf8).write(to: root.appendingPathComponent("mode.txt"), options: .atomic)
    }
    do {
        try trace.setup()
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("runtime-fixture.mjs")
        try Data(contentsOf: fixture).write(to: file)
        try Data(runtime.cli.utf8).write(to: root.appendingPathComponent("cli.txt"))
        guard let example = studio.selectedFile else { throw StudioError("Exemple absent.") }
        studio.select(example)
        let host = FeedbackHost(content: RuntimeProblemSurface(studio: studio), size: size)
        defer { host.close() }
        try await trace.record("01-absent", expecting: "Un moteur absent bloque le lancement et explique la correction", host: host) {
            studio.configure(RuntimeSettings(cli: root.appendingPathComponent("absent.js").path))
            try await wait("le moteur absent") { !studio.analyzing && host.isEnabled("workflow.runtime") }
            guard let error = studio.graphError, !studio.canLaunch else { throw StudioError("Moteur absent accepté.") }
            return error
        }
        try await trace.record("02-version", expecting: "Un graphe de version incompatible ne doit pas servir au lancement", host: host) {
            try setMode("new-graph")
            studio.configure(settings)
            try await wait("la version future") { !studio.analyzing && host.isEnabled("workflow.runtime") }
            guard let error = studio.graphError, error.contains("42"), !studio.canLaunch else { throw StudioError("Version incompatible acceptée.") }
            return error
        }
        func checkSettings(_ id: String, target: String) async throws {
            try await trace.record(id, expecting: "La correction ouvre directement le chemin du moteur", host: host) {
                try await host.click(target)
                try await wait("le réglage du moteur") {
                    studio.settingsOpen && studio.settingsShowsRuntime && host.isEnabled("connections.path.cli")
                }
                return "Le volet Moteur local s’ouvre avec le chemin de dw."
            }
            studio.settingsOpen = false // No native sheet in this isolated window.
        }
        try await checkSettings("02b-graphe", target: "workflow.runtime")
        try await host.click("workflow.tab.Script")
        try await wait("le diagnostic de l’éditeur") { host.isEnabled("script.runtime") }
        try await checkSettings("02c-editeur", target: "script.runtime")
        try await host.click("workflow.tab.Graphe")
        try setMode("normal")
        studio.configure(settings)
        try await wait("le retour du bon moteur") { !studio.analyzing && studio.canLaunch }
        func run(_ mode: String, stop: Bool = false) async throws -> LiveRun {
            try setMode(mode)
            try await host.click("workflow.launch")
            try await wait("les réglages de simulation") { studio.runSetup && host.isEnabled("workflow.setup.submit") }
            try await host.click("workflow.setup.submit")
            try await wait("le lancement de \(mode)") { !studio.runSetup }
            if stop {
                try await wait("un appel en cours") { studio.running && studio.visibleRun?.agents.first?.status == "running" }
                try await host.click("run.stop")
            }
            try await wait("la fin de \(mode)") { !studio.running && !studio.stopping && host.isEnabled("workflow.launch") }
            guard let live = studio.visibleRun else { throw StudioError("Aucune activité pour \(mode).") }
            return live
        }

        let checks: [(mode: String, status: String, contains: String)] = [
            ("new-events", "failed", "42"), ("bad-line", "partial", "illisible"),
            ("skip", "partial", "manquent"), ("truncated", "failed", "illisible"),
            ("exit", "partial", "code 23"), ("wrong-result", "partial", "ne correspond pas"),
            ("stderr", "failed", "code 42"), ("early-failure", "failed", "Le dossier n’existe plus."),
            ("split", "completed", ""), ("no-confirmation", "unconfirmed", "pas confirmé"),
            ("stop", "aborted", ""), ("reported-uncertain", "unconfirmed", "encore être actif"),
            ("duplicate", "completed", ""), ("invalid-final", "partial", "incomplet"),
            ("missing-end", "partial", "ne concordent pas"), ("stale-execution", "partial", "ne correspond pas"),
            ("partial", "partial", "n’a pas abouti"), ("conflict", "partial", "contradictoires"),
            ("unfinished", "partial", "état final"), ("unknown-status", "partial", "état final"),
            ("unnamed-gap", "partial", "limite de permissions"), ("held-pipe", "failed", "sans résultat final"),
        ]
        for (index, check) in checks.enumerated() {
            let mode = check.mode
            let expectation = "État \(check.status)" + (check.contains.isEmpty ? "" : " avec « \(check.contains) »")
            try await trace.record(String(format: "%02d-", index + 3) + mode, expecting: expectation, host: host) {
                let live = try await run(mode, stop: ["no-confirmation", "stop"].contains(mode))
                let details = ([live.error, live.displayError].compactMap { $0 } + live.displayWarnings).joined(separator: " ")
                let hasResult = ["completed", "partial"].contains(check.status) && !["wrong-result", "invalid-final"].contains(mode)
                guard live.status == check.status, check.contains.isEmpty ? details.isEmpty : details.contains(check.contains),
                      !live.agents.contains(where: { $0.status == "running" }),
                      live.result == (hasResult ? "Bilan reçu 🌱" : nil) else {
                    throw StudioError("\(mode) · \(live.status) · \(details) · \(live.result ?? "vide")")
                }
                switch mode {
                case "wrong-result", "stale-execution":
                    guard let id = live.id, id != "wf_autre", studio.library.previousRuns?[id] != nil,
                          live.executionID != "ancienne-generation" else { throw StudioError("Le journal a changé d’identité.") }
                case "duplicate":
                    guard live.logs == ["Ligne unique"], live.agents.count == 1 else { throw StudioError("Événement rejoué deux fois.") }
                case "unknown-status":
                    guard live.agents.first?.status == "unfinished" else { throw StudioError("État final inventé.") }
                case "unnamed-gap":
                    guard live.agents.first?.gaps.first?.contains("sans la décrire") == true else {
                        throw StudioError("La limite de permissions a disparu.")
                    }
                case "stderr":
                    guard live.diagnostics.contains("module de démonstration") else { throw StudioError("Diagnostic de dw perdu.") }
                case "partial":
                    guard live.warnings == ["Source introuvable."] else { throw StudioError("Avertissement du moteur perdu ou dupliqué.") }
                case "held-pipe":
                    guard !FileManager.default.fileExists(atPath: root.appendingPathComponent("late-result").path) else {
                        throw StudioError("Un descendant a retenu le bilan après la sortie du moteur.")
                    }
                default: break
                }
                return live.status + (details.isEmpty ? "" : " · \(details)")
            }
            if mode == "new-events" { try await checkSettings("03b-bilan", target: "run.runtime") }
            if mode == "early-failure" {
                try await trace.record("10b-reglages", expecting: "Un dossier invalide renvoie vers la feuille de lancement", host: host) {
                    try await host.click("run.settings")
                    try await wait("le dossier de travail") {
                        studio.runSetup && !studio.running && host.isEnabled("workflow.setup.directory")
                    }
                    return "Le dossier est modifiable sans déclencher de nouvelle exécution."
                }
                studio.runSetup = false
            }
        }

        try await trace.record("25-relance", expecting: "Le vrai dw simule quatre appels, sans résultat tardif du processus précédent", host: host) {
            let live = try await run("normal")
            try await wait("la sortie tardive du descendant") {
                FileManager.default.fileExists(atPath: root.appendingPathComponent("late-result").path)
            }
            guard live.status == "completed", live.agents.count == 4, live.result != nil,
                  live.error == nil, live.warnings.isEmpty, let current = studio.visibleRun,
                  current.executionID == live.executionID, current.result == live.result else {
                throw StudioError("La nouvelle simulation ou son résultat sont incohérents.")
            }
            return "La simulation a conservé son résultat après la réponse tardive."
        }

        guard let original = studio.visibleRun, let runID = original.id else { throw StudioError("Journal manquant.") }
        try await trace.record("26-reprise", expecting: "La reprise du même journal accepte une nouvelle séquence complète", host: host) {
            try await host.click("run.history")
            try await wait("le journal simulé") { studio.inspection?.runId == runID && host.isEnabled("history.resume") }
            try await host.click("history.resume")
            try await wait("les réglages de reprise") { studio.runSetup && host.isEnabled("workflow.setup.submit") }
            try await host.click("workflow.setup.submit")
            try await wait("le bilan de reprise") { !studio.inHistory && !studio.running && !studio.runSetup }
            guard let next = studio.visibleRun, next.status == "completed", next.id == runID,
                  next.executionID != original.executionID, next.generation == 1, next.reused == 4,
                  next.result == original.result, next.warnings.isEmpty else {
                throw StudioError(studio.visibleRun?.error ?? "Séquence de reprise incorrecte.")
            }
            return "Quatre appels réutilisés, même résultat, nouvelle exécution."
        }

        try await trace.record("27-historique", expecting: "Une version future de dw runs doit être signalée", host: host) {
            try setMode("new-runs")
            try await host.click("run.history")
            try await wait("le refus de l’historique incompatible") { studio.inHistory && !studio.loadingHistory }
            guard let error = studio.historyError, error.contains("42") else {
                throw StudioError("Le format inconnu a été confondu avec un historique vide.")
            }
            return error
        }
        try await checkSettings("27b-historique", target: "history.runtime")
        try await trace.record("27c-journal", expecting: "Un journal incompatible ne permet pas la reprise", host: host) {
            try setMode("new-inspect")
            try await host.click("history.retry")
            try await wait("le refus du journal incompatible") {
                host.isEnabled("history.inspection.runtime") && !studio.historyBrowser.inspecting
            }
            guard let error = studio.historyBrowser.inspectionError, error.contains("42"), !host.isEnabled("history.resume") else {
                throw StudioError("Le journal incompatible est présenté comme fiable.")
            }
            return error
        }
        try await checkSettings("27d-journal", target: "history.inspection.runtime")
        try await trace.record("27e-reessayer", expecting: "Le moteur compatible rouvre le journal relu", host: host) {
            try setMode("normal")
            try await host.click("history.retry")
            try await wait("le retour du bon journal") {
                studio.inspection?.runId == runID && host.isEnabled("history.resume") && studio.historyBrowser.inspectionError == nil
            }
            return "La reprise est à nouveau disponible pour les quatre appels."
        }
        studio.select(example)
        try await wait("le workflow") { !studio.analyzing && host.isEnabled("workflow.iterate") }
        try await trace.record("27f-bilan-absent", expecting: "Un journal terminé sans résultat final reste signalé dans l’historique", host: host) {
            let lost = try await run("drop-final")
            guard let id = lost.id, lost.status == "partial", lost.result == nil else {
                throw StudioError("L’absence du bilan n’a pas été détectée.")
            }
            try setMode("normal")
            try await host.click("run.history")
            try await wait("le journal sans bilan") { studio.inspection?.runId == id && !studio.historyBrowser.inspecting }
            guard let entry = studio.history.first(where: { $0.id == id }), entry.status == "completed",
                  studio.inspection?.replayEntries.count == 4 else { throw StudioError("Journal de démonstration incomplet.") }
            let displayed = studio.displayedStatus(for: entry)
            guard displayed == "partial", studio.historyBrowser.receipt?.error != nil, !host.isEnabled("history.copy-result") else {
                throw StudioError("Activité \(lost.status) · journal \(entry.status) · historique \(displayed)")
            }
            return "La perte du bilan est signalée. Les quatre appels terminés restent disponibles."
        }
        studio.select(example)
        try await wait("le retour à l’activité") { !studio.analyzing && host.isEnabled("workflow.iterate") }
        try await trace.record("28-arret-force", expecting: "Si dw ignore deux demandes, un seul arrêt après le délai de grâce", host: host) {
            try setMode("blocked")
            let process = Process()
            process.executableURL = RuntimeClient(settings: settings).nodeLocation
            process.arguments = [file.path, "run", "--simulate", "--executor", "fake"]
            let job = try RuntimeJob(process: process, stopGrace: .milliseconds(300))
            defer { job.stop() }
            try await wait("le moteur qui ne répond pas") {
                FileManager.default.fileExists(atPath: root.appendingPathComponent("blocked-ready").path)
            }
            let start = SuspendingClock.now
            job.stop()
            job.stop()
            var exits: [Int32] = []
            for await record in job.records {
                if case let .exit(code) = record { exits.append(code) }
            }
            guard exits == [SIGKILL], process.terminationReason == .uncaughtSignal,
                  start.duration(to: .now) >= .milliseconds(250),
                  FileManager.default.fileExists(atPath: root.appendingPathComponent("blocked-stopping").path) else {
                throw StudioError("Le moteur est resté bloqué ou la grâce n’a pas été respectée.")
            }
            return "Un seul signal de fin confirmé après la grâce réduite du test."
        }


        try await trace.record("29-apercu", expecting: "L’aperçu du Builder indique un moteur incompatible", host: host) {
            try setMode("new-graph")
            try await host.click("workflow.iterate")
            try await wait("l’erreur de l’aperçu") { host.isEnabled("builder.preview.runtime") }
            guard let error = studio.builder.graphError, error.contains("42") else { throw StudioError("Diagnostic de version absent.") }
            return error
        }
        try await checkSettings("29b-apercu", target: "builder.preview.runtime")
        try await trace.record("30-reponse", expecting: "Une réponse du Builder au format inconnu reste hors de la conversation", host: host) {
            try setMode("new-builder")
            try await host.click("builder.analyze")
            try await wait("le retour de l’aperçu") { studio.builder.graph != nil && !studio.builder.analyzing }
            try await host.enterText("Prépare un résumé.", into: "builder.input")
            try await host.click("builder.send")
            try await wait("l’erreur du Builder") { host.isEnabled("builder.runtime") && host.isEnabled("builder.retry") }
            guard studio.builder.conversation.messages.count == 1, let error = studio.builder.error, error.contains("42") else {
                throw StudioError("Réponse du Builder incompatible acceptée.")
            }
            return error
        }
        try await checkSettings("30b-reponse", target: "builder.runtime")
        try await trace.record("31-builder", expecting: "Annuler la rédaction puis relancer sans recevoir l’ancienne réponse", host: host) {
            try setMode("builder-stop")
            try await host.click("builder.retry")
            try await wait("l’appel du Builder") {
                host.isEnabled("builder.stop") && FileManager.default.fileExists(atPath: root.appendingPathComponent("builder-ready").path)
            }
            try await host.click("builder.stop")
            try await wait("l’annulation du Builder") { !studio.builder.busy && host.isEnabled("builder.retry") }
            try setMode("normal")
            try await host.click("builder.retry")
            try await wait("la réponse de la relance") {
                !studio.builder.busy && studio.builder.conversation.messages.last?.content == "Réponse de la relance."
            }
            try await wait("la réponse tardive du premier appel") {
                FileManager.default.fileExists(atPath: root.appendingPathComponent("old-reply").path)
            }
            guard studio.builder.conversation.messages.count == 2,
                  studio.builder.conversation.messages.last?.content == "Réponse de la relance." else {
                throw StudioError("L’ancien appel a remplacé ou complété la réponse de la relance.")
            }
            return "Une seule demande et la réponse de la relance. Aucun message tardif ajouté."
        }
    } catch { trace.recordPreparationError(error) }
    return trace.result(scenario: "runtime.errors")
}
