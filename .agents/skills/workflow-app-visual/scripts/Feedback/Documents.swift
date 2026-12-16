import AppKit
import SwiftUI
#if STUDIO_TEST_HOST
@testable import WorkflowStudio
#endif

@MainActor
func verifyDocuments(runtime: RuntimeSettings, storage: URL, output: URL, size: CGSize) async -> FeedbackRun {
    let resolution = "\(Int(size.width))x\(Int(size.height))"
    let name = "fichiers-\(resolution)"
    let trace = FeedbackTrace(output: output, relativeOutput: name, size: resolution)
    let root = storage.appendingPathComponent(name, isDirectory: true)
    let studio = Studio(storage: root)
    studio.configure(runtime)
    let host = FeedbackHost(studio: studio, size: size)
    defer { host.close() }
    do {
        try trace.setup()
        try await wait("le script initial") { !studio.analyzing }
        guard let file = studio.selectedFile else { throw StudioError("Le script d’exemple manque.") }
        let initial = studio.source
        let changed = initial.replacingOccurrences(of: "Prise en main d’un projet", with: "Script mis à jour dans le Finder")
        let moved = root.appendingPathComponent("deplace.js")
        try await trace.record("mise-a-jour", expecting: "Un remplacement externe désactive le lancement sans effacer le texte", host: host) {
            try await host.click("library.file." + file.id)
            try await wait("l’accès au lancement") { host.isEnabled("workflow.launch") }
            try Data(changed.utf8).write(to: file.url, options: .atomic)
            try await wait("l’observation de l’écriture externe") { studio.fileIssue == .modified && host.isEnabled("document.reload") }
            guard studio.source == initial, !host.isEnabled("workflow.launch") else {
                throw StudioError("Un script obsolète reste exécutable.")
            }
            return "Lancement bloqué, texte en mémoire et fichier externe intacts."
        }
        try await trace.record("recharger", expecting: "Recharger actualise aussi le titre et le graphe", host: host) {
            try await host.click("document.reload")
            try await wait("le nouveau script") {
                studio.fileIssue == nil && !studio.analyzing && studio.source == changed
                    && studio.graph?.meta.name == "Script mis à jour dans le Finder" && host.isEnabled("workflow.launch")
            }
            return "Le nouveau titre provient du script sur disque."
        }
        try await trace.record("deplacer", expecting: "Un fichier déplacé pendant la navigation garde une version restaurable", host: host) {
            try await host.click("sidebar.library")
            try await wait("la bibliothèque") { studio.area == .library }
            try FileManager.default.moveItem(at: file.url, to: moved)
            try await host.click("library.file." + file.id)
            try await wait("l’invitation à restaurer") {
                studio.area == .workflow && studio.fileIssue == .missing && host.isEnabled("document.restore")
            }
            guard !host.isEnabled("workflow.launch"), studio.source == changed else {
                throw StudioError("Le fichier manquant a perdu son texte ou autorise encore le lancement.")
            }
            return "Le script affiché est récupérable et Simuler est désactivé."
        }
        try await trace.record("restaurer", expecting: "Le bouton de restauration écrit la version en mémoire au chemin d’origine", host: host) {
            try await host.click("document.restore")
            try await wait("la restauration") { studio.fileIssue == nil && host.isEnabled("workflow.launch") }
            guard try String(contentsOf: file.url, encoding: .utf8) == changed,
                  try String(contentsOf: moved, encoding: .utf8) == changed else {
                throw StudioError("La restauration a perdu le fichier ou altéré le document déplacé.")
            }
            return "Les deux fichiers sont lisibles et identiques."
        }
        try await trace.record("conflit", expecting: "Deux versions modifiées restent séparées avec l’inspecteur ouvert", host: host) {
            guard let node = studio.graph?.flattened.first(where: { $0.kind == .agent }) else { throw StudioError("Agent manquant.") }
            studio.changeAgent(node.id) { $0.prompt = "Texte local à conserver 🌿." }
            try Data(initial.utf8).write(to: file.url, options: .atomic)
            try await wait("la détection du conflit") { studio.fileIssue == .modified && host.isEnabled("document.copy") }
            studio.reloadDocument()
            guard !studio.save(), studio.dirty, !studio.canLaunch, studio.agentDrafts[node.id]?.prompt != nil,
                  try String(contentsOf: file.url, encoding: .utf8) == initial else {
                throw StudioError("Une modification externe a été écrasée ou le brouillon a disparu.")
            }
            return "La sauvegarde et le rechargement sans confirmation sont refusés."
        }
        try await trace.record("copie", expecting: "La copie utilise un nouveau nom et intègre les modifications en attente", host: host) {
            let copy = root.appendingPathComponent("copie.js")
            guard studio.saveCopy(to: copy) else { throw StudioError(studio.notice ?? "Échec de la copie.") }
            try await wait("l’ouverture de la copie") { !studio.analyzing && studio.canLaunch }
            guard try String(contentsOf: file.url, encoding: .utf8) == initial,
                  try String(contentsOf: copy, encoding: .utf8).contains("Texte local à conserver 🌿."),
                  studio.selectedFile?.id == copy.standardizedFileURL.resolvingSymlinksInPath().path,
                  !studio.dirty && studio.fileIssue == nil else {
                throw StudioError("La copie a altéré le fichier original ou perdu la consigne.")
            }
            return "Le nouveau script contient le brouillon. L’original externe est intact."
        }
    } catch { trace.recordPreparationError(error) }
    return trace.result(scenario: "workflow.fichiers")
}
