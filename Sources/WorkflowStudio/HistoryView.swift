import SwiftUI

struct HistoryView: View {
    let studio: Studio
    @State private var query = ""
    @State private var filter: Filter = .all
    @State private var optionsOpen = false
    @FocusState private var searching: Bool

    private enum Filter: String, CaseIterable {
        case all = "Tout", simulated = "Simulations", real = "Réelles", attention = "À vérifier"
    }

    private var browser: HistoryBrowser { studio.historyBrowser }
    private var matches: [HistoryRun] {
        let text = query.trimmed
        return studio.history.filter { run in
            switch filter {
            case .all: break
            case .simulated: if run.simulated != true { return false }
            case .real: if run.simulated == true || run.error != nil { return false }
            case .attention: if ["completed", "running"].contains(studio.displayedStatus(for: run)) { return false }
            }
            if text.isEmpty { return true }
            let names = [run.workflow, run.id, studio.library.previousRuns?[run.id]?.path, mode(run)]
            return names.compactMap { $0 }.contains { $0.localizedStandardContains(text) }
        }
    }

    var body: some View {
        let items = matches
        GeometryReader { viewport in
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    controls(items)
                    Divider().overlay(Palette.line)
                    runList(items)
                    Divider().overlay(Palette.line)
                    storageOptions
                }
                .frame(width: min(320, max(257, viewport.size.width * 0.31)))
                .background(Palette.sidebar)
                Divider().overlay(Palette.line)
                detail(items)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onChange(of: items.map(\.id), initial: true) {
            selectFirstMatch(items)
        }
        .onChange(of: browser.loading) {
            if !browser.loading { selectFirstMatch(items) }
        }
    }

    private func selectFirstMatch(_ items: [HistoryRun]) {
        guard !browser.loading, let first = items.first,
              !items.contains(where: { $0.id == browser.selection?.id }) else { return }
        studio.inspect(first)
    }

    private func controls(_ items: [HistoryRun]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(Palette.muted)
                TextField("Rechercher une exécution", text: $query)
                    .textFieldStyle(.plain).focused($searching)
                    .feedbackTarget("history.search")
                    .onSubmit { if let first = items.first { studio.inspect(first) } }
                    .onKeyPress(.escape) {
                        if !query.isEmpty { query = "" } else { searching = false }
                        return .handled
                    }
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill").frame(width: 20, height: 25) }
                        .buttonStyle(.plain).foregroundStyle(Palette.muted)
                        .accessibilityLabel("Effacer la recherche")
                        .feedbackTarget("history.clear")
                }
            }
            .font(.system(size: 12))
            .padding(.horizontal, 10).frame(height: 35)
            .background(Palette.background, in: RoundedRectangle(cornerRadius: 8))
            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(searching ? Palette.accent : Palette.line).allowsHitTesting(false) }
            HStack {
                Picker("Filtrer l’historique", selection: $filter) {
                    ForEach(Filter.allCases, id: \.self) { value in Text(value.rawValue).tag(value) }
                }
                .labelsHidden().fixedSize()
                .feedbackTarget("history.filter")
                Spacer()
                if browser.loading {
                    ProgressView().controlSize(.small).accessibilityLabel("Actualisation")
                } else {
                    Text("\(items.count)\(browser.hasMore && query.trimmed.isEmpty && filter == .all ? "+" : "") \(items.count == 1 ? "résultat" : "résultats")")
                        .font(.system(size: 11)).foregroundStyle(Palette.muted)
                }
            }
        }
        .padding(13)
    }

    private func runList(_ items: [HistoryRun]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    if items.isEmpty && !browser.loading {
                        Text(studio.history.isEmpty ? "Aucune exécution disponible." : "Aucun résultat pour ces critères.")
                            .font(.system(size: 12)).foregroundStyle(Palette.muted).padding(7)
                    }
                    ForEach(items) { run in
                        let selected = run.id == browser.selection?.id
                        Button { studio.inspect(run) } label: {
                            VStack(alignment: .leading, spacing: 7) {
                                Text(run.workflow ?? run.id).font(.system(size: 13, weight: .semibold))
                                    .lineLimit(2).foregroundStyle(Palette.ink)
                                    .fixedSize(horizontal: false, vertical: true)
                                HStack(spacing: 6) {
                                    StatusMark(status: studio.displayedStatus(for: run))
                                    Spacer(minLength: 0)
                                    if run.error == nil {
                                        Text(mode(run)).lineLimit(1).font(.system(size: 11)).foregroundStyle(Palette.muted)
                                    }
                                }
                                if run.updatedAt > 0 {
                                    Text(when(run))
                                        .font(.system(size: 11)).monospacedDigit().foregroundStyle(Palette.muted)
                                }
                            }
                            .padding(11)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(StudioPlainButton(selected: selected))
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .feedbackTarget("history.row.\(run.id)").id(run.id)
                        .help([run.workflow, run.id, mode(run)].compactMap { $0 }.joined(separator: " · "))
                    }
                    if browser.hasMore {
                        Button("Afficher les exécutions précédentes") { studio.loadHistory(more: true) }
                            .buttonStyle(StudioButton()).disabled(browser.loading)
                            .feedbackTarget("history.more")
                            .padding(.top, 7).frame(maxWidth: .infinity)
                    }
                }.padding(8)
            }
            .onChange(of: browser.selection?.id, initial: true) {
                if let id = browser.selection?.id { proxy.scrollTo(id) }
            }
        }
    }

    private func mode(_ run: HistoryRun) -> String {
        if run.simulated == true { return "Simulation" }
        if let harness = studio.library.previousRuns?[run.id]?.options.harness { return harness.title }
        return run.error == nil ? "Exécution réelle" : ""
    }

    private func when(_ run: HistoryRun) -> String {
        run.date.formatted(date: .abbreviated, time: .standard)
    }

    private var storageOptions: some View {
        Button { optionsOpen.toggle() } label: {
            HStack(spacing: 9) {
                Image(systemName: "internaldrive")
                Text("Bilans sur ce Mac").font(.system(size: 12, weight: .medium))
                Spacer()
                Image(systemName: "slider.horizontal.3")
            }
            .padding(10)
        }
        .buttonStyle(StudioPlainButton())
        .padding(6)
        .feedbackTarget("history.storage")
        .popover(isPresented: $optionsOpen, arrowEdge: .top) {
            @Bindable var studio = studio
            VStack(alignment: .leading, spacing: 10) {
                Toggle("Enregistrer les prochains bilans", isOn: $studio.keepReceipts)
                    .font(.system(size: 13, weight: .semibold))
                    .feedbackTarget("history.keep-results")
                Text("Le bilan contient le résultat final, les erreurs et les écarts de permissions. Sa copie reste dans le dossier Results de l’app.")
                Text("Désactiver l’option conserve les anciens bilans. Le journal du runtime garde les appels nécessaires à la reprise.")
            }
            .font(.system(size: 12)).foregroundStyle(Palette.ink).lineSpacing(2)
            .frame(width: 305).padding(16).background(Palette.panel)
        }
    }

    @ViewBuilder private func detail(_ items: [HistoryRun]) -> some View {
        if let error = browser.error {
            VStack {
                EmptyPanel(icon: "exclamationmark.triangle", title: "Accès à l’historique impossible", message: error)
                Button("Vérifier les connexions") { studio.showConnections() }.buttonStyle(StudioButton())
            }
        } else if browser.loading && studio.history.isEmpty {
            ProgressView("Lecture des journaux…")
        } else if studio.history.isEmpty {
            VStack(spacing: 0) {
                EmptyPanel(icon: "clock", title: "Ta première exécution apparaîtra ici",
                           message: "Ouvre un workflow et choisis Simuler pour tester son parcours sans appeler un fournisseur.")
                Button { studio.showLibrary() } label: { Label("Voir la bibliothèque", systemImage: "square.grid.2x2") }
                    .buttonStyle(StudioButton(prominent: true))
                    .feedbackTarget("history.library")
            }
        } else if items.isEmpty {
            VStack(spacing: 0) {
                EmptyPanel(icon: "magnifyingglass", title: "Aucune exécution trouvée",
                           message: "Essaie le nom du workflow ou une partie de son identifiant.")
                Button("Effacer les filtres") { query = ""; filter = .all }
                    .buttonStyle(StudioButton()).feedbackTarget("history.reset")
            }
        } else if let run = browser.selection, items.contains(where: { $0.id == run.id }) {
            VStack(alignment: .leading, spacing: 0) {
                heading(run)
                Divider().overlay(Palette.line)
                if let error = browser.inspectionError {
                    VStack {
                        EmptyPanel(icon: "doc.badge.ellipsis", title: "Journal inaccessible", message: error)
                        Button("Réessayer") { studio.loadHistory(focusing: run.id) }
                            .buttonStyle(StudioButton()).feedbackTarget("history.retry")
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let snapshot = browser.inspection {
                    HistoryResults(studio: studio, run: run, snapshot: snapshot)
                        .id(run.id)
                } else {
                    ProgressView("Lecture des résultats…").frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        } else {
            ProgressView()
        }
    }

    private func heading(_ run: HistoryRun) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 7) {
                Text(run.workflow ?? run.runId).font(.system(size: 18, weight: .semibold))
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    .help(run.workflow ?? run.runId)
                    .accessibilityAddTraits(.isHeader)
                HStack(spacing: 10) {
                    StatusMark(status: studio.displayedStatus(for: run))
                    if run.error == nil {
                        Text(mode(run)).font(.system(size: 12)).foregroundStyle(Palette.muted).lineLimit(1)
                    }
                }
            }
            Spacer(minLength: 0)
            if studio.running, studio.liveRun?.id == run.id {
                Button(action: studio.showActiveRun) { Label("Suivre", systemImage: "waveform.path") }
                    .buttonStyle(StudioButton(prominent: true)).feedbackTarget("history.live")
            } else if studio.canResume(run) {
                Button { studio.showResume(run) } label: { Label("Reprendre", systemImage: "arrow.clockwise") }
                    .buttonStyle(StudioButton(prominent: true)).fixedSize()
                    .disabled(studio.running || browser.inspection == nil || browser.loading)
                    .feedbackTarget("history.resume")
                    .help("Vérifier les paramètres, puis reprendre cette exécution")
            }
        }
        .padding(.horizontal, 19).padding(.vertical, 16)
        .background(Palette.sidebar)
    }
}
