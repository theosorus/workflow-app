import AppKit
import SwiftUI
#if STUDIO_TEST_HOST
@testable import WorkflowStudio
#endif

@MainActor
extension FeedbackHost {
    var codeEditor: NSTextView? {
        func find(_ view: NSView) -> NSTextView? {
            if let editor = view as? NSTextView, !editor.isFieldEditor,
               let label = editor.accessibilityLabel(), label == "Script JavaScript" || label == "Aperçu du script JavaScript" {
                return editor
            }
            for child in view.subviews {
                if let editor = find(child) { return editor }
            }
            return nil
        }
        return find(view)
    }

    func submitLine(_ number: Int) throws {
        guard let field = window.firstResponder as? NSTextView, field.isFieldEditor else {
            throw StudioError("Le champ du numéro de ligne n’a pas le focus.")
        }
        field.insertText(String(number), replacementRange: NSRange(location: 0, length: field.string.utf16.count))
        for kind: NSEvent.EventType in [.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(with: kind, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)
            else { throw StudioError("Impossible d’envoyer Entrée.") }
            window.sendEvent(event)
        }
    }
}

@MainActor
func verifyScript(runtime: RuntimeSettings, storage: URL, output: URL, size: CGSize) async -> FeedbackRun {
    let resolution = "\(Int(size.width))x\(Int(size.height))"
    let trace = FeedbackTrace(output: output, relativeOutput: "script-" + resolution, size: resolution)
    let studio = Studio(storage: storage.appendingPathComponent("script-" + resolution, isDirectory: true))
    studio.configure(runtime)
    let host = FeedbackHost(studio: studio, size: size)
    defer { host.close() }
    do {
        try trace.setup()
        try await wait("la préparation") { !studio.analyzing }
        let explanation = (1...130).map { "// Vérification \($0) · détails du lot 🇫🇷" }.joined(separator: "\n")
        let script = """
        export const meta = { name: "Livraison", description: "Contrôle des lots" };
        await agent("🧑🏽‍💻 Préparer les lots");
        \(explanation)
        const options = {
          label: "Validation de la traduction",
          dw: { executor: "codex" }
        };
        const report = await agent("Réviser le café 🔬", options);
        return report;
        """.replacingOccurrences(of: "\n", with: "\r\n")
        func fixture(_ name: String) throws -> WorkflowFile {
            let file = studio.storage.appendingPathComponent("\(name).workflow.js")
            try Data(script.utf8).write(to: file)
            let workflow = WorkflowFile(path: file.path, title: name)
            studio.library.files.append(workflow)
            return workflow
        }
        let first = try fixture("lot-a")
        let second = try fixture("lot-b")
        studio.select(first)
        try await wait("l’analyse des lots") { !studio.analyzing }
        guard let agent = studio.graph?.flattened.last(where: { $0.kind == .agent }) else {
            throw StudioError(studio.graphError ?? "Dernier agent introuvable.")
        }
        let offset = (script as NSString).range(of: "const report").location
        try await trace.record("ouvrir-ligne", expecting: "Le bon agent est visible et le script reçoit le clavier", host: host) {
            try await host.click("graph.node." + agent.id)
            try await wait("l’inspecteur du dernier agent") {
                studio.nodeID == agent.id && host.rejectsMissingControl("agent.mode")
            }
            try await host.click("agent.reveal")
            try await wait("la ligne de l’agent") {
                guard let editor = host.codeEditor else { return false }
                return editor.selectedRange().location == offset && editor.visibleRect.minY > 0
                    && host.window.firstResponder === editor
            }
            return "Le curseur est au début de la ligne \(agent.line) du script CRLF."
        }
        guard let editor = host.codeEditor else { throw StudioError("L’éditeur a disparu.") }
        try await trace.record("rechercher", expecting: "La loupe ouvre la recherche AppKit sans modifier le script", host: host) {
            try await host.click("script.find")
            try await wait("la recherche native") { editor.enclosingScrollView?.isFindBarVisible == true }
            let hide = NSMenuItem()
            hide.tag = Int(NSTextFinder.Action.hideFindInterface.rawValue)
            editor.performTextFinderAction(hide)
            try await wait("la fermeture de la recherche") { editor.enclosingScrollView?.isFindBarVisible == false }
            guard !studio.dirty else { throw StudioError("La recherche a modifié le script.") }
            return "Recherche ouverte puis fermée."
        }
        try await trace.record("aller-ligne", expecting: "Une ligne hors limites est refusée et une ligne valide est atteinte", host: host) {
            try await host.click("script.line")
            try await wait("le champ de navigation") { (host.window.firstResponder as? NSTextView)?.isFieldEditor == true }
            try host.submitLine(99999)
            try await Task.sleep(for: .milliseconds(80))
            guard editor.selectedRange().location == offset else { throw StudioError("Saut hors du document.") }
            try host.submitLine(2)
            let expected = (script as NSString).range(of: "await agent").location
            try await wait("la deuxième ligne") {
                editor.selectedRange().location == expected && host.window.firstResponder === editor && host.isEnabled("script.graph")
            }
            return "Le curseur est sur le premier agent."
        }
        try await trace.record("retour-graphe", expecting: "Le graphe sélectionne l’agent de la ligne courante", host: host) {
            try await host.click("script.graph")
            try await wait("l’agent du script") {
                studio.tab == .graph && studio.nodeID == studio.graph?.flattened.first?.id && studio.inspectorOpen
            }
            return "Le premier agent et son inspecteur sont actifs."
        }
        try await trace.record("bloc", expecting: "Tab et Maj-Tab décalent les lignes sans les remplacer", host: host) {
            try await host.click("workflow.tab.Script")
            try await wait("le retour au document") { host.codeEditor === editor && host.window.firstResponder === editor }
            let start = (script as NSString).range(of: "  label:").location
            let end = (script as NSString).range(of: "};", options: .backwards).location
            editor.setSelectedRange(NSRange(location: start, length: end - start))
            editor.insertTab(nil)
            editor.breakUndoCoalescing()
            guard studio.source.contains("    label:"), studio.source.contains("    dw:") else {
                throw StudioError("Le bloc sélectionné a été remplacé.")
            }
            editor.insertBacktab(nil)
            try await wait("la restauration du bloc") { !studio.dirty && !studio.analyzing }
            return "Les deux décalages conservent le texte et les fins de ligne."
        }
        try await trace.record("saisie", expecting: "Les caractères composés, le retrait et les CRLF sont conservés", host: host) {
            let boundary = NSMaxRange((script as NSString).range(of: #"label: "Validation de la traduction","#))
            editor.setSelectedRange(NSRange(location: boundary, length: 0))
            editor.insertNewline(nil)
            editor.breakUndoCoalescing()
            guard studio.source.contains("\r\n  \r\n") else { throw StudioError("Retrait ou saut de ligne incorrect.") }
            editor.undoManager?.undo()
            try await wait("la première annulation") { !studio.dirty }
            let prompt = (script as NSString).range(of: "Réviser le café 🔬")
            let text = "Réviser le café 👨‍👩‍👧"
            editor.setSelectedRange(prompt)
            editor.insertText(text, replacementRange: prompt)
            editor.breakUndoCoalescing()
            try await wait("la validation du texte") { studio.dirty && !studio.analyzing && studio.graph != nil }
            guard let rendered = studio.graph?.flattened.last?.agent?.prompt?.text,
                  rendered.utf8.elementsEqual(text.utf8) else { throw StudioError("Le prompt a été altéré.") }
            return "Le graphe relit exactement le texte envoyé à l’éditeur."
        }
        let caret = editor.selectedRange()
        try await trace.record("annulation", expecting: "Un aller-retour par le graphe conserve curseur, Annuler et Rétablir", host: host) {
            try await host.click("workflow.tab.Graphe")
            try await wait("le graphe") { studio.tab == .graph }
            try await host.click("workflow.tab.Script")
            try await wait("la reprise du script") { host.window.firstResponder === editor }
            guard editor.selectedRange() == caret, editor.undoManager?.canUndo == true else {
                throw StudioError("Le curseur ou l’historique a été perdu.")
            }
            try await host.click("sidebar.library")
            try await wait("le retour à la bibliothèque") { studio.area == .library }
            return "La bibliothèque s’ouvre en gardant le fichier modifié."
        }
        try await trace.record("reprendre-edition", expecting: "La bibliothèque conserve la session de modification du document actif", host: host) {
            host.resize(to: size.width < 1000 ? CGSize(width: 1200, height: 780) : CGSize(width: 940, height: 570))
            try await host.click("library.file." + first.id)
            host.resize(to: size)
            try await wait("la session d’édition depuis la bibliothèque") {
                host.codeEditor === editor && host.window.firstResponder === editor
            }
            guard editor.selectedRange() == caret, editor.undoManager?.canUndo == true else {
                throw StudioError("L’ouverture de la bibliothèque a effacé le curseur ou l’historique du document actif.")
            }
            editor.undoManager?.undo()
            try await wait("le script d’origine") { !studio.dirty }
            editor.undoManager?.redo()
            try await wait("le rétablissement") { studio.dirty }
            editor.undoManager?.undo()
            try await wait("la fin de l’analyse") { !studio.dirty && !studio.analyzing }
            return "Annuler, rétablir puis annuler restaurent exactement le script CRLF."
        }
        try await trace.record("erreur", expecting: "La ligne de l’erreur est identifiable dans le texte", host: host) {
            editor.setSelectedRange(NSRange(location: offset, length: 0))
            editor.insertText("const erreur = ;\r\n", replacementRange: editor.selectedRange())
            editor.breakUndoCoalescing()
            try await host.click("workflow.tab.Graphe")
            try await wait("la sortie de l’éditeur") { studio.tab == .graph && host.rejectsMissingControl("script.line") }
            guard host.rejectsMissingControl("graph.node." + agent.id) else {
                throw StudioError("L’ancien graphe reste cliquable pendant l’analyse.")
            }
            try await host.click("workflow.tab.Script")
            try await wait("le diagnostic") { !studio.analyzing && studio.graphErrorLine == agent.line }
            try await host.click("script.error")
            try await wait("le retour à la ligne en erreur") { editor.selectedRange().location == offset }
            return "L’erreur est signalée à la ligne \(agent.line)."
        }
        try await trace.record("corriger", expecting: "Annuler fonctionne après Corriger à la ligne", host: host) {
            try await host.click("workflow.tab.Graphe")
            try await host.click("workflow.repair")
            try await wait("la correction") { host.window.firstResponder === editor && editor.selectedRange().location == offset }
            editor.undoManager?.undo()
            try await wait("le graphe valide") { !studio.analyzing && !studio.dirty && studio.graph != nil }
            guard try Data(contentsOf: first.url) == Data(script.utf8) else { throw StudioError("Le fichier a changé.") }
            return "Le graphe redevient valide, le fichier est intact."
        }
        try await trace.record("autre-document", expecting: "Même contenu, autre fichier et historique distinct", host: host) {
            studio.select(second)
            try await wait("le second document") { studio.tab == .graph && !studio.analyzing }
            try await host.click("workflow.tab.Script")
            try await wait("le nouvel éditeur") { host.codeEditor != nil && host.codeEditor !== editor }
            guard let other = host.codeEditor, other.selectedRange().location == 0,
                  other.undoManager?.canUndo == false, other.undoManager?.canRedo == false else {
                throw StudioError("Le nouveau fichier hérite du curseur ou de l’historique du précédent.")
            }
            return "L’éditeur commence à la première ligne avec son propre historique."
        }
    } catch {
        trace.recordPreparationError(error)
    }
    return trace.result(scenario: "workflow.script")
}

@MainActor
func verifyScriptPreview(output: URL) async -> FeedbackRun {
    let trace = FeedbackTrace(output: output, relativeOutput: "script-long", size: "540x430")
    let prefix = "export const meta = { name: \"Série\", description: \"Aperçu\" };\n"
    let rows = (1...8_000).map { "log(\"Vérifier la traduction \($0) 🧑🏽‍💻\");" }.joined(separator: "\n")
    let source = prefix + rows + "\nreturn await agent(\"Livrer le rapport\");"
    let last = (source as NSString).range(of: "return await").location
    let host = FeedbackHost(content: JavaScriptEditor(text: .constant(source), readOnly: true, line: 8_002),
                            size: CGSize(width: 540, height: 430))
    defer { host.close() }
    func colored(_ index: Int) -> Bool {
        guard let editor = host.codeEditor, editor.string.utf16.count > index else { return false }
        return editor.layoutManager?.temporaryAttribute(.foregroundColor, atCharacterIndex: index, effectiveRange: nil) != nil
    }
    do {
        try trace.setup()
        try await trace.record("derniere-ligne", expecting: "L’aperçu cible et colore la dernière ligne, sans pouvoir l’éditer", host: host) {
            try await wait("les couleurs de fin de script") {
                guard let editor = host.codeEditor else { return false }
                return editor.selectedRange().location == last && editor.visibleRect.minY > 0 && colored(last)
            }
            guard let editor = host.codeEditor, editor.isSelectable, !editor.isEditable, !editor.allowsUndo else {
                throw StudioError("Le script du Builder est modifiable.")
            }
            return "L’aperçu de 8 002 lignes affiche le dernier appel."
        }
        try await trace.record("premiere-ligne", expecting: "La navigation colore la nouvelle zone visible", host: host) {
            try await host.click("script.line")
            try await wait("le numéro de ligne") { (host.window.firstResponder as? NSTextView)?.isFieldEditor == true }
            try host.submitLine(1)
            try await wait("le début du script") {
                guard let editor = host.codeEditor else { return false }
                return editor.selectedRange().location == 0 && editor.visibleRect.minY < 20 && colored(0)
            }
            return "Le début du script est de nouveau visible et coloré."
        }
    } catch {
        trace.recordPreparationError(error)
    }
    return trace.result(scenario: "workflow.apercu-script")
}
