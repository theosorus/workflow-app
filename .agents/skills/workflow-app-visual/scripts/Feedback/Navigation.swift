import AppKit
import SwiftUI
#if STUDIO_TEST_HOST
@testable import WorkflowStudio
#endif

/// Native sheets have their own opacity. Keep them invisible before AppKit presents them.
@MainActor
final class FeedbackWindow: NSWindow {
    override func beginSheet(_ sheetWindow: NSWindow, completionHandler handler: ((NSApplication.ModalResponse) -> Void)? = nil) {
        sheetWindow.alphaValue = 0
        super.beginSheet(sheetWindow, completionHandler: handler)
    }
}

@MainActor
extension NSWindow {
    func key(_ code: UInt16, _ text: String, modifiers: NSEvent.ModifierFlags = []) throws {
        for kind: NSEvent.EventType in [.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(
                with: kind, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text,
                isARepeat: false, keyCode: code
            ) else { throw StudioError("Événement clavier indisponible.") }
            if kind == .keyDown, performKeyEquivalent(with: event) { return }
            if modifiers.contains(.command) { throw StudioError("Le raccourci de la touche \(text) est inactif.") }
            sendEvent(event)
        }
    }

    fileprivate func replaceQuery(_ query: String) throws {
        guard let editor = firstResponder as? NSTextView, editor.isFieldEditor else {
            throw StudioError("Le champ de recherche n’a pas le focus.")
        }
        editor.insertText(query, replacementRange: NSRange(location: 0, length: (editor.string as NSString).length))
    }
}

@MainActor
private extension FeedbackHost {
    func search(_ query: String, byClick: Bool = false) async throws -> NSWindow {
        if byClick { try await click("navigation.search") }
        else { try window.key(40, "k", modifiers: .command) }
        try await wait("le focus du champ de recherche") { self.window.attachedSheet?.firstResponder is NSTextView }
        guard let sheet = window.attachedSheet, sheet.alphaValue == 0 else {
            throw StudioError("La recherche ne s’est pas ouverte dans la fenêtre de test.")
        }
        try sheet.replaceQuery(query)
        // Let SwiftUI update the filtered list before sending a second native key event.
        try await Task.sleep(for: .milliseconds(80))
        return sheet
    }

    func cancelSheet() async throws {
        guard let sheet = window.attachedSheet else { throw StudioError("Aucune feuille à fermer.") }
        try sheet.key(53, "\u{1b}")
        try await wait("la fermeture de la feuille") { self.window.attachedSheet == nil }
    }

    func filterSidebar(_ query: String) throws {
        let frame = try control("sidebar.search").frame
        func field(in root: NSView) -> NSTextField? {
            if let input = root as? NSTextField, input.isEditable, !input.isHiddenOrHasHiddenAncestor,
               frame.contains(input.convert(CGPoint.zero, to: view)) { return input }
            for child in root.subviews {
                if let item = field(in: child) { return item }
            }
            return nil
        }
        guard let field = field(in: view), window.makeFirstResponder(field) else {
            throw StudioError("Le filtre de la barre latérale est inaccessible.")
        }
        try window.replaceQuery(query)
    }

    func visibleInSidebar(_ file: WorkflowFile) -> Bool {
        guard let list = try? control("sidebar.files"), let row = try? control("sidebar.file." + file.id) else { return false }
        return list.frame.insetBy(dx: -2, dy: -2).contains(row.frame)
    }
}

private func navigationFiles(at root: URL) throws -> [WorkflowFile] {
    func write(_ name: String, _ title: String, agents: Int) throws -> WorkflowFile {
        var source = #"export const meta = { name: "\#(title)", description: "Préparation de la synthèse." };"#
        for index in 1...agents {
            source += "\nawait agent(\"Synthèse \(index)\", { label: \"Rédaction de la synthèse \(index)\" });"
        }
        source += "\nreturn 42;"
        let url = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(source.utf8).write(to: url)
        return WorkflowFile(path: url.path, title: title)
    }
    let common = "Refonte de l’application et simplification des parcours de contribution très longs"
    var files = [
        try write("Équipe Zéphyr/refonte.workflow.js", common, agents: 42),
        try write("Équipe Hortensia/refonte.workflow.js", common, agents: 1),
        WorkflowFile(path: root.appendingPathComponent("archive-introuvable.js").path, title: "Archive introuvable"),
    ]
    for index in 1...48 {
        files.append(try write("analyse-\(index).js", "Analyse d’intégration \(index)", agents: 1))
    }
    return files
}

@MainActor
func verifyNavigation(runtime: RuntimeSettings, storage: URL, output: URL, size: CGSize) async -> FeedbackRun {
    let resolution = "\(Int(size.width))x\(Int(size.height))"
    let name = "navigation-" + resolution
    let root = storage.appendingPathComponent(name, isDirectory: true)
    let trace = FeedbackTrace(output: output, relativeOutput: name, size: resolution)
    let studio = Studio(storage: root)
    studio.configure(runtime)
    let host = FeedbackHost(studio: studio, size: size)
    defer { host.close() }
    do {
        try trace.setup()
        try await wait("l’analyse de l’exemple") { !studio.analyzing }
        if let example = studio.selectedFile { studio.removeFromLibrary(example) }
        try await trace.record("01-vide", expecting: "L’accueil vide permet de créer puis de revenir avec ⌘[", host: host) {
            try await wait("la bibliothèque vide") {
                host.isEnabled("library.create") && host.rejectsMissingControl("library.search")
            }
            try await host.click("library.create")
            host.view.layoutSubtreeIfNeeded()
            try await wait("la première conversation") { studio.inBuilder && host.isEnabled("navigation.back") }
            try host.window.key(33, "[", modifiers: .command)
            try await wait("la bibliothèque vide") { studio.area == .library && host.isEnabled("library.create") }
            guard studio.library.files.isEmpty else { throw StudioError("Un fichier a été créé sans validation.") }
            return "Aucun workflow créé. Retour clavier actif."
        }
        let files = try navigationFiles(at: root)
        let first = files[0], second = files[1], missing = files[2]
        studio.library.files = files
        try await trace.record("02-redimensionner", expecting: "La barre latérale suit la taille de fenêtre", host: host) {
            let compact = size.width < 1_095
            host.resize(to: compact ? CGSize(width: 1200, height: 780) : CGSize(width: 940, height: 570))
            try await wait("le changement de format") { host.isEnabled("sidebar.files") == compact }
            host.resize(to: size)
            try await wait("le format d’origine") { host.isEnabled("sidebar.files") != compact }
            guard studio.sidebarExpanded == nil else { throw StudioError("Le choix automatique est perdu.") }
            return "Vue compacte et vue étendue, sans rechargement de la bibliothèque."
        }
        try await trace.record("03-liste", expecting: "Le raccourci de la barre latérale affiche deux homonymes distincts", host: host) {
            try host.window.key(1, "s", modifiers: [.control, .command])
            try await wait("le basculement manuel") {
                guard let expanded = studio.sidebarExpanded else { return false }
                return host.isEnabled("sidebar.files") == expanded
            }
            if studio.sidebarExpanded == false { try await host.click("sidebar.toggle") }
            try await wait("les deux premiers workflows") {
                studio.sidebarExpanded == true && host.visibleInSidebar(first) && host.visibleInSidebar(second)
            }
            let labels = WorkflowFile.qualifiers(in: files)
            guard labels[first.id] == "Équipe Zéphyr", labels[second.id] == "Équipe Hortensia" else {
                throw StudioError("Les deux workflows de même titre et de même nom de fichier sont indiscernables.")
            }
            return "Les deux dossiers sont visibles parmi \(files.count) fichiers. ⌃⌘S est actif."
        }
        try await trace.record("04-homonymes", expecting: "Un clic ouvre la recherche et le champ reçoit le focus", host: host) {
            _ = try await host.search("refonte", byClick: true)
            return "Les homonymes sont filtrés dans la feuille native."
        }
        try await trace.record("05-choisir", expecting: "↓ puis Entrée ouvre le second workflow", host: host) {
            guard let sheet = host.window.attachedSheet else { throw StudioError("Recherche absente.") }
            try sheet.key(125, "\u{f701}")
            try sheet.key(36, "\r")
            try await wait("le workflow de la seconde équipe") { studio.selectedFile?.id == second.id && !studio.analyzing }
            return "Le fichier du dossier Hortensia est sélectionné."
        }
        try await trace.record("06-dossier", expecting: "⌘K retrouve un workflow par dossier sans accents", host: host) {
            let sheet = try await host.search("zephyr")
            try sheet.key(36, "\r")
            try await wait("la première équipe") { studio.selectedFile?.id == first.id && !studio.analyzing }
            guard studio.graph?.flattened.count == 42 else { throw StudioError(studio.graphError ?? "Graphe incomplet.") }
            return "Le script du dossier Zéphyr est ouvert avec ses 42 agents."
        }
        guard let agent = studio.graph?.flattened.first(where: { $0.title == "Rédaction de la synthèse 29" }) else {
            throw StudioError("L’agent 29 manque.")
        }
        let card = "graph.node." + agent.id
        try await trace.record("07-agent", expecting: "⌘K révèle dans le graphe l’agent 29 situé hors champ", host: host) {
            guard try host.control(card).frame.minY > size.height else { throw StudioError("La carte est déjà visible.") }
            let sheet = try await host.search("synthese 29")
            try sheet.key(36, "\r")
            try await wait("l’agent 29 dans le graphe") {
                guard let frame = try? host.control(card).frame else { return false }
                return studio.nodeID == agent.id && studio.inspectorOpen && studio.tab == .graph &&
                       frame.minY > 105 && frame.maxY < size.height - 41
            }
            return "Le résultat est visible dans le graphe et son inspecteur est ouvert."
        }
        try await trace.record("08-annuler", expecting: "Échap conserve le script, l’onglet et l’agent", host: host) {
            try await host.click("workflow.tab.Script")
            try await wait("le script") { studio.tab == .code }
            _ = try await host.search("aucun résultat possible")
            try await host.cancelSheet()
            guard !studio.searchOpen, studio.selectedFile?.id == first.id, studio.tab == .code, studio.nodeID == agent.id else {
                throw StudioError("La fermeture de la recherche a perdu le contexte.")
            }
            return "Retour dans le Script, même fichier et même sélection."
        }
        try await trace.record("09-retour", expecting: "L’historique revient au workflow sans perdre l’onglet", host: host) {
            try await host.click("navigation.history")
            try await wait("l’historique") { studio.inHistory && !studio.loadingHistory }
            try await host.click("navigation.back")
            try await wait("le retour au script") { studio.area == .workflow && studio.tab == .code }
            return "Le script est toujours actif."
        }
        try await trace.record("10-connexions", expecting: "Entrée ouvre les connexions après la fermeture de ⌘K", host: host) {
            let search = try await host.search("connexions")
            try search.key(36, "\r")
            try await wait("les connexions") {
                studio.settingsOpen && !studio.searchOpen && host.window.attachedSheet != nil && host.window.attachedSheet !== search
            }
            return "La feuille des connexions remplace celle de recherche."
        }
        try await trace.record("11-reglages", expecting: "L’annulation autorise immédiatement une nouvelle commande", host: host) {
            try await host.cancelSheet()
            let search = try await host.search("reglages du workflow")
            try search.key(36, "\r")
            try await wait("les réglages du workflow") {
                studio.workflowSettingsOpen && !studio.settingsOpen && host.window.attachedSheet != nil && host.window.attachedSheet !== search
            }
            return "Les réglages de ce workflow sont ouverts avec le catalogue simulé."
        }
        try await trace.record("12-dernier", expecting: "Le dernier fichier s’ouvre et apparaît dans la barre latérale", host: host) {
            try await host.cancelSheet()
            let sheet = try await host.search("analyse-48")
            try sheet.key(36, "\r")
            let last = files[files.count - 1]
            try await wait("le dernier fichier visible") { studio.selectedFile?.id == last.id && !studio.analyzing && host.visibleInSidebar(last) }
            return "La barre latérale a suivi la sélection au-delà du premier écran."
        }
        try await trace.record("13-filtre", expecting: "Une sélection externe incompatible libère le filtre latéral", host: host) {
            guard let filtered = files.first(where: { $0.url.lastPathComponent == "analyse-44.js" }),
                  let selected = files.first(where: { $0.url.lastPathComponent == "analyse-33.js" }) else {
                throw StudioError("Fichiers de démonstration absents.")
            }
            try host.filterSidebar("analyse-44")
            do {
                try await wait("le filtre local") { host.visibleInSidebar(filtered) && !host.visibleInSidebar(files[files.count - 1]) }
            } catch {
                let list = try? host.control("sidebar.files").frame
                let matching = try? host.control("sidebar.file." + filtered.id).frame
                let previous = try? host.control("sidebar.file." + files[files.count - 1].id).frame
                throw StudioError("Filtre local · liste \(String(describing: list)) · choix \(String(describing: matching)) · précédent \(String(describing: previous))")
            }
            let sheet = try await host.search("analyse-33")
            try sheet.key(36, "\r")
            try await wait("la levée du filtre") { studio.selectedFile?.id == selected.id && !studio.analyzing && host.visibleInSidebar(selected) }
            return "Le filtre du workflow 44 n’empêche pas de voir la sélection du 33."
        }
        try await trace.record("14-introuvable", expecting: "Un fichier manquant laisse la sélection précédente intacte", host: host) {
            let selected = studio.selectedFile?.id
            try await host.click("sidebar.library")
            try await host.click("library.file." + missing.id)
            try await wait("le message de fichier manquant") { studio.notice != nil && host.window.attachedSheet != nil }
            guard studio.area == .library, studio.selectedFile?.id == selected else { throw StudioError("La sélection précédente est perdue.") }
            return "Message visible. La bibliothèque et le fichier courant sont intacts."
        }
        try await trace.record("15-fermer", expecting: "L’alerte se ferme avec Échap", host: host) {
            try await host.cancelSheet()
            try await wait("le retour à la bibliothèque") { studio.notice == nil && host.isEnabled("library.create") }
            return "La bibliothèque est de nouveau disponible."
        }
    } catch {
        trace.recordPreparationError(error)
    }
    return trace.result(scenario: "studio.navigation")
}
