import SwiftUI

enum ConnectionPane: String, CaseIterable {
    case profiles, resources, runtime

    var title: String {
        let key = switch self {
        case .profiles: "Profils"
        case .resources: "Ressources"
        case .runtime: "Moteur local"
        }
        return AppLocalization.text(key)
    }
}

struct RuntimeSetupButton: View {
    let studio: Studio
    let target: String

    var body: some View {
        Button("Configurer le moteur") { studio.showConnections(showRuntime: true) }
            .buttonStyle(StudioButton(prominent: true))
            .feedbackTarget(target)
    }
}

struct RuntimeSheet: View {
    let studio: Studio
    let initialHarness: Harness
    let initialConnection: ConnectionSelection
    @Environment(\.dismiss) private var dismiss
    @State private var settings: RuntimeSettings
    @State private var profiles: HarnessProfiles
    @State private var pane: ConnectionPane
    @State private var issue: ProfileIssue?
    @State private var failure: StudioError?

    init(studio: Studio, initialHarness: Harness = .claude,
         initialConnection: ConnectionSelection = .automatic, initialShowRuntime: Bool = false) {
        self.studio = studio
        self.initialHarness = initialHarness
        self.initialConnection = initialConnection
        _pane = State(initialValue: initialShowRuntime ? .runtime : .profiles)
        _settings = State(initialValue: studio.library.settings)
        _profiles = State(initialValue: studio.profiles)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider().overlay(Palette.line)
            ProfileSettingsView(profiles: $profiles, initialHarness: initialHarness,
                                initialConnection: initialConnection, pane: $pane, settings: $settings, issue: $issue,
                                language: studio.language)
            Divider().overlay(Palette.line)
            footer
        }
        .frame(width: 760, height: 530)
        .font(.system(size: 13))
        .foregroundStyle(Palette.ink)
        .background(Palette.panel)
        .environment(\.locale, AppLocalization.locale)
        .onChange(of: profiles) { clearErrors() }
        .onChange(of: settings) { clearErrors() }
    }

    private var header: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Connexions").font(.system(size: 18, weight: .semibold))
                Text("Partagées entre tes workflows et le Builder.")
                    .font(.system(size: 12)).foregroundStyle(Palette.muted)
            }
            Spacer(minLength: 0)
            HStack(spacing: 2) {
                ForEach(ConnectionPane.allCases, id: \.self) { page in
                    Button {
                        pane = page
                        clearErrors()
                    } label: {
                        Text(page.title).font(.system(size: 13, weight: pane == page ? .semibold : .medium))
                            .padding(.horizontal, 12).frame(height: 31)
                    }
                    .studioTab(selected: pane == page)
                    .feedbackTarget("connections.tab.\(page.rawValue)")
                }
            }
            .fixedSize().padding(3).background(Palette.background, in: RoundedRectangle(cornerRadius: 10))
        }
        .padding(.horizontal, 20).padding(.vertical, 14)
        .background(Palette.sidebar)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if let message = issue?.message ?? failure?.displayMessage {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12)).foregroundStyle(Palette.amber)
                    .lineLimit(3).help(message).textSelection(.enabled)
                    .feedbackTarget("connections.error")
            } else if profiles != studio.profiles || settings.normalized != studio.library.settings {
                Label("Modifications non enregistrées", systemImage: "pencil")
                    .font(.system(size: 12)).foregroundStyle(Palette.amber)
                    .feedbackTarget("connections.pending")
            } else {
                Label("Stockage local sur ce Mac", systemImage: "internaldrive")
                    .font(.system(size: 12)).foregroundStyle(Palette.muted)
            }
            Spacer(minLength: 0)
            Button("Annuler") { dismiss() }
                .buttonStyle(StudioButton())
                .keyboardShortcut(.cancelAction)
                .feedbackTarget("connections.cancel")
            Button(action: save) {
                HStack(spacing: 9) {
                    Label("Enregistrer", systemImage: "checkmark")
                    Text("⌘↩").font(.system(size: 11)).opacity(0.7).accessibilityHidden(true)
                }
            }
            .buttonStyle(StudioButton(prominent: true))
            .keyboardShortcut(.return, modifiers: .command)
            .feedbackTarget("connections.save")
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
        .background(Palette.sidebar)
    }

    private func clearErrors() {
        issue = nil
        failure = nil
    }

    private func save() {
        let draft = settings.normalized
        // Missing automatic detection must not prevent preparing profiles on a new Mac.
        if draft != studio.library.settings, let pathIssue = RuntimeClient(settings: draft, language: studio.language).pathIssue,
           !draft.cli.isEmpty || !draft.node.isEmpty {
            pane = .runtime
            issue = nil
            failure = StudioError(pathIssue == .missingNode
                ? "Corrige le chemin de Node.js pour enregistrer."
                : "Corrige le chemin de dw pour enregistrer.",
                key: pathIssue == .missingNode ? "runtimePaths.invalidNode" : "runtimePaths.invalidCLI")
            return
        }
        do {
            if profiles != studio.profiles {
                try profiles.save(to: studio.storage)
                studio.profiles = profiles
                studio.modelCatalog.clear()
            }
            studio.configure(draft)
            dismiss()
        } catch let problem as ProfileIssue {
            issue = problem
        } catch {
            failure = StudioError(cause: error)
        }
    }
}

struct RuntimePaths: View {
    @Binding var settings: RuntimeSettings
    let language: AppLocalization.Language
    @FocusState private var focus: Path?

    private enum Path: String {
        case cli, node, traces
    }

    var body: some View {
        let runtime = RuntimeClient(settings: settings, language: language)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ConnectionProbe(runtime: runtime)
                path(.cli, text: $settings.cli, title: "Moteur dw",
                     resolved: runtime.pathIssue == .notExecutable ? nil : runtime.location,
                     placeholder: "Détection automatique de dw ou dist/cli.js")
                path(.node, text: $settings.node, title: "Node.js",
                     resolved: runtime.nodeLocation, placeholder: "Détection automatique de node")
                Text("Laisse les champs vides pour utiliser la détection automatique. Le fichier cli.js nécessite Node.js.")
                    .font(.system(size: 12)).foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Divider().overlay(Palette.line)
                traces
            }
            .padding(20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// Traces of runs and Builder turns, sent by dw to an OpenTelemetry receiver such as Phoenix.
    private var traces: some View {
        let enabled = Binding(get: { settings.tracesEnabled == true }, set: { settings.tracesEnabled = $0 ? true : nil })
        let endpoint = Binding(get: { settings.tracesEndpoint ?? "" }, set: { settings.tracesEndpoint = $0.isEmpty ? nil : $0 })
        let url = settings.tracesURL
        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 10) {
                Toggle(isOn: enabled) {
                    Text("Envoyer les traces").font(.system(size: 13, weight: .semibold))
                }
                .toggleStyle(.switch).controlSize(.small).fixedSize()
                .feedbackTarget("connections.traces.toggle")
                if enabled.wrappedValue {
                    TextField(AppLocalization.text("Adresse des traces"), text: endpoint,
                              prompt: Text(verbatim: RuntimeSettings.defaultTracesEndpoint))
                        .textFieldStyle(.plain)
                        .focused($focus, equals: .traces)
                        .font(.system(size: 12, design: .monospaced))
                        .padding(.horizontal, 9).frame(height: 32)
                        .background(Palette.background, in: RoundedRectangle(cornerRadius: 7))
                        .overlay {
                            RoundedRectangle(cornerRadius: 7)
                                .strokeBorder(focus == .traces ? Palette.accent : url == nil ? Palette.rose : Palette.line)
                                .allowsHitTesting(false)
                        }
                        .feedbackTarget("connections.traces.endpoint")
                    Button("Ouvrir les traces") {
                        if let url { NSWorkspace.shared.open(url) }
                    }
                    .buttonStyle(StudioButton())
                    .disabled(url == nil)
                    .feedbackTarget("connections.traces.open")
                }
            }
            .frame(minHeight: 32)
            Text("Chaque run et chaque tour du Builder envoie ses étapes à cette adresse : prompts, réponses, outils et jetons. Phoenix, installé sur ce Mac, les affiche.")
                .font(.system(size: 12)).foregroundStyle(Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
            if enabled.wrappedValue, url == nil {
                Text("Indique une adresse http ou https.")
                    .font(.system(size: 12)).foregroundStyle(Palette.rose)
            }
        }
    }

    private func path(_ field: Path, text: Binding<String>, title: String, resolved: URL?, placeholder: String) -> some View {
        let custom = !text.wrappedValue.isEmpty
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Text(AppLocalization.viewText(title)).font(.system(size: 13, weight: .semibold))
                if resolved != nil {
                    Label(AppLocalization.text(custom ? "Personnalisé" : "Détecté"), systemImage: "checkmark.circle.fill")
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(Palette.mint)
                }
            }
            HStack(spacing: 8) {
                TextField(AppLocalization.viewText(title), text: text, prompt: Text(AppLocalization.viewText(placeholder)))
                    .textFieldStyle(.plain)
                    .focused($focus, equals: field)
                    .font(.system(size: 12, design: .monospaced))
                    .padding(.horizontal, 9).frame(height: 32)
                    .background(Palette.background, in: RoundedRectangle(cornerRadius: 7))
                    .overlay {
                        RoundedRectangle(cornerRadius: 7)
                            .strokeBorder(focus == field ? Palette.accent : custom && resolved == nil ? Palette.rose : Palette.line)
                            .allowsHitTesting(false)
                    }
                    .help(resolved?.path ?? text.wrappedValue)
                    .feedbackTarget("connections.path.\(field.rawValue)")
                if custom {
                    StudioIconButton(icon: "arrow.counterclockwise", label: AppLocalization.text("runtimePaths.detectTitle", params: ["title": AppLocalization.viewText(title)])) {
                        text.wrappedValue = ""
                    }
                    .feedbackTarget("connections.reset.\(field.rawValue)")
                }
                Button("Choisir…") {
                    let panel = NSOpenPanel()
                    panel.title = AppLocalization.text("runtimePaths.chooseTitle", params: ["title": AppLocalization.viewText(title)])
                    if panel.runModal() == .OK, let url = panel.url { text.wrappedValue = url.path }
                }
                .buttonStyle(StudioButton())
                .accessibilityLabel(AppLocalization.text("runtimePaths.chooseTitle", params: ["title": AppLocalization.viewText(title)]))
            }
            if let resolved, !custom || resolved.path != text.wrappedValue || text.wrappedValue.count > 64 {
                Text(resolved.path).font(.system(size: 11, design: .monospaced)).foregroundStyle(Palette.muted)
                    .lineLimit(1).truncationMode(.middle).help(resolved.path).textSelection(.enabled)
            }
        }
    }
}

/// Tests run only after an explicit click and target a snapshot of the user's draft.
struct ConnectionProbe: View {
    enum Mode: Equatable {
        case runtime
        case catalog(Harness, UUID?, HarnessProfiles)
    }

    let runtime: RuntimeClient
    var mode: Mode = .runtime
    var configure: (() -> Void)?
    var report: ((ProfileIssue) -> Void)?

    private enum Result {
        case idle, stopped, success(String), modelsFound(Int), empty, failure(StudioError)
    }

    private struct Status {
        let id: String
        let title: String
        let detail: String
        var icon = "network"
        var tint = Palette.sky
        var retry = false
    }

    @State private var request: UUID?
    @State private var result: Result = .idle

    var body: some View {
        let issue = runtime.pathIssue
        let status = describe(issue)
        HStack(spacing: 12) {
            if request != nil {
                ProgressView().controlSize(.small).frame(width: 28, height: 28)
            } else {
                Image(systemName: status.icon).foregroundStyle(status.tint).font(.system(size: 17, weight: .medium))
                    .frame(width: 28, height: 28).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(AppLocalization.viewText(status.title)).font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(status.tint)
                    .feedbackTarget("connections.check.\(status.id)")
                Text(AppLocalization.viewText(status.detail)).font(.system(size: 12)).foregroundStyle(Palette.muted)
                    .lineLimit(3).help(AppLocalization.viewText(status.detail)).textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if issue != nil {
                if let configure {
                    Button("Configurer") { configure() }
                        .buttonStyle(StudioButton())
                        .feedbackTarget("connections.configure")
                }
            } else if request != nil {
                Button("Arrêter le test") {
                    request = nil
                    result = .stopped
                }
                .buttonStyle(StudioButton())
                .feedbackTarget("connections.stop")
            } else {
                Button(AppLocalization.text(status.retry ? "Réessayer" : mode == .runtime ? "Tester le moteur" : "Tester l’accès")) {
                    request = UUID()
                }
                .buttonStyle(StudioButton())
                .feedbackTarget("connections.test")
            }
        }
        .padding(12)
        .background(status.tint.opacity(0.075), in: RoundedRectangle(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(status.tint.opacity(0.18)).allowsHitTesting(false) }
        .task(id: request) { if let request { await check(request) } }
        .onChange(of: mode) { reset() }
        .onChange(of: runtime.settings) { reset() }
    }

    private func describe(_ issue: RuntimePathIssue?) -> Status {
        if let issue {
            return Status(id: "missing", title: issue.title, detail: issue.suggestion,
                          icon: "exclamationmark.triangle.fill", tint: Palette.amber)
        }
        if request != nil {
            return Status(id: "loading", title: mode == .runtime ? "Test du moteur…" : "Lecture du catalogue…",
                          detail: "Tu peux interrompre le test à tout moment.")
        }
        switch result {
        case .idle, .stopped:
            let stopped = if case .stopped = result { true } else { false }
            let title = mode == .runtime ? "Moteur dw détecté" : "Accès non vérifié"
            let detail = mode == .runtime ? "Vérifie l’analyse d’un exemple local, sans appeler de fournisseur."
                : "Le test demande la liste des modèles au fournisseur, sans lancer d’agent."
            return Status(id: stopped ? "cancelled" : "idle", title: stopped ? "Test arrêté" : title,
                          detail: detail, icon: mode == .runtime ? "terminal" : "network", retry: stopped)
        case let .success(title):
            let detail = mode == .runtime ? "dw a analysé le script d’exemple."
                : "La lecture du catalogue ne garantit pas l’accès à chaque modèle."
            return Status(id: "success", title: title, detail: detail, icon: "checkmark.circle.fill", tint: Palette.mint)
        case let .modelsFound(count):
            return Status(id: "success", title: AppLocalization.plural("runtime.modelsFound", count: count),
                          detail: "La lecture du catalogue ne garantit pas l’accès à chaque modèle.",
                          icon: "checkmark.circle.fill", tint: Palette.mint)
        case .empty:
            return Status(id: "empty", title: "Catalogue vide",
                          detail: "Aucun modèle renvoyé. Vérifie la connexion ou l’adresse et réessaie.",
                          icon: "exclamationmark.triangle.fill", tint: Palette.amber, retry: true)
        case let .failure(error):
            return Status(id: "failed", title: mode == .runtime ? "Échec du test du moteur" : "Catalogue indisponible",
                          detail: error.displayMessage, icon: "exclamationmark.triangle.fill", tint: Palette.amber, retry: true)
        }
    }

    private func reset() {
        request = nil
        result = .idle
    }

    private func check(_ id: UUID) async {
        let outcome: Result
        do {
            try Task.checkCancellation()
            switch mode {
            case let .catalog(harness, providerID, profiles):
                let key = ModelCatalog.Key(harness: harness, providerID: providerID,
                                           revision: profiles.revision, runtime: runtime.settings)
                let models = try await ModelCatalog.fetch(key, runtime: runtime, profiles: profiles)
                outcome = models.isEmpty ? .empty : .modelsFound(models.count)
            case .runtime:
                _ = try await runtime.graph(of: #"export const meta = {name:"Test",description:"Test local"}; return true;"#)
                outcome = .success("Moteur opérationnel")
            }
        } catch let issue as ProfileIssue {
            guard id == request, !Task.isCancelled else { return }
            report?(issue)
            outcome = .idle
        } catch {
            outcome = .failure(StudioError(cause: error))
        }
        guard id == request, !Task.isCancelled else { return }
        result = outcome
        request = nil
    }
}
