import AppKit
import SwiftUI
#if STUDIO_TEST_HOST
@testable import WorkflowStudio
#endif

@MainActor
private extension FeedbackHost {
    // SwiftUI exposes some AX nodes through Objective-C selectors without NSAccessibility conformance.
    // Native scroll views can omit the drawing surface from their children. Include visible hit targets.
    func element(_ id: String) -> AnyObject? {
        guard let bounds = try? control(id).frame, self.bounds.contains(CGPoint(x: bounds.midX, y: bounds.midY)) else { return nil }
        let location = CGPoint(x: bounds.midX, y: self.bounds.height - bounds.midY)
        return view.accessibilityHitTest(window.convertPoint(toScreen: location)) as AnyObject?
    }

    func auditButtons(required: [String]) throws -> String {
        var visited: [ObjectIdentifier: AnyObject] = [:]
        var names: [String: String] = [:]
        var count = 0
        func visit(_ item: AnyObject) throws {
            guard visited.updateValue(item, forKey: ObjectIdentifier(item)) == nil,
                  item.accessibilityRole?() != .scrollBar else { return }
            if item.accessibilityRole?() == .button {
                let id = item.accessibilityIdentifier?() ?? ""
                let name = item.accessibilityLabel?() ?? item.accessibilityTitle?() ?? ""
                guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw StudioError("Bouton sans nom accessible « \(id) » en \(item.accessibilityFrame?() ?? .zero).")
                }
                names[id] = name
                count += 1
            }
            for child in item.accessibilityChildren?() ?? [] { try visit(child as AnyObject) }
        }
        try visit(view)
        for id in controlIDs {
            if let item = element(id) { try visit(item) }
        }
        let missing = required.filter { names[$0] == nil }
        guard missing.isEmpty else { throw StudioError("Boutons absents de l’arbre d’accessibilité \(missing).") }
        return "\(count) boutons nommés."
    }

    // Native switches and menus expose their label separately. Preserve the editable child.
    func hasNamedGroup(_ prefix: String) -> Bool {
        let root = window.attachedSheet?.contentView ?? view
        return (root.accessibilityChildren() ?? []).contains { object in
            let group = object as AnyObject
            guard group.accessibilityIdentifier?()?.hasPrefix(prefix) == true,
                  group.accessibilityLabel?()?.isEmpty == false else { return false }
            return (group.accessibilityChildren?() ?? []).contains { child in
                let role = (child as AnyObject).accessibilityRole?()
                return role == .popUpButton || role == .button || role == .checkBox || role?.rawValue == "AXSwitch"
            }
        }
    }

    // macOS 26 no longer reports every SwiftUI button as focused through this
    // selector. The visible outline is drawn by the focus state itself.
    func focused(_ id: String) -> Bool {
        if element(id)?.isAccessibilityFocused?() == true { return true }
        guard let outline = try? control("focus.outline").frame, let target = try? control(id).frame else { return false }
        return outline.insetBy(dx: -1, dy: -1).contains(target)
    }

    func textArea(_ id: String) -> NSTextView? { element(id) as? NSTextView }
}

// sRGB palette checks, including the composited colors of the selected and inactive controls.
@MainActor
private func verifyContrast() throws -> String {
    func rgb(_ color: Color) throws -> [Double] {
        guard let color = NSColor(color).usingColorSpace(.sRGB) else { throw StudioError("Couleur hors de l’espace sRGB.") }
        return [color.redComponent, color.greenComponent, color.blueComponent]
    }
    func over(_ fg: [Double], _ bg: [Double], opacity: Double) -> [Double] {
        zip(fg, bg).map { $0 * opacity + $1 * (1 - opacity) }
    }
    func brightness(_ rgb: [Double]) -> Double {
        let c = rgb.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
        return 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2]
    }
    func ratio(_ a: [Double], _ b: [Double]) -> Double {
        let x = brightness(a), y = brightness(b)
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }
    let accent = try rgb(Palette.accent), card = try rgb(Palette.card), panel = try rgb(Palette.panel)
    let selected = ratio(accent, over(accent, panel, opacity: Palette.selectionOpacity))
    let disabled = ratio(over(try rgb(Palette.muted), card, opacity: Palette.disabledOpacity), card)
    let focus = ratio(accent, card)
    let report = String(format: "Onglet %.2f, texte désactivé %.2f, contour de focus %.2f.", selected, disabled, focus)
    guard selected >= 4.5, disabled >= 4.5, focus >= 3 else { throw StudioError(report) }
    return report
}

@MainActor
func verifyAccessibility(runtime: RuntimeSettings, storage: URL, output: URL, size: CGSize) async -> FeedbackRun {
    let resolution = "\(Int(size.width))x\(Int(size.height))"
    let name = "accessibility-" + resolution
    let trace = FeedbackTrace(output: output, relativeOutput: name, size: resolution)
    let studio = Studio(storage: storage.appendingPathComponent(name))
    studio.configure(runtime)
    // Only the local hosting view participates. No system accessibility client or global key events.
    let host = FeedbackHost(content: StudioView(studio: studio).environment(\.accessibilityEnabled, true), size: size)
    defer { host.close() }
    do {
        try trace.setup()
        try await wait("l’exemple") { !studio.analyzing && host.isEnabled("library.create") }
        guard let file = studio.selectedFile else { throw StudioError("Exemple absent.") }
        studio.select(file)
        try await trace.record("01-noms", expecting: "Navigation, onglets, nom de l’agent et boutons identifiables", host: host) {
            try await wait("le graphe") { host.isEnabled("graph.index") && host.textArea("agent.prompt") != nil }
            let controls = ["navigation.back", "workflow.inspector", "graph.index", "agent.section.details",
                            "agent.section.access", "agent.section.options", "agent.section.javascript", "agent.reveal"]
            let names = try host.auditButtons(required: controls + Studio.Tab.allCases.map { "workflow.tab.\($0.rawValue)" })
            guard host.element("agent.name")?.accessibilityLabel?() == "Nom de l’agent",
                  host.element("agent.section.details")?.isAccessibilitySelected?() == true else {
                throw StudioError("Le champ de nom ou la section active de l’inspecteur manque.")
            }
            return try names + " " + verifyContrast()
        }
        try await trace.record("02-consigne", expecting: "Tab et ⇧Tab déplacent le focus sans éditer la consigne", host: host) {
            guard let input = host.textArea("agent.prompt"), host.window.makeFirstResponder(input) else {
                throw StudioError("Impossible de placer le focus sur la consigne.")
            }
            let before = input.string
            try host.window.key(48, "\t")
            try await wait("la sortie de la consigne") { host.window.firstResponder !== input }
            try host.window.key(48, "\u{19}", modifiers: .shift)
            try await wait("le retour à la consigne") { host.window.firstResponder === input }
            guard !studio.dirty, before == input.string else { throw StudioError("Une tabulation a changé la consigne.") }
            return "Consigne intacte et aucun brouillon."
        }
        let details = "agent.section.details", access = "agent.section.access"
        try await trace.record("02a-onglets", expecting: "Tab, → puis Entrée ouvrent les accès sans éditer le nom", host: host) {
            try await host.click("agent.rename")
            try await wait("le nom à modifier") { (host.window.firstResponder as? NSTextView)?.isFieldEditor == true }
            // macOS keyboard navigation can include the pencil button before the inspector sections.
            for _ in 0..<4 {
                try host.window.key(48, "\t")
                try await Task.sleep(for: .milliseconds(50))
                if host.focused(details) { break }
            }
            guard host.focused(details) else { throw StudioError("Tab ignore les onglets de l’inspecteur.") }
            try host.window.key(124, "\u{f703}")
            try await wait("le focus sur Accès") { host.focused(access) && host.element(details)?.isAccessibilitySelected?() == true }
            try host.window.key(36, "\r")
            try await wait("les accès") { host.element(access)?.isAccessibilitySelected?() == true }
            guard !studio.dirty else { throw StudioError("Le nom de l’agent a changé.") }
            return "Le contour indique le focus et le soulignement indique la section ouverte."
        }
        try await trace.record("02b-recherche-js", expecting: "Espace rouvre Agent et ⌘F reste dans l’éditeur JavaScript", host: host) {
            try host.window.key(123, "\u{f702}")
            try await wait("le focus sur Agent") { host.focused(details) }
            try host.window.key(49, " ")
            try await wait("le retour à la consigne") { host.isEnabled("agent.prompt") }
            try host.window.key(123, "\u{f702}")
            try await wait("le focus sur JavaScript") { host.focused("agent.section.javascript") }
            try host.window.key(36, "\r")
            try await wait("les options JavaScript") { host.textArea("agent.raw") != nil }
            guard let code = host.textArea("agent.raw"), !studio.dirty else {
                throw StudioError("Le script a changé ou l’éditeur est inaccessible.")
            }
            try await wait("le focus de l’éditeur JavaScript") { host.window.firstResponder === code }
            try host.window.key(3, "f", modifiers: .command)
            try await wait("la barre de recherche du code") {
                code.enclosingScrollView?.isFindBarVisible == true && !host.isEnabled("graph.index.query")
            }
            try await wait("une barre de recherche sans rognage") {
                guard let bar = code.enclosingScrollView?.findBarView else { return false }
                return bar.bounds.width > 0 && bar.bounds.width >= bar.fittingSize.width
            }
            return "La barre native tient dans le volet. La recherche d’étapes reste fermée."
        }
        func inSearch() -> Bool {
            host.isEnabled("graph.index.query") && (host.window.firstResponder as? NSTextView)?.isFieldEditor == true
        }
        try await trace.record("03-escape", expecting: "⇧⌘F ouvre l’index et Échap rend le focus au bouton", host: host) {
            try host.window.key(3, "F", modifiers: [.command, .shift])
            try await wait("la recherche d’étapes", until: inSearch)
            try host.window.key(53, "\u{1b}")
            try await wait("le retour au bouton de l’index") { host.focused("graph.index") && !host.isEnabled("graph.index.query") }
            return "Liste fermée, bouton focalisé."
        }
        try await trace.record("04-selection", expecting: "Espace, ↓ et Entrée choisissent une autre carte et la focalisent", host: host) {
            let initial = studio.nodeID
            try host.window.key(49, " ")
            try await wait("la réouverture", until: inSearch)
            try host.window.key(125, "\u{f701}")
            try host.window.key(36, "\r")
            try await wait("le focus sur la carte") {
                guard let id = studio.nodeID, id != initial else { return false }
                return host.focused("graph.node.\(id)")
            }
            return "La sélection a changé."
        }
        try await trace.record("05-script", expecting: "Voir la ligne ouvre l’éditeur JavaScript nommé", host: host) {
            try await host.click("agent.reveal")
            try await wait("l’éditeur") {
                host.isEnabled("script.graph") && (host.window.firstResponder as? NSTextView)?.accessibilityLabel() == "Script JavaScript"
            }
            return try host.auditButtons(required: ["script.graph", "script.find", "script.line"])
        }
        try await trace.record("06-retour", expecting: "Le retour cible la même carte et les raccourcis gardent un seul onglet actif", host: host) {
            guard let id = studio.nodeID else { throw StudioError("Carte absente.") }
            try await host.click("script.graph")
            try await wait("le retour à la carte") { studio.nodeID == id && host.focused("graph.node.\(id)") }
            for (code, tab) in [(UInt16(20), Studio.Tab.code), (19, .run), (18, .graph)] {
                try host.window.key(code, String(tab.shortcut.character), modifiers: .command)
                try await wait("l’onglet \(tab.rawValue)") {
                    studio.tab == tab && Studio.Tab.allCases.allSatisfy {
                        host.element("workflow.tab.\($0.rawValue)")?.isAccessibilitySelected?() == ($0 == tab)
                    }
                }
            }
            return "Retour au graphe et raccourcis ⌘3, ⌘2, ⌘1 opérationnels."
        }
        try await trace.record("07-builder", expecting: "Tab depuis le message atteint le sélecteur de modèle", host: host) {
            try await host.click("sidebar.builder")
            try await wait("la saisie du Builder") {
                guard let input = host.textArea("builder.input") else { return false }
                return host.window.firstResponder === input
            }
            try host.window.key(48, "\t")
            try await wait("le bouton de modèle") { host.focused("builder.model") }
            return try host.auditButtons(required: ["builder.model", "builder.brief", "builder.send"])
        }
        try await trace.record("08-message", expecting: "⇧Tab revient au texte sans le modifier", host: host) {
            try host.window.key(48, "\u{19}", modifiers: .shift)
            try await wait("le retour au message") {
                guard let input = host.textArea("builder.input") else { return false }
                return host.window.firstResponder === input
            }
            guard studio.builder.input.isEmpty else { throw StudioError("Le message a changé.") }
            return "Aucun message modifié ou envoyé."
        }
        try await trace.record("09-autorisation", expecting: "Les réglages nomment le choix de connexion et l’autorisation", host: host) {
            try host.window.key(33, "[", modifiers: .command)
            try await host.click("workflow.settings")
            try await wait("les réglages et leurs contrôles natifs") {
                host.window.attachedSheet != nil && host.hasNamedGroup("workflow.enable.") && host.hasNamedGroup("connection.")
            }
            return "Le sélecteur et l’interrupteur restent présents dans leurs groupes nommés."
        }
        try await trace.record("10-filtre", expecting: "Le filtre d’historique indique ce qu’il filtre", host: host) {
            try host.window.attachedSheet?.key(53, "\u{1b}")
            try await wait("la fermeture des réglages") { host.window.attachedSheet == nil }
            try await host.click("navigation.history")
            try await wait("le sélecteur de l’historique") { host.hasNamedGroup("history.filter") }
            return "Le libellé est associé au menu natif."
        }
    } catch { trace.recordPreparationError(error) }
    return trace.result(scenario: "accessibility")
}
