import SwiftUI

/// Where a workflow stands right now. One card per workflow, one color per state.
enum BoardColumn: CaseIterable, Identifiable {
    case working, attention, ready, done
    var id: Self { self }

    var title: String {
        let key = switch self {
        case .working: "En cours"
        case .attention: "À toi de jouer"
        case .ready: "Prêts à lancer"
        case .done: "Terminés"
        }
        return AppLocalization.text(key)
    }

    var tint: Color {
        switch self {
        case .working: Palette.sky
        case .attention: Palette.rose
        case .ready: Palette.amber
        case .done: Palette.mint
        }
    }

    var emptyHint: String {
        let key = switch self {
        case .working: "Aucun agent au travail."
        case .attention: "Rien ne t’attend."
        case .ready: "Décris un workflow au Builder pour le préparer."
        case .done: "Les exécutions réussies arrivent ici."
        }
        return AppLocalization.text(key)
    }
}

struct BoardEntry: Identifiable {
    enum Subject { case file(WorkflowFile), conversation(UUID) }
    enum Action { case launch, inspect, live, reply }

    let id: String
    let subject: Subject
    let column: BoardColumn
    let title: String
    let harnesses: [Harness]
    let context: String
    let contextIcon: String
    var agents: Int?
    var note: String?
    let status: String
    var busy = false
    var date: Date?
    var action: Action?
    var runID: String?
    var modified = false
}

extension Studio {
    var boardEntries: [BoardEntry] {
        let names = WorkflowFile.qualifiers(in: library.files)
        return conversationEntries + library.files.map { entry(for: $0, qualifier: names[$0.id]) }
    }

    /// Conversations appear only while they wait for something, not as an archive.
    private var conversationEntries: [BoardEntry] {
        builder.conversations.compactMap { conversation in
            let active = builder.busy && conversation.id == builder.selectedID
            let state: (BoardColumn, String)
            if active { state = (.working, AppLocalization.text("Le Builder rédige")) }
            else if conversation.messages.last?.role == .user { state = (.attention, AppLocalization.text("Réponse interrompue")) }
            else if conversation.messages.last?.questions?.isEmpty == false { state = (.attention, AppLocalization.text("Question en attente")) }
            else if conversation.hasProposal, !conversation.messages.isEmpty { state = (.attention, AppLocalization.text("Proposition à examiner")) }
            else { return nil }
            let author = conversation.modelChoice ?? BuilderModel()
            let named = conversation.draft.map { ScriptProfile(source: $0).harnesses } ?? []
            return BoardEntry(id: "conversation." + conversation.id.uuidString, subject: .conversation(conversation.id), column: state.0,
                              title: conversation.title, harnesses: named.isEmpty && author.harness.isReal ? [author.harness] : named,
                              context: "Builder · \(author.harness.title)", contextIcon: "sparkles", status: state.1, busy: active,
                              date: active ? builder.requestStarted : nil, action: .reply)
        }
    }

    private func entry(for file: WorkflowFile, qualifier: String?) -> BoardEntry {
        let profile = scriptProfile(file)
        let simulated = file.launch?.harness.isReal != true
        func make(_ column: BoardColumn, _ status: String, busy: Bool = false, date: Date? = nil, note: String? = nil,
                  action: BoardEntry.Action? = nil, run: String? = nil, statusIsContent: Bool = false) -> BoardEntry {
            BoardEntry(id: file.id, subject: .file(file), column: column, title: file.title, harnesses: harnesses(of: file),
                       context: qualifier ?? file.url.lastPathComponent, contextIcon: "chevron.left.forwardslash.chevron.right",
                       agents: profile.agents, note: note, status: statusIsContent ? status : AppLocalization.viewText(status), busy: busy, date: date, action: action, runID: run,
                       modified: dirty && selectedFile?.id == file.id)
        }
        guard FileManager.default.isReadableFile(atPath: file.path) else { return make(.attention, "Fichier introuvable") }
        if running, liveRunPath == file.path, let run = liveRun {
            let done = run.agents.lazy.filter { $0.status != "running" }.count
            let active = run.agents.last { $0.status == "running" }
            let count = run.agents.isEmpty ? nil : AppLocalization.plural("board.agentsDone", count: done, params: [
                "total": AppLocalization.number(run.agents.count),
            ])
            return make(.working, stopping ? AppLocalization.text("Arrêt en cours") : active?.headline ?? run.phase ?? AppLocalization.text("Démarrage"), busy: true, date: run.startedAt,
                        note: count, action: .live, statusIsContent: true)
        }
        guard let run = recentRuns(of: file).first else { return make(.ready, "Jamais lancé", action: .launch) }
        let simulation = run.simulated == true
        switch displayedStatus(for: run) {
        case "completed":
            return simulation
                ? make(.ready, "Simulation réussie", date: run.date, action: .launch, run: run.id)
                : make(.done, "Terminé", date: run.date, action: .inspect, run: run.id)
        case "aborted": return make(.ready, "Arrêté", date: run.date, action: .launch, run: run.id)
        case "partial": return make(.attention, "Résultat partiel", date: run.date, note: run.displayError, action: .inspect, run: run.id)
        case "unconfirmed": return make(.attention, "Arrêt à vérifier", date: run.date, action: .inspect, run: run.id)
        case "corrupt", "unreadable": return make(.attention, "Journal illisible", date: run.date, action: .inspect, run: run.id)
        case "incomplete", "unfinished": return make(.attention, "Interrompu", date: run.date, action: .inspect, run: run.id)
        default:
            return make(.attention, simulation && simulated ? "Simulation en échec" : "Échec", date: run.date,
                        note: run.displayError, action: .inspect, run: run.id)
        }
    }

    func open(_ entry: BoardEntry) {
        switch entry.subject {
        case let .file(file):
            if entry.column == .working { showActiveRun() } else { select(file) }
        case let .conversation(id):
            if id != builder.selectedID { builder.select(id, runtime: runtime) }
            showBuilder()
        }
    }

    func perform(_ action: BoardEntry.Action, on entry: BoardEntry) {
        switch (action, entry.subject) {
        case let (.launch, .file(file)):
            select(file)
            if selectedFile?.id == file.id { prepareLaunch() }
        case (.inspect, .file): loadHistory(focusing: entry.runID)
        case (.live, .file): showActiveRun()
        default: open(entry)
        }
    }
}

struct LibraryView: View {
    let studio: Studio
    @Binding var query: String
    @State private var examplesOpen: Bool?
    @State private var dropping = false

    private var showExamples: Bool { examplesOpen ?? (studio.library.files.count < 2) }

    var body: some View {
        GeometryReader { viewport in
            let entries = filtered(studio.boardEntries)
            VStack(spacing: 0) {
                if studio.library.files.isEmpty && entries.isEmpty {
                    welcome
                } else {
                    board(entries, width: viewport.size.width)
                }
                if showExamples {
                    Divider().overlay(Palette.line)
                    examples
                }
                Divider().overlay(Palette.line)
                footer(entries)
            }
        }
        .contentShape(Rectangle())
        .dropDestination(for: URL.self) { urls, _ in
            studio.openScripts(urls)
        } isTargeted: { dropping = $0 }
        .overlay {
            if dropping {
                ZStack {
                    RoundedRectangle(cornerRadius: 12).fill(Palette.background.opacity(0.93))
                    RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.accent, style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                    VStack(spacing: 12) {
                        Image(systemName: "square.and.arrow.down").font(.system(size: 30)).foregroundStyle(Palette.accent)
                        Text("Ajouter au tableau").font(.system(size: 19, weight: .semibold))
                        Text("Les scripts JavaScript restent à leur emplacement actuel.").foregroundStyle(Palette.muted)
                    }
                }
                .padding(8).allowsHitTesting(false)
            }
        }
        .onAppear { studio.refreshRecentRuns() }
        .onChange(of: studio.library.files.isEmpty) { if studio.library.files.isEmpty { query = "" } }
    }

    private func filtered(_ entries: [BoardEntry]) -> [BoardEntry] {
        guard !query.trimmed.isEmpty else { return entries }
        let names = WorkflowFile.qualifiers(in: studio.library.files)
        return entries.filter { entry in
            switch entry.subject {
            case let .file(file): file.matches(query, qualifier: names[file.id])
            case .conversation: entry.title.localizedStandardContains(query.trimmed)
            }
        }
    }

    private func board(_ entries: [BoardEntry], width: CGFloat) -> some View {
        let groups = Dictionary(grouping: entries, by: \.column)
        // Give the room to the columns that hold cards when the window is narrow.
        let weights = BoardColumn.allCases.map { width < 900 && groups[$0] == nil ? 0.62 : 1.0 }
        let unit = (width - 3) / weights.reduce(0, +)
        return HStack(spacing: 0) {
            ForEach(Array(BoardColumn.allCases.enumerated()), id: \.element) { index, column in
                if index > 0 { Rectangle().fill(Palette.line).frame(width: 1) }
                BoardColumnView(studio: studio, column: column, entries: groups[column] ?? [])
                    .frame(width: max(0, unit * weights[index]))
            }
        }
        .overlay {
            if entries.isEmpty {
                VStack(spacing: 3) {
                    EmptyPanel(icon: "magnifyingglass", title: "Aucun résultat", message: "Essaie un autre titre, un nom de fichier ou un dossier.")
                    Button("Effacer la recherche") { query = "" }.buttonStyle(StudioButton())
                        .feedbackTarget("library.clear")
                }
                .padding(22).background(Palette.panel, in: RoundedRectangle(cornerRadius: 14))
            }
        }
    }

    private var welcome: some View {
        VStack(spacing: 14) {
            HStack(spacing: 12) {
                ForEach(HarnessProfiles.supported) { HarnessLogo(harness: $0, size: 30) }
            }
            Text("Décris ce que tes agents doivent faire").font(.system(size: 22, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            Text("Le Builder écrit le workflow et répartit les agents entre Claude Code, Codex et OpenCode.")
                .font(.system(size: 13)).foregroundStyle(Palette.muted)
            Button(action: studio.newBuilder) { Label("Créer un workflow", systemImage: "plus") }
                .buttonStyle(StudioButton(prominent: true)).padding(.top, 4)
                .feedbackTarget("library.empty.create").disabled(studio.builder.busy)
        }
        .multilineTextAlignment(.center).padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var examples: some View {
        HStack(spacing: 10) {
            ForEach(WorkflowTemplate.allCases) { template in
                TemplateCard(template: template) { studio.createWorkflow(from: template) }
            }
        }
        .padding(12)
    }

    private func footer(_ entries: [BoardEntry]) -> some View {
        HStack(spacing: 10) {
            Button { examplesOpen = !showExamples } label: {
                HStack(spacing: 8) {
                    Image(systemName: "square.on.square")
                    Text("Exemples")
                    Text("\(WorkflowTemplate.allCases.count)").foregroundStyle(Palette.muted)
                    Image(systemName: showExamples ? "chevron.down" : "chevron.up").font(.system(size: 9, weight: .semibold))
                }
                .font(.system(size: 13)).padding(.horizontal, 8).frame(height: 30)
            }
            .buttonStyle(StudioPlainButton())
            .help(AppLocalization.text(showExamples ? "Masquer les exemples" : "Partir d’un exemple"))
            .accessibilityLabel(AppLocalization.text(showExamples ? "Masquer les exemples" : "Partir d’un exemple"))
            .feedbackTarget("library.examples")
            Spacer(minLength: 0)
            if !studio.library.files.isEmpty {
                SearchField(text: $query, placeholder: "Filtrer le tableau", findShortcut: true)
                    .frame(maxWidth: 230)
                    .onSubmit { if let match = entries.first { studio.open(match) } }
                    .feedbackTarget("library.search")
            }
        }
        .padding(.horizontal, 10).frame(height: 46)
    }
}

private struct BoardColumnView: View {
    let studio: Studio
    let column: BoardColumn
    let entries: [BoardEntry]

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                Circle().fill(column.tint).frame(width: 7, height: 7).accessibilityHidden(true)
                Text(column.title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                Spacer(minLength: 0)
                Text("\(entries.count)").font(.system(size: 12)).monospacedDigit().foregroundStyle(Palette.muted)
            }
            .padding(.horizontal, 15).frame(height: 44)
            .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
            Divider().overlay(Palette.line)
            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(entries) { BoardCard(studio: studio, entry: $0) }
                    if entries.isEmpty {
                        Text(column.emptyHint).font(.system(size: 12)).foregroundStyle(Palette.muted.opacity(0.8))
                            .multilineTextAlignment(.center).padding(.top, 26).padding(.horizontal, 8)
                            .frame(maxWidth: .infinity)
                    }
                }
                .padding(11)
            }
        }
        .accessibilityElement(children: .contain).accessibilityLabel(column.title)
    }
}

private struct BoardCard: View {
    let studio: Studio
    let entry: BoardEntry
    @State private var hovered = false

    private var file: WorkflowFile? {
        if case let .file(file) = entry.subject { return file }
        return nil
    }

    var body: some View {
        Button { studio.open(entry) } label: {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 9) {
                    HStack(alignment: .top, spacing: 10) {
                        HarnessLogo(harness: entry.harnesses.first ?? .fake, size: 18).padding(.top, 1)
                        Text(entry.title).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(Palette.ink)
                            .lineLimit(2).multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.trailing, file == nil ? 0 : 14)
                    }
                    Label { Text(entry.context).lineLimit(1).truncationMode(.middle) } icon: {
                        Image(systemName: entry.contextIcon).font(.system(size: 10.5)).frame(width: 18)
                    }
                    .font(.system(size: 12))
                    if entry.harnesses.count > 1 || (entry.agents ?? 0) > 0 {
                        HStack(spacing: 8) {
                            Image(systemName: "person.2").font(.system(size: 10.5)).frame(width: 18)
                            if let agents = entry.agents, agents > 0 {
                                Text(AppLocalization.plural("board.agentCount", count: agents)).foregroundStyle(Palette.ink)
                            }
                            if entry.harnesses.count > 1 { HarnessStack(harnesses: entry.harnesses, size: 21) }
                            if entry.modified { Text("Modifié").foregroundStyle(Palette.amber) }
                        }
                        .font(.system(size: 12)).frame(minHeight: 21)
                    }
                    if let note = entry.note {
                        Text(note).font(.system(size: 11.5)).lineLimit(3).multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .foregroundStyle(Palette.muted)
                .padding(.horizontal, 13).padding(.top, 13).padding(.bottom, 12)
                Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1)
                HStack(spacing: 7) {
                    if entry.busy { WorkSpinner() }
                    Text(entry.status).foregroundStyle(entry.column.tint).lineLimit(1)
                    Spacer(minLength: 4)
                    if let date = entry.date, entry.action != .launch {
                        Group {
                            if entry.busy { ElapsedTime(since: date) }
                            else {
                                TimelineView(.periodic(from: .wholeSeconds, by: 30)) { Text(relativeAge(date, now: $0.date)).monospacedDigit().fixedSize() }
                            }
                        }
                        .foregroundStyle(Palette.muted)
                        .help(AppLocalization.date(date, dateStyle: .short, timeStyle: .short))
                    }
                }
                .font(.system(size: 12))
                .padding(.leading, 13).padding(.trailing, entry.action == .launch ? 88 : 13).frame(height: 38)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .studioCard(tone: entry.column == .attention ? Palette.rose : nil, hovered: hovered)
        }
        .buttonStyle(.plain)
        .feedbackTarget(file.map { "library.file.\($0.id)" } ?? "library.\(entry.id)")
        .help(file.map { AppLocalization.text("library.openPath", params: ["path": $0.path]) } ?? AppLocalization.text("Reprendre la conversation"))
        .accessibilityLabel("\(entry.title), \(entry.status)")
        .overlay(alignment: .topTrailing) {
            if let file {
                Menu { FileActions(studio: studio, file: file) } label: {
                    Image(systemName: "ellipsis").font(.system(size: 12, weight: .medium)).frame(width: 24, height: 24)
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().tint(Palette.ink)
                .padding(7).opacity(hovered ? 1 : 0.35)
                .accessibilityLabel(AppLocalization.text("library.actionsFor", params: ["title": file.title]))
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if entry.action == .launch {
                Button { studio.perform(.launch, on: entry) } label: {
                    Label("Lancer", systemImage: "play.fill").font(.system(size: 11.5, weight: .semibold))
                        .padding(.horizontal, 9).frame(height: 25)
                        .foregroundStyle(Palette.background)
                        .background(hovered ? Palette.mint : Palette.primary, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain).padding(6.5)
                .disabled(studio.running)
                .localizedHelp("Vérifier les paramètres, puis lancer")
                .accessibilityLabel(AppLocalization.text("library.launchTitle", params: ["title": entry.title]))
                .feedbackTarget("library.launch.\(entry.id)")
            }
        }
        .contextMenu {
            if let file { FileActions(studio: studio, file: file) }
            if entry.runID != nil {
                Button("Voir la dernière exécution") { studio.perform(.inspect, on: entry) }
            }
        }
        .onHover { hovered = $0 }
    }
}
