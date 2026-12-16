import SwiftUI
import UniformTypeIdentifiers

struct ProfileSettingsView: View {
    @Binding var profiles: HarnessProfiles
    @State private var selection: Harness

    init(profiles: Binding<HarnessProfiles>, initialHarness: Harness = .claude) {
        _profiles = profiles
        _selection = State(initialValue: initialHarness == .fake ? .claude : initialHarness)
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Harnais", selection: $selection) {
                ForEach(HarnessProfiles.supported) { harness in
                    Text(harness.title).tag(harness)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 2)
            .padding(.bottom, 12)
            Text("Choisis les modèles et permissions dans chaque workflow. Les connexions sont partagées.")
                .font(.system(size: 12)).foregroundStyle(Palette.muted)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 12)
            HarnessProfileSettings(harness: selection, profiles: $profiles)
                .id(selection)
        }
    }
}

private struct HarnessProfileSettings: View {
    let harness: Harness
    @Binding var profiles: HarnessProfiles
    @State private var editingProvider: UUID?
    @State private var secretEditor: SecretEditor?
    @State private var error: String?

    init(harness: Harness, profiles: Binding<HarnessProfiles>) {
        self.harness = harness
        self._profiles = profiles
        self._editingProvider = State(initialValue: profiles.wrappedValue[harness].providers.first?.id)
    }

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
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                providerSection
                skillsSection
                mcpSection
            }
            .padding(2)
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
        .alert("Configuration du harnais", isPresented: Binding(
            get: { error != nil },
            set: { if !$0 { error = nil } }
        )) {
            Button("OK", role: .cancel) { error = nil }
        } message: {
            Text(error ?? "")
        }
    }

    private var providerSection: some View {
        section("Fournisseurs", icon: "network") {
            HStack(spacing: 8) {
                Picker("Fournisseur à modifier", selection: $editingProvider) {
                    Text("Configuration du harnais").tag(UUID?.none)
                    ForEach(profiles[harness].providers) { provider in
                        Text(provider.name.isEmpty ? "Fournisseur sans nom" : provider.name).tag(Optional(provider.id))
                    }
                }
                Button(action: addProvider) {
                    Image(systemName: "plus")
                }
                .buttonStyle(StudioButton())
                .help("Ajouter un fournisseur")
                .accessibilityLabel("Ajouter un fournisseur")
                if let provider = profiles[harness].providers.first(where: { $0.id == editingProvider }) {
                    Button {
                        profiles.forgetDraftSecret(for: provider.id)
                        profile.providers.wrappedValue.removeAll { $0.id == provider.id }
                        editingProvider = nil
                    } label: {
                        Image(systemName: "minus")
                    }
                    .buttonStyle(StudioButton())
                    .help("Supprimer le fournisseur sélectionné")
                    .accessibilityLabel("Supprimer le fournisseur sélectionné")
                }
            }
            if let id = editingProvider,
               let index = profile.providers.wrappedValue.firstIndex(where: { $0.id == id }) {
                providerFields(profile.providers[index])
            } else {
                note("Utilise la connexion et les fournisseurs configurés dans le harnais.")
            }
        }
    }

    private func providerFields(_ provider: Binding<HarnessProvider>) -> some View {
        let value = provider.wrappedValue
        let configured = profiles.keyConfigured(for: value)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                field("Nom affiché", text: provider.name, placeholder: "Mon fournisseur")
                if harness != .claude {
                    field("Identifiant du fournisseur", text: provider.identifier,
                          placeholder: harness == .opencode ? "local" : "optionnel")
                }
            }
            field("URL de base", text: provider.baseURL,
                  placeholder: harness == .claude ? "http://localhost:8080" : "http://localhost:1234/v1")
            if harness == .codex && !value.baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                note("Le fournisseur Codex doit exposer l’API Responses.")
            }
            if harness == .opencode && !value.baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Picker("Adaptateur du fournisseur", selection: provider.adapter) {
                    ForEach(ProviderAdapter.allCases) { Text($0.title).tag($0) }
                }
                note("Le préfixe des modèles de cet endpoint doit correspondre à son identifiant.")
            }
            if harness == .claude {
                Picker("Type d’authentification", selection: provider.apiKeyMode) {
                    ForEach(ProviderAPIKeyMode.allCases) { Text($0.title).tag($0) }
                }
            }
            HStack {
                Label(configured ? "Clé configurée" : "Session locale ou accès sans clé",
                      systemImage: configured ? "key.fill" : "person.crop.circle")
                    .font(.system(size: 12))
                    .foregroundStyle(configured ? Palette.mint : Palette.muted)
                Spacer()
                if configured {
                    Button("Retirer") { profiles.setKey(nil, for: value) }.buttonStyle(StudioButton())
                        .accessibilityLabel("Retirer la clé API")
                }
                Button(configured ? "Remplacer la clé…" : "Ajouter une clé…") { secretEditor = .provider(value) }
                    .buttonStyle(StudioButton())
            }
        }
    }

    private func addProvider() {
        var provider = HarnessProvider()
        let count = profiles[harness].providers.count
        provider.name = count == 0 ? "Fournisseur personnalisé" : "Fournisseur personnalisé \(count + 1)"
        if harness == .opencode {
            let existing = Set(profiles[harness].providers.map(\.identifier))
            provider.identifier = (1...(count + 1)).lazy.map { $0 == 1 ? "local" : "local-\($0)" }
                .first { !existing.contains($0) } ?? "local"
        }
        profile.providers.wrappedValue.append(provider)
        editingProvider = provider.id
    }

    private var skillsSection: some View {
        section("Skills", icon: "book.closed") {
            ForEach(profile.skills) { skill in
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 4) {
                        TextField("Nom du skill", text: skill.name)
                        Text(skill.wrappedValue.path)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(Palette.muted)
                            .lineLimit(1).truncationMode(.middle)
                            .help(skill.wrappedValue.path)
                    }
                    Button {
                        let id = skill.wrappedValue.id
                        profile.skills.wrappedValue.removeAll { $0.id == id }
                    } label: { Image(systemName: "minus") }
                        .buttonStyle(StudioButton())
                        .help("Retirer le skill")
                        .accessibilityLabel("Retirer le skill")
                }
            }
            Button(action: chooseSkills) {
                Label("Ajouter des skills…", systemImage: "plus")
            }.buttonStyle(StudioButton())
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
            profile.skills.wrappedValue.append(HarnessSkill(name: name, path: path))
        }
    }

    private var mcpSection: some View {
        section("Serveurs MCP", icon: "point.3.connected.trianglepath.dotted") {
            ForEach(profile.mcpServers) { server in
                mcpFields(server)
                    .padding(10)
                    .background(Palette.background, in: RoundedRectangle(cornerRadius: 7))
            }
            Button {
                let names = Set(profiles[harness].mcpServers.map(\.name))
                let index = (1...(names.count + 1)).first { !names.contains("serveur-\($0)") } ?? names.count + 1
                var server = HarnessMCPServer()
                server.name = "serveur-\(index)"
                profile.mcpServers.wrappedValue.append(server)
            } label: {
                Label("Ajouter un serveur MCP", systemImage: "plus")
            }.buttonStyle(StudioButton())
        }
    }

    private func mcpFields(_ server: Binding<HarnessMCPServer>) -> some View {
        let value = server.wrappedValue
        let variables = value.transport == .stdio ? "Variables d’environnement" : "En-têtes HTTP"
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                field("Nom du serveur", text: server.name, placeholder: "mon-serveur")
                Button {
                    profiles.forgetDraftSecret(for: value.id)
                    profile.mcpServers.wrappedValue.removeAll { $0.id == value.id }
                } label: { Image(systemName: "minus") }
                    .buttonStyle(StudioButton())
                    .help("Supprimer le serveur")
                    .accessibilityLabel("Supprimer le serveur")
            }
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
            if value.transport == .stdio {
                field("Commande", text: server.command, placeholder: "/chemin/vers/le-serveur")
                field("Arguments JSON", text: server.argumentsJSON, placeholder: "[\"--stdio\"]")
            } else {
                field("URL du serveur", text: server.url, placeholder: "https://serveur.exemple/mcp")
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
            self.error = error.localizedDescription
        }
    }

    private func field(_ title: String, text: Binding<String>, placeholder: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(Palette.muted)
            TextField(title, text: text, prompt: Text(placeholder))
                .textFieldStyle(.roundedBorder)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 11)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
    }

    private func section<Content: View>(_ title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: icon).font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Palette.mint)
            content()
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.panel, in: RoundedRectangle(cornerRadius: 9))
        .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(Palette.line).allowsHitTesting(false) }
    }
}

private struct ProviderKeyEditor: View {
    let name: String
    let apply: (String) -> Void
    @State private var key = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Clé API · \(name)").font(.title3.weight(.semibold))
            SecureField("Clé ou jeton d’accès", text: $key).textFieldStyle(.roundedBorder)
            Text("La clé est ajoutée au Trousseau quand tu enregistres les réglages.")
                .font(.system(size: 11)).foregroundStyle(Palette.muted)
            HStack {
                Spacer()
                Button("Annuler") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Appliquer") {
                    apply(key.trimmingCharacters(in: .whitespacesAndNewlines))
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(22).frame(width: 420)
    }
}

private struct MCPValuesEditor: View {
    let server: HarnessMCPServer
    let apply: ([String: String]) throws -> Void
    @State private var text: String
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    init(server: HarnessMCPServer, initialText: String, apply: @escaping ([String: String]) throws -> Void) {
        self.server = server
        self.apply = apply
        _text = State(initialValue: initialText)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(server.transport == .stdio ? "Variables d’environnement" : "En-têtes HTTP")
                .font(.title3.weight(.semibold))
            Text("Objet JSON avec des valeurs texte. Les valeurs sont conservées dans le Trousseau.")
                .font(.system(size: 11)).foregroundStyle(Palette.muted)
            TextEditor(text: $text)
                .font(.system(size: 12, design: .monospaced))
                .accessibilityLabel("Paramètres du serveur MCP au format JSON")
                .scrollContentBackground(.hidden)
                .padding(8).frame(height: 150)
                .background(Palette.background, in: RoundedRectangle(cornerRadius: 6))
            if let error { Text(error).foregroundStyle(Palette.rose).font(.system(size: 11)) }
            HStack {
                Spacer()
                Button("Annuler") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Appliquer") {
                    do {
                        guard let values = try? JSONDecoder().decode([String: String].self, from: Data(text.utf8)) else {
                            throw StudioError("Saisis un objet JSON contenant uniquement des valeurs texte.")
                        }
                        try apply(values)
                        dismiss()
                    } catch { self.error = error.localizedDescription }
                }.keyboardShortcut(.defaultAction)
            }
        }.padding(22).frame(width: 490)
    }
}
