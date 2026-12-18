import AppKit
import SwiftUI
#if STUDIO_TEST_HOST
@testable import WorkflowStudio
#endif

@MainActor
func verifyArguments(runtime: RuntimeSettings, storage: URL, output: URL, size: CGSize) async -> FeedbackRun {
    let resolution = "\(Int(size.width))x\(Int(size.height))"
    let name = "parametres-" + resolution
    let trace = FeedbackTrace(output: output, relativeOutput: name, size: resolution)
    let studio = Studio(storage: storage.appendingPathComponent(name, isDirectory: true))
    studio.configure(runtime)
    do {
        try trace.setup()
        try await wait("l’exemple du studio") { !studio.analyzing }
        guard let file = studio.selectedFile else { throw StudioError("Aucun exemple disponible.") }
        let host = FeedbackHost(content: ExecutionSurface(studio: studio), size: size)
        defer { host.close() }
        let subject = "Préparer la démo « Équipe » 🌿"
        let inputs = "workflow.setup.input."
        let toggle = "workflow.setup.args.toggle"
        try await trace.record("champs", expecting: "Les valeurs par défaut apparaissent dans des champs nommés", host: host) {
            try await host.click("library.file." + file.id)
            try await host.click("workflow.launch")
            try await wait("les entrées du script") { host.isEnabled(inputs + "sujet") && host.isEnabled(inputs + "relectures") }
            guard !host.isEnabled("workflow.setup.args") && !host.isEnabled(inputs + "reset.sujet") else {
                throw StudioError("Le mode de saisie par défaut ne correspond pas aux paramètres du script.")
            }
            return "Sujet et Relectures proviennent du graphe fourni par le moteur."
        }
        try await trace.record("saisie", expecting: "La saisie texte, un nombre et sa réinitialisation préservent les autres champs", host: host) {
            try await host.enterText(subject, into: inputs + "sujet")
            try await wait("la saisie du sujet") { host.isEnabled(inputs + "reset.sujet") }
            try await host.enterText("3", into: inputs + "relectures")
            try await host.click(inputs + "reset.relectures")
            try await wait("le rétablissement de la valeur du script") { !host.isEnabled(inputs + "reset.relectures") }
            guard host.isEnabled(inputs + "reset.sujet") else { throw StudioError("Le sujet a été perdu.") }
            return "Seul le sujet est redéfini."
        }
        try await trace.record("erreur", expecting: "Un nombre incorrect empêche la simulation et cible le bon champ", host: host) {
            try await host.enterText("deux", into: inputs + "relectures")
            try await wait("l’erreur numérique") { !host.isEnabled(toggle) }
            try await host.click("workflow.setup.submit")
            try await wait("la demande de correction") { host.isEnabled("workflow.setup.recover") }
            guard studio.liveRun == nil, studio.runSetup,
                  (host.window.firstResponder as? NSTextView)?.string == "deux" else {
                throw StudioError("Le champ erroné n’a pas récupéré le clavier.")
            }
            return "Le dialogue reste ouvert sur le nombre de relectures."
        }
        try await trace.record("json", expecting: "Le JSON reflète chaque saisie et n’altère pas les guillemets", host: host) {
            try await host.replaceFocusedText("2")
            try await host.click(toggle)
            try await wait("l’éditeur JSON") { host.isEnabled("workflow.setup.args") }
            guard let editor = host.editableText(labeled: "Arguments JSON"),
                  editor.string.contains(subject), editor.string.contains(#""relectures" : 2"#),
                  !editor.isAutomaticQuoteSubstitutionEnabled, !editor.isAutomaticDashSubstitutionEnabled else {
                throw StudioError("Le texte, le nombre ou la configuration de l’éditeur sont incorrects.")
            }
            return "Les valeurs du formulaire sont lisibles dans l’éditeur de code."
        }
        try await trace.record("delai", expecting: "Le délai se corrige dans l’unité choisie, sans lancer le script", host: host) {
            try await host.click(toggle)
            try await wait("le retour au formulaire") { host.isEnabled(inputs + "sujet") }
            try await host.click("workflow.setup.unit.s")
            try await host.enterText("0", into: "workflow.setup.timeoutMs")
            try await host.click("workflow.setup.submit")
            try await wait("la correction du délai") { host.isEnabled("workflow.setup.recover") }
            guard studio.liveRun == nil, studio.runSetup, (host.window.firstResponder as? NSTextView)?.string == "0" else {
                throw StudioError("Le délai nul n’a pas été ciblé.")
            }
            return "Le champ est resté accessible, sans simulation prématurée."
        }
        try await trace.record("simuler", expecting: "La simulation utilise le délai et les entrées après un aller-retour par le JSON", host: host) {
            try await host.replaceFocusedText("90")
            try await host.click("workflow.setup.submit")
            try await wait("la simulation des paramètres") { studio.visibleRun != nil && !studio.running }
            guard let run = studio.visibleRun, run.status == "completed", run.agents.count == 5,
                  studio.selectedFile?.launch?.timeoutMs == "90000",
                  run.result?.contains(subject) == true else { throw StudioError(studio.visibleRun?.error ?? "Paramètres perdus.") }
            return "Le délai vaut 90 secondes. Le bilan contient le sujet personnalisé et les deux relectures demandées."
        }
        try await trace.record("rouvrir", expecting: "La prochaine exécution affiche les valeurs mémorisées", host: host) {
            try await host.click("workflow.launch")
            try await wait("le formulaire mémorisé") { host.isEnabled(inputs + "reset.sujet") && host.isEnabled(inputs + "reset.relectures") }
            guard let args = studio.selectedFile?.launch?.args, args.contains(subject) else { throw StudioError("Entrées non mémorisées.") }
            return "Les champs et leurs commandes de réinitialisation sont disponibles."
        }
    } catch { trace.recordPreparationError(error) }
    return trace.result(scenario: "workflow.arguments")
}

@MainActor
extension FeedbackHost {
    func editableText(labeled label: String) -> NSTextView? {
        func find(_ root: NSView) -> NSTextView? {
            if let editor = root as? NSTextView, editor.isEditable, editor.accessibilityLabel() == label { return editor }
            return root.subviews.lazy.compactMap(find).first
        }
        return find(view)
    }
}
