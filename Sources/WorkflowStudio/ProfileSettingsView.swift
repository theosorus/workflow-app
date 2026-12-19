import SwiftUI
import UniformTypeIdentifiers

struct ProfileSettingsView: View {
    @Binding var profiles: HarnessProfiles
    @Binding var pane: ConnectionPane
    @Binding var settings: RuntimeSettings
    @Binding var issue: ProfileIssue?
    let language: AppLocalization.Language
    @State private var selection: Harness
    @State private var editing: [Harness: UUID]

    init(profiles: Binding<HarnessProfiles>, initialHarness: Harness = .claude,
         initialConnection: ConnectionSelection = .automatic,
         pane: Binding<ConnectionPane> = .constant(.profiles),
         settings: Binding<RuntimeSettings> = .constant(RuntimeSettings()),
         issue: Binding<ProfileIssue?> = .constant(nil),
         language: AppLocalization.Language = AppLocalization.language) {
        _profiles = profiles
        _pane = pane
        _settings = settings
        _issue = issue
        self.language = language
        let initial = initialHarness == .fake ? .claude : initialHarness
        _selection = State(initialValue: initial)
        var editing: [Harness: UUID] = [:]
        for harness in HarnessProfiles.supported {
            editing[harness] = profiles.wrappedValue[harness].providers.first?.id
        }
        switch initialConnection {
        case .automatic: break
        case .local: editing.removeValue(forKey: initial)
        case let .profile(id): editing[initial] = id
        }
        _editing = State(initialValue: editing)
    }

    var body: some View {
        Group {
            if pane == .runtime {
                RuntimePaths(settings: $settings, language: language)
            } else {
                HStack(spacing: 0) {
                    sidebar
                    Divider().overlay(Palette.line)
                    HarnessProfileSettings(harness: selection, profiles: $profiles, pane: $pane,
                                           settings: settings, language: language,
                                           editingProvider: $editing[selection], issue: $issue)
                        .id(selection)
                }
            }
        }
        .environment(\.locale, AppLocalization.locale)
        .onChange(of: issue) {
            guard let issue else { return }
            selection = issue.harness
            switch issue.field {
            case let .name(id), let .identifier(id), let .baseURL(id):
                editing[selection] = id
                pane = .profiles
            default:
                pane = .resources
            }
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionCaption(text: "Applications").padding(.horizontal, 8).padding(.bottom, 2)
            ForEach(HarnessProfiles.supported) { harness in
                Button {
                    selection = harness
                    issue = nil
                } label: {
                    HStack(spacing: 9) {
                        HarnessLogo(harness: harness, size: 26)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(harness.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.ink)
                            Text(summary(harness)).font(.system(size: 11)).foregroundStyle(Palette.muted)
                        }
                        Spacer(minLength: 0)
                        if selection == harness {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(harness.tint)
                                .accessibilityHidden(true)
                        }
                    }
                    .padding(.horizontal, 10).frame(height: 54)
                }
                .buttonStyle(StudioPlainButton(selected: selection == harness))
                .accessibilityAddTraits(selection == harness ? .isSelected : [])
                .feedbackTarget("connections.harness.\(harness.rawValue)")
            }
            Spacer()
            Divider().overlay(Palette.line)
            Button {
                issue = nil
                pane = .runtime
            } label: {
                let found = RuntimeClient(settings: settings, language: language).pathIssue == nil
                HStack(spacing: 8) {
                    Image(systemName: "terminal")
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Moteur local").font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.ink)
                        Text(found ? "dw détecté" : "À configurer")
                            .font(.system(size: 11)).foregroundStyle(found ? Palette.mint : Palette.amber)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.system(size: 11))
                }
                .padding(9)
            }
            .buttonStyle(StudioPlainButton())
            .feedbackTarget("connections.runtime")
        }
        .padding(12).frame(width: 194)
        .background(Palette.sidebar)
    }

    private func summary(_ harness: Harness) -> String {
        let profile = profiles[harness]
        if pane == .profiles {
            let count = profile.providers.count
            if count == 0 { return AppLocalization.text("Session locale") }
            return AppLocalization.plural("profile.profiles", count: count)
        }
        let count = profile.skills.count + profile.mcpServers.count
        if count == 0 { return AppLocalization.text("Aucune ressource") }
        return AppLocalization.plural("profile.resources", count: count)
    }
}

private struct HarnessProfileSettings: View {
    let harness: Harness
    @Binding var profiles: HarnessProfiles
    @Binding var pane: ConnectionPane
    let settings: RuntimeSettings
    let language: AppLocalization.Language
    @Binding var editingProvider: UUID?
    @Binding var issue: ProfileIssue?

    @FocusState private var focus: ProfileIssue.Field?
    @State private var reveal: ProfileIssue.Field?
    @State private var secretEditor: SecretEditor?
    @State private var error: StudioError?
    @State private var removingProvider = false

    private enum SecretEditor: Identifiable {
        case provider(HarnessProvider)
        case server(HarnessMCPServer, String)

        var id: UUID {
            switch self {
            case let .provider(provider): provider.id
            case let .server(server, _): server.id
            }
        }
    }

    private var profile: Binding<HarnessProfile> {
        Binding(get: { profiles[harness] }, set: { profiles[harness] = $0 })
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 13) {
                    if pane == .profiles {
                        providerSection
                    } else {
                        Text("Active ces ressources dans les permissions de chaque workflow.")
                            .font(.system(size: 12)).foregroundStyle(Palette.muted)
                        skillsSection
                        mcpSection
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .id(pane)
            .task(id: reveal ?? issue?.field) {
                guard let field = reveal ?? issue?.field else { return }
                await Task.yield()
                guard !Task.isCancelled else { return }
                proxy.scrollTo(field, anchor: .center)
                focus = field
                reveal = nil
            }
        }
        .sheet(item: $secretEditor) { editor in
            switch editor {
            case let .provider(provider):
                ProviderKeyEditor(name: provider.name) { key in
                    profiles.setKey(key, for: provider)
                }
            case let .server(server, text):
                MCPValuesEditor(server: server, initialText: text) { values in
                    try profiles.setMCPValues(values, for: server)
                }
            }
        }
        .alert("Impossible de lire les valeurs", isPresented: Binding(
            get: { error != nil },
            set: { if !$0 { error = nil } }
        )) {
            Button("OK", role: .cancel) { error = nil }
        } message: {
            Text(error?.displayMessage ?? "")
        }
    }

    @ViewBuilder
    private var providerSection: some View {
        let providers = profiles[harness].providers
        let selected = providers.first(where: { $0.id == editingProvider })
        HStack(spacing: 8) {
            ConnectionPicker(profiles: profiles, harness: harness, providerID: Binding(
                get: { editingProvider },
                set: { id in
                    editingProvider = id
                    issue = nil
                    removingProvider = false
                }
            ), editing: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: addProvider) {
                Label("Nouveau profil", systemImage: "plus")
            }
            .buttonStyle(StudioButton()).fixedSize()
            .feedbackTarget("connections.add")
            if let selected {
                StudioIconButton(icon: "trash", label: AppLocalization.text("profiles.removeProvider", params: ["name": selected.name])) {
                    removingProvider.toggle()
                }
                .feedbackTarget("connections.remove")
            }
        }
        if let selected, removingProvider {
            HStack(spacing: 8) {
                Text(AppLocalization.text("profiles.removeProviderConfirmation", params: [
                    "name": profiles[harness].connectionTitles(for: harness)[selected.id] ?? selected.name,
                ]))
                    .font(.system(size: 12)).foregroundStyle(Palette.amber).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Garder") { removingProvider = false }
                    .buttonStyle(StudioButton()).feedbackTarget("connections.keep")
                Button("Supprimer", role: .destructive) {
                    profiles.forgetDraftSecret(for: selected.id)
                    profile.providers.wrappedValue.removeAll { $0.id == selected.id }
                    editingProvider = nil
                    removingProvider = false
                }
                .buttonStyle(StudioButton(prominent: true, tint: Palette.rose))
                .feedbackTarget("connections.remove-confirm")
            }
        }
        if let selected, let index = providers.firstIndex(where: { $0.id == selected.id }) {
            providerFields(profile.providers[index])
        } else if editingProvider != nil {
            Label("Ce profil a été retiré. Choisis un profil disponible ou crée une nouvelle connexion.", systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 13)).foregroundStyle(Palette.amber)
                .fixedSize(horizontal: false, vertical: true)
                .feedbackTarget("connections.profile.missing")
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Label(AppLocalization.text("Utiliser {harness} sur ce Mac", params: ["harness": harness.title]), systemImage: "laptopcomputer")
                    .font(.system(size: 14, weight: .semibold))
                Text(AppLocalization.text("Connecte-toi dans {harness}, puis teste ta session locale. Pour utiliser une clé API ou une adresse personnalisée, crée un profil.", params: ["harness": harness.title]))
                    .font(.system(size: 13)).lineSpacing(2).foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.card, in: RoundedRectangle(cornerRadius: 10))
        }
        if selected != nil || editingProvider == nil {
            ConnectionProbe(
                runtime: RuntimeClient(settings: settings, language: language), mode: .catalog(harness, editingProvider, profiles),
                configure: {
                    issue = nil
                    pane = .runtime
                },
                report: { issue = $0 }
            )
            Text("Pour utiliser cette connexion, choisis-la dans le Builder ou les réglages du workflow.")
                .font(.system(size: 12)).foregroundStyle(Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func providerFields(_ provider: Binding<HarnessProvider>) -> some View {
        let value = provider.wrappedValue
        let configured = profiles.keyConfigured(for: value)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                field("Nom affiché", text: provider.name, placeholder: "Mon fournisseur",
                      id: .name(value.id), target: "name")
                if harness != .claude {
                    field("Identifiant du fournisseur", text: provider.identifier,
                          placeholder: harness == .opencode ? "local" : "Facultatif",
                          id: .identifier(value.id), target: "identifier")
                }
            }
            field("URL de base · facultatif", text: provider.baseURL,
                  placeholder: harness == .claude ? "http://localhost:8080" : "http://localhost:1234/v1",
                  id: .baseURL(value.id), target: "base-url")
            if harness == .codex && !value.baseURL.trimmed.isEmpty {
                note("Le fournisseur Codex doit prendre en charge l’API Responses.")
            }
            if harness == .opencode && !value.baseURL.trimmed.isEmpty {
                Picker("Adaptateur", selection: provider.adapter) {
                    ForEach(ProviderAdapter.allCases) { Text($0.title).tag($0) }
                }
                Text(AppLocalization.text("Préfixe attendu pour les modèles · {identifier}/", params: ["identifier": value.identifier.trimmed]))
                    .font(.system(size: 12)).foregroundStyle(Palette.muted)
                    .lineLimit(1).truncationMode(.middle).help(value.identifier)
            }
            if harness == .claude {
                Picker("Authentification", selection: provider.apiKeyMode) {
                    ForEach(ProviderAPIKeyMode.allCases) { Text($0.title).tag($0) }
                }
            }
            HStack(spacing: 8) {
                Label(AppLocalization.text(configured ? "Clé configurée" : "Aucune clé enregistrée"),
                      systemImage: configured ? "key.fill" : "key")
                    .font(.system(size: 12)).foregroundStyle(configured ? Palette.mint : Palette.muted)
                Spacer()
                if configured {
                    Button("Retirer") { profiles.setKey(nil, for: value) }
                        .buttonStyle(StudioButton()).localizedAccessibilityLabel("Retirer la clé API")
                }
                Button(AppLocalization.text(configured ? "Remplacer la clé…" : "Ajouter une clé…")) { secretEditor = .provider(value) }
                    .buttonStyle(StudioButton()).feedbackTarget("connections.key")
            }
        }
    }

    private func addProvider() {
        var provider = HarnessProvider()
        let names = Set(profiles[harness].providers.map(\.name))
        let base = AppLocalization.text("profiles.defaultProviderName", params: ["harness": harness.title])
        provider.name = (1...(names.count + 1)).lazy.map { $0 == 1 ? base : "\(base) \(AppLocalization.number($0))" }
            .first { !names.contains($0) } ?? base
        if harness == .opencode {
            let existing = Set(profiles[harness].providers.map(\.identifier))
            provider.identifier = (1...(existing.count + 1)).lazy.map { $0 == 1 ? "local" : "local-\($0)" }
                .first { !existing.contains($0) } ?? "local"
        }
        profile.providers.wrappedValue.append(provider)
        editingProvider = provider.id
        removingProvider = false
        reveal = .name(provider.id)
    }

    private var skillsSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Label("Skills", systemImage: "book.closed").font(.system(size: 14, weight: .semibold))
                Spacer()
                Button(action: chooseSkills) { Label("Ajouter des skills…", systemImage: "plus") }
                    .buttonStyle(StudioButton())
                    .feedbackTarget("connections.skills.add")
            }
            if profiles[harness].skills.isEmpty {
                note("Choisis un ou plusieurs fichiers Markdown contenant les instructions à partager.")
            }
            ForEach(profile.skills) { skill in
                let value = skill.wrappedValue
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 4) {
                        field("Nom du skill", text: skill.name, placeholder: "Mon skill", id: .skill(value.id),
                              target: "skills.name.\(value.id)")
                        Text(value.path)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Palette.muted)
                            .lineLimit(1).truncationMode(.middle).help(value.path).textSelection(.enabled)
                    }
                    StudioIconButton(icon: "trash", label: AppLocalization.text("profiles.removeSkill", params: ["name": value.name])) {
                        profile.skills.wrappedValue.removeAll { $0.id == value.id }
                    }
                    .feedbackTarget("connections.skills.remove.\(value.id)")
                }
            }
        }
    }

    private func chooseSkills() {
        let panel = NSOpenPanel()
        panel.title = "Choisir les fichiers des skills"
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        for file in panel.urls {
            let path = file.standardizedFileURL.path
            guard !profile.skills.wrappedValue.contains(where: { $0.path == path }) else { continue }
            let label = file.deletingPathExtension().lastPathComponent
            let name = label.lowercased() == "skill" ? file.deletingLastPathComponent().lastPathComponent : label
            let skill = HarnessSkill(name: name, path: path)
            profile.skills.wrappedValue.append(skill)
            reveal = .skill(skill.id)
        }
    }

    private var mcpSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider().overlay(Palette.line)
            HStack {
                Label("Serveurs MCP", systemImage: "point.3.connected.trianglepath.dotted")
                    .font(.system(size: 14, weight: .semibold))
                Spacer()
                Button(action: addServer) {
                    Label("Ajouter un serveur", systemImage: "plus")
                }
                .buttonStyle(StudioButton())
                .feedbackTarget("connections.mcp.add")
            }
            if profiles[harness].mcpServers.isEmpty {
                note("Connecte des outils via une commande locale ou un serveur HTTP distant.")
            }
            ForEach(profile.mcpServers) { server in
                mcpFields(server)
                    .padding(12)
                    .background(Palette.card, in: RoundedRectangle(cornerRadius: 9))
            }
        }
    }

    private func addServer() {
        let names = Set(profiles[harness].mcpServers.map(\.name))
        let stem = AppLocalization.text("profiles.serverNameStem")
        let index = (1...(names.count + 1)).first { !names.contains("\(stem)-\($0)") } ?? names.count + 1
        var server = HarnessMCPServer()
        server.name = AppLocalization.text("profiles.defaultServerName", params: ["index": AppLocalization.number(index)])
        profile.mcpServers.wrappedValue.append(server)
        reveal = .command(server.id)
    }

    private func mcpFields(_ server: Binding<HarnessMCPServer>) -> some View {
        let value = server.wrappedValue
        let variables = AppLocalization.text(value.transport == .stdio ? "Variables d’environnement" : "En-têtes HTTP")
        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 10) {
                field("Nom du serveur", text: server.name, placeholder: "mon-serveur", id: .server(value.id),
                      target: "mcp.name.\(value.id)")
                Picker("Transport", selection: Binding(
                    get: { server.transport.wrappedValue },
                    set: { transport in
                        guard transport != server.transport.wrappedValue else { return }
                        profiles.clearMCPValues(for: value)
                        server.transport.wrappedValue = transport
                    }
                )) {
                    ForEach(MCPTransport.allCases) { Text($0.title).tag($0) }
                }
                .frame(maxWidth: 221)
                StudioIconButton(icon: "trash", label: AppLocalization.text("profiles.removeServer", params: ["name": value.name])) {
                    profiles.forgetDraftSecret(for: value.id)
                    profile.mcpServers.wrappedValue.removeAll { $0.id == value.id }
                }
                .feedbackTarget("connections.mcp.remove.\(value.id)")
            }
            if value.transport == .stdio {
                HStack(spacing: 10) {
                    field("Commande", text: server.command, placeholder: "/chemin/vers/le-serveur",
                          id: .command(value.id), target: "mcp.command.\(value.id)")
                    field("Arguments JSON", text: server.argumentsJSON, placeholder: "[\"--stdio\"]",
                          id: .arguments(value.id), target: "mcp.args.\(value.id)")
                }
            } else {
                field("URL du serveur", text: server.url, placeholder: "https://serveur.exemple/mcp",
                      id: .url(value.id), target: "mcp.url.\(value.id)")
            }
            HStack(spacing: 8) {
                Spacer()
                if profiles.mcpValuesConfigured(for: value) {
                    Button("Retirer les valeurs") { profiles.clearMCPValues(for: value) }.buttonStyle(StudioButton())
                }
                Button("\(variables)…") { editMCPValues(value) }.buttonStyle(StudioButton())
            }
        }
    }

    private func editMCPValues(_ server: HarnessMCPServer) {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(profiles.mcpValues(for: server))
            secretEditor = .server(server, String(decoding: data, as: UTF8.self))
        } catch {
            self.error = StudioError(cause: error)
        }
    }

    private func field(_ title: String, text: Binding<String>, placeholder: String,
                       id: ProfileIssue.Field, target: String) -> some View {
        let invalid = issue?.field == id
        return VStack(alignment: .leading, spacing: 5) {
            Text(AppLocalization.viewText(title)).font(.system(size: 11, weight: .medium))
                .foregroundStyle(invalid ? Palette.amber : Palette.muted)
            TextField(AppLocalization.viewText(title), text: text, prompt: Text(AppLocalization.viewText(placeholder)))
                .textFieldStyle(.plain)
                .focused($focus, equals: id)
                .padding(.horizontal, 9).frame(height: 31)
                .background(Palette.background, in: RoundedRectangle(cornerRadius: 7))
                .overlay {
                    RoundedRectangle(cornerRadius: 7)
                        .strokeBorder(invalid ? Palette.amber : focus == id ? Palette.accent : Palette.line)
                        .allowsHitTesting(false)
                }
                .feedbackTarget("connections.\(target)")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .id(id)
    }

    private func note(_ text: String) -> some View {
        Text(AppLocalization.viewText(text)).font(.system(size: 12)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
    }
}

private struct ProviderKeyEditor: View {
    let name: String
    let apply: (String) -> Void
    @State private var key = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(AppLocalization.text("Clé API · {name}", params: ["name": name]), systemImage: "key.fill")
                .font(.system(size: 16, weight: .semibold)).lineLimit(2)
            SecureField("Clé ou jeton d’accès", text: $key).textFieldStyle(.roundedBorder).controlSize(.large)
                .feedbackTarget("connections.key.value")
            Text("Le test du catalogue utilisera cette clé. Elle sera ajoutée au Trousseau à l’enregistrement des réglages.")
                .font(.system(size: 12)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Annuler") { dismiss() }.buttonStyle(StudioButton()).keyboardShortcut(.cancelAction)
                Button("Appliquer") {
                    apply(key.trimmed)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(StudioButton(prominent: true))
                .feedbackTarget("connections.key.apply")
                .disabled(key.trimmed.isEmpty)
            }
        }
        .padding(20).frame(width: 420).foregroundStyle(Palette.ink).background(Palette.panel)
        .environment(\.locale, AppLocalization.locale)
    }
}

private struct MCPValuesEditor: View {
    let server: HarnessMCPServer
    let apply: ([String: String]) throws -> Void
    @State private var text: String
    @State private var error: StudioError?
    @Environment(\.dismiss) private var dismiss

    init(server: HarnessMCPServer, initialText: String, apply: @escaping ([String: String]) throws -> Void) {
        self.server = server
        self.apply = apply
        _text = State(initialValue: initialText)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(AppLocalization.text(server.transport == .stdio ? "Variables d’environnement" : "En-têtes HTTP"))
                .font(.title3.weight(.semibold))
            Text("Saisis un objet JSON composé de valeurs texte. Les réglages enregistrés seront conservés dans le Trousseau.")
                .font(.system(size: 12)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            TextEditor(text: $text)
                .font(.system(size: 12, design: .monospaced))
                .localizedAccessibilityLabel("Paramètres du serveur MCP au format JSON")
                .scrollContentBackground(.hidden)
                .padding(8).frame(height: 150)
                .background(Palette.background, in: RoundedRectangle(cornerRadius: 6))
                .feedbackTarget("connections.mcp.values")
                .onChange(of: text) { error = nil }
            if let error {
                Text(error.displayMessage).foregroundStyle(Palette.rose).font(.system(size: 12))
                    .feedbackTarget("connections.mcp.error")
            }
            HStack {
                Spacer()
                Button("Annuler") { dismiss() }.buttonStyle(StudioButton()).keyboardShortcut(.cancelAction)
                Button("Appliquer") {
                    do {
                        guard let values = try? JSONDecoder().decode([String: String].self, from: Data(text.utf8)) else {
                            throw StudioError("Saisis un objet JSON contenant uniquement des valeurs texte.",
                                              key: "profiles.mcpJSONObjectRequired")
                        }
                        try apply(values)
                        dismiss()
                    } catch { self.error = StudioError(cause: error) }
                }
                .buttonStyle(StudioButton(prominent: true))
                .keyboardShortcut(.return, modifiers: .command)
                .feedbackTarget("connections.mcp.apply")
            }
        }
        .padding(20).frame(width: 490).foregroundStyle(Palette.ink).background(Palette.panel)
        .environment(\.locale, AppLocalization.locale)
    }
}
