import AppKit
import SwiftUI
import ObjectiveC

// Test-only invisible geometry markers in this copy of the view modifier.
// Their frames use the actual containing NSWindow, including nested sheets.
@MainActor
final class NativeTarget: NSView {
    static let registry = NSHashTable<NativeTarget>.weakObjects()
    var key = ""
    var active = false
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { Self.registry.add(self) }
    }
}

struct NativeMarker: NSViewRepresentable {
    let key: String
    let active: Bool

    func makeNSView(context: Context) -> NativeTarget {
        let view = NativeTarget()
        view.setAccessibilityElement(false)
        return view
    }

    func updateNSView(_ view: NativeTarget, context: Context) {
        view.key = key
        view.active = active
    }
}

// Only in this isolated test executable. Covers sheets opened by another SwiftUI
// sheet, whose window is created by SwiftUI itself, and the Builder's popover.
@MainActor
private extension NSWindow {
    @objc dynamic func dwPilotBeginSheet(_ child: NSWindow, completionHandler: ((NSApplication.ModalResponse) -> Void)?) {
        child.alphaValue = 0
        child.animationBehavior = .none
        dwPilotBeginSheet(child, completionHandler: completionHandler)
    }

    @objc dynamic func dwPilotOrder(_ place: NSWindow.OrderingMode, relativeTo otherWindowNumber: Int) {
        if place != .out {
            alphaValue = 0
            animationBehavior = .none
        }
        dwPilotOrder(place, relativeTo: otherWindowNumber)
    }

    @objc dynamic func dwPilotSetAlphaValue(_ value: CGFloat) { dwPilotSetAlphaValue(0) }

    static func installInvisibility() throws {
        for (selector, replacement) in [
            (#selector(setter: NSWindow.alphaValue), #selector(NSWindow.dwPilotSetAlphaValue(_:))),
            (#selector(NSWindow.beginSheet(_:completionHandler:)), #selector(NSWindow.dwPilotBeginSheet(_:completionHandler:))),
            (#selector(NSWindow.order(_:relativeTo:)), #selector(NSWindow.dwPilotOrder(_:relativeTo:)))
        ] {
            guard let original = class_getInstanceMethod(NSWindow.self, selector),
                  let hidden = class_getInstanceMethod(NSWindow.self, replacement) else {
                throw StudioError("Impossible de masquer les fenêtres du pilote.")
            }
            method_exchangeImplementations(original, hidden)
        }
    }
}

@MainActor
private func waitFor(_ label: String, _ check: () -> Bool) async throws {
    let deadline = SuspendingClock.now.advanced(by: .seconds(8))
    while !check(), SuspendingClock.now < deadline { try await Task.sleep(for: .milliseconds(40)) }
    if !check() { throw StudioError("Délai dépassé · \(label)") }
}

@MainActor
private func settle(_ ms: Int = 180) async throws {
    try await Task.sleep(for: .milliseconds(ms))
    for window in NSApp.windows where window.isVisible {
        guard window.alphaValue == 0 else {
            window.alphaValue = 0
            throw StudioError("La fenêtre du pilote devait rester invisible.")
        }
    }
}

@MainActor
private func key(in window: NSWindow, code: UInt16, text: String, modifiers: NSEvent.ModifierFlags = []) throws {
    guard window.alphaValue == 0, window.isVisible, window.attachedSheet == nil,
          NSApp.activationPolicy() == .prohibited else { throw StudioError("Fenêtre inactive.") }
    for kind in [NSEvent.EventType.keyDown, .keyUp] {
        guard let event = NSEvent.keyEvent(with: kind, location: .zero, modifierFlags: modifiers,
                                           timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: window.windowNumber, context: nil, characters: text,
                                           charactersIgnoringModifiers: text, isARepeat: false, keyCode: code) else {
            throw StudioError("Touche indisponible.")
        }
        if kind == .keyDown && window.performKeyEquivalent(with: event) { return }
        guard modifiers.isEmpty else { throw StudioError("Le raccourci n’a pas été traité par la fenêtre active du pilote.") }
        window.sendEvent(event)
    }
}

@MainActor
private func click(in window: NSWindow, frame: CGRect) throws {
    guard window.alphaValue == 0, window.isVisible, window.attachedSheet == nil,
          NSApp.activationPolicy() == .prohibited, let bounds = window.contentView, !frame.isEmpty,
          bounds.convert(bounds.bounds, to: nil).insetBy(dx: -1, dy: -1).contains(frame) else {
        throw StudioError("Contrôle hors fenêtre ou inactif \(frame).")
    }
    let point = NSPoint(x: frame.midX, y: frame.midY)
    for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
        guard let event = NSEvent.mouseEvent(with: kind, location: point, modifierFlags: [],
                                             timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                             context: nil, eventNumber: 1, clickCount: 1, pressure: kind == .leftMouseDown ? 1 : 0) else {
            throw StudioError("Clic indisponible.")
        }
        window.sendEvent(event)
    }
}

@MainActor
private func screenshot(_ window: NSWindow, output: URL, name: String) throws {
    guard let content = window.contentView, window.alphaValue == 0 else { throw StudioError("Fenêtre du pilote indisponible.") }
    let view = content.superview ?? content
    view.layoutSubtreeIfNeeded()
    let bounds = view.bounds
    guard let rep = view.bitmapImageRepForCachingDisplay(in: bounds) else { throw StudioError("Aperçu indisponible.") }
    view.cacheDisplay(in: bounds, to: rep)
    guard let png = rep.representation(using: .png, properties: [:]) else { throw StudioError("Image indisponible.") }
    try png.write(to: output.appendingPathComponent(name + ".png"))
}

private struct Step: Encodable {
    let id: String
    let observed: String
    let file: String
    let sheets: Int
    let frame: CGRect
    let subject: CGRect
}

private struct NativeRun: Encodable {
    let size: String
    let steps: [Step]
    let error: String?
}

@MainActor
private final class NativeSurface {
    let window: NSWindow
    let studio: Studio
    let output: URL
    var steps: [Step] = []

    init(window: NSWindow, studio: Studio, output: URL) {
        self.window = window
        self.studio = studio
        self.output = output
    }
}

@MainActor
private extension NativeSurface {

    func checkInitialFocus(source: String) async throws {
        guard !(window.firstResponder is NSTextView), studio.agentDrafts.isEmpty, !studio.dirty,
              let id = studio.nodeID, let name = studio.graph?.flattened.first(where: { $0.id == id })?.title else {
            throw StudioError("Le nom ou la consigne prend le focus dès l’ouverture du graphe.")
        }
        try key(in: window, code: 1, text: "s", modifiers: [.control, .command])
        try await settle()
        try key(in: window, code: 40, text: "k", modifiers: .command)
        try await waitFor("le champ de recherche") { self.studio.searchOpen && self.window.attachedSheet != nil }
        try await settle()
        try await escape()
        try key(in: window, code: 7, text: "x")
        try await settle()
        guard !(window.firstResponder is NSTextView), !studio.searchOpen, studio.source == source,
              studio.agentDrafts.isEmpty, !studio.dirty else {
            throw StudioError("Une touche après la recherche a modifié un agent.")
        }
        try capture("03a-focus", "Après ⌃⌘S, ⌘K et Échap, une lettre laisse le titre et la consigne intacts.", depth: 0)
        // With full keyboard access, Tab can visit other controls first.
        for _ in 0..<24 {
            try key(in: window, code: 48, text: "\t")
            try await settle(50)
            if let editor = window.firstResponder as? NSTextView, editor.isFieldEditor, editor.string == name { break }
        }
        guard let editor = window.firstResponder as? NSTextView, editor.isFieldEditor, editor.string == name else {
            throw StudioError("Tab ne donne pas accès au nom de l’agent.")
        }
        try key(in: window, code: 40, text: "k", modifiers: .command)
        try await waitFor("la recherche pendant le renommage") { self.studio.searchOpen && self.window.attachedSheet != nil }
        try await settle()
        try await escape()
        guard studio.agentDrafts.isEmpty, !studio.dirty, studio.source == source else {
            throw StudioError("Un raccourci a modifié le titre depuis son éditeur.")
        }
        try await hit("agent.rename")
        guard let field = window.firstResponder as? NSTextView, field.isFieldEditor, field.string == name else {
            throw StudioError("Le crayon n’a pas activé le renommage.")
        }
        field.insertText("Relire le guide", replacementRange: NSRange(location: 0, length: field.string.utf16.count))
        try await waitFor("la modification volontaire") { self.studio.agentDrafts[id]?.fields[.label] == "Relire le guide" }
        try capture("03b-renommer", "Tab et le crayon donnent toujours accès au titre. Le renommage volontaire crée un brouillon.", depth: 0)
        field.insertText(name, replacementRange: NSRange(location: 0, length: field.string.utf16.count))
        try await waitFor("le titre d’origine") { self.studio.agentDrafts.isEmpty && !self.studio.dirty }
        try key(in: window, code: 1, text: "s", modifiers: [.control, .command])
        try await settle()
    }

    func get(_ id: String) -> NativeTarget? {
        let matches = NativeTarget.registry.allObjects.filter { view in
            view.key == id && view.window?.isVisible == true && view.window?.alphaValue == 0 &&
            !view.isHiddenOrHasHiddenAncestor && !view.bounds.isEmpty
        }
        return matches.count == 1 ? matches[0] : nil
    }

    func hit(_ id: String) async throws {
        try await waitFor(id) { self.get(id)?.active == true }
        guard let target = get(id), let window = target.window else { throw StudioError("Cible absente \(id)") }
        let rect = target.convert(target.bounds, to: nil)
        print("CLICK", id, rect, type(of: window))
        try click(in: window, frame: rect)
        try await settle(280)
    }

    func capture(_ id: String, _ observed: String, depth: Int, popover: NSWindow? = nil) throws {
        let item = popover ?? leaf
        var actual = 0
        var root = window
        while let child = root.attachedSheet {
            actual += 1
            guard child.sheetParent === root, child.isSheet, child.alphaValue == 0,
                  child.frame.size == CGSize(width: 760, height: 530),
                  window.frame.insetBy(dx: -1, dy: -1).contains(child.frame) else {
                throw StudioError("Feuille \(actual) hors cadre \(child.frame), fenêtre \(window.frame).")
            }
            root = child
        }
        guard actual == depth, item.alphaValue == 0, item.isVisible else {
            throw StudioError("\(id) · \(actual) feuille(s), \(depth) attendue(s).")
        }
        try screenshot(item, output: output, name: id)
        let file = id + ".png"
        steps.append(Step(id: id, observed: observed, file: file, sheets: actual, frame: window.frame, subject: item.frame))
        print("STEP", id, observed, "FEUILLES", actual)
    }

    func resize(_ size: CGSize) async throws {
        let origin = NSPoint(x: round(window.frame.midX - size.width / 2), y: round(window.frame.midY - size.height / 2))
        window.setFrame(NSRect(origin: origin, size: size), display: false)
        try await settle(300)
        guard window.frame.size == size, window.minSize == CGSize(width: 940, height: 570) else {
            throw StudioError("Taille \(window.frame.size), minimum \(window.minSize), attendu \(size).")
        }
    }

    func checkTitle() throws -> String {
        let native = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap { key -> NSRect? in
            guard let button = window.standardWindowButton(key), !button.isHiddenOrHasHiddenAncestor else { return nil }
            return button.convert(button.bounds, to: nil)
        }
        guard native.count == 3, let content = window.contentView, let first = get("sidebar.toggle") else {
            throw StudioError("Les boutons système ou la barre latérale manquent.")
        }
        let limits = content.convert(content.bounds, to: nil).insetBy(dx: -1, dy: -1)
        for id in ["sidebar.toggle", "navigation.back", "workflow.settings", "workflow.launch", "navigation.settings"] {
            guard let marker = get(id), marker.window === window else { throw StudioError("Contrôle absent \(id).") }
            let rect = marker.convert(marker.bounds, to: nil)
            guard limits.contains(rect), !native.contains(where: { $0.intersects(rect) }) else {
                throw StudioError("Le contrôle \(id) sort du cadre ou recouvre les boutons système \(rect).")
            }
        }
        let edge = native.map(\.maxX).max() ?? 0
        let gap = first.convert(first.bounds, to: nil).minX - edge
        guard gap > 0 else { throw StudioError("La barre latérale recouvre les boutons système.") }
        return "\(Int(window.frame.width))×\(Int(window.frame.height)) · trois boutons système. Espace avant la commande latérale \(Int(gap)) pt."
    }

    func submit() async throws {
        let active = leaf
        guard active !== window, active.alphaValue == 0 else { throw StudioError("Pas de feuille à valider.") }
        try key(in: active, code: 36, text: "\r", modifiers: .command)
        try await waitFor("validation au clavier") { self.leaf !== active }
        try await settle(250)
    }

    var leaf: NSWindow {
        var result = window
        while let child = result.attachedSheet { result = child }
        return result
    }

    func escape() async throws {
        let target = leaf
        guard target !== window, target.alphaValue == 0 else { throw StudioError("Annulation sans feuille.") }
        try key(in: target, code: 53, text: "\u{1b}")
        try await waitFor("fermeture de la feuille") { self.leaf !== target }
        try await settle(200)
    }
}

@MainActor
private extension NativeSurface {
    func verify(_ size: CGSize) async throws {
        let studio = self.studio
        let alternate = size.width == 940 ? CGSize(width: 1200, height: 780) : CGSize(width: 940, height: 570)
        try await waitFor("le graphe") { studio.canLaunch && self.get("workflow.launch")?.active == true }
        try await resize(size)
        let source = studio.source
        guard !(window.firstResponder is NSTextView) else {
            throw StudioError("Un champ de texte est actif avant toute interaction avec le graphe.")
        }
        try capture("01-fenetre", try checkTitle(), depth: 0)
        try await hit("sidebar.toggle")
        try capture("02-barre", try checkTitle(), depth: 0)
        try await hit("sidebar.toggle")
        try await resize(alternate)
        try capture("03-taille", try checkTitle(), depth: 0)
        try await resize(size)
        try await checkInitialFocus(source: source)
        try await hit("workflow.launch")
        guard studio.runSetup && get("workflow.setup.directory") != nil else { throw StudioError("Feuille de simulation absente.") }
        try capture("04-lancement", "La feuille de simulation est entièrement visible.", depth: 1)
        try await escape()
        guard !studio.running, !studio.runSetup, studio.liveRun == nil else { throw StudioError("L’annulation a lancé le script.") }
        try capture("05-annuler", "Échap a fermé la feuille sans lancer le script.", depth: 0)
        try await hit("workflow.settings")
        try await hit("workflow.harness.codex")
        try await hit("workflow.model.dw-balanced")
        try await hit("workflow.default.codex")
        guard get("workflow.default.fake") != nil else { throw StudioError("Le modèle choisi n’est pas actif.") }
        try capture("06-reglages", "Codex et le modèle de démonstration sont choisis dans le brouillon.", depth: 1)
        try await hit("workflow.setup.connections")
        guard get("connections.harness.codex") != nil else { throw StudioError("Profil Codex absent.") }
        try capture("07-connexions", "La deuxième feuille est attachée aux réglages.", depth: 2)
        try await resize(alternate)
        try await hit("connections.tab.runtime")
        try capture("08-redimensionner", "Les deux feuilles restent dans le cadre après changement de taille.", depth: 2)
        try await escape()
        guard studio.workflowSettingsOpen, studio.selectedFile?.launch?.harness != .codex, get("workflow.default.fake") != nil else {
            throw StudioError("Le parent a perdu ou enregistré le brouillon lors de l’annulation de la deuxième feuille.")
        }
        try capture("09-parent", "Échap conserve le choix en attente dans la feuille parente.", depth: 1)
        try await resize(size)
        try await hit("workflow.setup.connections")
        try await submit()
        guard studio.workflowSettingsOpen, !studio.running, studio.selectedFile?.launch?.harness != .codex else {
            throw StudioError("Le raccourci de Connexions s’est propagé au workflow.")
        }
        try capture("10-retour", "⌘↩ agit uniquement sur la feuille de Connexions.", depth: 1)
        try await submit()
        guard studio.selectedFile?.launch?.harness == .codex, !studio.running else { throw StudioError("Réglage Codex absent.") }
        try capture("11-enregistrer", "Le modèle est enregistré avec le workflow, sans appel réel.", depth: 0)
        try await hit("workflow.launch")
        guard get("workflow.setup.simulate")?.active == true else { throw StudioError("Simulation ponctuelle absente.") }
        try capture("12-reel", "Lancer présente le choix explicite d’une simulation ponctuelle.", depth: 1)
        try await hit("workflow.setup.simulate")
        try await waitFor("le premier bilan") { !studio.running && !studio.runSetup && self.leaf === self.window }
        guard let first = studio.liveRun, first.harness == .fake, first.status == "completed", first.agents.count == 4,
              studio.selectedFile?.launch?.harness == .codex else { throw StudioError("Simulation ponctuelle ou modèle enregistré perdus.") }
        try capture("13-simulation", "Les quatre appels simulés conservent Codex par défaut.", depth: 0)
        try await hit("workflow.settings")
        try await hit("workflow.default.fake")
        try await submit()
        guard studio.selectedFile?.launch?.harness == .fake,
              studio.selectedFile?.launch?.rules[.codex]?.effectiveModel == "dw-balanced" else {
            throw StudioError("La simulation a supprimé le modèle autorisé.")
        }
        try await hit("workflow.launch")
        try await submit()
        try await waitFor("le second bilan") { !studio.running && studio.liveRun?.executionID != first.executionID }
        guard let second = studio.liveRun, second.harness == .fake, second.status == "completed",
              second.result == first.result, second.agents.count == 4 else { throw StudioError("Simulation au clavier incohérente.") }
        try capture("14-clavier", "⌘↩ déclenche la simulation et renvoie le même bilan.", depth: 0)
        try await hit("navigation.settings")
        guard studio.settingsOpen else { throw StudioError("Les connexions globales ne se sont pas ouvertes.") }
        try capture("15-global", "Les connexions s’ouvrent aussi depuis la barre latérale.", depth: 1)
        try await escape()
        try await hit("workflow.iterate")
        try await hit("builder.model")
        try await hit("builder.model.harness.codex")
        try await waitFor("le catalogue du Builder") { self.get("builder.model.option.dw-balanced") != nil }
        guard let pop = get("builder.model.option.dw-balanced")?.window, pop !== window else {
            throw StudioError("Le sélecteur ne s’est pas ouvert en popover.")
        }
        try capture("16-choix", "Le sélecteur natif propose les trois modèles locaux.", depth: 0, popover: pop)
        try await hit("builder.model.option.dw-balanced")
        try await waitFor("la fermeture du sélecteur") { !pop.isVisible && studio.builder.modelChoice.model == "dw-balanced" }
        try capture("17-modele", "Le modèle choisi est visible sans envoyer de message.", depth: 0)
        try await hit("builder.model")
        try await hit("builder.model.connections")
        guard studio.settingsOpen, studio.settingsHarness == .codex else { throw StudioError("La connexion du Builder est incorrecte.") }
        try capture("18-builder", "Le sélecteur du Builder ouvre la feuille du profil Codex.", depth: 1)
        try await escape()
        guard studio.inBuilder, !studio.settingsOpen, studio.source == source, studio.agentDrafts.isEmpty, !studio.dirty else {
            throw StudioError("Le script ou un agent a été modifié en parcourant les feuilles.")
        }
        try capture("19-fin", "Retour au Builder avec le même script et aucun brouillon d’agent.", depth: 0)
    }
}

@MainActor
enum NativeWindowPilot {
    private static var scheduled = false

    static func prepare() -> Studio {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let arguments = CommandLine.arguments
        guard NSApp.activationPolicy() == .prohibited, arguments.count == 5,
              ["940x570", "1200x780"].contains(arguments[4]),
              arguments[1].hasSuffix("/catalog-fixture.js"),
              let home = ProcessInfo.processInfo.environment["HOME"], arguments[2].hasPrefix(home + "/") else {
            print("Lancement réservé au pilote macOS isolé.")
            exit(2)
        }
        do { try NSWindow.installInvisibility() } catch {
            print(error.localizedDescription)
            exit(2)
        }
        let studio = Studio(storage: URL(fileURLWithPath: arguments[2]))
        studio.configure(RuntimeSettings(cli: arguments[1]))
        if let file = studio.selectedFile { studio.select(file) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) {
            print("Le test natif dépasse une minute.")
            exit(3)
        }
        return studio
    }

    static func schedule(_ studio: Studio, open: OpenWindowAction) {
        guard !scheduled else { return }
        scheduled = true
        // A prohibited process can start without creating its initial Window.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            guard NSApp.activationPolicy() == .prohibited else { exit(2) }
            if !NSApp.windows.contains(where: { $0.isVisible }) { open(id: "workspace") }
            Task { await run(studio) }
        }
    }

    private static func run(_ studio: Studio) async {
        let args = CommandLine.arguments
        let output = URL(fileURLWithPath: args[3])
        let name = args[4]
        let size = name == "940x570" ? CGSize(width: 940, height: 570) : CGSize(width: 1200, height: 780)
        var surface: NativeSurface?
        var failure: String?
        do {
            try await waitFor("la fenêtre principale") {
                NSApp.windows.contains { $0.isVisible && $0.frame.width >= 900 && $0.alphaValue == 0 }
            }
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.frame.width >= 900 }),
                  window.styleMask.isSuperset(of: [.titled, .closable, .resizable, .fullSizeContentView]),
                  window.titlebarAppearsTransparent, window.titleVisibility == .hidden else {
                throw StudioError("Fenêtre ou barre de titre inattendue.")
            }
            window.appearance = NSAppearance(named: .darkAqua)
            let host = NativeSurface(window: window, studio: studio, output: output)
            surface = host
            try await host.verify(size)
        } catch {
            failure = error.localizedDescription
            if let surface { try? screenshot(surface.leaf, output: output, name: "error") }
            print("ÉCHEC", name, error.localizedDescription)
        }
        let report = NativeRun(size: name, steps: surface?.steps ?? [], error: failure)
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            try encoder.encode(report).write(to: output.appendingPathComponent("native.json"))
        } catch {
            print(error.localizedDescription)
            exit(2)
        }
        if failure != nil { exit(1) }
        print("OK", name, report.steps.count)
        exit(0)
    }
}
