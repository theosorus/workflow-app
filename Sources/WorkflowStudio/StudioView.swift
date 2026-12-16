import SwiftUI

struct StudioView: View {
    @Bindable var studio: Studio

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider().overlay(Palette.line)
            HStack(spacing: 0) {
                sidebar.frame(width: 222)
                Divider().overlay(Palette.line)
                if studio.inHistory {
                    historyView
                } else if studio.selectedFile != nil {
                    workspace
                    if studio.tab == .graph {
                        Divider().overlay(Palette.line)
                        inspector.frame(width: 290)
                    }
                } else {
                    EmptyPanel(icon: "point.3.connected.trianglepath.dotted", title: "Ouvre un workflow",
                               message: "Crée un script ou ajoute un fichier JavaScript à ta bibliothèque.")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .foregroundStyle(Palette.ink)
        .background(Palette.background)
        .preferredColorScheme(.dark)
        .sheet(isPresented: $studio.settingsOpen) { RuntimeSheet(studio: studio) }
        .sheet(isPresented: $studio.runSetup) {
            if let file = studio.selectedFile {
                LaunchSheet(studio: studio, directory: file.url.deletingLastPathComponent().path)
            }
        }
        .alert("Dynamic Workflow", isPresented: Binding(
            get: { studio.notice != nil },
            set: { if !$0 { studio.notice = nil } }
        )) {
            Button("OK", role: .cancel) { studio.notice = nil }
        } message: {
            Text(studio.notice ?? "")
        }
    }

    private var toolbar: some View {
        HStack(spacing: 12) {
            Image(systemName: "point.3.connected.trianglepath.dotted")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Palette.mint)
                .frame(width: 29, height: 29)
                .background(Palette.mint.opacity(0.10), in: RoundedRectangle(cornerRadius: 7))
            Text("Dynamic Workflow").font(.system(size: 14, weight: .semibold))
            Spacer()
            if studio.dirty {
                Button { studio.save() } label: { Label("Enregistrer", systemImage: "square.and.arrow.down") }
                    .buttonStyle(StudioButton())
            }
            if studio.running {
                Button {
                    studio.inHistory = false
                    studio.tab = .run
                } label: { Label("Run en cours", systemImage: "waveform") }
                    .buttonStyle(StudioButton())
                Button { studio.stop() } label: { Label(studio.stopping ? "Arrêt…" : "Arrêter", systemImage: "stop.fill") }
                    .buttonStyle(StudioButton(prominent: true))
                    .disabled(studio.stopping)
            } else {
                Button { studio.runSetup = true } label: { Label("Lancer", systemImage: "play.fill") }
                    .buttonStyle(StudioButton(prominent: true))
                    .disabled(studio.graph == nil || studio.analyzing || studio.inHistory)
            }
        }
        .padding(.leading, 88)
        .padding(.trailing, 16)
        .padding(.top, 2)
        .frame(height: 55)
        .background(Palette.sidebar)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(spacing: 4) {
                SidebarButton(title: "Bibliothèque", icon: "square.stack", selected: !studio.inHistory) {
                    studio.inHistory = false
                }
                SidebarButton(title: "Historique", icon: "clock.arrow.circlepath", selected: studio.inHistory) {
                    studio.loadHistory()
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 15)
            Divider().overlay(Palette.line).padding(.horizontal, 14)
            HStack {
                Text("FICHIERS").font(.system(size: 10, weight: .semibold, design: .monospaced)).tracking(1.35)
                    .foregroundStyle(Palette.muted)
                Spacer()
                Button(action: studio.openScript) { Image(systemName: "folder") }.help("Ouvrir un script")
                    .accessibilityLabel("Ouvrir un script")
                Button(action: studio.createScript) { Image(systemName: "plus") }.help("Créer un workflow")
                    .accessibilityLabel("Créer un workflow")
            }
            .buttonStyle(.plain)
            .foregroundStyle(Palette.muted)
            .padding(.horizontal, 16)
            .padding(.top, 17)
            .padding(.bottom, 9)
            ScrollView {
                VStack(spacing: 4) {
                    ForEach(studio.library.files) { file in
                        SidebarButton(title: file.title, icon: "doc.text",
                                      selected: studio.selectedFile?.id == file.id && !studio.inHistory) {
                            studio.select(file)
                        }
                        .help(file.path)
                    }
                }
                .padding(.horizontal, 11)
            }
            Button {
                studio.settingsOpen = true
            } label: {
                HStack(spacing: 9) {
                    Image(systemName: "gearshape")
                    Text("Réglages du runtime")
                    Spacer(minLength: 4)
                    Circle().fill(studio.runtime.location == nil ? Palette.amber : Palette.mint).frame(width: 6, height: 6)
                }
                .font(.system(size: 12))
                .padding(11)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Palette.muted)
            .padding(.horizontal, 8)
            .padding(.bottom, 9)
        }
        .background(Palette.sidebar)
    }

    private var workspace: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 7) {
                    Image(systemName: "doc.text").foregroundStyle(Palette.mint)
                    Text(studio.selectedFile?.url.lastPathComponent ?? "")
                    if studio.dirty {
                        Circle().fill(Palette.amber).frame(width: 5, height: 5)
                            .accessibilityLabel("Modifications non enregistrées")
                    }
                    Spacer(minLength: 0)
                    Button(action: studio.revealScript) { Image(systemName: "arrow.up.right.square") }
                        .buttonStyle(.plain).help("Afficher dans le Finder")
                        .accessibilityLabel("Afficher dans le Finder")
                }
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(Palette.muted)
                Text(studio.graph?.meta.name ?? studio.selectedFile?.title ?? "")
                    .font(.system(size: 28, weight: .semibold)).tracking(-0.7).lineLimit(2)
                if let description = studio.graph?.meta.description, !description.isEmpty {
                    Text(description).font(.system(size: 12)).foregroundStyle(Palette.muted).lineLimit(2)
                }
                HStack(spacing: 6) {
                    ForEach(Studio.Tab.allCases, id: \.self) { tab in
                        Button { studio.tab = tab } label: {
                            Label(tab.rawValue, systemImage: tab.icon)
                                .font(.system(size: 12, weight: .medium))
                                .padding(.horizontal, 10).frame(height: 30)
                                .background(studio.tab == tab ? Palette.card : .clear, in: RoundedRectangle(cornerRadius: 6))
                                .foregroundStyle(studio.tab == tab ? Palette.ink : Palette.muted)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(studio.tab == tab ? .isSelected : [])
                    }
                    Spacer(minLength: 0)
                    if studio.analyzing {
                        ProgressView().controlSize(.small).accessibilityLabel("Analyse du script")
                    }
                }
                .padding(.top, 8)
            }
            .padding(.horizontal, 23)
            .padding(.top, 17)
            .padding(.bottom, 12)
            .background(Palette.panel)
            Divider().overlay(Palette.line)
            switch studio.tab {
            case .graph:
                if let graph = studio.graph {
                    WorkflowCanvas(graph: graph, selection: $studio.nodeID).id(studio.selectedFile?.id)
                } else if let error = studio.graphError {
                    EmptyPanel(icon: "exclamationmark.circle", title: "Analyse indisponible", message: error)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            case .code:
                VStack(spacing: 0) {
                    if let error = studio.graphError {
                        Text(error).font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Palette.amber)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12).background(Palette.amber.opacity(0.08))
                            .textSelection(.enabled)
                    }
                    TextEditor(text: Binding(get: { studio.source }, set: { studio.edit($0) }))
                        .font(.system(size: 13, design: .monospaced))
                        .scrollContentBackground(.hidden).padding(10)
                        .accessibilityLabel("Script JavaScript")
                }
            case .run:
                RunView(run: studio.liveRun, selection: $studio.liveAgentID)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var inspector: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "slider.horizontal.3").foregroundStyle(Palette.mint)
                Text("Inspecteur").fontWeight(.semibold)
                Spacer(minLength: 0)
            }
            .font(.system(size: 13))
            .padding(.horizontal, 16).frame(height: 45)
            Divider().overlay(Palette.line)
            if let node = studio.graph?.flattened.first(where: { $0.id == studio.nodeID }) {
                AgentInspector(studio: studio, node: node).id("\(node.id)/\(studio.revision)")
            } else {
                EmptyPanel(icon: "cursorarrow.click", title: "Sélectionne un nœud",
                           message: "Clique sur un agent pour afficher son prompt et ses options.")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Palette.sidebar)
    }

    private var historyView: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Historique").font(.system(size: 26, weight: .semibold))
                Spacer()
                Button(action: studio.loadHistory) { Label("Actualiser", systemImage: "arrow.clockwise") }
                    .buttonStyle(StudioButton())
            }
            .padding(20)
            .background(Palette.panel)
            Divider().overlay(Palette.line)
            if let error = studio.historyError {
                Text(error).foregroundStyle(Palette.amber).padding(14)
            }
            if studio.loadingHistory {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if studio.history.isEmpty {
                EmptyPanel(icon: "clock", title: "Aucun run enregistré", message: "Les exécutions lancées depuis l’app apparaîtront ici.")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 0) {
                    ScrollView {
                        VStack(spacing: 6) {
                            ForEach(studio.history) { run in
                                Button { studio.inspect(run) } label: {
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(run.workflow ?? run.runId).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                                        HStack {
                                            StatusMark(status: run.status)
                                            Spacer()
                                            Text(run.date, style: .relative).lineLimit(1)
                                        }
                                        .font(.system(size: 11)).foregroundStyle(Palette.muted)
                                    }
                                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                                    .background(studio.historySelection?.id == run.id ? Palette.card : Palette.panel,
                                                in: RoundedRectangle(cornerRadius: 7))
                                }
                                .buttonStyle(.plain)
                            }
                        }.padding(12)
                    }
                    .frame(width: 258)
                    Divider().overlay(Palette.line)
                    if let inspection = studio.inspection {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 12) {
                                Text(inspection.runId).font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(Palette.muted).textSelection(.enabled)
                                if inspection.incompleteTail { Text("Les dernières lignes du journal sont incomplètes.").foregroundStyle(Palette.amber) }
                                if inspection.replayEntries.isEmpty { Text("Aucun appel agent dans ce journal.").foregroundStyle(Palette.muted) }
                                ForEach(inspection.replayEntries) { entry in
                                    DisclosureGroup {
                                        if let value = entry.value?.formatted { MonospaceBlock(text: value) }
                                        if let error = entry.error { Text(error.description).foregroundStyle(Palette.rose) }
                                        if let usage = entry.usage {
                                            Text("\(usage.input) jetons d’entrée · \(usage.output) jetons de sortie")
                                                .font(.system(size: 11)).foregroundStyle(Palette.muted)
                                        }
                                        Text("\(entry.slot) · \(entry.executor) · Génération \(entry.generation)")
                                            .font(.system(size: 11, design: .monospaced)).foregroundStyle(Palette.muted)
                                            .padding(.top, 8)
                                    } label: {
                                        HStack {
                                            Text(entry.label).lineLimit(1)
                                            Spacer()
                                            StatusMark(status: entry.status)
                                        }
                                    }
                                    .padding(12).background(Palette.panel, in: RoundedRectangle(cornerRadius: 8))
                                }
                            }
                            .padding(16)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    } else {
                        EmptyPanel(icon: "list.bullet.rectangle", title: "Détails du run", message: "Sélectionne une exécution dans la liste.")
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct StudioButton: ButtonStyle {
    var prominent = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 12).frame(height: 31)
            .foregroundStyle(prominent ? Palette.background : Palette.ink)
            .background(prominent ? Palette.mint : Palette.card, in: RoundedRectangle(cornerRadius: 7))
            .opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.42)
    }
}

struct SidebarButton: View {
    let title: String
    let icon: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: icon).frame(width: 17)
                    .foregroundStyle(selected ? Palette.mint : Palette.muted)
                Text(title).lineLimit(1)
                Spacer(minLength: 0)
            }
            .font(.system(size: 12, weight: selected ? .semibold : .regular))
            .padding(.horizontal, 9).frame(height: 33)
            .background(selected ? Palette.card : .clear, in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct EmptyPanel: View {
    let icon: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 20)).foregroundStyle(Palette.mint)
                .frame(width: 44, height: 44)
                .background(Palette.mint.opacity(0.08), in: RoundedRectangle(cornerRadius: 11))
            Text(title).font(.system(size: 14, weight: .semibold))
            Text(message).font(.system(size: 12)).foregroundStyle(Palette.muted)
                .multilineTextAlignment(.center).textSelection(.enabled)
        }
        .padding(23)
    }
}

struct MonospaceBlock: View {
    let text: String

    var body: some View {
        Text(text)
            .textSelection(.enabled)
            .font(.system(size: 11, design: .monospaced))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10).background(Palette.background, in: RoundedRectangle(cornerRadius: 6))
    }
}

struct SectionCaption: View {
    let text: String

    var body: some View {
        Text(text.uppercased()).font(.system(size: 9, weight: .semibold, design: .monospaced))
            .tracking(1.2).foregroundStyle(Palette.muted)
    }
}
