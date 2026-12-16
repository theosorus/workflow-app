import AppKit
import SwiftUI
#if STUDIO_TEST_HOST
@testable import WorkflowStudio
#endif

@MainActor
func verifyCatalogRecovery(runtime: RuntimeSettings, storage: URL, output: URL) async -> FeedbackRun {
    let trace = FeedbackTrace(output: output, relativeOutput: "hors-catalogue", size: "760x530")
    let studio = Studio(storage: storage.appendingPathComponent("hors-catalogue", isDirectory: true))
    studio.configure(runtime)
    let retired = "dw-archive"
    do {
        try trace.setup()
        try await wait("l’analyse du workflow") { !studio.analyzing }
        guard var file = studio.selectedFile else { throw StudioError("Workflow de démonstration absent.") }
        var options = LaunchOptions(directory: studio.storage.path)
        options.harness = .codex
        options.rules[.codex] = WorkflowHarness(models: [retired], defaultModel: retired)
        file.launch = options
        let size = CGSize(width: 760, height: 530)
        let workflow = FeedbackHost(content: LaunchSheet(studio: studio, file: file, configureOnly: true), size: size)
        defer { workflow.close() }
        try await trace.record("01-conserver", expecting: "Un modèle enregistré absent du catalogue reste visible et signalé", host: workflow) {
            try await wait("le marqueur hors catalogue") { workflow.isEnabled("workflow.catalog.unlisted." + retired) }
            guard workflow.isEnabled("workflow.model." + retired), workflow.isEnabled("workflow.model.dw-fast"),
                  !workflow.isEnabled("workflow.catalog.unlisted.dw-fast") else {
                throw StudioError("Le modèle conservé ne se distingue pas des modèles publiés.")
            }
            return "Le modèle hors catalogue reste associé au workflow."
        }
        try await trace.record("02-remplacer", expecting: "Un autre modèle peut remplacer le précédent dans les réglages", host: workflow) {
            try await workflow.click("workflow.model.dw-balanced")
            try await wait("l’ajout du modèle de remplacement") { workflow.menu(containing: "dw-balanced") != nil }
            try await workflow.click("workflow.model." + retired)
            try await wait("le retrait de l’ancien modèle") {
                !workflow.isEnabled("workflow.catalog.unlisted." + retired) && !workflow.isEnabled("workflow.model." + retired)
            }
            guard workflow.menu(containing: "dw-balanced")?.titleOfSelectedItem == "dw-balanced",
                  studio.liveRun == nil else { throw StudioError("Le changement n’a pas conservé le nouveau modèle.") }
            return "Le modèle polyvalent est le nouveau choix par défaut. Aucune exécution."
        }
        studio.newBuilder()
        studio.builder.chooseModel(BuilderModel(harness: .codex, providerID: nil, model: retired))
        let builder = FeedbackHost(content: BuilderModelChooser(studio: studio), size: size)
        defer { builder.close() }
        try await trace.record("03-builder", expecting: "Le Builder signale lui aussi le modèle mémorisé absent du catalogue", host: builder) {
            try await wait("le modèle mémorisé") { builder.isEnabled("builder.catalog.unlisted." + retired) }
            guard studio.builder.modelChoice.model == retired else { throw StudioError("Le modèle a changé sans confirmation.") }
            return "La conversation conserve l’ancien identifiant sans le confondre avec un modèle publié."
        }
    } catch { trace.recordPreparationError(error) }
    return trace.result(scenario: "connections.unlisted")
}
