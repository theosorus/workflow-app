import AppKit
import SwiftUI
#if STUDIO_TEST_HOST
@testable import WorkflowStudio
#endif

@MainActor
func verifyLibrary(runtime: RuntimeSettings, storage: URL, output: URL, size: CGSize) async -> FeedbackRun {
    let resolution = "\(Int(size.width))x\(Int(size.height))"
    let name = "bibliotheque-" + resolution
    let trace = FeedbackTrace(output: output, relativeOutput: name, size: resolution)
    let studio = Studio(storage: storage.appendingPathComponent(name, isDirectory: true))
    studio.configure(runtime)
    let host = FeedbackHost(content: ExecutionSurface(studio: studio), size: size)
    defer { host.close() }

    func create(_ template: WorkflowTemplate) async throws -> WorkflowFile {
        let count = studio.library.files.count
        if count > 1 { try await host.click("library.examples") }
        try await host.click("library.template." + template.id)
        try await wait("la création du workflow") {
            studio.area == .workflow && studio.library.files.count == count + 1 && !studio.analyzing
        }
        guard let file = studio.selectedFile, let url = template.resource, file.path != url.path,
              file.launch?.harness == .fake, file.launch?.defaultAccess == .readOnly,
              studio.graph != nil, try Data(contentsOf: url) == Data(contentsOf: file.url) else {
            throw StudioError(studio.graphError ?? "La copie ou ses réglages ne correspondent pas à l’exemple.")
        }
        return file
    }

    func simulate(_ count: Int) async throws {
        let previous = studio.visibleRun?.id
        try await host.click("workflow.setup.submit")
        try await wait("la simulation du nouvel exemple") {
            studio.visibleRun != nil && studio.visibleRun?.id != previous && !studio.running
        }
        guard let run = studio.visibleRun, run.harness == .fake, run.status == "completed",
              run.agents.count == count, let result = run.result, !result.isEmpty else {
            throw StudioError(studio.visibleRun?.error ?? "Le bilan de l’exemple est incomplet.")
        }
    }

    do {
        try trace.setup()
        try await wait("le premier exemple") { !studio.analyzing }
        try await trace.record("accueil", expecting: "Les trois exemples peuvent être créés dès le premier écran", host: host) {
            try await wait("les cartes de démarrage") { host.isEnabled("library.template.synthese-notes") }
            for item in WorkflowTemplate.allCases {
                let card = try host.control("library.template." + item.id)
                guard card.isEnabled, host.bounds.contains(card.frame) else { throw StudioError("Carte hors champ · " + item.title) }
            }
            return "Les trois cartes sont visibles et accessibles."
        }
        try await trace.record("copie", expecting: "Synthèse de notes ouvre une copie en simulation et en lecture seule", host: host) {
            let file = try await create(.notes)
            return file.url.lastPathComponent
        }
        guard let first = studio.selectedFile else { throw StudioError("Copie absente.") }
        try await trace.record("consigne", expecting: "Le texte calculé se lit sans altérer l’expression JavaScript", host: host) {
            let original = studio.source
            try await wait("l’aperçu de la consigne") { host.isEnabled("agent.prompt.preview") }
            try await host.click("agent.prompt.toggle")
            try await wait("l’expression d’origine") { host.isEnabled("agent.prompt.expression") }
            guard !host.isEnabled("agent.prompt"), !studio.dirty, studio.source.utf8.elementsEqual(original.utf8) else {
                throw StudioError("La formule a été remplacée par un texte modifiable.")
            }
            return "L’expression reste visible et le script est intact."
        }
        let notes = "Vendredi, Inès montre la nouvelle bibliothèque."
        try await trace.record("relecture", expecting: "La saisie de notes et le choix de relecture sont disponibles sans JSON", host: host) {
            try await host.click("agent.prompt.toggle")
            try await wait("le retour à l’aperçu") { host.isEnabled("agent.prompt.preview") }
            try await host.click("workflow.launch")
            try await host.enterText(notes, into: "workflow.setup.input.notes")
            try await host.click("workflow.setup.input.relecture")
            try await wait("la désactivation de la relecture") { host.isEnabled("workflow.setup.input.reset.relecture") }
            return "Les deux paramètres ont changé."
        }
        try await trace.record("synthese", expecting: "La simulation sans relecture se limite à un appel", host: host) {
            try await simulate(1)
            guard let id = studio.visibleRun?.id, let args = studio.library.previousRuns?[id]?.options.args,
                  let values = try JSONSerialization.jsonObject(with: Data(args.utf8)) as? [String: Any],
                  values["notes"] as? String == notes, values["relecture"] as? Bool == false
            else { throw StudioError("Le reçu ne comporte pas les paramètres choisis.") }
            return "Le reçu confirme les deux paramètres et le bilan comporte un seul appel."
        }
        let marker = "// Mes notes\n"
        try await trace.record("enregistrer", expecting: "Une modification dans l’éditeur est enregistrée sur la première copie", host: host) {
            try await host.click("workflow.tab.Script")
            try await wait("le chargement du script") { host.codeEditor?.string == studio.source && host.codeEditor?.isEditable == true }
            host.codeEditor?.insertText(marker, replacementRange: NSRange(location: 0, length: 0))
            try await wait("la modification du script") { studio.dirty }
            try await host.click("workflow.save")
            try await wait("l’enregistrement de la copie") { !studio.dirty && !studio.analyzing }
            guard try String(contentsOf: first.url, encoding: .utf8).hasPrefix(marker) else { throw StudioError("Modification perdue.") }
            return "La copie modifiée est sur disque."
        }
        try await trace.record("retour", expecting: "La bibliothèque privilégie maintenant les fichiers existants", host: host) {
            try await host.click("sidebar.library")
            try await wait("l’accès aux exemples") { host.isEnabled("library.examples") }
            return "La commande de création depuis un exemple reste visible."
        }
        try await trace.record("doublon", expecting: "Un second clic crée un autre fichier et préserve le premier", host: host) {
            let second = try await create(.notes)
            guard second.url != first.url, !studio.source.hasPrefix(marker),
                  try String(contentsOf: first.url, encoding: .utf8).hasPrefix(marker),
                  WorkflowFile.qualifiers(in: studio.library.files)[second.id] != nil else {
                throw StudioError("Le doublon a réutilisé une copie ou son libellé est ambigu.")
            }
            return second.url.lastPathComponent
        }
        guard let second = studio.selectedFile else { throw StudioError("Seconde copie absente.") }
        try await trace.record("recherche", expecting: "⌘F filtre deux workflows de même titre par nom de fichier", host: host) {
            try await host.click("sidebar.library")
            try await wait("le champ de recherche") { host.isEnabled("library.search") }
            try host.window.key(3, "f", modifiers: .command)
            try await host.replaceFocusedText(first.url.lastPathComponent)
            try await wait("la première copie seule") {
                host.isEnabled("library.file." + first.id) && !host.isEnabled("library.file." + second.id)
            }
            return "Une seule copie est proposée."
        }
        try await trace.record("ouvrir", expecting: "Entrée retrouve la copie modifiée et ses réglages", host: host) {
            try host.window.key(36, "\r")
            try await wait("la réouverture de la première copie") { studio.area == .workflow && !studio.analyzing }
            guard studio.selectedFile?.id == first.id, studio.source.hasPrefix(marker),
                  studio.selectedFile?.launch?.args.contains(notes) == true else { throw StudioError("Mauvaise copie ou entrées perdues.") }
            return "La modification et les notes de la première copie ont été retrouvées."
        }
        try await trace.record("effacer", expecting: "Échap efface le filtre et réaffiche les deux copies", host: host) {
            try await host.click("sidebar.library")
            try await wait("la recherche de bibliothèque") { host.isEnabled("library.search") }
            try host.window.key(3, "f", modifiers: .command)
            try await wait("le champ actif") { (host.window.firstResponder as? NSTextView)?.string == first.url.lastPathComponent }
            try host.window.key(53, "\u{1b}")
            try await wait("les deux fichiers homonymes") {
                host.isEnabled("library.file." + first.id) && host.isEnabled("library.file." + second.id)
            }
            return "Les noms de fichiers distinguent les deux entrées."
        }
        for item in [WorkflowTemplate.audit, .release] {
            try await trace.record(item.id, expecting: "La copie de « \(item.title) » produit un bilan en simulation", host: host) {
                if studio.area != .library { try await host.click("sidebar.library") }
                _ = try await create(item)
                try await host.click("workflow.launch")
                try await simulate(3)
                return "Trois appels simulés, dont deux en parallèle."
            }
        }
    } catch { trace.recordPreparationError(error) }
    return trace.result(scenario: "workflow.bibliotheque")
}
