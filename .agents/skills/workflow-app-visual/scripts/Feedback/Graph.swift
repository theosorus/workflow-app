import AppKit
import SwiftUI
#if STUDIO_TEST_HOST
@testable import WorkflowStudio
#endif

@MainActor
private extension FeedbackHost {
    func textView(withContents value: String) throws -> NSTextView {
        func find(_ root: NSView) -> NSTextView? {
            if let text = root as? NSTextView, text.isEditable && text.string == value { return text }
            for child in root.subviews {
                if let result = find(child) { return result }
            }
            return nil
        }
        guard let editor = find(view) else { throw StudioError("Éditeur introuvable dans la fenêtre de test.") }
        return editor
    }
    func replaceText(_ old: String, with new: String) throws {
        let editor = try textView(withContents: old)
        guard window.makeFirstResponder(editor) else { throw StudioError("Impossible de sélectionner l’éditeur.") }
        let range = NSRange(location: 0, length: (editor.string as NSString).length)
        editor.insertText(new, replacementRange: range)
    }
}

@MainActor
func verifyGraph(runtime: RuntimeSettings, storage: URL, output: URL, size: CGSize) async -> FeedbackRun {
    let resolution = "\(Int(size.width))x\(Int(size.height))"
    let trace = FeedbackTrace(output: output, relativeOutput: "graph-" + resolution, size: resolution)
    let studio = Studio(storage: storage.appendingPathComponent("graph-" + resolution, isDirectory: true))
    studio.configure(runtime)
    let host = FeedbackHost(studio: studio, size: size)
    defer { host.close() }
    do {
        try trace.setup()
        try await wait("le premier script") { !studio.analyzing }
        let url = studio.storage.appendingPathComponent("refonte-parcours-et-controle-de-la-qualite-du-projet.workflow.js")
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("atelier.workflow.js")
        let script = try String(contentsOf: fixture, encoding: .utf8)
        try Data(script.utf8).write(to: url)
        let workflow = WorkflowFile(path: url.path, title: "Refonte")
        studio.library.files.append(workflow)
        studio.select(workflow)
        try await wait("l’analyse de la refonte") { !studio.analyzing }
        guard let nodes = studio.graph?.flattened,
              let agent = nodes.first(where: { $0.kind == .agent && $0.title == "Audit de direction artistique" }),
              let prompt = agent.agent?.prompt?.text else {
            throw StudioError(studio.graphError ?? "Agent absent du graphe.")
        }
        let target = "graph.node." + agent.id
        let replacement = "🖌️ Vérifie le contraste puis résume les corrections prioritaires."
        try await trace.record("ouvrir-graphe", expecting: "Quatre branches, une boucle, six agents et un titre long", host: host) {
            guard nodes.filter({ $0.kind == .lane }).count >= 4, nodes.contains(where: { $0.kind == .loop }),
                  nodes.filter({ $0.kind == .agent }).count == 6 else {
                throw StudioError("Structure d’exemple inattendue.")
            }
            return "Le CLI a identifié six agents dans le script."
        }
        try await trace.record("ouvrir-agent", expecting: "Un clic sur une carte sélectionne le bon agent", host: host) {
            try await host.click(target)
            try await wait("la sélection de l’agent") { studio.nodeID == agent.id }
            try await wait("son prompt") { (try? host.textView(withContents: prompt)) != nil }
            return "Agent sélectionné à la ligne \(agent.line)."
        }
        try await trace.record("saisir-prompt", expecting: "L’éditeur de prompt active Appliquer", host: host) {
            try host.replaceText(prompt, with: replacement)
            try await wait("la modification du prompt") { host.isEnabled("agent.apply") }
            return "Le prompt saisi est visible, Appliquer est actif."
        }
        try await trace.record("rouvrir-inspecteur", expecting: "Un clic sur la même carte rouvre ses modifications", host: host) {
            try await host.click("inspector.close")
            try await wait("la fermeture de l’inspecteur") { !studio.inspectorOpen && !host.isEnabled("agent.apply") }
            try await host.click(target)
            try await wait("le retour du brouillon") {
                studio.inspectorOpen && host.isEnabled("agent.apply") && (try? host.textView(withContents: replacement)) != nil
            }
            return "La consigne reste disponible dans l’inspecteur."
        }
        try await trace.record("changer-agent", expecting: "Changer de carte préserve la consigne en attente", host: host) {
            guard let other = nodes.first(where: { $0.title == "Audit architecture UI" }),
                  let otherPrompt = other.agent?.prompt?.text else { throw StudioError("La troisième branche manque.") }
            try await host.click("graph.node." + other.id)
            try await wait("la consigne de la troisième branche") {
                studio.nodeID == other.id && (try? host.textView(withContents: otherPrompt)) != nil
            }
            try await host.click(target)
            try await wait("le retour sur le premier brouillon") {
                studio.nodeID == agent.id && host.isEnabled("agent.apply") && (try? host.textView(withContents: replacement)) != nil
            }
            guard studio.dirty && studio.source == script else { throw StudioError("Le script a changé trop tôt.") }
            return "Seule la carte modifiée contient la consigne en attente."
        }
        let saved = script.replacingOccurrences(of: prompt, with: replacement)
        try await trace.record("appliquer-prompt", expecting: "Appliquer modifie le JavaScript de l’agent choisi et enregistre le fichier", host: host) {
            try await host.click("agent.apply")
            try await wait("le nouveau graphe") { !studio.analyzing && studio.source.contains(replacement) && !studio.dirty }
            guard studio.graph != nil, try String(contentsOf: url, encoding: .utf8) == saved else {
                throw StudioError(studio.graphError ?? "Le fichier enregistré ne correspond pas au script.")
            }
            return "Le script a été réanalysé puis enregistré."
        }
        try await trace.record("reveler-source", expecting: "L’inspecteur ouvre le code à la ligne de l’agent", host: host) {
            try await host.click("agent.reveal")
            try await wait("l’éditeur JavaScript") { studio.tab == .code && studio.editorLine == agent.line }
            try await wait("le curseur dans la ligne ciblée") {
                guard let editor = try? host.textView(withContents: studio.source) else { return false }
                let before = (editor.string as NSString).substring(to: editor.selectedRange().location)
                return before.filter({ $0 == "\n" }).count + 1 == agent.line
            }
            return "Le curseur de l’éditeur se trouve à la ligne \(agent.line)."
        }
        try await trace.record("enregistrer", expecting: "Le fichier ne change que la consigne, et il ne reste rien à enregistrer", host: host) {
            guard try String(contentsOf: url, encoding: .utf8) == saved, studio.source == saved,
                  host.rejectsMissingControl("workflow.save") else {
                throw StudioError("Modification inattendue sur disque, ou Enregistrer reste proposé.")
            }
            return "Seul le prompt a changé."
        }
        let invalid = saved + "\nconst nom = ;"
        try await trace.record("signaler-erreur", expecting: "Une erreur JavaScript désactive le graphe et explique la ligne", host: host) {
            try host.replaceText(saved, with: invalid)
            try await wait("la validation") { studio.graphError != nil && !studio.analyzing && studio.graph == nil }
            guard let error = studio.graphError, error.contains("Ligne") else {
                throw StudioError("Aucune ligne indiquée pour l’erreur JavaScript.")
            }
            return error
        }
        try await trace.record("graphe-indisponible", expecting: "Le graphe dégradé ne montre aucun agent obsolète", host: host) {
            try await host.click("workflow.tab.Graphe")
            try await wait("le graphe invalide") { studio.tab == .graph }
            guard host.rejectsMissingControl(target) else { throw StudioError("Nœud périmé toujours visible.") }
            return "Graphe absent pour le script invalide."
        }
        try await trace.record("reparer-script", expecting: "Le retour au Script permet de corriger l’erreur", host: host) {
            try await host.click("workflow.repair")
            try await wait("le code invalide") { (try? host.textView(withContents: invalid)) != nil }
            try host.replaceText(invalid, with: saved)
            try await wait("le rétablissement du graphe") { studio.graph != nil && !studio.analyzing && !studio.dirty }
            try await host.click("workflow.tab.Graphe")
            try await wait("le retour au graphe") { studio.tab == .graph && host.isEnabled(target) }
            return "Le graphe est valide."
        }
        try await trace.record("verifier-simulation", expecting: "Toutes les branches, les deux tours et la rédaction sont simulés", host: host) {
            var options = LaunchOptions(directory: studio.storage.path)
            options.args = #"{"redaction":true}"#
            try studio.launch(options, simulateOnly: true)
            try await wait("la simulation du workflow modifié") { !studio.running }
            guard let run = studio.liveRun, run.status == "completed", run.agents.count == 7,
                  run.agents.allSatisfy({ $0.call.executor == "fake" }),
                  run.agents.filter({ $0.call.requestedExecutor == "codex" }).count == 6 else {
                throw StudioError(studio.liveRun?.error ?? "Simulation incomplète ou routage inattendu.")
            }
            return "Sept appels simulés dont six agents explicitement confiés à Codex dans le script."
        }
    } catch {
        trace.recordPreparationError(error)
    }
    return trace.result(scenario: "workflow.graphe")
}

@MainActor
private extension FeedbackHost {
    func graphFrame(_ node: GraphNode) throws -> CGRect {
        try control("graph.node." + node.id).frame
    }

    func searchGraph(_ value: String) throws {
        func field(in root: NSView) -> NSTextField? {
            if let input = root as? NSTextField, input.isEditable { return input }
            for child in root.subviews {
                if let result = field(in: child) { return result }
            }
            return nil
        }
        guard let search = field(in: view), window.makeFirstResponder(search),
              let editor = window.firstResponder as? NSTextView else {
            throw StudioError("Le champ de recherche des étapes est introuvable.")
        }
        editor.insertText(value, replacementRange: NSRange(location: 0, length: (editor.string as NSString).length))
    }

    func graphKey(_ code: UInt16, _ text: String) throws {
        for kind: NSEvent.EventType in [.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(with: kind, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)
            else { throw StudioError("Impossible de créer l’événement clavier.") }
            window.sendEvent(event)
        }
    }
}

@MainActor
func verifyGraphNavigation(runtime: RuntimeSettings, storage: URL, output: URL) async -> FeedbackRun {
    let trace = FeedbackTrace(output: output, relativeOutput: "index-graphe", size: "440x470")
    let studio = Studio(storage: storage.appendingPathComponent("index-graphe", isDirectory: true))
    studio.configure(runtime)
    do {
        try trace.setup()
        var source = #"export const meta = { name: "Audit", description: "36 agents" };"#
        for index in 1...36 {
            if index % 4 == 1 { source += "\nphase(\"Audit thématique \((index + 3) / 4)\");" }
            source += "\nawait agent(\"Rapport \(index)\", { label: \"Agent de synthèse \(index)\", dw: { executor: \"codex\" } });"
        }
        source += "\nreturn 42;"
        let graph = try await studio.runtime.graph(of: source, filename: "long.workflow.js")
        let agents = graph.flattened.filter { $0.kind == .agent }
        guard agents.count == 36 else { throw StudioError("Le graphe devrait comporter 36 agents.") }
        try await wait("l’ouverture de la bibliothèque") { !studio.analyzing }
        studio.nodeID = agents.first?.id
        let size = CGSize(width: 440, height: 470)
        var clicks = 0
        let selection = Binding(get: { studio.nodeID }, set: { clicks += 1; studio.nodeID = $0 })
        let host = FeedbackHost(content: WorkflowCanvas(graph: graph, selection: selection), size: size)
        defer { host.close() }
        func centered(_ node: GraphNode) -> Bool {
            guard let card = try? host.graphFrame(node) else { return false }
            return abs(card.midX - size.width / 2) < 2 && abs(card.midY - (size.height - 41) / 2) < 2
        }
        try await trace.record("ouvrir-index", expecting: "L’index peut retrouver une étape hors du panneau", host: host) {
            try await host.click("graph.index")
            try await wait("le champ de recherche") { host.isEnabled("graph.index.query") }
            guard try host.graphFrame(agents[28]).minY > size.height else { throw StudioError("L’agent 29 est déjà visible.") }
            return "Les 36 agents et les phases sont parcourables."
        }
        try await trace.record("chercher-agent", expecting: "Une recherche sans accents retrouve l’agent 29", host: host) {
            try host.searchGraph("synthese 29")
            try await wait("le filtrage") { host.rejectsMissingControl("graph.index." + agents[0].id) }
            try await host.click("graph.index." + agents[28].id)
            try await wait("le centrage du résultat") { studio.nodeID == agents[28].id && centered(agents[28]) }
            return "L’agent 29 est sélectionné et centré."
        }
        try await trace.record("naviguer-clavier", expecting: "Les flèches et Entrée sélectionnent l’agent 30", host: host) {
            try await host.click("graph.index")
            try await wait("la réouverture de la liste") { host.isEnabled("graph.index.query") }
            try host.searchGraph("synthese 3")
            try await wait("la liste filtrée") { host.rejectsMissingControl("graph.index." + agents[28].id) }
            try host.graphKey(125, "\u{f701}")
            try host.graphKey(36, "\r")
            try await wait("la sélection au clavier") { studio.nodeID == agents[29].id && centered(agents[29]) }
            return "L’agent 30 est sélectionné, le champ de recherche s’est refermé."
        }
        try await trace.record("agrandir-graphe", expecting: "Le zoom conserve la région et l’agent sélectionné reste cliquable", host: host) {
            let agent = agents[29]
            let previous = try host.graphFrame(agent)
            try await host.click("graph.zoom.in")
            try await wait("le maintien du cadrage") {
                guard let frame = try? host.graphFrame(agent) else { return false }
                return frame.width > previous.width && centered(agent)
            }
            let before = clicks
            try await host.click("graph.node." + agent.id)
            try await wait("le clic répété") { clicks > before && studio.nodeID == agent.id }
            return "Le centre est stable et un nouveau clic sélectionne le même agent."
        }
        try await trace.record("vue-ensemble", expecting: "La vue d’ensemble montre le premier et le dernier agent", host: host) {
            try await host.click("graph.fit")
            try await wait("la vue d’ensemble") {
                guard let first = try? host.graphFrame(agents[0]), let last = try? host.graphFrame(agents[35]) else { return false }
                return first.minY > 0 && last.maxY < size.height - 40
            }
            return "Le graphe complet tient dans la zone visible."
        }
        try await trace.record("retour-agent", expecting: "Un clic sur une carte en vue d’ensemble rétablit sa lisibilité", host: host) {
            let agent = agents[8]
            try await host.click("graph.node." + agent.id)
            try await wait("le retour au zoom normal") {
                guard let card = try? host.graphFrame(agent) else { return false }
                return studio.nodeID == agent.id && centered(agent) && card.width > 150
            }
            return "Le neuvième agent est centré en taille de lecture."
        }
    } catch {
        trace.recordPreparationError(error)
    }
    return trace.result(scenario: "workflow.navigation")
}
