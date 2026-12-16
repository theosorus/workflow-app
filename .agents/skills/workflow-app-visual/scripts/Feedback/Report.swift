import AppKit
import SwiftUI
#if STUDIO_TEST_HOST
@testable import WorkflowStudio
#endif

@MainActor
func verifyReport(runtime: RuntimeSettings, storage: URL, output: URL, size: CGSize) async -> FeedbackRun {
    let resolution = "\(Int(size.width))x\(Int(size.height))"
    let name = "rapport-" + resolution
    let trace = FeedbackTrace(output: output, relativeOutput: name, size: resolution)
    let studio = Studio(storage: storage.appendingPathComponent(name, isDirectory: true))
    studio.configure(runtime)
    let board = NSPasteboard.withUniqueName()
    let host = FeedbackHost(content: ExecutionSurface(studio: studio).environment(\.resultPasteboard, board.name.rawValue), size: size)
    defer {
        host.close()
        board.releaseGlobally()
    }
    let report = """
    # Préparation de la livraison

    La revue est terminée. Il reste **deux actions** avant la publication.

    1. Relire le guide de prise en main.
    2. Vérifier la commande `dw check` sur le script final.

    > La simulation ne publie aucun fichier.

    ## Contrôle proposé

    ```sh
    dw check workflow.js
    ```
    """
    do {
        try trace.setup()
        let file = studio.storage.appendingPathComponent("rapport.js")
        let source = """
        export const meta = { name: "Préparation de la livraison", description: "Exemple de rapport" };
        phase("Livraison");
        await agent("Recenser les actions", { label: "Recenser les actions" });
        return \(JSONValue.literal(report));
        """
        try Data(source.utf8).write(to: file)
        guard studio.openScripts([file]) else { throw StudioError(studio.notice ?? "Script non chargé.") }
        try await wait("l’analyse du rapport") { studio.canLaunch }
        try await trace.record("lecture", expecting: "La simulation présente les titres, les listes et la commande du rapport", host: host) {
            try await host.click("workflow.launch")
            try await host.click("workflow.setup.submit")
            try await wait("le rapport formaté") { !studio.running && host.isEnabled("run.copy-result.report") }
            guard studio.visibleRun?.result == report else { throw StudioError("Le contenu du rapport a changé.") }
            return "Le rapport Markdown affiche les actions et le bloc de code."
        }
        try await trace.record("source", expecting: "Le texte source est consultable avec ses marqueurs", host: host) {
            try await host.click("run.copy-result.toggle")
            try await wait("le texte intégral") { host.isEnabled("run.copy-result.text") && !host.isEnabled("run.copy-result.report") }
            return "Le texte brut reste sélectionnable."
        }
        try await trace.record("copie", expecting: "La copie du rapport mis en forme garde les octets du Markdown original", host: host) {
            try await host.click("run.copy-result.toggle")
            try await wait("le retour au rapport") { host.isEnabled("run.copy-result.report") }
            try await host.click("run.copy-result")
            try await wait("la copie du rapport") { board.string(forType: .string)?.utf8.elementsEqual(report.utf8) == true }
            return "Le presse-papiers de test contient le rapport complet, y compris le code."
        }
        try await trace.record("historique", expecting: "La relecture depuis le journal retrouve le même rapport", host: host) {
            try await host.click("navigation.history")
            try await wait("la relecture du rapport") { host.isEnabled("history.copy-result.report") }
            guard studio.historyBrowser.receipt?.result == report else { throw StudioError("Le bilan enregistré diffère.") }
            return "Le bilan local propose également la lecture et la source."
        }
    } catch { trace.recordPreparationError(error) }
    return trace.result(scenario: "workflow.rapport")
}
