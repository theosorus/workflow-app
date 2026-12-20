import SwiftUI

struct StudioSearch: View {
    let studio: Studio
    var schedule: (@escaping () -> Void) -> Void = { $0() }
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var index = 0
    @FocusState private var focused: Bool

    private struct Result: Identifiable {
        let id: String
        let title: String
        let details: String
        let icon: String
        var file: WorkflowFile? = nil
        let perform: () -> Void
    }

    private var results: [Result] {
        let files = studio.library.files
        let qualifiers = WorkflowFile.qualifiers(in: files)
        var entries = files.filter { $0.matches(query, qualifier: qualifiers[$0.id]) }.map { file in
            Result(id: file.path, title: file.title, details: qualifiers[file.id] ?? file.url.lastPathComponent,
                   icon: "doc.text", file: file) {
                studio.select(file)
            }
        }
        if !studio.analyzing, let graph = studio.graph, let file = studio.selectedFile, !query.trimmed.isEmpty {
            entries += graph.flattened.filter { node in
                node.agent != nil && node.displayTitle.localizedStandardContains(query.trimmed)
            }.map { node in
                Result(id: node.id, title: node.displayTitle, details: AppLocalization.text("search.nodeDetails", params: [
                    "file": file.title,
                    "line": AppLocalization.number(node.line),
                ]), icon: "sparkles") {
                    studio.select(file)
                    studio.showTab(.graph)
                    studio.revealNode(node.id)
                }
            }
        }
        var actions = [
            Result(id: "builder", title: "Ouvrir le Builder", details: "⇧⌘B", icon: "bubble.left.and.bubble.right",
                   perform: { studio.showBuilder() }),
            Result(id: "library", title: "Tableau des workflows", details: "⇧⌘L", icon: "rectangle.split.3x1", perform: studio.showLibrary),
            Result(id: "history", title: "Historique des exécutions", details: "⇧⌘H", icon: "clock.arrow.circlepath", perform: { studio.loadHistory() }),
            Result(id: "open", title: "Ouvrir un script…", details: "⌘O", icon: "folder", perform: studio.openScript),
            Result(id: "script", title: "Écrire un script…", details: "⇧⌘N", icon: "square.and.pencil", perform: studio.createScript),
            Result(id: "connections", title: "Connexions", details: "⌘,", icon: "gearshape", perform: { studio.showConnections() })
        ]
        if !studio.builder.busy {
            actions.insert(Result(id: "new", title: "Créer avec le Builder", details: "⌘N", icon: "sparkles",
                                  perform: studio.newBuilder), at: 0)
        }
        if let traces = studio.library.settings.tracesURL {
            actions.append(Result(id: "traces", title: "Ouvrir les traces", details: traces.host ?? traces.absoluteString,
                                  icon: "point.3.connected.trianglepath.dotted", perform: { NSWorkspace.shared.open(traces) }))
        }
        if studio.selectedFile != nil {
            actions.append(Result(id: "options", title: "Réglages du workflow", details: studio.selectedFile?.title ?? "",
                                  icon: "slider.horizontal.3", perform: studio.showWorkflowSettings))
        }
        actions += WorkflowTemplate.allCases.map { template in
            Result(id: "template." + template.id, title: AppLocalization.text("Créer depuis l’exemple « {title} »", params: ["title": template.title]),
                   details: AppLocalization.text("search.newCopySimulation"), icon: template.icon) { studio.createWorkflow(from: template) }
        }
        actions = actions.map {
            Result(id: $0.id, title: AppLocalization.viewText($0.title), details: $0.details,
                   icon: $0.icon, file: $0.file, perform: $0.perform)
        }
        entries += actions.filter { query.trimmed.isEmpty || $0.title.localizedStandardContains(query.trimmed) }
        return entries
    }

    var body: some View {
        let rows = results
        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(Palette.accent)
                TextField("Rechercher un workflow, un agent ou une action", text: $query)
                    .textFieldStyle(.plain)
                    .focused($focused)
                    .onChange(of: query) { index = 0 }
                    .onSubmit { if rows.indices.contains(index) { choose(rows[index]) } }
                    .onKeyPress(.downArrow) { move(1, count: rows.count) }
                    .onKeyPress(.upArrow) { move(-1, count: rows.count) }
                    .feedbackTarget("search.input")
                StudioIconButton(icon: "xmark", label: "Fermer la recherche") { dismiss() }
            }
            .font(.system(size: 15))
            .padding(.horizontal, 17).frame(height: 56)
            Divider().overlay(Palette.line)
            if rows.isEmpty {
                EmptyPanel(icon: "magnifyingglass", title: "Aucun résultat", message: "Essaie un autre mot.")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 3) {
                            ForEach(Array(rows.enumerated()), id: \.element.id) { offset, row in
                                let missing = row.file.map { !FileManager.default.isReadableFile(atPath: $0.path) } ?? false
                                Button { choose(row) } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: missing ? "exclamationmark.triangle" : row.icon)
                                            .foregroundStyle(missing ? Palette.amber : index == offset ? Palette.accent : Palette.muted)
                                            .frame(width: 18)
                                        Text(row.title).font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.ink)
                                        Spacer()
                                        Text(row.details).font(.system(size: 11)).truncationMode(.middle)
                                            .layoutPriority(row.file == nil ? 0 : 1)
                                    }
                                    .lineLimit(1)
                                    .padding(.horizontal, 10).frame(height: 37)
                                }
                                .buttonStyle(StudioPlainButton(selected: index == offset))
                                .feedbackTarget("search.result.\(offset)")
                                .help(row.file?.displayPath ?? row.title)
                                .accessibilityAddTraits(index == offset ? .isSelected : [])
                                .id(offset)
                            }
                        }
                        .padding(10)
                    }
                    .onChange(of: index) { proxy.scrollTo(index) }
                }
            }
            Divider().overlay(Palette.line)
            HStack {
                Text("↑ ↓  Naviguer")
                Spacer()
                if !rows.isEmpty {
                    Text(AppLocalization.text("search.position", params: [
                        "index": AppLocalization.number(index + 1),
                        "count": AppLocalization.number(rows.count),
                    ])).monospacedDigit()
                }
                Spacer()
                Text("↩  Ouvrir       Échap  Fermer")
            }
            .font(.system(size: 11, weight: .medium)).foregroundStyle(Palette.muted)
            .padding(.horizontal, 17).frame(height: 34)
        }
        .frame(width: 570, height: 400)
        .background(Palette.panel)
        .foregroundStyle(Palette.ink)
        .environment(\.locale, AppLocalization.locale)
        .onAppear { focused = true }
        .onExitCommand { dismiss() }
    }

    private func move(_ delta: Int, count: Int) -> KeyPress.Result {
        if count > 0 { index = (index + delta + count) % count }
        return .handled
    }

    private func choose(_ result: Result) {
        schedule(result.perform)
        dismiss()
    }
}
