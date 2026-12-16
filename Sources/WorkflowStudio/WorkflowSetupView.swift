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
    @State private var issue: LaunchIssue?
    @State private var failure: String?
    @State private var acknowledge = false
    @State private var connectionsOpen = false
    @State private var searchRequest = 0
    @FocusState private var focus: LaunchIssue.Field?

    private enum Pane: String, CaseIterable {
        case run, models, resources

        var title: String {
            switch self {
            case .run: "Exécution"
            case .models: "Modèles"
            case .resources: "Permissions"
            }
        }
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
        let preferred = studio.graph?.flattened.compactMap { $0.agent?.executor.flatMap(Harness.init(rawValue:)) }
            .first(where: { $0 != .fake })
            ?? HarnessProfiles.supported.first(where: { options.rules[$0] != nil })
            ?? .claude
        _selected = State(initialValue: options.harness == .fake ? preferred : options.harness)
        _pane = State(initialValue: configureOnly ? .models : .run)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider().overlay(Palette.line)
            if pane == .run {
                ScrollView { executionFields.padding(.horizontal, 20).padding(.vertical, 14) }
            } else {
                policy
            }
            Divider().overlay(Palette.line)
            footer
        }
        .frame(width: 760, height: 530)
        .font(.system(size: 13))
        .foregroundStyle(Palette.ink)
        .background(Palette.panel)
        .sheet(isPresented: $connectionsOpen) { RuntimeSheet(studio: studio, initialHarness: selected) }
        .onChange(of: options) { clearErrors() }
        .onChange(of: studio.profiles.revision) { clearErrors() }
    }

    private var header: some View {
        HStack(spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text(sheetTitle)
                    .font(.system(size: 18, weight: .semibold))
                Text(file.title).font(.system(size: 12)).foregroundStyle(Palette.muted)
                    .lineLimit(1).help(file.title)
            }
            Spacer(minLength: 0)
            if let resume, simulated {
                Text("Journal · \(resume.runId)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Palette.muted).textSelection(.enabled)
            } else {
                HStack(spacing: 2) {
                    ForEach(Pane.allCases, id: \.self) { page in
                        Button { pane = page } label: {
                            Text(page.title)
                                .font(.system(size: 13, weight: pane == page ? .semibold : .medium))
                                .padding(.horizontal, 12).frame(height: 31)
                        }
                        .buttonStyle(StudioPlainButton(selected: pane == page))
                        .accessibilityAddTraits(pane == page ? .isSelected : [])
                        .feedbackTarget("workflow.setup.\(page.rawValue)")
                    }
                }
                .fixedSize()
                .padding(3).background(Palette.background, in: RoundedRectangle(cornerRadius: 10))
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 14)
        .background(Palette.sidebar)
    }

    private var sheetTitle: String {
        if configureOnly { return "Réglages du workflow" }
        if resume != nil { return simulated ? "Reprendre la simulation" : "Reprendre l’exécution" }
        return "Lancer le workflow"
    }

    private var simulated: Bool { options.harness == .fake }
    private var launchTint: Color { simulated ? Palette.sky : Palette.accent }
    private var launchIcon: String { simulated ? "play.circle" : "cpu" }
    private var launchSummary: String {
        let model = options.activeRules[options.harness]?.effectiveModel.map { " · " + $0 } ?? ""
        return options.harness.title + model
    }

    private var modeDescription: String {
        if resume != nil {
            return simulated
                ? "Les réponses encore valides seront réutilisées, sans appel à un fournisseur."
                : "Les réponses encore valides seront réutilisées. Les nouveaux appels peuvent consommer des crédits."
        }
        if simulated { return "Les agents répondent avec des données fictives, sans appel à un fournisseur." }
        let providerID = options.rules[options.harness]?.providerID
        let provider = studio.profiles[options.harness].providers.first { $0.id == providerID }
        let connection = provider.map { $0.name.isEmpty ? $0.identifier : $0.name }
            ?? (providerID == nil ? "Session locale" : "Connexion retirée")
        return "Cette exécution peut consommer des crédits · \(connection)"
    }

    private var modeCard: some View {
        HStack(spacing: 12) {
            Image(systemName: launchIcon)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(launchTint)
                .frame(width: 38, height: 38)
                .background(launchTint.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(simulated ? "Simulation" : "Exécution réelle · \(launchSummary)")
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1).truncationMode(.middle).help(launchSummary)
                Text(modeDescription)
                    .font(.system(size: 12)).foregroundStyle(Palette.muted)
                    .lineLimit(2).help(modeDescription)
            }
            Spacer(minLength: 0)
            if resume == nil || !simulated {
                Button(simulated ? "Choisir un modèle" : "Voir les modèles") {
                    if !simulated { selected = options.harness }
                    pane = .models
                }
                .buttonStyle(StudioButton())
                .fixedSize()
                .feedbackTarget("workflow.setup.choose-model")
            }
        }
        .padding(12)
        .background(launchTint.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(launchTint.opacity(0.23)).allowsHitTesting(false) }
    }

    private var usesLibraryDirectory: Bool {
        guard !configureOnly, !simulated, !options.directory.trimmed.isEmpty else { return false }
        let directory = URL(fileURLWithPath: options.workingDirectory, isDirectory: true).standardizedFileURL
        return directory.pathComponents.starts(with: studio.storage.standardizedFileURL.pathComponents)
    }

    private var executionFields: some View {
        VStack(alignment: .leading, spacing: 13) {
            modeCard
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text("Dossier de travail").fontWeight(.semibold)
                    Spacer()
                    let folder = file.url.deletingLastPathComponent()
                    if usesLibraryDirectory {
                        Label("Dossier de la bibliothèque. Pour un projet local, choisis son dossier.", systemImage: "info.circle")
                            .font(.system(size: 11)).foregroundStyle(Palette.amber)
                            .feedbackTarget("workflow.setup.library-hint")
                    } else if folder.standardizedFileURL.path == URL(fileURLWithPath: options.workingDirectory).standardizedFileURL.path {
                        Text("Dossier du script").font(.system(size: 11)).foregroundStyle(Palette.muted)
                    } else {
                        Button("Utiliser le dossier du script") { options.directory = folder.path }
                            .font(.system(size: 12, weight: .medium))
                            .buttonStyle(.plain).foregroundStyle(Palette.accent)
                            .help(folder.path)
                            .feedbackTarget("workflow.setup.reset-directory")
                    }
                }
                HStack(spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: "folder").foregroundStyle(Palette.sky).accessibilityHidden(true)
                        TextField("Chemin du dossier", text: $options.directory)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12, design: .monospaced))
                            .focused($focus, equals: .directory)
                            .truncationMode(.middle)
                            .accessibilityLabel("Dossier de travail").help(options.workingDirectory)
                            .feedbackTarget("workflow.setup.directory")
                    }
                    .padding(.horizontal, 10).frame(height: 34)
                    .background(fieldBackground(.directory))
                    Button("Choisir…", action: chooseDirectory)
                        .buttonStyle(StudioButton()).accessibilityLabel("Choisir le dossier de travail")
                        .feedbackTarget("workflow.setup.browse")
                }
            }
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text("Arguments JSON").fontWeight(.semibold)
                    Spacer()
                    Text("Le script les reçoit dans args.").font(.system(size: 11)).foregroundStyle(Palette.muted)
                }
                TextEditor(text: $options.args)
                    .font(.system(size: 12, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .focused($focus, equals: .args)
                    .padding(7).frame(height: 72)
                    .background(fieldBackground(.args))
                    .accessibilityLabel("Arguments JSON")
                    .feedbackTarget("workflow.setup.args")
            }
            HStack(spacing: 14) {
                limit("Budget de sortie", field: .budget, placeholder: "Illimité", unit: "jetons", $options.budget)
                limit("Agents simultanés", field: .concurrency, placeholder: "Auto", unit: "agents", $options.concurrency)
                limit("Délai maximal", field: .timeoutMs, placeholder: "Par défaut", unit: "ms", $options.timeoutMs)
            }
            Text("Le budget est vérifié avant de lancer chaque agent. Les agents déjà en cours peuvent le dépasser.")
                .font(.system(size: 11)).foregroundStyle(Palette.muted)
        }
    }

    private func limit(_ title: String, field: LaunchIssue.Field, placeholder: String,
                       unit: String, _ value: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).fontWeight(.semibold)
            HStack(spacing: 6) {
                TextField(placeholder, text: value)
                    .textFieldStyle(.plain).monospacedDigit()
                    .focused($focus, equals: field)
                    .accessibilityLabel(field == .timeoutMs ? "Délai maximal en millisecondes" : field == .concurrency ? "Nombre d’agents simultanés" : "Budget de sortie en jetons")
                    .feedbackTarget("workflow.setup.\(field)")
                Text(unit).font(.system(size: 11)).foregroundStyle(Palette.muted).fixedSize()
            }
            .padding(.horizontal, 10).frame(height: 34)
            .background(fieldBackground(field))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func fieldBackground(_ field: LaunchIssue.Field) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8)
        let color = issue?.field == field ? Palette.rose : focus == field ? Palette.accent : Palette.line
        return shape.fill(Palette.background).overlay { shape.strokeBorder(color) }.allowsHitTesting(false)
    }

    private func chooseDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.directoryURL = URL(fileURLWithPath: options.workingDirectory)
        if panel.runModal() == .OK, let url = panel.url { options.directory = url.path }
    }

    private var policy: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                SectionCaption(text: "Harnais").padding(.horizontal, 8).padding(.bottom, 4)
                ForEach(HarnessProfiles.supported) { harness in
                    Button { selected = harness } label: {
                        HStack(spacing: 9) {
                            Image(systemName: options.rules[harness] == nil ? "circle" : "checkmark.circle.fill")
                                .foregroundStyle(options.rules[harness] == nil ? Palette.muted : Palette.mint)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(harness.title).fontWeight(.semibold).foregroundStyle(Palette.ink)
                                Text(modelCount(for: harness)).font(.system(size: 11)).foregroundStyle(Palette.muted)
                            }
                            Spacer(minLength: 0)
                            if options.harness == harness {
                                Image(systemName: "play.fill").font(.system(size: 10))
                                    .accessibilityLabel("Au lancement")
                            }
                        }
                        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(StudioPlainButton(selected: selected == harness))
                    .accessibilityAddTraits(selected == harness ? .isSelected : [])
                    .feedbackTarget("workflow.harness.\(harness.rawValue)")
                }
                Spacer(minLength: 0)
                if pane == .models && resume == nil {
                    Divider().overlay(Palette.line).padding(.bottom, 6)
                    if simulated {
                        Label("Simulation active", systemImage: "play.circle")
                            .font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.sky)
                    } else {
                        Button("Utiliser la simulation") { options.harness = .fake }
                            .buttonStyle(StudioButton())
                            .feedbackTarget("workflow.default.fake")
                    }
                    Text(simulated ? "Les agents renvoient des réponses fictives." : "Tes modèles autorisés sont conservés.")
                        .font(.system(size: 11)).foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(14).frame(width: 196)
            .background(Palette.sidebar)
            Divider().overlay(Palette.line)
            Group {
                if pane == .models {
                    harnessDetail(selected)
                } else if options.rules[selected] != nil {
                    ScrollView { resources(selected).padding(16) }
                } else {
                    VStack(spacing: 4) {
                        EmptyPanel(icon: "lock.shield", title: "\(selected.title) est désactivé",
                                   message: "Autorise un modèle pour régler ses permissions dans ce workflow.")
                        Button("Voir les modèles") { pane = .models }.buttonStyle(StudioButton())
                    }
                }
            }
            .id(selected)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func harnessDetail(_ harness: Harness) -> some View {
        let rule = options.rules[harness] ?? options.initialRule
        let active = options.harness == harness
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 9) {
                Text(harness.title).font(.system(size: 16, weight: .semibold))
                if active {
                    Label("Au lancement", systemImage: "checkmark.circle.fill")
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(Palette.mint)
                }
                Spacer(minLength: 0)
                if active {
                    if resume == nil {
                        Button("Désactiver et simuler") { options.setEnabled(false, for: harness) }
                            .buttonStyle(StudioButton())
                            .help("Retirer les réglages de \(harness.title) pour ce workflow et passer en simulation")
                            .feedbackTarget("workflow.disable.\(harness.rawValue)")
                    }
                } else {
                    Toggle("Autoriser dans ce workflow", isOn: Binding(
                        get: { options.rules[harness] != nil },
                        set: { options.setEnabled($0, for: harness) }
                    ))
                    .toggleStyle(.switch).controlSize(.small)
                    .feedbackTarget("workflow.enable.\(harness.rawValue)")
                }
            }
            .frame(minHeight: 32)
            HStack(spacing: 10) {
                ConnectionPicker(profiles: studio.profiles, harness: harness, providerID: Binding(
                    get: { options.rules[harness]?.providerID },
                    set: { id in update(harness) { $0.selectProvider(id) } }
                ))
                Button("Gérer les connexions…") { connectionsOpen = true }
                    .buttonStyle(StudioButton()).fixedSize()
                    .feedbackTarget("workflow.setup.connections")
            }
            if !rule.models.isEmpty {
                HStack(spacing: 10) {
                    Picker("Modèle par défaut", selection: Binding(
                        get: { options.rules[harness]?.effectiveModel ?? "" },
                        set: { model in update(harness) { $0.defaultModel = model } }
                    )) {
                        ForEach(rule.models, id: \.self) { Text($0).tag($0) }
                    }
                    .lineLimit(1).truncationMode(.middle)
                    .help(rule.effectiveModel ?? "")
                    .feedbackTarget("workflow.policy.default-model")
                    if !active {
                        Button("Utiliser \(harness.title) au lancement") { options.harness = harness }
                            .buttonStyle(StudioButton()).fixedSize()
                            .feedbackTarget("workflow.default.\(harness.rawValue)")
                    }
                }
                .frame(minHeight: 32)
            } else {
                Text("Coche un modèle pour pouvoir l’utiliser au lancement.")
                    .foregroundStyle(active ? Palette.amber : Palette.muted)
                    .font(.system(size: 12))
                    .frame(minHeight: 32)
            }
            Divider().overlay(Palette.line)
            Text("Modèles disponibles").fontWeight(.semibold)
            ModelList(studio: studio, harness: harness, providerID: rule.providerID, selected: rule.models,
                      multiple: true, workflowDefault: rule.effectiveModel, searchRequest: searchRequest) { model in
                let selected = options.rules[harness]?.models.contains(model.id) == true
                update(harness) { $0.selectModel(model.id, selected: !selected) }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
    }

    private func modelCount(for harness: Harness) -> String {
        guard let rule = options.rules[harness] else { return "Désactivé" }
        switch rule.models.count {
        case 0: return "Choisir un modèle"
        case 1: return "1 modèle"
        default: return "\(rule.models.count) modèles"
        }
    }

    private func resources(_ harness: Harness) -> some View {
        let rule = options.rules[harness] ?? options.initialRule
        let profile = studio.profiles[harness]
        let missingSkills = rule.skills.subtracting(profile.skills.map(\.id))
        let missingServers = rule.mcpServers?.subtracting(profile.mcpServers.map(\.id)) ?? []
        return VStack(alignment: .leading, spacing: 12) {
            Text("Permissions de \(harness.title)").font(.system(size: 16, weight: .semibold))
            Picker("Accès au projet", selection: binding(harness, \.permissions)) {
                ForEach(ProfilePermissionMode.allCases) { Text($0.title).tag($0) }
            }
            if rule.permissions == .readOnly {
                Text("La lecture seule s’applique aussi aux agents définis dans le script. Les limites signalées par \(harness.title) figurent dans l’activité.")
                    .font(.system(size: 12)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            }
            Toggle("Restreindre les outils autorisés", isOn: Binding(
                get: { options.rules[harness]?.allowedTools != nil },
                set: { enabled in update(harness) { $0.allowedTools = enabled ? "" : nil } }
            ))
            if rule.allowedTools != nil {
                toolInput("Outils autorisés", text: Binding(
                    get: { options.rules[harness]?.allowedTools ?? "" },
                    set: { names in update(harness) { $0.allowedTools = names } }
                ))
                Text("Une liste vide retire les outils concernés.").font(.system(size: 11)).foregroundStyle(Palette.muted)
            }
            toolInput("Outils refusés", text: binding(harness, \.deniedTools))
            Text("Si un agent ne peut pas appliquer une permission, un avertissement apparaît dans Activité.")
                .font(.system(size: 11)).foregroundStyle(Palette.muted)
            Divider().overlay(Palette.line)
            HStack {
                Text("Skills et serveurs MCP").fontWeight(.semibold)
                Spacer()
                Button("Gérer les ressources…") { connectionsOpen = true }
                    .buttonStyle(StudioButton())
            }
            if !missingSkills.isEmpty || !missingServers.isEmpty {
                HStack {
                    Text("Certaines ressources sélectionnées ont été supprimées des connexions.")
                        .foregroundStyle(Palette.amber).font(.system(size: 12))
                    Button("Retirer les références") {
                        update(harness) { rule in
                            rule.skills.subtract(missingSkills)
                            rule.mcpServers?.subtract(missingServers)
                        }
                    }
                    .buttonStyle(StudioButton())
                    .feedbackTarget("workflow.resources.remove-missing")
                }
            }
            ForEach(profile.skills) { skill in
                Toggle(skill.name, isOn: Binding(
                    get: { options.rules[harness]?.skills.contains(skill.id) == true },
                    set: { enabled in update(harness) {
                        if enabled { $0.skills.insert(skill.id) } else { $0.skills.remove(skill.id) }
                    } }
                ))
            }
            Toggle("Choisir les serveurs MCP de ce workflow", isOn: Binding(
                get: { options.rules[harness]?.mcpServers != nil },
                set: { enabled in update(harness) { $0.mcpServers = enabled ? [] : nil } }
            ))
            if rule.mcpServers != nil {
                if profile.mcpServers.isEmpty {
                    Text("Ajoute des serveurs MCP dans Connexions pour les sélectionner ici.")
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
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func toolInput(_ title: String, text: Binding<String>) -> some View {
        HStack(spacing: 8) {
            Text(title).frame(width: 106, alignment: .leading)
            TextField("Noms séparés par des virgules", text: text)
                .accessibilityLabel(title)
                .font(.system(size: 12, design: .monospaced))
                .textFieldStyle(.plain)
                .padding(.horizontal, 10).frame(height: 32)
                .background(Palette.background, in: RoundedRectangle(cornerRadius: 8))
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 9) {
            if let fileIssue = studio.fileIssue, !configureOnly {
                Label(fileIssue.message(for: file), systemImage: "exclamationmark.triangle")
                    .font(.system(size: 12)).foregroundStyle(Palette.amber)
                    .fixedSize(horizontal: false, vertical: true)
                    .feedbackTarget("workflow.setup.disk-issue")
            } else if let issue {
                problem(issue)
            } else if let failure {
                Label(failure, systemImage: "exclamationmark.circle")
                    .font(.system(size: 12)).foregroundStyle(Palette.rose)
                    .lineLimit(3).textSelection(.enabled).help(failure)
            } else if let warning = options.routingWarning(in: studio.graph) {
                problem(warning, warning: true)
            }
            if resume?.status == "unconfirmed" {
                Toggle("J’ai vérifié les effets du dernier arrêt avant de reprendre.", isOn: $acknowledge)
                    .foregroundStyle(Palette.amber)
                    .feedbackTarget("workflow.setup.acknowledge")
            }
            HStack(spacing: 9) {
                VStack(alignment: .leading, spacing: 3) {
                    Label(launchSummary, systemImage: launchIcon)
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(launchTint)
                        .lineLimit(1).truncationMode(.middle).help(launchSummary)
                    if studio.dirty && !configureOnly {
                        Text("Les modifications du script seront enregistrées avant l’exécution.")
                            .font(.system(size: 11)).foregroundStyle(Palette.amber)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 8)
                Button("Annuler") { dismiss() }
                    .buttonStyle(StudioButton())
                    .keyboardShortcut(.cancelAction)
                    .feedbackTarget("workflow.setup.cancel")
                if !configureOnly, resume == nil, !simulated {
                    Button("Simuler") { submit(simulateOnly: true) }
                        .buttonStyle(StudioButton())
                        .disabled(studio.fileIssue != nil)
                        .feedbackTarget("workflow.setup.simulate")
                        .help("Tester une fois sans appel à un fournisseur et conserver le modèle par défaut")
                }
                Button { submit() } label: {
                    HStack(spacing: 7) {
                        Label(actionTitle, systemImage: configureOnly ? "checkmark" : resume != nil ? "arrow.clockwise" : "play.fill")
                        Text("⌘↩").font(.system(size: 11)).opacity(0.7).accessibilityHidden(true)
                    }
                }
                .buttonStyle(StudioButton(prominent: true))
                // Return in a search field or the JSON editor must never start a paid run.
                .keyboardShortcut(.return, modifiers: .command)
                .feedbackTarget("workflow.setup.submit")
                .disabled((resume?.status == "unconfirmed" && !acknowledge) || (!configureOnly && studio.fileIssue != nil))
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 13)
        .background(Palette.sidebar)
    }

    private var actionTitle: String {
        if configureOnly { return "Enregistrer" }
        if resume != nil { return "Reprendre" }
        return simulated ? "Simuler" : "Lancer"
    }

    private func problem(_ problem: LaunchIssue, warning: Bool = false) -> some View {
        HStack(spacing: 10) {
            Label(problem.message, systemImage: warning ? "exclamationmark.triangle" : "exclamationmark.circle")
                .font(.system(size: 12)).foregroundStyle(warning ? Palette.amber : Palette.rose)
                .lineLimit(2).textSelection(.enabled).help(problem.message)
            Spacer(minLength: 0)
            if let title = recoveryTitle(problem.field) {
                Button(title) { recover(problem.field) }
                    .buttonStyle(StudioButton()).fixedSize()
                    .feedbackTarget("workflow.setup.recover")
            }
        }
    }

    private func recoveryTitle(_ field: LaunchIssue.Field) -> String? {
        switch field {
        case .directory: "Choisir un dossier…"
        case .connection: "Utiliser la session locale"
        case .models(.fake), .script: "Voir le script"
        case let .models(harness): pane == .models && selected == harness ? "Rechercher" : "Voir les modèles"
        case let .resources(harness): pane == .resources && selected == harness ? nil : "Voir les permissions"
        default: "Corriger"
        }
    }

    private func recover(_ field: LaunchIssue.Field) {
        switch field {
        case .directory:
            chooseDirectory()
        case let .connection(harness):
            reveal(field)
            update(harness) { $0.selectProvider(nil) }
        case let .models(harness) where pane == .models && selected == harness:
            searchRequest += 1
        default:
            reveal(field)
        }
    }

    private func reveal(_ field: LaunchIssue.Field) {
        switch field {
        case .models(.fake), .script:
            studio.select(file)
            studio.showTab(.code)
            dismiss()
        case let .models(harness), let .connection(harness):
            selected = harness
            pane = .models
        case let .resources(harness):
            selected = harness
            pane = .resources
        default:
            pane = .run
            Task { @MainActor in
                await Task.yield()
                focus = field
            }
        }
    }

    private func clearErrors() {
        issue = nil
        failure = nil
    }

    private func submit(simulateOnly: Bool = false) {
        clearErrors()
        if let issue = options.validationIssue(profiles: studio.profiles, simulateOnly: configureOnly || simulateOnly) {
            self.issue = issue
            reveal(issue.field)
            return
        }
        do {
            if configureOnly {
                try studio.rememberLaunch(options)
                dismiss()
            } else {
                try studio.launch(options, acknowledgeUnconfirmed: acknowledge, simulateOnly: simulateOnly)
            }
        } catch let issue as LaunchIssue {
            self.issue = issue
        } catch {
            failure = error.localizedDescription
        }
    }

    private func binding<Value>(_ harness: Harness, _ field: WritableKeyPath<WorkflowHarness, Value>) -> Binding<Value> {
        Binding(
            get: { (options.rules[harness] ?? options.initialRule)[keyPath: field] },
            set: { value in update(harness) { $0[keyPath: field] = value } }
        )
    }

    private func update(_ harness: Harness, _ change: (inout WorkflowHarness) -> Void) {
        var rule = options.rules[harness] ?? options.initialRule
        change(&rule)
        options.rules[harness] = rule
    }
}
