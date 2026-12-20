import SwiftUI

struct StudioView: View {
    @Bindable var studio: Studio
    @State private var scriptSession = ScriptEditorSession()
    @State private var libraryQuery = ""
    @State private var searchAction: (() -> Void)?
    /// Full screen hides the window controls, so their reserved space is freed.
    @State private var fullScreen = false

    var body: some View {
        let _ = studio.languageRevision
        GeometryReader { bounds in
            let compact = bounds.size.width < 1_095
            let expanded = studio.sidebarExpanded ?? !compact
            let width: CGFloat = expanded ? (compact ? 206 : 236) : 58
            let panel = RoundedRectangle(cornerRadius: 12, style: .continuous)
            VStack(spacing: 0) {
                titleBar(expanded: expanded, compact: compact)
                HStack(spacing: 0) {
                    StudioSidebar(studio: studio, expanded: expanded, query: $libraryQuery)
                        .frame(width: width)
                    // The work area is one framed surface; the window around it stays quiet.
                    content
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Palette.surface)
                        .clipShape(panel)
                        .overlay { panel.strokeBorder(Color.white.opacity(0.13)).allowsHitTesting(false) }
                        .padding(.trailing, 8).padding(.bottom, 8)
                }
            }
        }
        .foregroundStyle(Palette.ink)
        .background(Palette.window)
        .tint(Palette.accent)
        .preferredColorScheme(.dark)
        .environment(\.locale, AppLocalization.locale)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            studio.refreshDocument()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willEnterFullScreenNotification)) { _ in fullScreen = true }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willExitFullScreenNotification)) { _ in fullScreen = false }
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

    private func titleBar(expanded: Bool, compact: Bool) -> some View {
        HStack(spacing: 8) {
            StudioIconButton(icon: "sidebar.left", label: AppLocalization.text(expanded ? "Réduire la barre latérale" : "Développer la barre latérale")) {
                studio.sidebarExpanded = !expanded
            }
            .feedbackTarget("sidebar.toggle")
            .keyboardShortcut("s", modifiers: [.control, .command])
            FlowMark().frame(width: 21, height: 21)
            if !compact {
                Text("Dynamic Workflow").font(.system(size: 14, weight: .semibold)).fixedSize()
                    .padding(.trailing, 12)
            }
            if studio.area != .library {
                StudioIconButton(icon: "chevron.left", label: backLabel) {
                    if studio.canLeaveAgent { studio.leaveAgent() }
                    else if studio.area == .workflow { studio.showLibrary() }
                    else { studio.goBack() }
                }
                .feedbackTarget("navigation.back")
                .keyboardShortcut("[", modifiers: .command)
            }
            title
            Spacer(minLength: 4)
            Button(action: studio.toggleLanguage) {
                Text("FR / EN").font(.system(size: 11, weight: .semibold))
            }
            .buttonStyle(StudioButton())
            .help(AppLocalization.text("language.switchHelp"))
            .accessibilityLabel(AppLocalization.text("language.switchHelp"))
            .accessibilityValue(AppLocalization.text("language.current", params: ["language": AppLocalization.language.tag]))
            .feedbackTarget("language.toggle")
            if studio.area == .workflow, studio.dirty, studio.fileIssue == nil {
                Button { studio.save() } label: {
                    Label("Enregistrer", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(StudioButton())
                .feedbackTarget("workflow.save")
                .localizedHelp("Enregistrer le script et les modifications des agents  ⌘S")
            }
            actions
            if studio.running { liveControls }
        }
        .padding(.leading, fullScreen ? 18 : 90).padding(.trailing, 12)
        .frame(height: 52)
    }

    private var backLabel: String {
        if studio.canLeaveAgent { return AppLocalization.text("Revenir à l’exécution") }
        let toFile = studio.area != .workflow && studio.returnArea == .workflow && studio.selectedFile != nil
        return toFile ? AppLocalization.text("Revenir au workflow") : AppLocalization.text("Revenir au tableau")
    }

    @ViewBuilder
    private var title: some View {
        if studio.area == .workflow, let file = studio.selectedFile {
            HStack(spacing: 8) {
                Text(studio.graph?.meta.name ?? file.title).font(.system(size: 14, weight: .semibold))
                    .lineLimit(1).truncationMode(.tail).layoutPriority(1)
                    .help(studio.graph?.meta.description ?? file.title)
                    .accessibilityAddTraits(.isHeader)
                if studio.dirty {
                    Circle().fill(Palette.amber).frame(width: 6, height: 6)
                        .accessibilityLabel(AppLocalization.text("Modifications non enregistrées"))
                }
                Button { studio.revealScript(file) } label: {
                    Text(file.scriptLabel(in: studio.library.files))
                        .lineLimit(1).truncationMode(.middle)
                        .font(.system(size: 12)).foregroundStyle(Palette.muted)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(AppLocalization.text("studio.finderHelp", params: ["path": file.path]))
                .accessibilityLabel(AppLocalization.text("studio.showFileInFinder", params: ["name": file.url.lastPathComponent]))
            }
        } else {
            HStack(spacing: 9) {
                Text(studio.area.title).font(.system(size: 14, weight: .medium))
                    .accessibilityAddTraits(.isHeader)
                if studio.inBuilder, !studio.builder.conversation.messages.isEmpty || studio.builder.conversation.origin != nil {
                    Text(studio.builder.conversation.title)
                        .font(.system(size: 13)).foregroundStyle(Palette.muted)
                        .lineLimit(1).truncationMode(.tail)
                }
            }
        }
    }

    @ViewBuilder
    private var actions: some View {
        switch studio.area {
        case .library:
            StudioIconButton(icon: "folder", label: "Ouvrir un script…  ⌘O", action: studio.openScript)
                .feedbackTarget("library.open")
            StudioIconButton(icon: "square.and.pencil", label: "Écrire un script…  ⇧⌘N", action: studio.createScript)
                .feedbackTarget("library.script")
            Button(action: studio.newBuilder) { Label("Workflow", systemImage: "plus") }
                .buttonStyle(StudioButton(prominent: true))
                .feedbackTarget("library.create")
                .disabled(studio.builder.busy)
                .localizedHelp("Décrire un workflow au Builder  ⌘N")
                .localizedAccessibilityLabel("Créer un workflow avec le Builder")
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
                let harnesses = studio.harnesses(of: file)
                Button(action: studio.showWorkflowSettings) {
                    HStack(spacing: 7) {
                        if harnesses.count > 1 { HarnessStack(harnesses: harnesses, size: 20) }
                        else if let only = harnesses.first { HarnessLogo(harness: only, size: 14) }
                        else { Image(systemName: "slider.horizontal.3") }
                        Text(harnesses.count == 1 ? harnesses[0].title : AppLocalization.text("Réglages"))
                    }
                }
                .buttonStyle(StudioButton())
                .feedbackTarget("workflow.settings")
                .localizedHelp("Modèles, permissions et paramètres du workflow")
                .accessibilityLabel(AppLocalization.text("Réglages du workflow · {harness}", params: ["harness": harness.title]))
                if !studio.running {
                    Button(action: studio.prepareLaunch) {
                        Label(harness == .fake ? "Simuler" : "Lancer", systemImage: "play.fill")
                    }
                    .buttonStyle(StudioButton(prominent: true))
                    .feedbackTarget("workflow.launch")
                    .disabled(!studio.canLaunch)
                    .help(harness == .fake ? AppLocalization.text("Préparer une simulation sans fournisseur  ⌘R")
                          : AppLocalization.text("studio.launchHarnessHelp", params: ["harness": harness.title]))
                }
            }
        }
    }

    private var liveControls: some View {
        HStack(spacing: 8) {
            Button(action: studio.showActiveRun) {
                HStack(spacing: 7) { WorkSpinner(); Text(AppLocalization.text("En cours")) }
            }
            .buttonStyle(StudioButton())
            .help(studio.liveRun?.workflow ?? AppLocalization.text("Afficher l’exécution en cours"))
            .feedbackTarget("run.open")
            Button(action: studio.stop) {
                Label { Text(AppLocalization.text(studio.stopping ? "Arrêt…" : "Arrêter")) } icon: {
                    Image(systemName: "stop.fill").foregroundStyle(Palette.rose)
                }
            }
            .buttonStyle(StudioButton())
            .feedbackTarget("run.stop")
            .disabled(studio.stopping)
        }
    }
}
