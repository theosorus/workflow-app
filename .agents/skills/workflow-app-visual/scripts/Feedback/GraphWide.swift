import AppKit
import SwiftUI
#if STUDIO_TEST_HOST
@testable import WorkflowStudio
#endif

private func wideGraphSource() -> String {
    let pages = ["Accueil", "Recherche", "Catalogue", "Fiche produit", "Panier", "Paiement", "Espace client", "Assistance"]
    let actions = [
        "Cartographier les points d’entrée et les sorties",
        "Simplifier le passage vers la prochaine étape",
        "Vérifier l’accessibilité au clavier et la hiérarchie des actions",
        "Contrôler les contrastes et les tailles de caractères",
        "Analyser les messages de confirmation et les erreurs",
        "Adapter les composants à l’affichage mobile",
        "Préparer le scénario de validation de bout en bout",
        "Confirmer la prise en charge du mode sombre",
    ]
    func call(_ title: String) -> String {
        #"agent("Vérifie les parcours sur l’ensemble des écrans. Propose les corrections prioritaires.", { label: "\#(title)", model: "gpt-6.1-terra", dw: { executor: "codex" } })"#
    }
    var source = """
    export const meta = { name: "Refonte DA et parcours de l’application", description: "Auditer les écrans et améliorer les parcours." };
    phase("Cartographie");
    await \(call("Cartographe de l’application"));
    phase("Audits spécialisés");
    await parallel([
      () => \(call("Audit UX et parcours")),
      () => \(call("Audit de direction artistique")),
      () => \(call("Audit architecture UI")),
      () => \(call("Audit accessibilité et qualité"))
    ]);
    phase("Orchestration");
    for (let tour = 0; tour < 2; ++tour) {
      await \(call("Orchestrateur · direction et plan"));
    }
    phase("Fondations");
    if (args?.relecture) { await \(call("Architecte UI · fondations et navigation principale")); }
    phase("Refonte des pages et vérification des parcours par équipe");
    await parallel([
    """
    for page in pages {
        source += "\n  async () => {"
        for (i, action) in actions.enumerated() {
            if i == 1 { source += "\n    for (let passage = 0; passage < 2; ++passage) {" }
            if i == 2 { source += "\n      for (let essai = 0; essai < 2; ++essai) {" }
            source += "\n        await \(call(page + " · " + action));"
            if i == 3 { source += "\n      }" }
            if i == 5 { source += "\n    }" }
        }
        source += "\n  },"
    }
    source += "\n]);\nphase(\"Livraison\");"
    for page in pages {
        source += "\nawait \(call(page + " · Livraison et arbitrage des derniers défauts"));"
    }
    return source + "\nreturn true;"
}

@MainActor
private extension FeedbackHost {
    var graphViewport: CGRect { (try? control("graph.viewport").frame) ?? .zero }

    func graphCard(_ node: GraphNode) -> CGRect {
        (try? control("graph.node." + node.id).frame) ?? .zero
    }

    func centeredCard(_ node: GraphNode) -> Bool {
        let frame = graphCard(node)
        return !frame.isEmpty && abs(frame.midX - graphViewport.midX) < 2 && abs(frame.midY - graphViewport.midY) < 2
    }

    func visibleCard(_ node: GraphNode) -> Bool {
        let frame = graphCard(node)
        return !frame.isEmpty && graphViewport.contains(frame)
    }

    func searchSteps(_ query: String, expected node: GraphNode, usingKeyboard: Bool = true) async throws {
        if usingKeyboard { try window.key(3, "f", modifiers: [.command, .shift]) }
        else { try await click("graph.index") }
        try await wait("le champ de l’index") {
            self.isEnabled("graph.index.query") && (self.window.firstResponder as? NSTextView)?.isFieldEditor == true
        }
        try await replaceFocusedText(query)
        try await wait("la ligne filtrée de « \(node.title) »") {
            guard let row = try? self.control("graph.index." + node.id) else { return false }
            return self.graphViewport.contains(row.frame)
        }
    }

    func scrollGraph(x: Int32 = 0, y: Int32 = 0) throws {
        func find(_ view: NSView) -> NSScrollView? {
            if let scroll = view as? NSScrollView {
                let frame = scroll.convert(scroll.bounds, to: self.view)
                if abs(frame.midX - graphViewport.midX) < 1, abs(frame.width - graphViewport.width) < 1 { return scroll }
            }
            for child in view.subviews {
                if let scroll = find(child) { return scroll }
            }
            return nil
        }
        guard let scroll = find(view),
              let wheel = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: y, wheel2: x, wheel3: 0),
              let event = NSEvent(cgEvent: wheel) else { throw StudioError("Défilement du graphe impossible.") }
        // Only dispatch to this hosting window. Never post to the system event queue.
        scroll.scrollWheel(with: event)
    }
}

@MainActor
func verifyWideGraph(runtime: RuntimeSettings, storage: URL, output: URL) async -> FeedbackRun {
    let trace = FeedbackTrace(output: output, relativeOutput: "graphe-large", size: "940x570…1200x780")
    let studio = Studio(storage: storage.appendingPathComponent("graphe-large", isDirectory: true))
    studio.configure(runtime)
    studio.sidebarExpanded = true
    studio.inspectorOpen = true
    let host = FeedbackHost(content: ExecutionSurface(studio: studio), size: CGSize(width: 940, height: 570))
    defer { host.close() }
    do {
        try trace.setup()
        try await wait("la préparation du document") { !studio.analyzing }
        let script = wideGraphSource()
        let url = studio.storage.appendingPathComponent("refonte.workflow.js")
        try Data(script.utf8).write(to: url)
        let file = WorkflowFile(path: url.path, title: "Refonte")
        studio.library.files.append(file)
        studio.select(file)
        try await wait("la cartographie de la refonte") { !studio.analyzing }
        guard let nodes = studio.graph?.flattened else { throw StudioError(studio.graphError ?? "Graphe indisponible.") }
        let agents = nodes.filter { $0.kind == .agent }
        let loops = nodes.filter { $0.kind == .loop }
        guard agents.count == 79, loops.count == 17,
              nodes.filter({ $0.kind == .parallel }).map(\.children.count) == [4, 8],
              let target = agents.first(where: { $0.title.hasPrefix("Paiement · Vérifier") }),
              let previous = agents.first(where: { $0.title.hasPrefix("Panier · Vérifier") }),
              let reader = agents.first(where: { $0.title.hasPrefix("Paiement · Adapter") }),
              let outer = agents.first(where: { $0.title.hasPrefix("Assistance · Vérifier") }),
              let condition = nodes.first(where: { $0.kind == .condition }), let last = agents.last,
              let inner = loops.last(where: { $0.line < target.line }) else {
            throw StudioError("Structure inattendue du workflow de refonte.")
        }
        try await trace.record("ouverture", expecting: "Les deux panneaux laissent accès au graphe et aux déplacements", host: host) {
            try await wait("les deux panneaux") {
                host.isEnabled("inspector.close") && (try? host.control("graph.pan.left")) != nil
            }
            guard host.visibleCard(agents[0]), host.graphViewport.width > 400 else { throw StudioError("Graphe masqué.") }
            return "\(agents.count) agents et \(loops.count) boucles. Zone de lecture de \(Int(host.graphViewport.width)) pt."
        }
        try await trace.record("index", expecting: "La recherche au clavier combine les termes non consécutifs", host: host) {
            try await host.searchSteps("paiement clavier", expected: target)
            try await wait("l’exclusion des autres pages") { host.rejectsMissingControl("graph.index." + previous.id) }
            return "La recherche renvoie l’agent de paiement qui examine la navigation au clavier."
        }
        try await trace.record("branche", expecting: "Un clic centre l’agent dans sa boucle imbriquée", host: host) {
            try await host.click("graph.index." + target.id)
            try await wait("la sixième branche") { studio.nodeID == target.id && host.centeredCard(target) }
            guard host.graphCard(target).width >= 165, host.graphCard(target).height >= 80 else {
                throw StudioError("La carte longue n’a pas retrouvé sa taille de lecture.")
            }
            return "L’agent de la sixième branche est centré, ses deux retours de boucle restent distincts."
        }
        try await trace.record("zoom-clavier", expecting: "Les raccourcis suivent le zoom réel de la branche", host: host) {
            let initial = host.graphCard(target).width
            try host.window.key(24, "+", modifiers: [.command])
            try await wait("le premier agrandissement") { host.graphCard(target).width > initial && host.centeredCard(target) }
            let enlarged = host.graphCard(target).width
            try host.window.key(24, "+", modifiers: [.command])
            try await wait("le second agrandissement") { host.graphCard(target).width > enlarged && host.centeredCard(target) }
            try host.window.key(123, "\u{f702}", modifiers: [.option, .command])
            try await wait("le panier après deux zooms") {
                abs(host.graphCard(previous).midX - host.graphViewport.midX) < 2
            }
            try host.window.key(124, "\u{f703}", modifiers: [.option, .command])
            try await wait("le retour au paiement après deux zooms") { host.centeredCard(target) }
            try host.window.key(27, "-", modifiers: [.command])
            try await wait("la réduction") { abs(host.graphCard(target).width - enlarged) < 1 && host.centeredCard(target) }
            try host.window.key(29, "0", modifiers: [.command])
            try await wait("le retour au zoom initial") { abs(host.graphCard(target).width - initial) < 1 && host.centeredCard(target) }
            return "Deux agrandissements, un aller-retour entre branches, une réduction et une remise à zéro conservent le cadrage."
        }
        try await trace.record("panneaux", expecting: "Fermer et rouvrir les panneaux conserve le cadrage", host: host) {
            for panel in ["workflow.inspector", "sidebar.toggle", "workflow.inspector", "sidebar.toggle"] {
                let old = host.graphViewport.width
                try await host.click(panel)
                try await wait("le nouveau cadrage du paiement") { old != host.graphViewport.width && host.centeredCard(target) }
            }
            guard studio.inspectorOpen, studio.sidebarExpanded == true else { throw StudioError("Un panneau est resté fermé.") }
            return "L’agent de paiement reste centré avec un panneau, deux ou aucun."
        }
        try await trace.record("voisines", expecting: "Clavier et souris changent de colonne sans modifier l’inspecteur", host: host) {
            let y = host.graphCard(previous).midY
            try host.window.key(123, "\u{f702}", modifiers: [.option, .command])
            try await wait("la colonne du panier") {
                let frame = host.graphCard(previous)
                return abs(frame.midX - host.graphViewport.midX) < 2 && abs(frame.midY - y) < 2
            }
            try await host.click("graph.pan.right")
            try await wait("le retour au paiement") { host.centeredCard(target) }
            guard studio.nodeID == target.id else { throw StudioError("La navigation a changé la sélection.") }
            return "Le déplacement horizontal conserve la hauteur et l’agent de paiement sélectionné."
        }
        try await trace.record("boucle", expecting: "La recherche par branche distingue deux boucles similaires", host: host) {
            try await host.searchSteps("boucle branche 6", expected: inner, usingKeyboard: false)
            try await wait("le filtre par branche") { host.rejectsMissingControl("graph.index." + loops[0].id) }
            try host.window.key(125, "\u{f701}")
            try host.window.key(36, "\r")
            try await wait("la boucle intérieure") { studio.nodeID == inner.id && host.centeredCard(inner) }
            guard let detail = try? host.control("graph.detail." + inner.id), host.graphViewport.contains(detail.frame),
                  detail.frame.width > 20 else { throw StudioError("La condition de répétition est absente.") }
            return "La flèche vers le bas puis Entrée ouvrent la seconde boucle de la branche 6."
        }
        try await trace.record("condition", expecting: "La ligne du script donne accès à la condition et à son expression", host: host) {
            try await host.searchSteps("ligne \(condition.line)", expected: condition)
            try await host.click("graph.index." + condition.id)
            try await wait("la condition de relecture") {
                studio.nodeID == condition.id && host.centeredCard(condition) && host.isEnabled("graph.detail." + condition.id)
            }
            return "La condition \(condition.detail ?? "") est visible dans la carte."
        }
        try await trace.record("defilement", expecting: "Après le défilement, le zoom reste à la hauteur lue", host: host) {
            try await host.searchSteps("paiement clavier", expected: target)
            try host.window.key(36, "\r")
            try await wait("le retour au paiement") { host.centeredCard(target) && studio.nodeID == target.id }
            let start = host.graphCard(target).width
            try await host.click("graph.zoom.in")
            try await wait("le premier zoom") { host.graphCard(target).width > start && host.centeredCard(target) }
            try host.scrollGraph(y: -360)
            try await wait("la consigne mobile") { host.visibleCard(reader) && !host.visibleCard(target) }
            let before = host.graphCard(reader)
            let offset = (before.midY - host.graphViewport.midY) / before.width
            try await host.click("graph.zoom.in")
            try await wait("le maintien du point de lecture") {
                let frame = host.graphCard(reader)
                return frame.width > before.width && abs((frame.midY - host.graphViewport.midY) / frame.width - offset) < 0.02
            }
            return "Le zoom conserve la région mobile alors que l’agent sélectionné est hors champ."
        }
        for size in [CGSize(width: 1000, height: 625), CGSize(width: 1100, height: 700), CGSize(width: 1200, height: 780)] {
            try await trace.record("largeur-\(Int(size.width))", expecting: "Le redimensionnement garde la zone lue entre les panneaux", host: host) {
                let old = host.graphViewport
                let offset = host.graphCard(reader).midY - old.midY
                host.resize(to: size)
                try await wait("le cadrage à \(Int(size.width)) pt") {
                    host.graphViewport.width > old.width && host.visibleCard(reader)
                        && abs(host.graphCard(reader).midY - host.graphViewport.midY - offset) < 2
                }
                guard studio.nodeID == target.id, studio.inspectorOpen, studio.sidebarExpanded == true else {
                    throw StudioError("Un panneau ou la sélection a changé.")
                }
                return "La hauteur lue est conservée à moins de 2 pt près."
            }
        }
        try await trace.record("ensemble", expecting: "La vue d’ensemble montre les 79 agents", host: host) {
            try await host.click("graph.fit")
            try await wait("la vue d’ensemble") { agents.allSatisfy(host.visibleCard) }
            return "Tous les agents sont visibles dans les limites du graphe."
        }
        try await trace.record("bord", expecting: "Un clic sur la huitième branche rétablit le zoom de lecture", host: host) {
            try await host.click("graph.node." + outer.id)
            try await wait("la dernière branche") {
                studio.nodeID == outer.id && host.visibleCard(outer) && host.graphCard(outer).width >= 165
            }
            return "L’agent d’assistance est sélectionné dans la colonne de droite."
        }
        try await trace.record("hors-champ", expecting: "Défiler au-delà des branches propose de retrouver les étapes", host: host) {
            let x = host.graphCard(outer).midX
            try host.scrollGraph(x: 310)
            try await wait("le mouvement horizontal") { host.graphCard(outer).midX > x + 250 }
            try host.scrollGraph(y: -4096)
            try await wait("la commande de recentrage") { host.isEnabled("graph.pan.recover") }
            return "Une action pointe vers les étapes de livraison situées à gauche."
        }
        try await trace.record("retrouver", expecting: "Le recentrage retrouve la fin du graphe sans déplacer la sélection", host: host) {
            let y = host.graphCard(last).midY
            try await host.click("graph.pan.recover")
            try await wait("la livraison") {
                host.visibleCard(last) && abs(host.graphCard(last).midY - y) < 2 && host.rejectsMissingControl("graph.pan.recover")
            }
            guard studio.nodeID == outer.id, !studio.dirty, try Data(contentsOf: url) == Data(script.utf8) else {
                throw StudioError("Le cadrage a changé la sélection ou le script.")
            }
            return "Le dernier agent est visible et l’inspecteur conserve la huitième branche."
        }
        try await trace.record("simulation", expecting: "Les répétitions donnent 152 appels simulés pour 79 agents déclarés", host: host) {
            var launch = LaunchOptions(directory: studio.storage.path)
            launch.args = #"{"relecture":true}"#
            try studio.rememberLaunch(launch)
            try await host.click("workflow.launch")
            try await wait("le formulaire en simulation") { studio.runSetup && host.isEnabled("workflow.setup.submit") }
            guard studio.selectedFile?.launch?.harness == .fake else { throw StudioError("Simulation absente.") }
            try await host.click("workflow.setup.submit")
            try await wait("la simulation des huit branches") { studio.visibleRun != nil && !studio.running }
            guard let run = studio.visibleRun, run.status == "completed", run.harness == .fake, run.agents.count == 152,
                  run.agents.allSatisfy({ $0.call.executor == "fake" && $0.call.requestedExecutor == "codex" }) else {
                throw StudioError(studio.visibleRun?.error ?? "Le décompte ou le routage de la simulation a changé.")
            }
            return "Les 152 appels Codex du script ont tous utilisé le simulateur local."
        }
        try await trace.record("branches-calculees", expecting: "Une branche calculée garde son intitulé et le modèle d’agent", host: host) {
            host.resize(to: CGSize(width: 940, height: 570))
            let source = """
            export const meta = { name: "Recette par page", description: "Vérifier les pages du projet." };
            const pages = ["Accueil", "Paiement", "Assistance"];
            phase("Audit indépendant");
            await parallel(pages.map(page => () => agent("Évalue le parcours " + page, {
              label: "Revue de chaque page", dw: { executor: "codex" }
            })));
            for (const page of pages) {
              await agent("Rédige la synthèse de " + page, { label: "Rédaction de la synthèse" });
            }
            return true;
            """
            let next = studio.storage.appendingPathComponent("recette.workflow.js")
            try Data(source.utf8).write(to: next)
            let file = WorkflowFile(path: next.path, title: "Recette par page")
            studio.library.files.append(file)
            studio.select(file)
            try await wait("les branches calculées") { !studio.analyzing && studio.selectedFile?.id == file.id }
            guard let tree = studio.graph?.flattened,
                  let fork = tree.first(where: { $0.kind == .parallel }), fork.children.count == 1,
                  let lane = fork.children.first, lane.kind == .lane, let sample = lane.children.first,
                  sample.kind == .agent, let loop = tree.first(where: { $0.kind == .loop }) else {
                throw StudioError(studio.graphError ?? "Le modèle de branche est absent.")
            }
            try await wait("les intitulés dynamiques") {
                host.isEnabled("graph.detail." + fork.id) && host.isEnabled("graph.detail." + loop.id)
                    && host.visibleCard(lane) && host.graphCard(lane).width >= 165 && host.visibleCard(sample)
            }
            return "Le modèle d’agent et la boucle décrivent les éléments du script."
        }
        try await trace.record("entree", expecting: "L’entrée du graphe reste visible à l’ouverture", host: host) {
            guard let tree = studio.graph?.flattened, let first = tree.first, first.kind == .phase,
                  let lane = tree.first(where: { $0.kind == .lane }),
                  host.graphCard(first).minY - host.graphViewport.minY >= 48 else {
                throw StudioError("Le cadrage du premier agent a masqué l’entrée.")
            }
            try await host.click("graph.node." + lane.id)
            try await wait("la branche type") { studio.nodeID == lane.id }
            return "La carte « \(lane.title) » est cliquable et le modèle d’agent reste lisible."
        }
    } catch {
        trace.recordPreparationError(error)
    }
    return trace.result(scenario: "workflow.graphe-large")
}
