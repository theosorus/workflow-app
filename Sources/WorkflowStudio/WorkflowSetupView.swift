import SwiftUI

struct LaunchSheet: View {
    let studio: Studio
    let file: WorkflowFile
    let resume: HistoryRun?
    let configureOnly: Bool

    @Environment(\.dismiss) private var dismiss
    @State private var options: LaunchOptions
    @State private var arguments: WorkflowArguments
    @State private var timeout: WorkflowTimeout
    @State private var jsonNavigation = 0
    @State private var pane: Pane
    @State private var selected: Harness
    @State private var rejection: (values: Fields, error: Error)?
    @State private var acknowledge = false
    @State private var trustReadOnly: Bool
    @State private var connectionsOpen = false
    @State private var searchRequest = 0
    @FocusState private var focus: LaunchIssue.Field?

    private struct Fields: Equatable {
        let options: LaunchOptions
        let arguments: WorkflowArguments
        let timeout: WorkflowTimeout
        let profileRevision: String
    }

    private var fields: Fields {
        Fields(options: options, arguments: arguments, timeout: timeout, profileRevision: studio.profiles.revision)
    }

    private var issue: LaunchIssue? { rejection?.error as? LaunchIssue }

    private enum Pane: String, CaseIterable {
        case run, models, resources

        var title: String {
            let key = switch self {
            case .run: "Exécution"
            case .models: "Modèles"
            case .resources: "Permissions"
            }
            return AppLocalization.text(key)
        }
    }

    init(studio: Studio, file: WorkflowFile, resume: HistoryRun? = nil, configureOnly: Bool = false) {
        self.studio = studio
        self.file = file
        self.resume = resume
        self.configureOnly = configureOnly
        let saved = resume.flatMap { studio.library.previousRuns?[$0.id]?.options }
            ?? file.launch ?? LaunchOptions(directory: file.url.deletingLastPathComponent().path)
        var options = saved.migrated(using: studio.profiles)
        // An agent may have been given to another harness since the run being resumed.
        if resume != nil, options.harness.isReal, let graph = studio.graph { options.adopt(graph, profiles: studio.profiles) }
        _options = State(initialValue: options)
        _arguments = State(initialValue: WorkflowArguments(inputs: studio.graph?.inputs, json: options.args))
        _timeout = State(initialValue: WorkflowTimeout(milliseconds: options.timeoutMs))
        let preferred = studio.graph?.flattened.compactMap { $0.agent?.executor.flatMap(Harness.init(rawValue:)) }
            .first(where: { $0 != .fake })
            ?? HarnessProfiles.supported.first(where: { options.rules[$0] != nil })
            ?? .claude
        _trustReadOnly = State(initialValue: studio.resumesFailedAgents)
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
        .environment(\.locale, AppLocalization.locale)
        .sheet(isPresented: $connectionsOpen) {
            RuntimeSheet(studio: studio, initialHarness: selected,
                         initialConnection: ConnectionSelection(providerID: options.rules[selected]?.providerID))
        }
        .onChange(of: fields) { _, current in
            // AppKit can submit a field before SwiftUI delivers its last change.
            // Keep the error until the user actually changes the rejected values.
            if let rejection, rejection.values != current { self.rejection = nil }
        }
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
                Text(AppLocalization.text("Journal · {id}", params: ["id": resume.runId]))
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
                        .studioTab(selected: pane == page)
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
        if configureOnly { return AppLocalization.text("Réglages du workflow") }
        if resume != nil { return AppLocalization.text(simulated ? "Reprendre la simulation" : "Reprendre l’exécution") }
        return AppLocalization.text("Lancer le workflow")
    }

    private var simulated: Bool { options.harness == .fake }
    private var launchTint: Color { options.harness.tint }
    /// What the script will really start, not only the default harness.
    private var launchHarnesses: [Harness] {
        guard !simulated else { return [] }
        let agents = studio.graph?.flattened.compactMap { node in
            node.visibleHarness(inheriting: options.harness, source: studio.graph?.source)
        } ?? []
        let used = Set(agents)
        return used.isEmpty ? [options.harness] : HarnessProfiles.supported.filter(used.contains)
    }

    /// Harnesses named by the script while the launch is still simulated.
    private var requestedHarnesses: [Harness] {
        guard simulated, resume == nil, !configureOnly else { return [] }
        let named = Set((studio.graph?.flattened ?? []).compactMap { $0.visibleHarness(inheriting: .fake, source: studio.graph?.source) })
        return HarnessProfiles.supported.filter(named.contains)
    }

    private var launchSummary: String {
        if launchHarnesses.count > 1 { return launchHarnesses.map(\.title).joined(separator: ", ") }
        let model = options.activeRules[options.harness]?.effectiveModel.map { " · " + $0 } ?? ""
        return options.harness.title + model
    }

    private var modeDescription: String {
        if resume != nil {
            return AppLocalization.text(simulated
                ? "Les réponses encore valides seront réutilisées, sans appel à un fournisseur."
                : "Les réponses encore valides sont réutilisées. Les autres agents repartent et consomment des crédits.")
        }
        if simulated { return AppLocalization.text("Les agents répondent avec des données fictives, sans appel à un fournisseur.") }
        if launchHarnesses.count > 1 { return AppLocalization.text("Chaque agent consomme sur le compte de son harnais.") }
        let providerID = options.rules[options.harness]?.providerID
        let titles = studio.profiles[options.harness].connectionTitles(for: options.harness)
        let connection = providerID.flatMap { titles[$0] }
            ?? (providerID == nil ? AppLocalization.text("Session locale") : AppLocalization.text("Connexion retirée"))
        return AppLocalization.text("launch.creditDescription", params: ["connection": connection])
    }

    private var modeCard: some View {
        HStack(spacing: 12) {
            let shown = simulated ? requestedHarnesses : launchHarnesses
            if shown.count > 1 { HarnessStack(harnesses: shown, size: 34) }
            else { HarnessLogo(harness: shown.first ?? options.harness, size: 26).frame(width: 36, height: 36) }
            VStack(alignment: .leading, spacing: 4) {
                Text(simulated ? AppLocalization.text("Simulation")
                     : AppLocalization.text("launch.realWithSummary", params: ["summary": launchSummary]))
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1).truncationMode(.middle).help(launchSummary)
                Text(modeDescription)
                    .font(.system(size: 12)).foregroundStyle(Palette.muted)
                    .lineLimit(2).help(modeDescription)
            }
            Spacer(minLength: 0)
            if !requestedHarnesses.isEmpty, let graph = studio.graph {
                Button("Passer en réel") { options.adopt(graph, profiles: studio.profiles) }
                    .buttonStyle(StudioButton(prominent: true)).fixedSize()
                    .help(AppLocalization.text("launch.agentsWith", params: ["harnesses": requestedHarnesses.map(\.title).joined(separator: ", ")]))
                    .feedbackTarget("workflow.setup.real")
            } else if resume == nil || !simulated {
                Button(AppLocalization.text(simulated ? "Choisir un modèle" : "Voir les modèles")) {
                    if !simulated { selected = options.harness }
                    pane = .models
                }
                .buttonStyle(StudioButton())
                .fixedSize()
                .feedbackTarget("workflow.setup.choose-model")
            }
        }
        .padding(12)
        .studioCard(brand: simulated || launchHarnesses.count > 1 ? nil : launchTint)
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
                            .localizedAccessibilityLabel("Dossier de travail").help(options.workingDirectory)
                            .feedbackTarget("workflow.setup.directory")
                    }
                    .padding(.horizontal, 10).frame(height: 34)
                    .background(fieldBackground(.directory))
                    if !recentDirectories.isEmpty {
                        Menu {
                            ForEach(recentDirectories, id: \.self) { path in
                                Button(NSString(string: path).abbreviatingWithTildeInPath) { options.directory = path }
                            }
                        } label: { Text("Récents") }
                        .menuStyle(.borderlessButton).fixedSize().localizedAccessibilityLabel("Dossiers récents")
                    }
                    Button("Choisir…", action: chooseDirectory)
                        .buttonStyle(StudioButton()).localizedAccessibilityLabel("Choisir le dossier de travail")
                        .feedbackTarget("workflow.setup.browse")
                }
            }
            if resume != nil, !simulated {
                Toggle(isOn: $trustReadOnly) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Garder les réponses des agents en lecture seule").fontWeight(.medium)
                        Text("Les harnais ne garantissent pas la lecture seule : un hook ou une extension a pu écrire. Décoche si tes agents en dépendent.")
                            .font(.system(size: 11)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .feedbackTarget("workflow.setup.trust")
            }
            WorkflowArgumentFields(arguments: $arguments, focus: $focus, jsonNavigation: jsonNavigation, fieldBackground: fieldBackground)
            HStack(spacing: 14) {
                limit("Budget de sortie", field: .budget, placeholder: "Illimité", unit: "jetons", $options.budget)
                limit("Agents simultanés", field: .concurrency, placeholder: "Auto", unit: "agents", $options.concurrency)
                limit("Délai maximal", field: .timeoutMs, placeholder: "Par défaut", unit: timeout.unit.name, $timeout.amount)
            }
            Text("Le budget est vérifié avant de lancer chaque agent. Les agents déjà en cours peuvent le dépasser.")
                .font(.system(size: 11)).foregroundStyle(Palette.muted)
        }
    }

    private func limit(_ title: String, field: LaunchIssue.Field, placeholder: String,
                       unit: String, _ value: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(AppLocalization.viewText(title)).fontWeight(.semibold)
            HStack(spacing: 6) {
                TextField(AppLocalization.viewText(placeholder), text: value)
                    .textFieldStyle(.plain).monospacedDigit()
                    .focused($focus, equals: field)
                    .accessibilityLabel(field == .concurrency ? AppLocalization.text("Nombre d’agents simultanés")
                                        : AppLocalization.text("launch.limitAccessibility", params: [
                                            "title": AppLocalization.viewText(title),
                                            "unit": AppLocalization.viewText(unit),
                                        ]))
                    .feedbackTarget("workflow.setup.\(field)")
                if field == .timeoutMs {
                    HStack(spacing: 2) {
                        ForEach(WorkflowTimeout.Unit.allCases, id: \.self) { choice in
                            StudioKeyButton { timeout.unit = choice } label: {
                                Text(choice.rawValue).font(.system(size: 11, weight: .medium))
                                    .frame(width: 32, height: 26)
                            }
                            .studioTab(selected: timeout.unit == choice)
                            .accessibilityLabel(AppLocalization.text("launch.timeoutUnitAccessibility", params: ["unit": choice.name]))
                            .help(AppLocalization.text("launch.timeoutUnitHelp", params: ["unit": choice.name]))
                            .feedbackTarget("workflow.setup.unit." + choice.rawValue)
                        }
                    }
                    .fixedSize()
                } else {
                    Text(AppLocalization.viewText(unit)).font(.system(size: 11)).foregroundStyle(Palette.muted).fixedSize()
                }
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

    private var recentDirectories: [String] {
        Array(studio.recentProjects.filter { $0 != options.workingDirectory }.prefix(6))
    }

    private func chooseDirectory() {
        let panel = NSOpenPanel()
        panel.title = AppLocalization.text("Choisir le dossier de travail")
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
                        HStack(spacing: 8) {
                            HarnessLogo(harness: harness, size: 24)
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 5) {
                                    Text(harness.title).fontWeight(.semibold).foregroundStyle(Palette.ink)
                                    if options.harness == harness {
                                        Image(systemName: "play.fill").font(.system(size: 9))
                                            .foregroundStyle(harness.tint)
                                            .localizedAccessibilityLabel("Au lancement")
                                    }
                                }
                                Text(modelCount(for: harness)).font(.system(size: 11)).foregroundStyle(Palette.muted)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: options.rules[harness] == nil ? "circle" : "checkmark.circle.fill")
                                .foregroundStyle(options.rules[harness] == nil ? Palette.muted : Palette.mint)
                                .accessibilityHidden(true)
                        }
                        .padding(8).frame(maxWidth: .infinity, alignment: .leading)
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
                    Text(AppLocalization.text(simulated ? "Les agents renvoient des réponses fictives." : "Tes modèles autorisés sont conservés."))
                        .font(.system(size: 11)).foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(14).frame(width: 196)
            .background(Palette.window)
            Divider().overlay(Palette.line)
            Group {
                if pane == .models {
                    harnessDetail(selected)
                } else if options.rules[selected] != nil {
                    ScrollView { resources(selected).padding(16) }
                } else {
                    VStack(spacing: 4) {
                        EmptyPanel(icon: "lock.shield", title: AppLocalization.text("launch.harnessDisabledTitle", params: ["harness": selected.title]),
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
                HarnessLogo(harness: harness, size: 24)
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
                            .help(AppLocalization.text("launch.disableHarnessHelp", params: ["harness": harness.title]))
                            .feedbackTarget("workflow.disable.\(harness.rawValue)")
                    }
                } else {
                    Toggle("Autoriser dans ce workflow", isOn: Binding(
                        get: { options.rules[harness] != nil },
                        set: { options.setEnabled($0, for: harness) }
                    ))
                    .toggleStyle(.switch).controlSize(.small)
                    .studioControlLabel(AppLocalization.text("launch.allowHarnessInWorkflow", params: ["harness": harness.title]))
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
                    if !active { useAtLaunch(harness) }
                }
                .frame(minHeight: 32)
            } else {
                HStack(spacing: 10) {
                    Text(rule.automatic
                         ? AppLocalization.text("launch.automaticModelDescription", params: ["harness": harness.title])
                         : AppLocalization.text("Cette connexion demande un modèle. Coche celui à utiliser au lancement."))
                        .foregroundStyle(active && !rule.automatic ? Palette.amber : Palette.muted)
                        .font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    if !active, rule.automatic, options.rules[harness] != nil { useAtLaunch(harness) }
                }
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

    private func useAtLaunch(_ harness: Harness) -> some View {
        Button(AppLocalization.text("launch.useAtLaunch", params: ["harness": harness.title])) { options.harness = harness }
            .buttonStyle(StudioButton()).fixedSize()
            .feedbackTarget("workflow.default.\(harness.rawValue)")
    }

    private func modelCount(for harness: Harness) -> String {
        guard let rule = options.rules[harness] else { return AppLocalization.text("Désactivé") }
        switch rule.models.count {
        case 0: return AppLocalization.text(rule.automatic ? "Modèle par défaut" : "Choisir un modèle")
        default: return AppLocalization.plural("launch.modelCount", count: rule.models.count)
        }
    }

    private func resources(_ harness: Harness) -> some View {
        let rule = options.rules[harness] ?? options.initialRule
        let profile = studio.profiles[harness]
        let missingSkills = rule.skills.subtracting(profile.skills.map(\.id))
        let missingServers = rule.mcpServers?.subtracting(profile.mcpServers.map(\.id)) ?? []
        return VStack(alignment: .leading, spacing: 12) {
            Text(AppLocalization.text("launch.permissionsFor", params: ["harness": harness.title])).font(.system(size: 16, weight: .semibold))
            Picker("Accès au projet", selection: binding(harness, \.permissions)) {
                ForEach(ProfilePermissionMode.allCases) { Text($0.title).tag($0) }
            }
            if rule.permissions == .readOnly {
                Text(AppLocalization.text("launch.readOnlyActivity", params: ["harness": harness.title]))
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
                Text(AppLocalization.text("launch.nativeMCPAvailable", params: ["harness": harness.title]))
                    .font(.system(size: 11)).foregroundStyle(Palette.muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func toolInput(_ title: String, text: Binding<String>) -> some View {
        HStack(spacing: 8) {
            Text(AppLocalization.viewText(title)).frame(width: 106, alignment: .leading)
            TextField("Noms séparés par des virgules", text: text)
                .accessibilityLabel(AppLocalization.viewText(title))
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
            } else if let failure = rejection?.error.localizedDescription {
                Label(failure, systemImage: "exclamationmark.circle")
                    .font(.system(size: 12)).foregroundStyle(Palette.rose)
                    .lineLimit(3).textSelection(.enabled).help(failure)
            } else if let warning = options.routingWarning(in: studio.graph) ?? options.isolationWarning(in: studio.graph) {
                problem(warning, warning: true)
            }
            if resume?.status == "unconfirmed" {
                Toggle("J’ai vérifié les effets du dernier arrêt avant de reprendre.", isOn: $acknowledge)
                    .foregroundStyle(Palette.amber)
                    .feedbackTarget("workflow.setup.acknowledge")
            }
            HStack(spacing: 9) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 7) {
                        if launchHarnesses.count > 1 { HarnessStack(harnesses: launchHarnesses, size: 22) }
                        else { HarnessLogo(harness: launchHarnesses.first ?? options.harness, size: 16) }
                        Text(launchSummary).foregroundStyle(Palette.ink)
                            .lineLimit(1).truncationMode(.middle).help(launchSummary)
                    }
                    .font(.system(size: 12, weight: .medium))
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
                        .feedbackTarget("workflow.setup.simulate")
                        .disabled(studio.fileIssue != nil)
                        .localizedHelp("Tester une fois sans appel à un fournisseur et conserver le modèle par défaut")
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
        if configureOnly { return AppLocalization.text("Enregistrer") }
        if resume != nil { return AppLocalization.text("Reprendre") }
        return AppLocalization.text(simulated ? "Simuler" : "Lancer")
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
        case .directory: AppLocalization.text("Choisir un dossier…")
        case .connection: AppLocalization.text("Utiliser la session locale")
        case .models(.fake), .script: AppLocalization.text("Voir le script")
        case let .models(harness) where !simulated && options.rules[harness] == nil:
            AppLocalization.text("launch.authorizeHarness", params: ["harness": harness.title])
        case let .models(harness): AppLocalization.text(pane == .models && selected == harness ? "Rechercher" : "Voir les modèles")
        case let .resources(harness): pane == .resources && selected == harness ? nil : AppLocalization.text("Voir les permissions")
        default: AppLocalization.text("Corriger")
        }
    }

    private func recover(_ field: LaunchIssue.Field) {
        switch field {
        case .directory:
            chooseDirectory()
        case let .connection(harness):
            reveal(field)
            update(harness) { $0.selectProvider(nil) }
        case let .models(harness) where harness.isReal && !simulated && options.rules[harness] == nil:
            options.setEnabled(true, for: harness)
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
        case .args:
            pane = .run
            jsonNavigation += 1
        default:
            pane = .run
            Task { @MainActor in
                await Task.yield()
                focus = field
            }
        }
    }

    private func submit(simulateOnly: Bool = false) {
        rejection = nil
        var options = self.options
        options.args = arguments.json
        do {
            if let issue = arguments.issue { throw issue }
            options.timeoutMs = try timeout.milliseconds()
            if let issue = options.validationIssue(profiles: studio.profiles, simulateOnly: configureOnly || simulateOnly) {
                throw issue
            }
            if configureOnly {
                try studio.rememberLaunch(options)
                dismiss()
            } else {
                try studio.launch(options, acknowledgeUnconfirmed: acknowledge, trustReadOnly: trustReadOnly, simulateOnly: simulateOnly)
            }
        } catch {
            rejection = (fields, error)
            if let issue = error as? LaunchIssue { reveal(issue.field) }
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
