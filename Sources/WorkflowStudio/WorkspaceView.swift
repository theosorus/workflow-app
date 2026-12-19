import SwiftUI

extension Studio.Tab {
    var shortcut: KeyEquivalent {
        switch self {
        case .graph: "1"
        case .run: "2"
        case .code: "3"
        }
    }
}

struct InspectorWidth: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

struct WorkspaceView: View {
    let studio: Studio
    let scriptSession: ScriptEditorSession
    @State private var inspectorMinimum: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider().overlay(Palette.line)
            if let issue = studio.fileIssue {
                DocumentIssueView(studio: studio, issue: issue)
            }
            switch studio.tab {
            case .graph: graph
            case .code: code
            case .run: RunView(studio: studio)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onPreferenceChange(InspectorWidth.self) { inspectorMinimum = $0 }
    }

    // A previous graph can still be present during the debounced CLI analysis.
    // Never offer its line numbers against a newer document.
    private var currentGraph: WorkflowGraph? {
        guard let graph = studio.graph else { return nil }
        if studio.analyzing, graph.source?.utf8.elementsEqual(studio.source.utf8) != true { return nil }
        return graph
    }

    private var toolbar: some View {
        HStack(spacing: 3) {
            ForEach(Studio.Tab.allCases, id: \.self) { tab in
                let active = studio.tab == tab
                Button { studio.showTab(tab) } label: {
                    HStack(spacing: 7) {
                        if tab == .run && studio.visibleRun?.status == "running" {
                            WorkSpinner().localizedAccessibilityLabel("Exécution en cours")
                        } else {
                            Image(systemName: tab.icon).font(.system(size: 12))
                        }
                        Text(tab.title)
                        if studio.graphError != nil && tab == (studio.graphNeedsRuntimeSetup ? .graph : .code) {
                            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(Palette.rose)
                                .accessibilityLabel(AppLocalization.text(studio.graphNeedsRuntimeSetup ? "Moteur indisponible" : "Erreur de script"))
                        }
                    }
                    .font(.system(size: 13, weight: .medium))
                    .padding(.horizontal, 10).frame(height: 28)
                }
                .studioTab(selected: active)
                .keyboardShortcut(tab.shortcut)
                .help("\(tab.title)  ⌘\(String(tab.shortcut.character))")
                .feedbackTarget("workflow.tab.\(tab.rawValue)")
            }
            if studio.analyzing {
                ProgressView().controlSize(.small).padding(.leading, 4).localizedAccessibilityLabel("Analyse du script")
            }
            Spacer(minLength: 0)
            Button {
                studio.showBuilder(usingCurrentScript: true)
            } label: {
                Label("Modifier avec le Builder", systemImage: "sparkles")
                    .font(.system(size: 12.5, weight: .medium)).padding(.horizontal, 9).frame(height: 28)
            }
            .buttonStyle(StudioPlainButton())
            .feedbackTarget("workflow.iterate")
            .localizedHelp("Ouvrir une conversation sur ce script")
            .disabled(studio.builder.busy || (studio.analyzing && !studio.agentDrafts.isEmpty))
            if studio.tab == .graph && studio.nodeID != nil && currentGraph != nil {
                StudioIconButton(icon: "sidebar.right", label: studio.inspectorOpen ? "Masquer l’inspecteur" : "Afficher l’inspecteur",
                                 selected: studio.inspectorOpen) {
                    studio.inspectorOpen.toggle()
                }
                .feedbackTarget("workflow.inspector")
                .keyboardShortcut("i", modifiers: [.command, .option])
            }
        }
        .padding(.horizontal, 8).frame(height: 44)
    }

    @ViewBuilder
    private var graph: some View {
        if let graph = currentGraph {
            if let run = studio.visibleRun, run.status == "running" {
                RunningBanner(studio: studio, run: run)
                Divider().overlay(Palette.line)
            }
            GeometryReader { viewport in
                HStack(spacing: 0) {
                    WorkflowCanvas(graph: graph, selection: Binding(get: { studio.nodeID }, set: studio.selectNode),
                                   defaultHarness: studio.selectedFile?.launch?.harness ?? .fake,
                                   openScript: { studio.showTab(.code) }, navigation: studio.nodeNavigation,
                                   readOnly: studio.readOnlyHarnesses,
                                   route: studio.analyzing ? nil : { studio.route($0, to: $1) })
                        // Leave initial keyboard focus on the graph. Without a focus target,
                        // AppKit selects the full agent name before the user asks to edit it.
                        .focusable(true, interactions: .edit)
                        .id(studio.selectedFile?.id)
                    if studio.inspectorOpen, let node = graph.flattened.first(where: { $0.id == studio.nodeID }) {
                        Divider().overlay(Palette.line)
                        inspector(node)
                            .frame(width: max(inspectorMinimum, min(360, max(298, viewport.size.width * 0.31))))
                    }
                }
            }
        } else if let error = studio.graphError {
            GeometryReader { viewport in
                ScrollView {
                    VStack(spacing: 10) {
                        EmptyPanel(icon: "exclamationmark.triangle", title: "Graphe indisponible", message: error)
                        recovery
                    }
                    .padding(18)
                    .frame(maxWidth: .infinity, minHeight: viewport.size.height)
                }
            }
        } else {
            ProgressView("Analyse du script…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var recovery: some View {
        HStack {
            if studio.graphNeedsRuntimeSetup {
                RuntimeSetupButton(studio: studio, target: "workflow.runtime")
            } else {
                Button {
                    if let line = studio.graphErrorLine { studio.revealAgentSource(line: line) }
                    else { studio.showTab(.code) }
                } label: {
                    Label(studio.graphErrorLine.map {
                        AppLocalization.text("run.fixAtLine", params: ["line": AppLocalization.number($0)])
                    } ?? AppLocalization.text("Ouvrir le script"), systemImage: "chevron.left.forwardslash.chevron.right")
                }
                .buttonStyle(StudioButton(prominent: true))
                .feedbackTarget("workflow.repair")
            }
            Button("Réessayer") { studio.analyze(immediate: true) }.buttonStyle(StudioButton())
        }
    }

    private var code: some View {
        let documentID = studio.documentID
        let line = studio.graphError == nil ? studio.runErrorLine : studio.graphErrorLine
        let failure = studio.graphError ?? (studio.runErrorLine != nil ? studio.visibleRun?.displayError : nil)
        return VStack(spacing: 0) {
            if let error = failure {
                HStack(spacing: 9) {
                    Image(systemName: "exclamationmark.triangle")
                        .accessibilityLabel(AppLocalization.text(studio.graphNeedsRuntimeSetup ? "Moteur indisponible" : "Erreur du script"))
                    ViewThatFits(in: .horizontal) {
                        if !error.contains("\n") { Text(error).fixedSize() }
                        ScrollView {
                            Text(error).frame(maxWidth: .infinity, alignment: .leading)
                        }.frame(height: 44)
                    }
                    .font(.system(size: 12, design: .monospaced))
                    .textSelection(.enabled)
                    Spacer(minLength: 0)
                    if studio.graphNeedsRuntimeSetup {
                        RuntimeSetupButton(studio: studio, target: "script.runtime")
                    } else if let line {
                        Button(AppLocalization.text("runtime.lineNumber", params: ["line": AppLocalization.number(line)])) { studio.revealAgentSource(line: line) }
                            .buttonStyle(StudioButton())
                            .feedbackTarget("script.error")
                    }
                }
                .foregroundStyle(Palette.amber)
                .padding(.horizontal, 12).padding(.vertical, 8).background(Palette.amber.opacity(0.08))
            }
            JavaScriptEditor(text: Binding(get: { studio.source }, set: studio.edit), line: studio.editorLine,
                             navigation: studio.editorNavigation, errorLine: line,
                             session: scriptSession, documentID: documentID,
                             graph: currentGraph, revealNode: { id in
                                 studio.revealNode(id)
                                 studio.showTab(.graph)
                             })
                .id(documentID)
        }
    }

    private func inspector(_ node: GraphNode) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                SectionCaption(text: node.kind == .agent ? "Agent" : "Étape")
                Spacer(minLength: 0)
                if studio.agentDrafts.count > 1 {
                    Menu {
                        ForEach(studio.graph?.flattened.filter { studio.agentDrafts[$0.id] != nil } ?? []) { item in
                            Button(item.displayTitle) { studio.revealNode(item.id) }
                        }
                    } label: { Text("Modifications") }
                    .menuStyle(.borderlessButton).fixedSize()
                }
                StudioIconButton(icon: "xmark", label: "Fermer l’inspecteur") { studio.inspectorOpen = false }
                    .feedbackTarget("inspector.close")
            }
            .padding(.horizontal, 15).frame(height: 41)
            Divider().overlay(Palette.line)
            AgentInspector(studio: studio, node: node).id("\(node.id)/\(studio.revision)")
        }
    }
}

/// The Conception tab edits the script. While it runs, this line leads to the Exécution tab.
private struct RunningBanner: View {
    let studio: Studio
    let run: LiveRun

    var body: some View {
        let working = run.agents.lazy.filter { $0.status == "running" }.count
        HStack(spacing: 10) {
            WorkSpinner().accessibilityHidden(true)
            Text(AppLocalization.text("Exécution en cours")).font(.system(size: 12.5, weight: .semibold))
            Text([run.phase, working > 0 ? AppLocalization.plural("run.activeAgents", count: working) : nil]
                .compactMap { $0 }.joined(separator: " · "))
                .font(.system(size: 12.5)).foregroundStyle(Palette.muted).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 8)
            Button { studio.showTab(.run) } label: {
                Label(AppLocalization.text("Suivre l’exécution"), systemImage: "arrow.right")
                    .font(.system(size: 12, weight: .medium)).padding(.horizontal, 9).frame(height: 26)
            }
            .buttonStyle(StudioPlainButton())
            .help(AppLocalization.text("Voir les agents en direct  ⌘2"))
            .feedbackTarget("workflow.follow-run")
        }
        .padding(.horizontal, 12).frame(height: 38)
        .background(Palette.sky.opacity(0.07))
        .accessibilityElement(children: .contain)
    }
}
