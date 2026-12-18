import SwiftUI

/// The run drawn on the graph that was launched. Selecting a step opens what its agents do.
struct RunGraphView: View {
    let studio: Studio
    let run: LiveRun

    var body: some View {
        if let graph = studio.graph, studio.liveRunMatchesSource {
            GeometryReader { viewport in
                HStack(spacing: 0) {
                    WorkflowCanvas(graph: graph, selection: Binding(get: { studio.runNodeID }, set: studio.selectRunNode),
                                   defaultHarness: studio.selectedFile?.launch?.harness ?? .fake,
                                   run: GraphRun(nodes: studio.liveNodes, active: run.status == "running", phase: run.phase),
                                   readOnly: studio.readOnlyHarnesses)
                        .focusable(true, interactions: .edit)
                        .id(studio.selectedFile?.id)
                    if let id = studio.runNodeID, let node = graph.flattened.first(where: { $0.id == id }) {
                        Rectangle().fill(Palette.line).frame(width: 1)
                        RunStepPanel(studio: studio, run: run, node: node)
                            .frame(width: min(480, max(360, viewport.size.width * 0.44)))
                    } else if run.status != "running" {
                        // Once the run is over, its outcome stays in view beside the graph.
                        Rectangle().fill(Palette.line).frame(width: 1)
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 14) { RunSummary(studio: studio, run: run) }
                                .padding(18).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(width: min(480, max(360, viewport.size.width * 0.44)))
                    }
                }
            }
        } else {
            VStack(spacing: 10) {
                EmptyPanel(icon: "point.3.connected.trianglepath.dotted",
                           title: AppLocalization.text("Graphe indisponible pour cette exécution"),
                           message: AppLocalization.text("Le script a changé depuis le lancement. Le tableau des agents suit toujours l’exécution."))
                Button { studio.runLayout = .board } label: {
                    Label(AppLocalization.text("Voir le tableau des agents"), systemImage: "rectangle.split.3x1")
                }
                .buttonStyle(StudioButton(prominent: true))
                .feedbackTarget("run.show-board")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// One step of the launched graph: its agent at once, or the list of the agents it launched.
private struct RunStepPanel: View {
    let studio: Studio
    let run: LiveRun
    let node: GraphNode

    var body: some View {
        let calls = studio.liveNodes[node.id]?.calls ?? []
        if let agent = run.agent(studio.liveAgentID), calls.contains(where: { $0.id == agent.id }) {
            AgentRunDetails(studio: studio, run: run, agent: agent,
                            back: AppLocalization.text(calls.count > 1 ? "Agents de l’étape" : "Fermer"))
        } else {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Button(action: studio.leaveAgent) {
                        Label(AppLocalization.text("Fermer"), systemImage: "chevron.left")
                            .font(.system(size: 12.5, weight: .medium)).padding(.horizontal, 8).frame(height: 28)
                    }
                    .buttonStyle(StudioPlainButton())
                    .keyboardShortcut(.escape, modifiers: [])
                    .help(AppLocalization.text("Revenir en arrière  Échap"))
                    .feedbackTarget("run.back")
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 8).frame(height: 40)
                Divider().overlay(Palette.line)
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(node.title).font(.system(size: 16, weight: .semibold)).accessibilityAddTraits(.isHeader)
                            .fixedSize(horizontal: false, vertical: true)
                        if calls.isEmpty {
                            Text(AppLocalization.text(run.status == "running" ? "Cette étape n’a pas encore démarré."
                                                                              : "Cette étape ne s’est pas exécutée."))
                                .font(.system(size: 13)).foregroundStyle(Palette.muted)
                        } else {
                            Text(AppLocalization.plural("run.stepAgents", count: calls.count))
                                .font(.system(size: 12)).foregroundStyle(Palette.muted)
                            ForEach(calls) { agent in
                                CallCard(agent: agent, slot: agent.call.slot) { studio.liveAgentID = agent.id }
                            }
                        }
                    }
                    .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}
