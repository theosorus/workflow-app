import SwiftUI

struct AgentInspector: View {
    let studio: Studio
    let node: GraphNode
    private let parameters: AgentParameters?

    @State private var prompt: String
    @State private var options: String
    @State private var fields: [AgentField: String] = [:]
    @State private var advanced = false
    @State private var error: String?
    private let originalPrompt: String
    private let originalOptions: String

    init(studio: Studio, node: GraphNode) {
        self.studio = studio
        self.node = node
        let prompt = node.agent?.prompt?.text ?? ""
        let options = node.agent?.options?.contents(in: studio.source) ?? ""
        originalPrompt = prompt
        originalOptions = options
        _prompt = State(initialValue: prompt)
        _options = State(initialValue: options)
        parameters = node.agent.map { AgentParameters(source: studio.source, agent: $0) }
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .top, spacing: 9) {
                        Image(systemName: node.icon).foregroundStyle(node.tint)
                            .frame(width: 32, height: 32)
                            .background(node.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(node.title).font(.system(size: 15, weight: .semibold))
                            Text("Ligne \(node.line)").font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(Palette.muted)
                        }
                    }
                    if let agent = node.agent {
                        promptEditor(agent)
                        if let parameters, agent.options != nil {
                            if parameters.available {
                                Picker("Édition des options", selection: $advanced) {
                                    Text("Paramètres").tag(false)
                                    Text("JavaScript").tag(true)
                                }
                                .pickerStyle(.segmented).labelsHidden()
                            }
                            if advanced || !parameters.available {
                                SectionCaption(text: "Options JavaScript")
                                editor($options, label: "Options JavaScript de l’agent", height: 145)
                            } else {
                                form(parameters)
                            }
                        }
                    } else if let detail = node.detail {
                        Text(detail).font(.system(size: 12)).foregroundStyle(Palette.muted)
                    }
                }
                .padding(15)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider().overlay(Palette.line)
            actions
        }
        .frame(maxHeight: .infinity)
    }

    private var actions: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let error { Text(error).foregroundStyle(Palette.amber).font(.system(size: 11)) }
            HStack(spacing: 8) {
                Button {
                    studio.revealAgentSource(line: node.line)
                } label: { Label("Voir la ligne", systemImage: "chevron.left.forwardslash.chevron.right") }
                    .buttonStyle(StudioButton())
                    .help("Ouvrir le script à la ligne \(node.line)")
                Spacer(minLength: 0)
                if node.agent != nil {
                    Button(action: apply) {
                        Label("Appliquer", systemImage: "checkmark")
                    }
                    .buttonStyle(StudioButton(prominent: hasChanges && !studio.analyzing))
                    .help("Appliquer les modifications au script")
                    .disabled(studio.analyzing || !hasChanges)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Palette.panel)
    }

    @ViewBuilder
    private func promptEditor(_ agent: AgentSource) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            SectionCaption(text: "Prompt")
            if let span = agent.prompt {
                if span.text != nil {
                    editor($prompt, label: "Prompt", height: 87)
                } else {
                    MonospaceBlock(text: span.contents(in: studio.source))
                    Text("Expression et entrées modifiables dans le script.")
                        .font(.system(size: 11)).foregroundStyle(Palette.muted)
                }
            } else {
                Text("Arguments calculés").font(.system(size: 11)).foregroundStyle(Palette.muted)
            }
        }
    }

    @ViewBuilder
    private func form(_ parameters: AgentParameters) -> some View {
        parameter(.label, in: parameters)
        if parameters.canEdit(.executor) {
            HStack {
                SectionCaption(text: "Harnais")
                Spacer(minLength: 0)
                let harness = value(.executor, in: parameters)
                let allowed = HarnessProfiles.supported.filter { !studio.availableModels(for: $0).isEmpty }
                Picker("Harnais", selection: harness) {
                    Text(inheritedLabel(.executor, in: parameters)).tag("")
                    ForEach(allowed) { Text($0.title).tag($0.rawValue) }
                    if !harness.wrappedValue.isEmpty, !allowed.contains(where: { $0.rawValue == harness.wrappedValue }) {
                        Text(harness.wrappedValue + " · hors sélection").tag(harness.wrappedValue)
                    }
                }.labelsHidden()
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

    private func modelPicker(_ parameters: AgentParameters) -> some View {
        let model = value(.model, in: parameters)
        let executor = value(.executor, in: parameters).wrappedValue
        let harness = Harness(rawValue: executor)
        let models = executor.isEmpty || harness != nil ? studio.availableModels(for: harness) : []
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
            Picker("Modèle", selection: model) {
                Text(inheritedLabel(.model, in: parameters)).tag("")
                ForEach(models, id: \.self) { Text($0).tag($0) }
                if !model.wrappedValue.isEmpty, !models.contains(model.wrappedValue) {
                    Text(model.wrappedValue + " · hors sélection").tag(model.wrappedValue)
                }
            }
            .labelsHidden()
        }
    }

    private func inheritedLabel(_ field: AgentField, in parameters: AgentParameters) -> String {
        if fields[field] == nil, let span = parameters.span(for: field), span.text == nil {
            return "Expression du script"
        }
        return "Au lancement"
    }

    @ViewBuilder
    private func parameter(_ field: AgentField, in parameters: AgentParameters) -> some View {
        if parameters.canEdit(field) {
            VStack(alignment: .leading, spacing: 5) {
                SectionCaption(text: field.title)
                let hasExpression = parameters.span(for: field) != nil && parameters.text(for: field).isEmpty
                let placeholder = hasExpression ? "Expression JavaScript" : field.isList ? "Selon le profil" : "Par défaut"
                TextField(placeholder, text: value(field, in: parameters))
                    .font(.system(size: 11, design: .monospaced))
                    .accessibilityLabel(field.title)
            }
        }
    }

    private func value(_ field: AgentField, in parameters: AgentParameters) -> Binding<String> {
        Binding(get: { fields[field] ?? parameters.text(for: field) }, set: { fields[field] = $0 })
    }

    private var hasChanges: Bool {
        if prompt != originalPrompt { return true }
        if advanced || parameters?.available != true { return options != originalOptions }
        return fields.contains { key, value in value != parameters?.text(for: key) }
    }

    private func apply() {
        do {
            let updated = !advanced && parameters?.available == true ? try parameters?.options(changes: fields) ?? options : options
            studio.applyAgentEdits(node: node, prompt: prompt, options: updated)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func editor(_ text: Binding<String>, label: String, height: CGFloat) -> some View {
        TextEditor(text: text)
            .font(.system(size: 11, design: .monospaced))
            .scrollContentBackground(.hidden)
            .padding(5)
            .frame(height: height)
            .background(Palette.background, in: RoundedRectangle(cornerRadius: 7))
            .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(Palette.line).allowsHitTesting(false) }
            .accessibilityLabel(label)
    }
}
