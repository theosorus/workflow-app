import AppKit
import SwiftUI
#if STUDIO_TEST_HOST
@testable import WorkflowStudio
#endif

@MainActor
private extension FeedbackHost {
    func findInspectorView<T: NSView>(_ type: T.Type, where matches: (T) -> Bool) -> T? {
        func find(_ node: NSView) -> T? {
            if let control = node as? T, !node.isHiddenOrHasHiddenAncestor,
               node.convert(node.bounds, to: view).midX > bounds.midX, matches(control) {
                return control
            }
            for child in node.subviews {
                if let match = find(child) { return match }
            }
            return nil
        }
        return find(view)
    }

    var inspectorEditor: NSTextView? {
        findInspectorView(NSTextView.self) {
            let label = $0.accessibilityLabel()
            return !$0.isFieldEditor && (label == "Schéma de sortie" || label == "Options JavaScript de l’agent")
        }
    }

    func replaceAgentText(_ original: String, by new: String) async throws {
        try await wait("la zone de texte de l’agent") {
            findInspectorView(NSTextView.self) { !$0.isFieldEditor && $0.string == original } != nil
        }
        guard let text = findInspectorView(NSTextView.self, where: { !$0.isFieldEditor && $0.string == original }),
              window.makeFirstResponder(text) else { throw StudioError("Le champ de l’agent ne prend pas le focus.") }
        try await replaceFocusedText(new)
    }

    func showInspectorResources() async throws {
        if let scroll = findInspectorView(NSScrollView.self, where: {
            ($0.documentView?.frame.height ?? 0) > $0.contentView.bounds.height + 1
        }), let document = scroll.documentView {
            scroll.contentView.scroll(to: CGPoint(x: 0, y: document.frame.height - scroll.contentView.bounds.height))
            scroll.reflectScrolledClipView(scroll.contentView)
        }
        try await wait("les ressources du workflow") {
            guard let control = try? self.control("agent.resources") else { return false }
            return self.bounds.contains(control.frame)
        }
    }
}

@MainActor
func verifyInspector(runtime: RuntimeSettings, storage: URL, output: URL, size: CGSize) async -> FeedbackRun {
    let resolution = "\(Int(size.width))x\(Int(size.height))"
    let name = "inspecteur-" + resolution
    let trace = FeedbackTrace(output: output, relativeOutput: name, size: resolution)
    let studio = Studio(storage: storage.appendingPathComponent(name, isDirectory: true))
    studio.configure(runtime)
    let host = FeedbackHost(studio: studio, size: size)
    defer { host.close() }
    do {
        try trace.setup()
        try await wait("la préparation") { !studio.analyzing }
        let source = """
        export const meta = { name: "Révision", description: "Relecture avant publication" };
        await agent("📑 Évaluer le parcours.", {
          label: "Révision", model: "gpt-test",
          dw: { executor: "codex", permissions: { mode: "read-only", tools: { allow: ["read", "glob"] } } }
        });
        await agent("Corriger", { label: "Correction" });
        await agent(args.prompt, {
          label: "Synthèse", effort: args.effort, isolation: args.isolation,
          dw: { permissions: { mode: args.mode, tools: args.tools } }
        });
        return true;
        """
        let file = WorkflowFile(path: studio.storage.appendingPathComponent("revision.workflow.js").path, title: "Révision")
        try Data(source.utf8).write(to: file.url)
        studio.library.files.append(file)
        studio.select(file)
        try await wait("l’analyse du workflow") { !studio.analyzing }
        guard let nodes = studio.graph?.flattened, nodes.count == 3 else {
            throw StudioError(studio.graphError ?? "Trois agents attendus.")
        }
        let first = nodes[0].id
        let second = nodes[1].id
        let last = nodes[2].id
        let label = "Re\u{301}vision"
        let prompt = "📑 Évaluer les parcours desktop et mobile."
        try await trace.record("simulation", expecting: "Codex apparaît sans fausse alerte en simulation", host: host) {
            try await host.click("graph.node." + first)
            try await wait("l’agent Codex") { host.isEnabled("agent.harness.selected.codex") }
            guard host.menu(containing: "gpt-test")?.title == "gpt-test", !host.isEnabled("agent.apply") else {
                throw StudioError("Le modèle littéral est absent ou signalé hors sélection.")
            }
            return "L’agent indique Codex et gpt-test. Le workflow reste en simulation."
        }
        let skills = [HarnessSkill(name: "résumer", path: "résumer/SKILL.md"),
                      HarnessSkill(name: "contraster", path: "contraster/SKILL.md")]
        var server = HarnessMCPServer()
        server.name = "documentation"
        studio.profiles[.codex].skills = skills
        studio.profiles[.codex].mcpServers = [server]
        var launch = LaunchOptions(directory: studio.storage.path)
        launch.harness = .codex
        launch.rules[.codex] = WorkflowHarness(
            models: ["gpt-test", "gpt-fast"], defaultModel: "gpt-test", permissions: .readOnly,
            skills: Set(skills.map(\.id)), mcpServers: [server.id])
        try studio.rememberLaunch(launch)
        try await trace.record("consigne", expecting: "Le nom et la consigne conservent leur encodage", host: host) {
            try await host.click("agent.rename")
            try await wait("le nom à modifier") { (host.window.firstResponder as? NSTextView)?.isFieldEditor == true }
            try await host.replaceFocusedText(label)
            try await wait("le nom en Unicode décomposé") {
                studio.agentDrafts[first]?.fields[.label]?.utf8.elementsEqual(label.utf8) == true
            }
            let decomposed = "📑 E\u{301}valuer le parcours."
            try await host.replaceAgentText("📑 Évaluer le parcours.", by: decomposed)
            try await wait("la consigne en Unicode décomposé") {
                studio.agentDrafts[first]?.prompt?.utf8.elementsEqual(decomposed.utf8) == true
            }
            try await host.replaceAgentText(decomposed, by: prompt)
            try await wait("la consigne") { studio.agentDrafts[first]?.prompt == prompt }
            return "Le brouillon contient un nom décomposé, un emoji et le texte modifié."
        }
        try await trace.record("agrandir", expecting: "La consigne bénéficie de la hauteur de l’inspecteur", host: host) {
            let height = try host.control("agent.prompt").frame.height
            try await host.click("agent.prompt.expand")
            try await wait("la consigne agrandie") {
                guard let control = try? host.control("agent.prompt") else { return false }
                return control.frame.height > height && host.rejectsMissingControl("agent.settings")
            }
            return "La consigne occupe l’espace de ses réglages et garde le brouillon."
        }
        try await trace.record("permissions", expecting: "Une restriction du workflow reste visible lorsque l’agent demande l’écriture", host: host) {
            try await host.click("agent.prompt.expand")
            try await host.click("agent.summary.access")
            try await wait("les permissions") { host.menu(containing: "Écriture")?.title == "Lecture seule" }
            try host.choose("Écriture", inMenuContaining: "Écriture")
            try await host.click("agent.dw.permissions.tools.allow.inherit")
            try await wait("l’héritage des outils") { studio.agentDrafts[first]?.fields[.allow] == "" }
            try await host.click("agent.dw.permissions.tools.allow.none")
            try await wait("la liste vide") {
                studio.agentDrafts[first]?.fields[.allow] == "[]" && studio.agentDrafts[first]?.fields[.mode] == "write"
                    && host.isEnabled("agent.readOnly") && host.isEnabled("agent.mcp.readOnly")
            }
            return "L’agent demande l’écriture sous une politique en lecture seule. « Aucun » se distingue de « Hériter »."
        }
        try await trace.record("ressources", expecting: "Les ressources autorisées sont sélectionnables par nom", host: host) {
            try await host.showInspectorResources()
            try await host.click("agent.resource.dw.skills.résumer")
            try await host.click("agent.dw.mcpServers.none")
            try await wait("les ressources sélectionnées") {
                studio.agentDrafts[first]?.fields[.skillNames] == "contraster"
                    && studio.agentDrafts[first]?.fields[.mcpNames] == "[]"
            }
            return "Seul le skill contraster est demandé. Les serveurs MCP sont désélectionnés."
        }
        try await trace.record("options", expecting: "Les options avancées sont modifiables sans écrire le script", host: host) {
            try await host.click("agent.section.options")
            try await wait("l’effort") { host.menu(containing: "high")?.title == "Par défaut" }
            try await host.enterText("reviewer", into: "agent.input.agentType")
            try host.choose("high", inMenuContaining: "high")
            try host.choose("Worktree Git", inMenuContaining: "Worktree Git")
            try await wait("l’isolation Git") {
                studio.agentDrafts[first]?.fields[.effort] == "high" && studio.agentDrafts[first]?.fields[.isolation] == "worktree"
                    && studio.agentDrafts[first]?.fields[.agentType] == "reviewer"
            }
            return "Effort high et copie de travail Git dans le premier brouillon."
        }
        try await trace.record("schema", expecting: "Une erreur de schéma renvoie aux options du bon agent", host: host) {
            try await host.click("agent.schema.open")
            try await wait("l’éditeur de schéma") { host.inspectorEditor?.string == "" && host.window.firstResponder === host.inspectorEditor }
            try await host.replaceFocusedText("{ type: }")
            try await wait("le schéma invalide") { studio.agentDraftErrorID == first && host.isEnabled("agent.error") }
            try await host.click("agent.section.access")
            try await host.click("agent.fix")
            try await wait("le champ du schéma") { host.isEnabled("agent.schema") }
            let schema = #"{ type: "object" }"#
            try await host.replaceAgentText("{ type: }", by: schema)
            try await wait("la validation du schéma") {
                studio.agentDrafts[first]?.fields[.schema] == schema && !studio.validatingAgentDrafts && studio.agentDraftError == nil
            }
            guard host.inspectorEditor?.string == schema else { throw StudioError("Les guillemets du schéma ont changé.") }
            return "Corriger réaffiche le schéma. La validation conserve les guillemets JavaScript."
        }
        try await trace.record("expressions", expecting: "La consigne, l’accès, l’effort et l’isolation dépendent du script", host: host) {
            try await host.click("graph.node." + last)
            try await wait("la consigne calculée") { studio.nodeID == last && host.menu(containing: "gpt-test") != nil && host.rejectsMissingControl("agent.prompt") }
            try await host.click("agent.section.access")
            try await wait("l’accès calculé") { host.menu(containing: "Écriture")?.title == "Expression du script" }
            try host.choose("Lecture seule", inMenuContaining: "Écriture")
            try await wait("l’accès choisi") { studio.agentDrafts[last]?.fields[.mode] == "read-only" }
            try host.choose("Expression du script", inMenuContaining: "Écriture")
            try await wait("le retour à l’expression") { studio.agentDrafts[last] == nil }
            try await host.click("agent.section.options")
            try await wait("les options calculées") {
                host.menu(containing: "high")?.title == "Expression du script"
                    && host.menu(containing: "Worktree Git")?.title == "Expression du script"
            }
            return "Les expressions restent intactes. Le troisième agent ne contient aucun brouillon."
        }
        try await trace.record("brouillons", expecting: "Le lien des modifications permet de retrouver chaque agent", host: host) {
            try await host.click("graph.node." + second)
            try await host.replaceAgentText("Corriger", by: "Corriger la page")
            try await wait("les deux brouillons") { studio.agentDrafts.count == 2 }
            try await host.click("agent.pending")
            try await wait("le premier brouillon") { studio.nodeID == first && host.menu(containing: "high")?.title == "high" }
            try await host.click("agent.pending")
            try await wait("le deuxième brouillon") { studio.nodeID == second && host.isEnabled("agent.prompt") }
            return "Le lien parcourt les deux agents modifiés dans l’ordre du graphe."
        }
        try await trace.record("erreur", expecting: "Un brouillon invalide bloque l’application et préserve le graphe", host: host) {
            try await host.click("agent.section.javascript")
            try await host.replaceAgentText(#"{ label: "Correction" }"#, by: "{ model: }")
            try await wait("l’erreur du brouillon") { studio.agentDraftErrorID == second && host.isEnabled("agent.error") }
            guard !host.isEnabled("agent.apply"), !host.isEnabled("agent.reveal"), studio.graphError == nil,
                  !host.isEnabled("agent.section.options"), !host.isEnabled("agent.section.access"),
                  studio.source == source, studio.agentDrafts.count == 2 else {
                throw StudioError("Le brouillon invalide a franchi la validation ou effacé une autre modification.")
            }
            return "L’erreur est rattachée au deuxième agent et le graphe initial reste navigable."
        }
        try await trace.record("localiser", expecting: "Le brouillon fautif reste accessible depuis un autre agent", host: host) {
            try await host.click("graph.node." + first)
            try await wait("la correction du deuxième agent") { studio.nodeID == first && host.isEnabled("agent.fix") }
            return "Depuis le premier agent, une action nomme le deuxième et propose de le corriger."
        }
        try await trace.record("corriger", expecting: "Corriger revient directement au JavaScript fautif", host: host) {
            try await host.click("agent.fix")
            try await wait("le brouillon invalide") { studio.nodeID == second && host.inspectorEditor?.string == "{ model: }" }
            try await host.click("agent.raw.cancel")
            try await wait("la consigne conservée") {
                studio.agentDraftError == nil && studio.agentDrafts[second]?.prompt == "Corriger la page"
            }
            try await host.click("agent.reset")
            try await wait("la réinitialisation ciblée") { !studio.validatingAgentDrafts && studio.agentDrafts.count == 1 && studio.agentDrafts[first]?.prompt == prompt }
            return "L’annulation du code préserve la consigne. Rétablir cet agent laisse intact le premier brouillon."
        }
        try await trace.record("appliquer", expecting: "Tout appliquer réanalyse les deux agents et enregistre le fichier", host: host) {
            try await host.click("agent.section.javascript")
            let raw = #"{ label: "Correction mobile", dw: { executor: "codex" } }"#
            try await host.replaceAgentText(#"{ label: "Correction" }"#, by: raw)
            try await wait("la vérification du code") { studio.agentDrafts[second]?.rawOptions == raw && !studio.validatingAgentDrafts && host.isEnabled("agent.apply") }
            try await host.click("agent.apply")
            try await wait("l’application") { !studio.analyzing && studio.agentDrafts.isEmpty && studio.graphError == nil }
            guard let fresh = studio.graph?.flattened, fresh.count == 3, studio.nodeID == fresh[1].id,
                  studio.source.utf8.contains(label.utf8), studio.source.contains(prompt), studio.source.contains(raw),
                  studio.source.contains("args.isolation"), !studio.dirty, try Data(contentsOf: file.url) == Data(studio.source.utf8)
            else { throw StudioError("L’application a perdu une modification, la sélection ou l’enregistrement du fichier.") }
            return "Les deux agents sont actualisés et enregistrés. Le deuxième reste sélectionné."
        }
        try await trace.record("voir-ligne", expecting: "Voir la ligne suit le décalage provoqué par un brouillon précédent", host: host) {
            guard let target = studio.graph?.flattened.last else { throw StudioError("Le graphe est absent.") }
            try await host.click("agent.section.javascript")
            let original = #"{ label: "Correction mobile", dw: { executor: "codex" } }"#
            let multiline = """
            {
              label: "Correction mobile",
              dw: { executor: "codex" }
            }
            """
            try await host.replaceAgentText(original, by: multiline)
            try await wait("le code multiligne") { !studio.validatingAgentDrafts && studio.agentDrafts.count == 1 }
            try await host.click("graph.node." + target.id)
            try await wait("la sélection du dernier agent") { studio.nodeID == target.id && host.rejectsMissingControl("agent.raw") }
            try await host.click("agent.reveal")
            try await wait("la ligne de la synthèse") { studio.tab == .code && host.codeEditor != nil && !studio.analyzing }
            guard let line = studio.graph?.flattened.last?.line, studio.editorLine == line else {
                throw StudioError("La synthèse commence à la ligne \(studio.graph?.flattened.last?.line ?? 0), le curseur vise la ligne \(studio.editorLine ?? 0).")
            }
            let offset = (studio.source as NSString).range(of: "await agent(args.prompt").location
            try await wait("le curseur de la synthèse") { host.codeEditor?.selectedRange().location == offset }
            return "Le script s’ouvre sur la ligne actualisée du troisième agent."
        }
    } catch {
        trace.recordPreparationError(error)
    }
    return trace.result(scenario: "workflow.inspecteur")
}
