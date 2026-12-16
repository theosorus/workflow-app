import SwiftUI

struct StudioView: View {
    @Bindable var studio: Studio
    @State private var scriptSession = ScriptEditorSession()
    @State private var libraryQuery = ""
    @State private var searchAction: (() -> Void)?

    var body: some View {
        GeometryReader { bounds in
            let compact = bounds.size.width < 1_095
            let expanded = studio.sidebarExpanded ?? !compact
            let width: CGFloat = expanded ? (compact ? 188 : 218) : 62
            VStack(spacing: 0) {
                titleBar(sidebar: width, expanded: expanded, compact: compact)
                Divider().overlay(Palette.line)
                HStack(spacing: 0) {
                    StudioSidebar(studio: studio, expanded: expanded, query: $libraryQuery)
                        .frame(width: width)
                    Divider().overlay(Palette.line)
                    content
                }
            }
        }
        .foregroundStyle(Palette.ink)
        .background(Palette.background)
        .tint(Palette.accent)
        .preferredColorScheme(.dark)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            studio.refreshDocument()
        }
        .onChange(of: studio.area == .workflow ? studio.library.selected : nil) {
            revealSelectedFile()
        }
        .sheet(isPresented: $studio.settingsOpen) {
            RuntimeSheet(studio: studio, initialHarness: studio.settingsHarness,
                         initialConnection: studio.settingsConnection, initialShowRuntime: studio.settingsShowsRuntime)
        }
        .sheet(isPresented: $studio.runSetup) {
            if let file = studio.selectedFile {
                LaunchSheet(studio: studio, file: file, resume: studio.resumeRun)
            }
        }
        .sheet(isPresented: $studio.workflowSettingsOpen) {
            if let file = studio.selectedFile {
                LaunchSheet(studio: studio, file: file, configureOnly: true)
            }
        }
        .sheet(isPresented: $studio.searchOpen, onDismiss: finishSearch) {
            StudioSearch(studio: studio) { searchAction = $0 }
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

    private func revealSelectedFile() {
        guard !libraryQuery.isEmpty, studio.area == .workflow, let file = studio.selectedFile else { return }
        let qualifier = WorkflowFile.qualifiers(in: studio.library.files)[file.id]
        if !file.matches(libraryQuery, qualifier: qualifier) { libraryQuery = "" }
    }

    // A command may present another sheet. Let AppKit finish dismissing search first.
    private func finishSearch() {
        guard let action = searchAction else { return }
        searchAction = nil
        action()
        revealSelectedFile()
    }

    @ViewBuilder
    private var content: some View {
        switch studio.area {
        case .builder: BuilderView(studio: studio)
        case .history: HistoryView(studio: studio)
        case .workflow where studio.selectedFile != nil: WorkspaceView(studio: studio, scriptSession: scriptSession)
        default: LibraryView(studio: studio, query: $libraryQuery)
        }
    }

    private func titleBar(sidebar: CGFloat, expanded: Bool, compact: Bool) -> some View {
        HStack(spacing: 0) {
            HStack(spacing: 7) {
                if expanded {
                    FlowMark().frame(width: 27, height: 27)
                    if !compact {
                        Text("Studio").font(.system(size: 14, weight: .semibold))
                            .lineLimit(1).accessibilityLabel("Dynamic Workflow")
                    }
                    Spacer(minLength: 0)
                }
                StudioIconButton(icon: "sidebar.left", label: expanded ? "Réduire la barre latérale" : "Développer la barre latérale") {
                    studio.sidebarExpanded = !expanded
                }
                .feedbackTarget("sidebar.toggle")
                .keyboardShortcut("s", modifiers: [.control, .command])
            }
            .padding(.leading, 78).padding(.trailing, expanded ? 8 : 0)
            .frame(width: expanded ? sidebar : 112)
            if expanded { Divider().overlay(Palette.line) }
            HStack(spacing: 9) {
                if studio.area != .library {
                    StudioIconButton(icon: "chevron.left", label: backLabel) {
                        if studio.area == .workflow { studio.showLibrary() }
                        else { studio.goBack() }
                    }
                    .feedbackTarget("navigation.back")
                    .keyboardShortcut("[", modifiers: .command)
                }
                title
                Spacer(minLength: 4)
                if studio.area == .workflow, studio.dirty, studio.fileIssue == nil {
                    Button { studio.save() } label: {
                        Label("Enregistrer", systemImage: "square.and.arrow.down")
                    }
                    .buttonStyle(StudioButton())
                    .feedbackTarget("workflow.save")
                    .help("Enregistrer le script et les modifications des agents  ⌘S")
                }
                actions
                if studio.running { liveControls }
            }
            .padding(.leading, studio.area == .library ? 20 : 8)
            .padding(.trailing, 16)
        }
        .frame(height: 56)
        .background(Palette.sidebar)
    }

    private var backLabel: String {
        let toFile = studio.area != .workflow && studio.returnArea == .workflow && studio.selectedFile != nil
        return toFile ? "Revenir au workflow" : "Revenir à la bibliothèque"
    }

    @ViewBuilder
    private var title: some View {
        if studio.area == .workflow, let file = studio.selectedFile {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 7) {
                    Text(studio.graph?.meta.name ?? file.title).font(.system(size: 16, weight: .semibold))
                        .lineLimit(1).truncationMode(.middle)
                        .help(studio.graph?.meta.description ?? file.title)
                        .accessibilityAddTraits(.isHeader)
                    if studio.dirty {
                        Circle().fill(Palette.amber).frame(width: 6, height: 6)
                            .accessibilityLabel("Modifications non enregistrées")
                    }
                }
                Button { studio.revealScript(file) } label: {
                    HStack(spacing: 4) {
                        Text(file.scriptLabel(in: studio.library.files))
                            .lineLimit(1).truncationMode(.middle)
                        Image(systemName: "arrow.up.right").font(.system(size: 9, weight: .medium))
                    }
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Palette.muted)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Afficher dans le Finder\n\(file.path)")
                .accessibilityLabel("Afficher \(file.url.lastPathComponent) dans le Finder")
            }
        } else {
            HStack(spacing: 9) {
                Text(studio.area.rawValue).font(.system(size: 17, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                if studio.inBuilder {
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Palette.muted).accessibilityHidden(true)
                    Text(studio.builder.conversation.title)
                        .font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.muted)
                        .lineLimit(1).truncationMode(.middle)
                }
            }
        }
    }

    @ViewBuilder
    private var actions: some View {
        switch studio.area {
        case .library:
            Button(action: studio.openScript) { Label("Ouvrir un script…", systemImage: "folder") }
                .buttonStyle(StudioButton())
                .feedbackTarget("library.open")
                .help("Ajouter un script de workflow  ⌘O")
        case .builder:
            if let path = studio.builder.conversation.origin,
               let file = studio.library.files.first(where: { $0.path == path }) {
                Button { studio.select(file) } label: { Label("Voir le workflow", systemImage: "arrow.up.right") }
                    .buttonStyle(StudioButton()).feedbackTarget("builder.origin")
            }
        case .history:
            Button(action: { studio.loadHistory() }) { Label("Actualiser", systemImage: "arrow.clockwise") }
                .buttonStyle(StudioButton())
                .feedbackTarget("history.refresh")
                .disabled(studio.loadingHistory)
        case .workflow:
            if let file = studio.selectedFile {
                let harness = file.launch?.harness ?? .fake
                Button(action: studio.showWorkflowSettings) {
                    Label(harness == .fake ? "Réglages" : harness.title, systemImage: "slider.horizontal.3")
                }
                .buttonStyle(StudioButton())
                .feedbackTarget("workflow.settings")
                .help("Modèles, permissions et paramètres du workflow")
                .accessibilityLabel("Réglages du workflow · \(harness.title)")
                if !studio.running {
                    Button(action: studio.prepareLaunch) {
                        Label(harness == .fake ? "Simuler" : "Lancer", systemImage: "play.fill")
                    }
                    .buttonStyle(StudioButton(prominent: true))
                    .feedbackTarget("workflow.launch")
                    .disabled(!studio.canLaunch)
                    .help(harness == .fake ? "Préparer une simulation sans fournisseur  ⌘R" : "Préparer l’exécution avec \(harness.title)  ⌘R")
                }
            }
        }
    }

    private var liveControls: some View {
        HStack(spacing: 8) {
            Button(action: studio.showActiveRun) {
                Label("En cours", systemImage: "waveform")
            }
            .buttonStyle(StudioButton())
            .help(studio.liveRun?.workflow ?? "Afficher l’exécution en cours")
            .feedbackTarget("run.open")
            Button(action: studio.stop) {
                Label(studio.stopping ? "Arrêt…" : "Arrêter", systemImage: "stop.fill")
            }
            .buttonStyle(StudioButton(prominent: true, tint: Palette.rose))
            .feedbackTarget("run.stop")
            .disabled(studio.stopping)
        }
    }
}
