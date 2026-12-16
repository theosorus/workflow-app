import SwiftUI

struct AgentInspector: View {
    let studio: Studio
    let node: GraphNode
    private let parameters: AgentParameters?
    @State private var advanced: Bool

    init(studio: Studio, node: GraphNode) {
        self.studio = studio
        self.node = node
        parameters = node.agent.map { AgentParameters(source: studio.source, agent: $0) }
        _advanced = State(initialValue: studio.agentDrafts[node.id]?.rawOptions != nil)
    }

    private var draft: AgentDraft { studio.agentDrafts[node.id] ?? AgentDraft() }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    identity
                    if let agent = node.agent, let parameters {
                        if parameters.available && !advanced { parameter(.label, in: parameters) }
                        promptEditor(agent)
                        if agent.options != nil { optionsEditor(parameters) }
                    } else {
                        Text(node.detail ?? explanation)
                            .lineSpacing(3)
                            .foregroundStyle(Palette.muted)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .disabled(studio.analyzing)
            }
            Divider().overlay(Palette.line)
            actions
        }
        .frame(maxHeight: .infinity)
        .font(.system(size: 13))
    }

    private var identity: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: node.icon).foregroundStyle(node.tint)
                .font(.system(size: 15, weight: .semibold))
                .frame(width: 36, height: 36)
                .background(node.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(node.title).font(.system(size: 15, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    Text("Ligne \(node.line)").foregroundStyle(Palette.muted)
                    if !draft.isEmpty {
                        Text("Modifié").foregroundStyle(Palette.amber)
                    }
                }
                .font(.system(size: 11, weight: .medium))
            }
        }
    }

    private var explanation: String {
        switch node.kind {
        case .phase: return "Cette phase regroupe les appels qui suivent dans le journal d’exécution."
        case .parallel: return "Les branches s’exécutent en parallèle. La suite attend leur fin."
        case .pipeline: return "Chaque entrée avance dans ses étapes indépendamment des autres."
        case .condition: return "La condition du script détermine quelle branche sera exécutée."
        case .loop: return "Le script détermine combien de fois répéter ces étapes."
        case .function: return "La fonction s’exécute à chaque appel depuis le script."
        case .workflow: return "Le script lance un workflow imbriqué à cet endroit."
        case .lane: return "Cette branche regroupe les étapes d’un même chemin."
        case .agent: return "Cet appel est défini dans le script."
        }
    }

    private var actions: some View {
        let count = studio.agentDrafts.count
        return VStack(alignment: .leading, spacing: 9) {
            if count > 0 {
                HStack {
                    Text(count == 1 ? "1 agent modifié" : "\(count) agents modifiés")
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(Palette.amber)
                    Spacer()
                    if !draft.isEmpty {
                        Button("Rétablir cet agent") {
                            studio.changeAgent(node.id) { $0 = AgentDraft() }
                            advanced = false
                        }
                        .font(.system(size: 11)).buttonStyle(.plain).foregroundStyle(Palette.muted)
                        .feedbackTarget("agent.reset")
                    }
                }
            }
            HStack(spacing: 8) {
                Button {
                    studio.revealAgentSource(line: node.line)
                } label: { Label("Voir la ligne", systemImage: "chevron.left.forwardslash.chevron.right") }
                    .buttonStyle(StudioButton())
                    .help("Ouvrir le script à la ligne \(node.line)")
                    .feedbackTarget("agent.reveal")
                Spacer(minLength: 0)
                if node.agent != nil || count > 0 {
                    Button { studio.applyAgentDrafts() } label: {
                        Label(count > 1 ? "Tout appliquer" : "Appliquer", systemImage: "checkmark")
                    }
                    .buttonStyle(StudioButton(prominent: count > 0))
                    .help("Reporter les modifications dans le script sans écrire le fichier")
                    .feedbackTarget("agent.apply")
                    .disabled(studio.analyzing || count == 0)
                }
            }
        }
        .padding(12)
        .background(Palette.panel)
    }

    @ViewBuilder
    private func promptEditor(_ agent: AgentSource) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            SectionCaption(text: "Consigne")
            if let span = agent.prompt {
                if let original = span.text {
                    let prompt = Binding(get: { draft.prompt ?? original }, set: { text in
                        studio.changeAgent(node.id) { $0.prompt = text.utf8.elementsEqual(original.utf8) ? nil : text }
                    })
                    editor(prompt, label: "Consigne de l’agent", height: 100)
                        .feedbackTarget("agent.prompt")
                } else {
                    MonospaceBlock(text: span.contents(in: studio.source))
                    Text("Cette consigne dépend des entrées du script. Utilise « Voir la ligne » pour la modifier.")
                        .font(.system(size: 12)).foregroundStyle(Palette.muted)
                }
            } else {
                Text("Le script calcule les arguments.").font(.system(size: 12)).foregroundStyle(Palette.muted)
            }
        }
    }

    @ViewBuilder
    private func optionsEditor(_ parameters: AgentParameters) -> some View {
        if parameters.available {
            Picker("Édition des options", selection: $advanced) {
                Text("Paramètres").tag(false)
                Text("JavaScript").tag(true)
            }
            .pickerStyle(.segmented).labelsHidden()
            .disabled(draft.rawOptions != nil)
            .feedbackTarget("agent.mode")
        }
        if advanced || !parameters.available {
            if !parameters.available {
                SectionCaption(text: "Options JavaScript")
                Text("Le script définit ces options à l’exécution.")
                    .font(.system(size: 12)).foregroundStyle(Palette.muted)
            }
            switch Result(catching: { try parameters.options(changes: draft.fields) }) {
            case let .success(generated):
                let raw = Binding(get: { draft.rawOptions ?? generated }, set: { value in
                    studio.changeAgent(node.id) { $0.rawOptions = value.utf8.elementsEqual(generated.utf8) ? nil : value }
                })
                editor(raw, label: "Options JavaScript de l’agent", height: 158)
                if draft.rawOptions != nil && parameters.available {
                    Text("Applique les options JavaScript pour mettre à jour les champs.")
                        .font(.system(size: 12)).foregroundStyle(Palette.muted)
                    Button("Annuler les changements JavaScript") {
                        studio.changeAgent(node.id) { $0.rawOptions = nil }
                        advanced = false
                    }
                    .buttonStyle(.plain).foregroundStyle(Palette.accent).font(.system(size: 12))
                }
            case let .failure(error):
                Text(error.localizedDescription).foregroundStyle(Palette.amber)
            }
        } else {
            form(parameters)
        }
    }

    @ViewBuilder
    private func form(_ parameters: AgentParameters) -> some View {
        HStack {
            SectionCaption(text: "Harnais")
            Spacer(minLength: 0)
            if parameters.canEdit(.executor) {
                let harness = value(.executor, in: parameters)
                let allowed = HarnessProfiles.supported.filter { !studio.availableModels(for: $0).isEmpty }
                let defaultLabel = parameters.computedExecutor ? "Expression du script" : "\(defaultHarness.title) · par défaut"
                if allowed.isEmpty && harness.wrappedValue.isEmpty {
                    Text(defaultLabel).foregroundStyle(Palette.muted)
                } else {
                    Picker("Harnais", selection: harness) {
                        Text(defaultLabel).tag("")
                        ForEach(allowed) { Text($0.title).tag($0.rawValue) }
                        if !harness.wrappedValue.isEmpty, !allowed.contains(where: { $0.rawValue == harness.wrappedValue }) {
                            Text((Harness(rawValue: harness.wrappedValue)?.title ?? harness.wrappedValue) + " · hors sélection").tag(harness.wrappedValue)
                        }
                    }.labelsHidden()
                }
            } else {
                Text("Selon le script").foregroundStyle(Palette.muted)
                    .help("Modifie les options JavaScript pour changer le harnais.")
            }
        }
        if parameters.canEdit(.model) {
            modelPicker(parameters)
        }
        DisclosureGroup("Permissions et outils") {
            VStack(alignment: .leading, spacing: 9) {
                if parameters.canEdit(.mode) {
                    Picker("Mode", selection: value(.mode, in: parameters)) {
                        Text("Par défaut").tag("")
                        Text("Lecture seule").tag("read-only")
                        Text("Écriture").tag("write")
                    }
                }
                parameter(.allow, in: parameters)
                parameter(.deny, in: parameters)
                parameter(.mcpNames, in: parameters)
                Text("Sépare les noms par des virgules. [] sélectionne zéro élément. Un champ vide utilise le profil.")
                    .font(.system(size: 10)).foregroundStyle(Palette.muted)
            }.padding(.top, 6)
        }
        DisclosureGroup("Skills et schéma") {
            VStack(alignment: .leading, spacing: 9) {
                parameter(.skillNames, in: parameters)
                parameter(.agentType, in: parameters)
                parameter(.effort, in: parameters)
                if parameters.canEdit(.isolation) {
                    Picker("Isolation", selection: value(.isolation, in: parameters)) {
                        Text("Dossier courant").tag("")
                        Text("Worktree Git").tag("worktree")
                    }
                }
                if parameters.canEdit(.schema) {
                    SectionCaption(text: AgentField.schema.title)
                    editor(value(.schema, in: parameters), label: AgentField.schema.title, height: 88)
                }
            }.padding(.top, 6)
        }
    }

    private var defaultHarness: Harness { studio.selectedFile?.launch?.harness ?? .fake }

    private func modelPicker(_ parameters: AgentParameters) -> some View {
        let model = value(.model, in: parameters)
        let harness = parameters.resolvedHarness(inheriting: defaultHarness, edit: draft.fields[.executor])
        let models = harness.map { studio.availableModels(for: $0) } ?? []
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                SectionCaption(text: "Modèle")
                Spacer(minLength: 4)
                Button {
                    studio.showWorkflowSettings()
                } label: { Image(systemName: "slider.horizontal.3") }
                    .buttonStyle(.plain)
                    .foregroundStyle(Palette.muted)
                    .help("Configurer les modèles autorisés pour ce workflow")
                    .accessibilityLabel("Configurer les modèles du workflow")
            }
            let defaultLabel = parameters.computedModel ? "Expression du script" : defaultModelLabel(for: harness)
            if models.isEmpty && model.wrappedValue.isEmpty {
                Text(defaultLabel).foregroundStyle(Palette.muted)
            } else {
                Picker("Modèle", selection: model) {
                    Text(defaultLabel).tag("")
                    ForEach(models, id: \.self) { Text($0).tag($0) }
                    if !model.wrappedValue.isEmpty, !models.contains(model.wrappedValue) {
                        Text(model.wrappedValue + (harness == nil ? "" : " · hors sélection")).tag(model.wrappedValue)
                    }
                }
                .labelsHidden()
            }
        }
    }

    private func defaultModelLabel(for harness: Harness?) -> String {
        guard let selected = harness else { return "Selon le harnais" }
        if let name = studio.selectedFile?.launch?.rules[selected]?.effectiveModel { return "\(name) · par défaut" }
        return selected == .fake ? "Simulation" : "Modèle par défaut"
    }

    @ViewBuilder
    private func parameter(_ field: AgentField, in parameters: AgentParameters) -> some View {
        if parameters.canEdit(field) {
            VStack(alignment: .leading, spacing: 5) {
                SectionCaption(text: field.title)
                let hasExpression = parameters.isExpression(field)
                let placeholder = hasExpression ? "Expression JavaScript" : field.isList ? "Selon le profil" : "Par défaut"
                TextField(placeholder, text: value(field, in: parameters))
                    .font(.system(size: 11, design: .monospaced))
                    .accessibilityLabel(field.title)
            }
        }
    }

    private func value(_ field: AgentField, in parameters: AgentParameters) -> Binding<String> {
        Binding(get: { draft.fields[field] ?? parameters.text(for: field) }, set: { text in
            studio.changeAgent(node.id) { edit in
                edit.fields[field] = text == parameters.text(for: field) ? nil : text
            }
        })
    }

    private func editor(_ text: Binding<String>, label: String, height: CGFloat) -> some View {
        TextEditor(text: text)
            .font(.system(size: 12, design: .monospaced))
            .scrollContentBackground(.hidden)
            .padding(7)
            .frame(height: height)
            .background(Palette.background, in: RoundedRectangle(cornerRadius: 7))
            .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(Palette.line).allowsHitTesting(false) }
            .accessibilityLabel(label)
    }
}
