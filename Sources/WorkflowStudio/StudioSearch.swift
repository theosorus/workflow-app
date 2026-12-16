import SwiftUI

struct StudioSearch: View {
    let studio: Studio
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var index = 0
    @FocusState private var focused: Bool

    private struct Result: Identifiable {
        let id: String
        let title: String
        let details: String
        let icon: String
        let perform: () -> Void
    }

    private var results: [Result] {
        var entries = studio.library.files.filter { $0.matches(query) }.map { file in
            Result(id: file.path, title: file.title, details: file.url.lastPathComponent, icon: "doc.text") {
                studio.select(file)
            }
        }
        if let graph = studio.graph, let file = studio.selectedFile, !query.trimmed.isEmpty {
            entries += graph.flattened.filter { node in
                node.agent != nil && node.title.localizedStandardContains(query.trimmed)
            }.map { node in
                Result(id: node.id, title: node.title, details: "\(file.title) · ligne \(node.line)", icon: "sparkles") {
                    studio.select(file)
                    studio.showTab(.graph)
                    studio.revealNode(node.id)
                }
            }
        }
        var actions = [
            Result(id: "library", title: "Bibliothèque", details: "", icon: "square.grid.2x2", perform: studio.showLibrary),
            Result(id: "history", title: "Historique des exécutions", details: "", icon: "clock.arrow.circlepath", perform: { studio.loadHistory() }),
            Result(id: "open", title: "Ouvrir un script…", details: "⌘O", icon: "folder", perform: studio.openScript),
            Result(id: "script", title: "Écrire un script…", details: "⇧⌘N", icon: "square.and.pencil", perform: studio.createScript),
            Result(id: "connections", title: "Connexions", details: "⌘,", icon: "gearshape", perform: { studio.showConnections() })
        ]
        if !studio.builder.busy {
            actions.insert(Result(id: "new", title: "Créer avec le Builder", details: "⌘N", icon: "sparkles",
                                  perform: studio.newBuilder), at: 0)
        }
        if studio.selectedFile != nil {
            actions.append(Result(id: "options", title: "Réglages du workflow", details: studio.selectedFile?.title ?? "",
                                  icon: "slider.horizontal.3", perform: studio.showWorkflowSettings))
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
                                Button { choose(row) } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: row.icon).frame(width: 18)
                                        Text(row.title).font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.ink)
                                        Spacer()
                                        Text(row.details).font(.system(size: 11)).truncationMode(.middle)
                                    }
                                    .lineLimit(1)
                                    .padding(.horizontal, 10).frame(height: 37)
                                }
                                .buttonStyle(StudioPlainButton(selected: index == offset))
                                .feedbackTarget("search.result.\(offset)")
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
                Text("↩  Ouvrir       Échap  Fermer")
            }
            .font(.system(size: 11, weight: .medium)).foregroundStyle(Palette.muted)
            .padding(.horizontal, 17).frame(height: 34)
        }
        .frame(width: 570, height: 400)
        .background(Palette.panel)
        .foregroundStyle(Palette.ink)
        .onAppear { focused = true }
        .onExitCommand { dismiss() }
    }

    private func move(_ delta: Int, count: Int) -> KeyPress.Result {
        if count > 0 { index = (index + delta + count) % count }
        return .handled
    }

    private func choose(_ result: Result) {
        dismiss()
        // Defer the command until SwiftUI has released the search sheet.
        Task { @MainActor in
            await Task.yield()
            result.perform()
        }
    }
}
