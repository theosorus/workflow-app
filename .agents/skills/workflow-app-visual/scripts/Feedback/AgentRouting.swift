import AppKit
import SwiftUI
#if STUDIO_TEST_HOST
@testable import WorkflowStudio
#endif

@MainActor
private extension FeedbackHost {
    func menu(containing title: String) -> NSPopUpButton? {
        func find(_ view: NSView) -> NSPopUpButton? {
            if let menu = view as? NSPopUpButton, menu.itemTitles.contains(title), !menu.isHiddenOrHasHiddenAncestor {
                return menu
            }
            for child in view.subviews {
                if let menu = find(child) { return menu }
            }
            return nil
        }
        return find(view)
    }

    func choose(_ value: String, inMenuContaining key: String) throws {
        guard let popup = menu(containing: key), popup.itemTitles.contains(value), popup.isEnabled else {
            throw StudioError("Le sélecteur de « \(key) » ne propose pas « \(value) ».")
        }
        guard let menu = popup.menu else { throw StudioError("Menu natif absent.") }
        menu.performActionForItem(at: popup.indexOfItem(withTitle: value))
    }
}

@MainActor
func verifyAgentRouting(runtime: RuntimeSettings, storage: URL, output: URL) async -> FeedbackRun {
    let trace = FeedbackTrace(output: output, relativeOutput: "agent-routing", size: "1200x780")
    let studio = Studio(storage: storage.appendingPathComponent("agent-routing", isDirectory: true))
    studio.configure(runtime)
    let host = FeedbackHost(studio: studio, size: CGSize(width: 1200, height: 780))
    defer { host.close() }
    do {
        try trace.setup()
        try await wait("la préparation") { !studio.analyzing }
        let script = """
        export const meta = { name: "Répartition", description: "Choix des harnais en JavaScript" };
        const undefined = "autre";
        await agent("🔬 Examiner", { label: "Harnais calculé", dw: { executor: args.provider } });
        await agent("Comparer", { model: args.model });
        await agent("Auditer", { model: "coder-base", dw: { executor: "opencode" } });
        await agent("Restituer", { model: "coder-base", dw: args.options });
        await agent("Conclure");
        return true;
        """
        let url = studio.storage.appendingPathComponent("repartition.workflow.js")
        try Data(script.utf8).write(to: url)
        let file = WorkflowFile(path: url.path, title: "Répartition")
        studio.library.files.append(file)
        studio.select(file)
        try await wait("l’analyse de la répartition") { !studio.analyzing }
        var launch = LaunchOptions(directory: studio.storage.path)
        launch.harness = .codex
        launch.rules[.codex] = WorkflowHarness(models: ["gpt-test"], defaultModel: "gpt-test")
        launch.rules[.opencode] = WorkflowHarness(models: ["coder-base", "coder-pro"], defaultModel: "coder-pro")
        try studio.rememberLaunch(launch)
        guard let graph = studio.graph, graph.flattened.count == 5 else {
            throw StudioError(studio.graphError ?? "Graphe incomplet.")
        }
        let nodes = graph.flattened
        try await trace.record("harnais-calcule", expecting: "Un harnais calculé ne propose pas les modèles du harnais par défaut", host: host) {
            try await host.click("graph.node." + nodes[0].id)
            try await wait("le sélecteur de harnais") { host.menu(containing: "OpenCode")?.title == "Expression du script" }
            guard host.menu(containing: "gpt-test") == nil, launch.routingWarning(in: graph) == nil else {
                throw StudioError("Le harnais par défaut a remplacé une expression.")
            }
            return "Le modèle dépend du harnais calculé. Aucune fausse alerte hors sélection."
        }
        try await trace.record("choix-explicite", expecting: "Une sélection explicite propose les modèles associés", host: host) {
            try host.choose("OpenCode", inMenuContaining: "OpenCode")
            try await wait("la liste OpenCode") { host.menu(containing: "coder-base")?.title == "coder-pro · par défaut" }
            guard studio.agentDrafts[nodes[0].id]?.fields[.executor] == "opencode" else {
                throw StudioError("Le choix du harnais n’est pas dans le brouillon.")
            }
            return "Le brouillon utilise OpenCode et propose coder-base et coder-pro."
        }
        try await trace.record("retour-expression", expecting: "Rétablir l’expression conserve le script initial", host: host) {
            try host.choose("Expression du script", inMenuContaining: "OpenCode")
            try await wait("le retour au script") { studio.agentDrafts.isEmpty && host.menu(containing: "coder-base") == nil }
            try await host.click("graph.node." + nodes[1].id)
            try await wait("le modèle calculé") { host.menu(containing: "gpt-test")?.title == "Expression du script" }
            try host.choose("gpt-test", inMenuContaining: "gpt-test")
            try await wait("le modèle littéral") { studio.agentDrafts[nodes[1].id]?.fields[.model] == "gpt-test" }
            try host.choose("Expression du script", inMenuContaining: "gpt-test")
            try await wait("le modèle initial") { studio.agentDrafts.isEmpty && !host.isEnabled("agent.apply") }
            guard studio.source == script else { throw StudioError("Le script d’origine a changé.") }
            return "Les sélecteurs rétablissent les expressions de harnais et de modèle."
        }
        try await trace.record("heritage", expecting: "Sans options, l’agent reprend les choix du workflow", host: host) {
            try await host.click("graph.node." + nodes[4].id)
            try await wait("les valeurs du workflow") {
                host.menu(containing: "OpenCode")?.title == "Codex · par défaut"
                    && host.menu(containing: "gpt-test")?.title == "gpt-test · par défaut"
            }
            return "L’agent hérite de Codex et de gpt-test."
        }
        try await trace.record("litteraux", expecting: "Le script impose le harnais et le modèle", host: host) {
            try await host.click("graph.node." + nodes[2].id)
            try await wait("les valeurs littérales") {
                host.menu(containing: "OpenCode")?.title == "OpenCode" && host.menu(containing: "coder-pro")?.title == "coder-base"
            }
            return "OpenCode et coder-base sont sélectionnés."
        }
        try await trace.record("retour-defaut", expecting: "Après application, les deux valeurs héritent des choix du workflow", host: host) {
            try host.choose("Codex · par défaut", inMenuContaining: "OpenCode")
            try await wait("le changement de harnais") {
                host.menu(containing: "gpt-test")?.title == "coder-base · hors sélection"
            }
            try host.choose("gpt-test · par défaut", inMenuContaining: "gpt-test")
            try await host.click("agent.apply")
            try await wait("la nouvelle analyse") { !studio.analyzing && studio.source.contains("executor: void 0") }
            try await wait("l’héritage") {
                host.menu(containing: "OpenCode")?.title == "Codex · par défaut"
                    && host.menu(containing: "gpt-test")?.title == "gpt-test · par défaut"
            }
            guard let graph = studio.graph, launch.routingWarning(in: graph) == nil,
                  let agent = graph.flattened.first(where: { $0.id == nodes[2].id })?.agent,
                  AgentParameters(source: graph.source ?? "", agent: agent).resolvedHarness(inheriting: .codex) == .codex,
                  studio.source.contains("model: void 0"), try String(contentsOf: url, encoding: .utf8) == script else {
                throw StudioError(studio.graphError ?? "La répartition ou le fichier a changé.")
            }
            return "Le script en mémoire hérite des choix de Codex sans modifier le fichier."
        }
    } catch {
        trace.recordPreparationError(error)
    }
    return trace.result(scenario: "agent.routage")
}
