import SwiftUI

struct LaunchSheet: View {
    let studio: Studio
    let file: WorkflowFile
    let resume: HistoryRun?
    let configureOnly: Bool

    @Environment(\.dismiss) private var dismiss
    @State private var options: LaunchOptions
    @State private var pane: Pane
    @State private var selected: Harness
    @State private var error: String?
    @State private var acknowledge = false
    @State private var connectionsOpen = false

    private enum Pane: String, CaseIterable {
        case models = "Harnais et modèles"
        case resources = "Permissions"
        case run = "Exécution"
    }

    init(studio: Studio, file: WorkflowFile, resume: HistoryRun? = nil, configureOnly: Bool = false) {
        self.studio = studio
        self.file = file
        self.resume = resume
        self.configureOnly = configureOnly
        let saved = resume.flatMap { studio.library.previousRuns?[$0.id]?.options }
            ?? file.launch ?? LaunchOptions(directory: file.url.deletingLastPathComponent().path)
        let options = saved.migrated(using: studio.profiles)
        _options = State(initialValue: options)
        _selected = State(initialValue: options.harness == .fake ? .claude : options.harness)
        _pane = State(initialValue: configureOnly ? .models : .run)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(resume != nil ? "Reprendre le run" : configureOnly ? "Réglages du workflow" : "Lancer le workflow")
                        .font(.title2.weight(.semibold))
                    Text(resume?.runId ?? file.title).font(.system(size: 12)).foregroundStyle(Palette.muted)
                        .lineLimit(1)
                }
                Spacer(minLength: 12)
                Picker("Page des réglages", selection: $pane) {
                    ForEach(Pane.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            .padding(16)
            .background(Palette.sidebar)
            Divider().overlay(Palette.line)

            if pane != .run {
                modelPolicy
            } else {
                ScrollView { executionFields.padding(16) }
            }

            Divider().overlay(Palette.line)
            footer
        }
        .frame(width: 760, height: 530)
        .foregroundStyle(Palette.ink)
        .background(Palette.panel)
        .sheet(isPresented: $connectionsOpen) { RuntimeSheet(studio: studio) }
    }

    private var modelPolicy: some View {
        HStack(spacing: 0) {
            VStack(spacing: 8) {
                ForEach(HarnessProfiles.supported) { harness in
                    Button {
                        selected = harness
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: options.rules[harness] == nil ? "circle" : "checkmark.circle.fill")
                                .foregroundStyle(options.rules[harness] == nil ? Palette.muted : Palette.mint)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(harness.title).font(.system(size: 13, weight: .semibold))
                                Text(modelCount(for: harness)).font(.system(size: 10)).foregroundStyle(Palette.muted)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(9).frame(maxWidth: .infinity, alignment: .leading)
                        .background(selected == harness ? Palette.card : .clear, in: RoundedRectangle(cornerRadius: 7))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected == harness ? .isSelected : [])
                }
                Spacer()
            }
            .padding(12).frame(width: 170)
            .background(Palette.sidebar)
            Divider().overlay(Palette.line)
            ScrollView {
                Group {
                    if pane == .models {
                        harnessDetail(selected)
                    } else if options.rules[selected] != nil {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Permissions de \(selected.title)").font(.system(size: 15, weight: .semibold))
                            resources(selected)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        EmptyPanel(icon: "lock.shield", title: "\(selected.title) est désactivé",
                                   message: "Choisis ses modèles pour régler ses permissions dans ce workflow.")
                        Button("Voir les modèles") { pane = .models }.buttonStyle(StudioButton())
                    }
                }
                .id(selected)
                .padding(14)
            }
        }
    }

    private func harnessDetail(_ harness: Harness) -> some View {
        let rule = options.rules[harness] ?? WorkflowHarness()
        let enabled = options.rules[harness] != nil
        return VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text(harness.title).font(.system(size: 15, weight: .semibold))
                Spacer()
                Toggle("Autorisé dans ce workflow", isOn: Binding(
                    get: { options.rules[harness] != nil },
                    set: { options.setEnabled($0, for: harness) }
                ))
                .toggleStyle(.switch)
            }
            ConnectionPicker(profiles: studio.profiles, harness: harness, providerID: Binding(
                get: { options.rules[harness]?.providerID },
                set: { id in update(harness) { $0.selectProvider(id) } }
            ))
            Button("Gérer les connexions…") { connectionsOpen = true }
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Palette.mint).buttonStyle(.plain)
            Divider().overlay(Palette.line)
            SectionCaption(text: "Coche les modèles disponibles pour ce workflow")
            ModelList(studio: studio, harness: harness, providerID: rule.providerID, selected: rule.models, multiple: true) { model in
                let selected = options.rules[harness]?.models.contains(model.id) == true
                update(harness) { $0.selectModel(model.id, selected: !selected) }
            }
            if enabled, !rule.models.isEmpty {
                if options.harness == harness {
                    Label("Harnais par défaut", systemImage: "checkmark.circle.fill")
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(Palette.mint)
                } else {
                    Button("Utiliser \(harness.title) par défaut") { options.harness = harness }
                        .buttonStyle(StudioButton())
                        .feedbackTarget("workflow.default.\(harness.rawValue)")
                }
                Picker("Modèle utilisé par défaut sur \(harness.title)", selection: Binding(
                    get: { options.rules[harness]?.effectiveModel ?? "" },
                    set: { model in update(harness) { $0.defaultModel = model } }
                )) {
                    ForEach(rule.models, id: \.self) { Text($0).tag($0) }
                }
            }
        }
    }

    private func resources(_ harness: Harness) -> some View {
        let rule = options.rules[harness] ?? WorkflowHarness()
        let profile = studio.profiles[harness]
        return VStack(alignment: .leading, spacing: 9) {
            Picker("Accès au projet", selection: binding(harness, \.permissions)) {
                ForEach(ProfilePermissionMode.allCases) { Text($0.title).tag($0) }
            }
            Toggle("Restreindre la liste des outils", isOn: Binding(
                get: { options.rules[harness]?.allowedTools != nil },
                set: { enabled in update(harness) { $0.allowedTools = enabled ? "" : nil } }
            ))
            if rule.allowedTools != nil {
                TextField("Outils autorisés, séparés par des virgules", text: Binding(
                    get: { options.rules[harness]?.allowedTools ?? "" },
                    set: { names in update(harness) { $0.allowedTools = names } }
                ))
                Text("Une liste vide retire les outils concernés.").font(.system(size: 11)).foregroundStyle(Palette.muted)
            }
            TextField("Outils refusés, séparés par des virgules", text: binding(harness, \.deniedTools))
            if !profile.skills.isEmpty {
                SectionCaption(text: "Skills")
                ForEach(profile.skills) { skill in
                    Toggle(skill.name, isOn: Binding(
                        get: { options.rules[harness]?.skills.contains(skill.id) == true },
                        set: { enabled in update(harness) {
                            if enabled { $0.skills.insert(skill.id) } else { $0.skills.remove(skill.id) }
                        } }
                    ))
                }
            }
            Toggle("Choisir les serveurs MCP de ce workflow", isOn: Binding(
                get: { options.rules[harness]?.mcpServers != nil },
                set: { enabled in update(harness) { $0.mcpServers = enabled ? [] : nil } }
            ))
            if rule.mcpServers != nil {
                if profile.mcpServers.isEmpty {
                    Text("Aucun serveur sélectionnable. Les connexions MCP se définissent dans Connexions.")
                        .font(.system(size: 11)).foregroundStyle(Palette.muted)
                }
                ForEach(profile.mcpServers) { server in
                    Toggle(server.name, isOn: Binding(
                        get: { options.rules[harness]?.mcpServers?.contains(server.id) == true },
                        set: { enabled in update(harness) {
                            if enabled { $0.mcpServers?.insert(server.id) } else { $0.mcpServers?.remove(server.id) }
                        } }
                    ))
                }
            } else {
                Text("Les serveurs MCP natifs de \(harness.title) restent disponibles selon ses permissions.")
                    .font(.system(size: 11)).foregroundStyle(Palette.muted)
            }
        }
    }

    private var executionFields: some View {
        VStack(alignment: .leading, spacing: 13) {
            SectionCaption(text: "Dossier de travail")
            HStack {
                TextField("Dossier", text: $options.directory)
                Button("Choisir…") {
                    let panel = NSOpenPanel()
                    panel.canChooseDirectories = true
                    panel.canChooseFiles = false
                    if panel.runModal() == .OK, let url = panel.url { options.directory = url.path }
                }
            }
            SectionCaption(text: "Arguments JSON")
            TextEditor(text: $options.args)
                .font(.system(size: 12, design: .monospaced)).scrollContentBackground(.hidden)
                .padding(6).frame(height: 84).background(Palette.background, in: RoundedRectangle(cornerRadius: 7))
                .accessibilityLabel("Arguments JSON")
            HStack(spacing: 12) {
                limit("Budget de sortie", placeholder: "Jetons", $options.budget)
                limit("Concurrence", placeholder: "Agents simultanés", $options.concurrency)
                limit("Délai maximal", placeholder: "Millisecondes", $options.timeoutMs)
            }
            if resume?.status == "unconfirmed" {
                Toggle("J’ai vérifié les effets du dernier arrêt", isOn: $acknowledge)
            }
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let error {
                Label(error, systemImage: "exclamationmark.circle")
                    .font(.system(size: 12)).foregroundStyle(Palette.amber).textSelection(.enabled)
            }
            HStack {
                Label(launchSummary, systemImage: options.harness == .fake ? "play.circle" : "cpu")
                    .font(.system(size: 11)).foregroundStyle(Palette.muted).lineLimit(1)
                Spacer()
                Button("Annuler") { dismiss() }.keyboardShortcut(.cancelAction)
                if !configureOnly, resume == nil, options.harness != .fake {
                    Button("Simuler") { submit(simulateOnly: true) }
                        .feedbackTarget("workflow.setup.simulate")
                }
                Button(actionTitle) { submit() }
                    .keyboardShortcut(.defaultAction)
                    .feedbackTarget("workflow.setup.submit")
                    .disabled(resume?.status == "unconfirmed" && !acknowledge)
            }
        }
        .padding(13)
        .background(Palette.sidebar)
    }

    private var actionTitle: String {
        if configureOnly { return "Enregistrer" }
        if resume != nil { return "Reprendre" }
        return options.harness == .fake ? "Simuler" : "Lancer"
    }

    private var launchSummary: String {
        let model = options.activeRules[options.harness]?.effectiveModel.map { " · " + $0 } ?? ""
        return "Au lancement · " + options.harness.title + model
    }

    private func submit(simulateOnly: Bool = false) {
        do {
            if configureOnly {
                try studio.rememberLaunch(options)
                dismiss()
            } else {
                try studio.launch(options, acknowledgeUnconfirmed: acknowledge, simulateOnly: simulateOnly)
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func modelCount(for harness: Harness) -> String {
        guard let rule = options.rules[harness] else { return "Désactivé" }
        switch rule.models.count {
        case 0: return "Choisir un modèle"
        case 1: return "1 modèle"
        default: return "\(rule.models.count) modèles"
        }
    }

    private func limit(_ title: String, placeholder: String, _ value: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            SectionCaption(text: title)
            TextField(placeholder, text: value).accessibilityLabel(title)
        }
    }

    private func binding<Value>(_ harness: Harness, _ field: WritableKeyPath<WorkflowHarness, Value>) -> Binding<Value> {
        Binding(
            get: { (options.rules[harness] ?? WorkflowHarness())[keyPath: field] },
            set: { value in update(harness) { $0[keyPath: field] = value } }
        )
    }

    private func update(_ harness: Harness, _ change: (inout WorkflowHarness) -> Void) {
        if options.rules[harness] == nil { options.setEnabled(true, for: harness) }
        guard var rule = options.rules[harness] else { return }
        change(&rule)
        options.rules[harness] = rule
    }
}
