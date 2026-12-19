import SwiftUI

struct HistoryView: View {
    let studio: Studio
    @State private var query = ""
    @State private var filter: Filter = .all
    @State private var optionsOpen = false
    @FocusState private var searching: Bool

    private enum Filter: String, CaseIterable {
        case all = "Tout", simulated = "Simulations", real = "Réelles", attention = "À vérifier"

        var title: String { AppLocalization.viewText(rawValue) }
    }

    private var browser: HistoryBrowser { studio.historyBrowser }
    private var filtering: Bool { filter != .all || !query.trimmed.isEmpty }
    private var searchingArchive: Bool { filtering && browser.hasMore }

    private func matches(identifiers: [String: String]) -> [HistoryRun] {
        let text = query.trimmed
        return studio.history.filter { run in
            switch filter {
            case .all: break
            case .simulated: if simulated(run) != true { return false }
            case .real: if simulated(run) != false { return false }
            case .attention: if ["completed", "running"].contains(studio.displayedStatus(for: run)) { return false }
            }
            if text.isEmpty { return true }
            let names = [run.workflow, run.id, identifiers[run.id], studio.library.previousRuns?[run.id]?.path, mode(run)]
            return names.compactMap { $0 }.contains { $0.localizedStandardContains(text) }
        }
    }

    private func identifiers() -> [String: String] {
        let names = WorkflowFile.qualifiers(in: studio.library.files)
        var identifiers: [String: String] = [:]
        let repeated = Dictionary(grouping: studio.history, by: \.workflow)
        for (workflow, runs) in repeated where workflow != nil {
            for run in runs {
                if let path = studio.library.previousRuns?[run.id]?.path, let name = names[path] {
                    identifiers[run.id] = name
                } else if runs.count > 1 {
                    identifiers[run.id] = "#" + run.id.suffix(6)
                }
            }
        }
        return identifiers
    }

    var body: some View {
        let qualifiers = identifiers()
        let items = matches(identifiers: qualifiers)
        GeometryReader { viewport in
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    controls(items)
                    Divider().overlay(Palette.line)
                    runList(items, qualifiers: qualifiers)
                    Divider().overlay(Palette.line)
                    HStack(spacing: 4) {
                        if browser.hasMore && !filtering {
                            Button { studio.loadHistory(more: true) } label: {
                                Label("Charger la suite", systemImage: "arrow.down")
                            }
                            .buttonStyle(StudioButton())
                            .feedbackTarget("history.more")
                            .disabled(browser.loading)
                            .localizedHelp("Afficher les exécutions précédentes")
                            .padding(.leading, 8)
                        }
                        storageOptions
                    }
                }
                .frame(width: min(320, max(257, viewport.size.width * 0.31)))
                Divider().overlay(Palette.line)
                detail(items, qualifiers: qualifiers)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .disclosureGroupStyle(HistoryDisclosureStyle())
        .task(id: searchingArchive && !browser.loading) {
            guard searchingArchive, !browser.loading else { return }
            do { try await Task.sleep(for: .milliseconds(180)) }
            catch { return }
            browser.extendSearch(runtime: studio.runtime, storage: studio.storage, journal: studio.journal)
        }
        .task(id: browser.loading ? [] : items.map(\.id)) {
            selectFirstMatch(items)
        }
    }

    private func selectFirstMatch(_ items: [HistoryRun]) {
        guard !browser.loading, let first = items.first,
              !items.contains(where: { $0.id == browser.selection?.id }) else { return }
        studio.inspect(first)
    }

    private func move(_ offset: Int, in items: [HistoryRun]) -> KeyPress.Result {
        guard !items.isEmpty else { return .ignored }
        let current = items.firstIndex { $0.id == browser.selection?.id }
        let target = current.map { min(items.count - 1, max(0, $0 + offset)) } ?? 0
        if current != target { studio.inspect(items[target]) }
        return .handled
    }

    private func controls(_ items: [HistoryRun]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Button { searching = true } label: {
                    Image(systemName: "magnifyingglass").frame(width: 18, height: 28)
                }
                .buttonStyle(.plain).foregroundStyle(Palette.muted)
                .keyboardShortcut("f", modifiers: .command)
                .localizedHelp("Rechercher dans tout l’historique  ⌘F")
                .localizedAccessibilityLabel("Rechercher dans tout l’historique")
                .feedbackTarget("history.find")
                TextField("Rechercher une exécution", text: $query)
                    .textFieldStyle(.plain).focused($searching)
                    .feedbackTarget("history.search")
                    .onKeyPress(.downArrow) { move(1, in: items) }
                    .onKeyPress(.upArrow) { move(-1, in: items) }
                    .onSubmit { selectFirstMatch(items); searching = false }
                    .onKeyPress(.escape) {
                        if !query.isEmpty { query = "" } else { searching = false }
                        return .handled
                    }
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill").frame(width: 20, height: 25) }
                        .buttonStyle(.plain).foregroundStyle(Palette.muted)
                        .localizedAccessibilityLabel("Effacer la recherche")
                        .feedbackTarget("history.clear")
                }
            }
            .font(.system(size: 12))
            .padding(.horizontal, 10).frame(height: 35)
            .background(Palette.background, in: RoundedRectangle(cornerRadius: 8))
            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(searching ? Palette.accent : Palette.line).allowsHitTesting(false) }
            HStack {
                Picker("Filtrer l’historique", selection: $filter) {
                    ForEach(Filter.allCases, id: \.self) { value in Text(value.title).tag(value) }
                }
                .labelsHidden().fixedSize()
                .studioControlLabel("Filtrer l’historique")
                .feedbackTarget("history.filter")
                Spacer()
                if searchingArchive || browser.loading {
                    ProgressView().controlSize(.small)
                        .accessibilityLabel(AppLocalization.text(searchingArchive ? "Recherche dans les journaux précédents" : "Actualisation"))
                } else if browser.error == nil {
                    Text(AppLocalization.plural("history.results", count: items.count) + (browser.hasMore ? "+" : ""))
                        .font(.system(size: 11)).foregroundStyle(Palette.muted)
                }
            }
        }
        .padding(13)
    }

    private func runList(_ items: [HistoryRun], qualifiers: [String: String]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    if browser.error != nil {
                        Text("Liste indisponible.").font(.system(size: 12)).foregroundStyle(Palette.muted).padding(7)
                    } else if items.isEmpty && !browser.loading && !searchingArchive {
                        Text(AppLocalization.viewText(studio.history.isEmpty ? "Aucune exécution disponible." : "Aucun résultat pour ces critères."))
                            .font(.system(size: 12)).foregroundStyle(Palette.muted).padding(7)
                    }
                    ForEach(items) { run in
                        let selected = run.id == browser.selection?.id
                        let qualifier = qualifiers[run.id]
                        Button { studio.inspect(run) } label: {
                            VStack(alignment: .leading, spacing: 7) {
                                HStack(alignment: .top, spacing: 9) {
                                    let used = harnesses(run)
                                    HarnessLogo(harness: used.first ?? .fake, size: 16).padding(.top, 1)
                                    Text(run.workflow ?? run.id).font(.system(size: 13, weight: .semibold))
                                        .lineLimit(2).foregroundStyle(Palette.ink)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Spacer(minLength: 0)
                                    if used.count > 1 { HarnessStack(harnesses: used, size: 19) }
                                }
                                HStack(spacing: 6) {
                                    StatusMark(status: studio.displayedStatus(for: run))
                                    Spacer(minLength: 0)
                                    if run.error == nil {
                                        Text(mode(run)).lineLimit(1).font(.system(size: 11)).foregroundStyle(Palette.muted)
                                    }
                                }
                                if run.updatedAt > 0 {
                                    HStack(spacing: 7) {
                                        if let qualifier {
                                            Text(qualifier).foregroundStyle(Palette.sky).truncationMode(.middle)
                                                .feedbackTarget("history.project." + run.id)
                                        }
                                        if qualifier != nil { Spacer(minLength: 0) }
                                        Text(when(run)).monospacedDigit().foregroundStyle(Palette.muted)
                                            .layoutPriority(1)
                                    }
                                    .font(.system(size: 11)).lineLimit(1)
                                }
                            }
                            .padding(11)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(StudioPlainButton(selected: selected))
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .feedbackTarget("history.row.\(run.id)").id(run.id)
                        .help([run.workflow, qualifier, run.id, mode(run)].compactMap { $0 }.joined(separator: " · "))
                    }
                }.padding(8)
            }
            .onChange(of: browser.selection?.id, initial: true) {
                if let id = browser.selection?.id { proxy.scrollTo(id) }
            }
        }
    }

    private func simulated(_ run: HistoryRun) -> Bool? {
        guard run.error == nil else { return nil }
        if let value = run.simulated { return value }
        if let saved = studio.library.previousRuns?[run.id] {
            return saved.simulated ?? (saved.options.harness == .fake)
        }
        // A truncated journal without a generation provides no information about its mode.
        return run.generation == nil ? nil : false
    }

    private func harnesses(_ run: HistoryRun) -> [Harness] {
        if !run.harnesses.isEmpty { return run.harnesses }
        guard simulated(run) == false, let saved = studio.library.previousRuns?[run.id] else { return [] }
        return [saved.options.harness].filter(\.isReal)
    }

    private func mode(_ run: HistoryRun) -> String {
        guard let simulated = simulated(run) else { return run.error == nil ? AppLocalization.text("Mode inconnu") : "" }
        if simulated { return AppLocalization.text("Simulation") }
        return studio.library.previousRuns?[run.id]?.options.harness.title ?? AppLocalization.text("Exécution réelle")
    }

    private func when(_ run: HistoryRun) -> String {
        AppLocalization.date(run.date, dateStyle: .short, timeStyle: .short)
    }

    private var storageOptions: some View {
        Button { optionsOpen.toggle() } label: {
            HStack(spacing: 9) {
                Image(systemName: "internaldrive")
                if browser.hasMore && !filtering {
                    Text("Bilans").font(.system(size: 12, weight: .medium))
                } else {
                    Text("Bilans sur ce Mac").font(.system(size: 12, weight: .medium))
                    Spacer()
                    Image(systemName: "slider.horizontal.3")
                }
            }
            .padding(10)
        }
        .buttonStyle(StudioPlainButton())
        .padding(6)
        .localizedAccessibilityLabel("Bilans sur ce Mac")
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

    @ViewBuilder private func detail(_ items: [HistoryRun], qualifiers: [String: String]) -> some View {
        if let error = browser.error {
            VStack {
                EmptyPanel(icon: "exclamationmark.triangle", title: "Accès à l’historique impossible", message: error)
                HStack {
                    if browser.issue?.needsRuntimeSetup == true {
                        RuntimeSetupButton(studio: studio, target: "history.runtime")
                    }
                    Button("Réessayer") { studio.loadHistory() }
                        .buttonStyle(StudioButton()).feedbackTarget("history.retry")
                }
            }
        } else if browser.loading && studio.history.isEmpty {
            ProgressView("Lecture des journaux…")
        } else if studio.history.isEmpty {
            VStack(spacing: 0) {
                EmptyPanel(icon: "clock", title: "Ta première exécution apparaîtra ici",
                           message: "Ouvre un workflow et choisis Simuler pour tester son parcours sans appeler un fournisseur.")
                Button { studio.showLibrary() } label: { Label("Voir le tableau", systemImage: "rectangle.split.3x1") }
                    .buttonStyle(StudioButton(prominent: true))
                    .feedbackTarget("history.library")
            }
        } else if items.isEmpty && searchingArchive {
            ProgressView("Recherche dans les exécutions précédentes…")
        } else if items.isEmpty {
            VStack(spacing: 0) {
                EmptyPanel(icon: "magnifyingglass", title: "Aucune exécution trouvée",
                           message: "Essaie le nom du workflow ou une partie de son identifiant.")
                Button("Effacer les filtres") { query = ""; filter = .all }
                    .buttonStyle(StudioButton()).feedbackTarget("history.reset")
            }
        } else if let run = browser.selection, items.contains(where: { $0.id == run.id }) {
            VStack(alignment: .leading, spacing: 0) {
                heading(run, qualifier: qualifiers[run.id])
                Divider().overlay(Palette.line)
                if let error = browser.inspectionError {
                    VStack {
                        EmptyPanel(icon: "doc.badge.ellipsis", title: AppLocalization.text(run.status == "corrupt" ? "Journal endommagé" : "Journal inaccessible"),
                                   message: run.status == "corrupt" ? AppLocalization.text("Certaines lignes du journal sont illisibles. La reprise est indisponible pour cette exécution.") : error)
                        if run.status == "corrupt" {
                            DisclosureGroup("Détail technique") {
                                Text(error).textSelection(.enabled).foregroundStyle(Palette.muted)
                                    .feedbackTarget("history.diagnostic.message")
                            }
                            .font(.system(size: 12)).frame(maxWidth: 390).padding(.bottom, 10)
                            .feedbackTarget("history.diagnostic")
                        }
                        HStack {
                            if browser.inspectionIssue?.needsRuntimeSetup == true {
                                RuntimeSetupButton(studio: studio, target: "history.inspection.runtime")
                            }
                            Button("Réessayer") { studio.loadHistory(focusing: run.id) }
                                .buttonStyle(StudioButton()).feedbackTarget("history.retry")
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .id(run.id)
                } else if let snapshot = browser.inspection {
                    if let failure = snapshot.generations.last?.failure ?? run.failure, ["failed", "partial"].contains(studio.displayedStatus(for: run)) {
                        RunNotice(message: failure.localizedDescription, icon: "exclamationmark.circle", tint: Palette.rose)
                            .padding(.horizontal, 16).padding(.top, 14)
                            .feedbackTarget("history.failure")
                    }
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

    private func heading(_ run: HistoryRun, qualifier: String?) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 7) {
                Text(run.workflow ?? run.runId).font(.system(size: 18, weight: .semibold))
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    .help(run.workflow ?? run.runId)
                    .accessibilityAddTraits(.isHeader)
                HStack(spacing: 10) {
                    StatusMark(status: studio.displayedStatus(for: run))
                    if let qualifier {
                        Text(qualifier).font(.system(size: 12, weight: .medium)).foregroundStyle(Palette.sky)
                            .lineLimit(1).truncationMode(.middle).help(qualifier)
                    }
                    if run.error == nil {
                        Text(mode(run)).font(.system(size: 12)).foregroundStyle(Palette.muted).lineLimit(1)
                    }
                }
            }
            Spacer(minLength: 0)
            if studio.running, studio.liveRun?.id == run.id {
                Button(action: studio.showActiveRun) { Label("Suivre", systemImage: "waveform.path") }
                    .buttonStyle(StudioButton(prominent: true)).feedbackTarget("history.live")
            } else if let file = studio.file(for: run), studio.canResume(run) {
                Button { studio.select(file) } label: { Label("Ouvrir", systemImage: "arrow.up.right") }
                    .buttonStyle(StudioButton()).fixedSize()
                    .feedbackTarget("history.open")
                    .help(file.path)
                    .localizedAccessibilityLabel("Ouvrir le workflow")
                Button { studio.showResume(run) } label: { Label("Reprendre", systemImage: "arrow.clockwise") }
                    .buttonStyle(StudioButton(prominent: true)).fixedSize()
                    .feedbackTarget("history.resume")
                    .disabled(studio.running || browser.inspection == nil || browser.loading)
                    .localizedHelp("Vérifier les paramètres, puis reprendre cette exécution")
            }
        }
        .padding(.horizontal, 19).padding(.vertical, 16)
    }
}

// Make the entire summary operable. Native macOS disclosure triangles only
// respond to the small chevron inside the highlighted row.
private struct HistoryDisclosureStyle: DisclosureGroupStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { configuration.isExpanded.toggle() } label: {
                HStack(spacing: 8) {
                    Image(systemName: configuration.isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 11, weight: .semibold)).frame(width: 14)
                    configuration.label
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 24)
            }
            .buttonStyle(StudioPlainButton())
            .accessibilityValue(AppLocalization.text(configuration.isExpanded ? "Déplié" : "Replié"))
            if configuration.isExpanded { configuration.content }
        }
    }
}
