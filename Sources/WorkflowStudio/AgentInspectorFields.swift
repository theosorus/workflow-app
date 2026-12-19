import SwiftUI

/// Every control edits the same draft, including controls reopened after a graph selection.
@MainActor
struct AgentForm {
    let studio: Studio
    let id: String
    let parameters: AgentParameters

    var draft: AgentDraft { studio.agentDrafts[id] ?? AgentDraft() }
    var defaultHarness: Harness { studio.selectedFile?.launch?.harness ?? .fake }
    var harness: Harness? { parameters.resolvedHarness(inheriting: defaultHarness, edit: draft.fields[.executor]) }
    var rule: WorkflowHarness? { harness.flatMap { studio.selectedFile?.launch?.rules[$0] } }

    var readOnly: Bool { rule?.permissions == .readOnly || binding(.mode).wrappedValue == "read-only" }

    var accessTitle: String {
        if rule?.permissions == .readOnly { return AppLocalization.text("agent.readOnlyWorkflow") }
        switch binding(.mode).wrappedValue {
        case "read-only": return AppLocalization.text("Lecture seule")
        case "write": return AppLocalization.text("Écriture")
        case "": return AppLocalization.text(parameters.isExpression(.mode) ? "Expression du script" : "Écriture · par défaut")
        default: return AppLocalization.text("Accès à vérifier")
        }
    }

    func binding(_ field: AgentField) -> Binding<String> {
        let original = parameters.text(for: field)
        return Binding(get: { draft.fields[field] ?? original }, set: { value in
            guard !value.utf8.elementsEqual((draft.fields[field] ?? original).utf8) else { return }
            studio.changeAgent(id) { edit in
                edit.fields[field] = value.utf8.elementsEqual(original.utf8) ? nil : value
            }
        })
    }

    func resources(_ field: AgentField) -> [String] {
        guard let harness, let rule else { return [] }
        let profile = studio.profiles[harness]
        if field == .skillNames {
            return profile.skills.filter { rule.skills.contains($0.id) }.map { $0.name.trimmed }
        }
        if field == .mcpNames, let ids = rule.mcpServers {
            return profile.mcpServers.filter { ids.contains($0.id) }.map { $0.name.trimmed }
        }
        return []
    }
}

struct AgentRoutingFields: View {
    let form: AgentForm
    let editAccess: () -> Void

    var body: some View {
        let executor = form.binding(.executor)
        let model = form.binding(.model)
        let models = form.rule?.models ?? []
        let simulated = form.defaultHarness == .fake
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                SectionCaption(text: "Exécution")
                Spacer()
                Button { form.studio.showWorkflowSettings() } label: {
                    Label("Réglages", systemImage: "slider.horizontal.3")
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(Palette.accent)
                }
                .buttonStyle(.plain)
                .localizedHelp("Configurer les harnais et modèles du workflow")
                .feedbackTarget("agent.settings")
            }
            if form.parameters.canEdit(.executor) {
                HarnessChoice(selection: executor, inherited: form.defaultHarness, computed: form.parameters.computedExecutor) {
                    form.studio.allow($0)
                }
            } else {
                row("Harnais") { Text("Selon le script").foregroundStyle(Palette.muted) }
            }
        let inherited = form.parameters.computedModel ? AppLocalization.text("Expression du script") : modelDefault
        if !simulated || form.harness != .fake || !model.wrappedValue.isEmpty || form.parameters.computedModel {
                row("Modèle") {
                    if models.isEmpty && model.wrappedValue.isEmpty {
                        Text(inherited).foregroundStyle(Palette.muted)
                    } else {
                        Picker("Modèle", selection: model) {
                            Text(inherited).tag("")
                            ForEach(models, id: \.self) { Text($0).tag($0) }
                            if !model.wrappedValue.isEmpty, !models.contains(model.wrappedValue) {
                                let warning = !simulated && form.harness != nil && form.rule?.allows(model.wrappedValue) != true
                                    ? AppLocalization.text("agent.outsideSelection") : ""
                                Text(model.wrappedValue + warning).tag(model.wrappedValue)
                            }
                        }
                        .labelsHidden()
                        .help(model.wrappedValue.isEmpty ? inherited : model.wrappedValue)
                    }
                }
            }
            row("Accès") {
                Button(action: editAccess) {
                    HStack(spacing: 6) {
                        if form.readOnly { Image(systemName: "lock").accessibilityHidden(true) }
                        Text(form.accessTitle).lineLimit(1)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(Palette.accent).padding(.horizontal, 6).frame(height: 24)
                }
                .buttonStyle(StudioPlainButton())
                .accessibilityLabel(AppLocalization.text("agent.accessibilityAccess", params: ["access": form.accessTitle]))
                .localizedHelp("Modifier les permissions et les ressources")
                .feedbackTarget("agent.summary.access")
            }
            if simulated {
                Label("Simulation active, aucun appel externe.", systemImage: "play.circle")
                    .font(.system(size: 11)).foregroundStyle(Palette.muted)
            } else if form.harness != nil && (form.rule == nil || (!model.wrappedValue.isEmpty && form.rule?.allows(model.wrappedValue) == false)) {
                AgentNote("Vérifie les modèles autorisés dans les réglages du workflow.", warning: true)
            }
        }
    }

    private var modelDefault: String {
        guard let harness = form.harness else { return AppLocalization.text("Selon le harnais") }
        if let model = form.rule?.effectiveModel {
            return AppLocalization.text("agent.modelDefault", params: ["model": model])
        }
        return AppLocalization.text(harness == .fake ? "Simulation" : "Modèle par défaut")
    }

    private func row<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 7) {
            Text(AppLocalization.viewText(label)).foregroundStyle(Palette.muted).frame(width: 54, alignment: .leading)
            content().frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(size: 12))
        .frame(minHeight: 24)
    }
}

/// The choice that shapes an agent the most, as four buttons rather than a menu.
private struct HarnessChoice: View {
    @Binding var selection: String
    let inherited: Harness
    let computed: Bool
    let enable: (Harness) -> Void

    var body: some View {
        HStack(spacing: 6) {
            ForEach(HarnessProfiles.supported) { harness in
                tile(harness == .claude ? "Claude" : harness.title, selected: Harness(scriptID: selection) == harness, tint: harness.tint, id: harness.rawValue) {
                    HarnessLogo(harness: harness, size: 20)
                } action: {
                    enable(harness)
                    selection = harness.rawValue
                }
                .help(harness.title)
            }
            tile(computed ? "Script" : "Défaut", selected: selection.isEmpty, tint: Palette.muted, id: "inherit") {
                if computed { Image(systemName: "curlybraces").font(.system(size: 14)).foregroundStyle(Palette.muted) }
                else { HarnessLogo(harness: inherited, size: 18).opacity(0.75) }
            } action: { selection = "" }
            .help(computed ? AppLocalization.text("Harnais calculé par le script")
                  : AppLocalization.text("agent.workflowHarness", params: ["harness": inherited.title]))
        }
        .accessibilityElement(children: .contain).localizedAccessibilityLabel("Harnais de l’agent")
    }

    private func tile<Icon: View>(_ title: String, selected: Bool, tint: Color, id: String,
                                  @ViewBuilder icon: () -> Icon, action: @escaping () -> Void) -> some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        return Button(action: action) {
            VStack(spacing: 4) {
                icon().frame(height: 20)
                Text(AppLocalization.viewText(title)).font(.system(size: 11, weight: selected ? .semibold : .regular)).lineLimit(1).minimumScaleFactor(0.85)
                    .foregroundStyle(selected ? Palette.ink : Palette.muted)
            }
            .frame(maxWidth: .infinity).frame(height: 47)
            .background(selected ? tint.opacity(0.16) : Palette.card, in: shape)
            .overlay { shape.strokeBorder(selected ? tint.opacity(0.9) : Color.white.opacity(0.08)) }
            .contentShape(shape)
            .background { if selected { Color.clear.feedbackTarget("agent.harness.selected.\(id)").accessibilityHidden(true) } }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .feedbackTarget("agent.harness.\(id)")
    }
}

struct AgentAccessFields: View {
    let form: AgentForm
    let editCode: () -> Void

    var body: some View {
        let options = form.parameters
        let mode = form.binding(.mode)
        let restricted = form.rule?.permissions == .readOnly
        if options.canEdit(.mode) {
            let inherited = AppLocalization.text(options.isExpression(.mode) ? "Expression du script"
                : restricted ? "agent.readOnlyWorkflow" : "Écriture · par défaut")
            HStack {
                Text("Accès")
                Spacer()
                Picker("Mode d’accès", selection: mode) {
                    Text(inherited).tag("")
                    Text("Lecture seule").tag("read-only")
                    Text("Écriture").tag("write")
                    if !["", "read-only", "write"].contains(mode.wrappedValue) {
                        Text(mode.wrappedValue).tag(mode.wrappedValue)
                    }
                }
                .labelsHidden()
            }
            if restricted && (mode.wrappedValue == "write" || options.isExpression(.mode)) {
                AgentNote("Le workflow impose la lecture seule.", warning: mode.wrappedValue == "write")
                    .feedbackTarget("agent.readOnly")
            }
        } else {
            computed("Permissions définies en JavaScript")
        }
        if options.canEdit(.allow) {
            AgentListField(form: form, field: .allow)
            AgentListField(form: form, field: .deny)
            if form.harness == .codex {
                AgentNote("Codex ne filtre pas ces listes. Les hooks et les outils MCP externes peuvent écrire.", warning: true)
            } else {
                AgentNote("Sépare les noms par des virgules. Les restrictions du workflow restent prioritaires.")
            }
        } else if options.canEdit(.mode) {
            computed("Outils définis en JavaScript")
        }
        if options.canEdit(.mcpNames) {
            AgentListField(form: form, field: .mcpNames)
            AgentListField(form: form, field: .skillNames)
            Button { form.studio.showWorkflowSettings() } label: {
                Label("Ressources du workflow", systemImage: "slider.horizontal.3")
            }
            .buttonStyle(StudioButton())
            .feedbackTarget("agent.resources")
        }
    }

    private func computed(_ label: String) -> some View {
        Button(action: editCode) {
            Label(AppLocalization.viewText(label), systemImage: "curlybraces").frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(StudioButton())
    }
}

private struct AgentListField: View {
    let form: AgentForm
    let field: AgentField
    @State private var typing = false

    var body: some View {
        let value = form.binding(field)
        let inherited = AppLocalization.text(form.parameters.isExpression(field) ? "Expression du script" : "Selon le workflow")
        let names = form.resources(field)
        let explicit = value.wrappedValue
        let fallback = form.parameters.isExpression(field) ? [] : names
        let selection = explicit.isEmpty ? fallback : explicit == "[]" ? [] : HarnessProfiles.parseNames(explicit)
        let missing = selection.filter { !names.contains($0) }

        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 7) {
                Text(field.title).font(.system(size: 12, weight: .medium))
                Spacer(minLength: 0)
                if field != .deny {
                    action("Aucun", selected: explicit == "[]", id: "none") { value.wrappedValue = "[]" }
                }
                action(form.parameters.isExpression(field) ? "Script" : "Hériter",
                       selected: explicit.isEmpty, id: "inherit") { value.wrappedValue = "" }
            }
            if !names.isEmpty {
                ForEach(names, id: \.self) { name in
                    let checked = selection.contains(name)
                    Button {
                        let updated = checked ? selection.filter { $0 != name } : selection + [name]
                        value.wrappedValue = updated.isEmpty ? "[]" : updated.joined(separator: ", ")
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: checked ? "checkmark.square.fill" : "square")
                                .foregroundStyle(checked ? Palette.accent : Palette.muted)
                            Text(name).lineLimit(2)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(checked ? .isSelected : [])
                    .feedbackTarget("agent.resource.\(field.rawValue).\(name)")
                }
            }
            if field == .mcpNames, form.readOnly, !selection.isEmpty {
                AgentNote("La lecture seule désactive les serveurs MCP gérés par le workflow.")
                    .feedbackTarget("agent.mcp.readOnly")
            }
            if names.isEmpty || !missing.isEmpty || typing {
                let text = Binding(get: { value.wrappedValue == "[]" ? "" : value.wrappedValue },
                                   set: { value.wrappedValue = $0 })
                AgentTextField(field: field, placeholder: explicit == "[]" ? AppLocalization.text("Aucun") : inherited, text: text, editing: $typing).styled()
                if !missing.isEmpty, form.harness != nil, form.defaultHarness != .fake,
                   field == .skillNames || field == .mcpNames {
                    AgentNote(AppLocalization.text("agent.outsideWorkflow", params: ["names": missing.joined(separator: ", ")]), warning: true)
                }
            }
        }
    }

    private func action(_ label: String, selected: Bool, id: String, perform: @escaping () -> Void) -> some View {
        let display = AppLocalization.viewText(label)
        return Button(action: perform) {
            Text(display).font(.system(size: 11, weight: .medium))
                .padding(.horizontal, 6).frame(height: 23)
        }
        .buttonStyle(StudioPlainButton(selected: selected))
        .accessibilityLabel("\(field.title), \(display)")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .feedbackTarget("agent.\(field.rawValue).\(id)")
    }
}

struct AgentOptionFields: View {
    let form: AgentForm
    let editSchema: () -> Void
    @State private var typing = false

    var body: some View {
        let options = form.parameters
        let effort = form.binding(.effort)
        let isolation = form.binding(.isolation)
        let levels = ["low", "medium", "high", "xhigh", "max"]
        let computed = options.isExpression(.effort) && Int(options.text(for: .effort)) == nil
        let original = computed ? options.text(for: .effort) : ""
        VStack(alignment: .leading, spacing: 7) {
            SectionCaption(text: AgentField.agentType.title)
            AgentTextField(field: .agentType, placeholder: AppLocalization.text(options.isExpression(.agentType) ? "Expression du script" : "Par défaut"),
                           text: form.binding(.agentType), editing: $typing).styled()
        }
        HStack {
            Text("Effort")
            Spacer()
            Picker("Effort", selection: effort) {
                Text(AppLocalization.text(computed ? "Expression du script" : "Par défaut")).tag(original)
                ForEach(levels, id: \.self) { Text($0).tag($0) }
                if effort.wrappedValue != original, !levels.contains(effort.wrappedValue) {
                    Text(effort.wrappedValue).tag(effort.wrappedValue)
                }
            }.labelsHidden()
        }
        if Int(effort.wrappedValue) != nil {
            AgentNote("Les harnais ignorent les efforts numériques. Choisis un niveau pour le transmettre.", warning: true)
        }
        HStack {
            Text("Isolation")
            Spacer()
            Picker("Isolation", selection: isolation) {
                Text(AppLocalization.text(options.isExpression(.isolation) ? "Expression du script" : "Dossier courant")).tag("")
                Text("Worktree Git").tag("worktree")
                if !["", "worktree"].contains(isolation.wrappedValue) {
                    Text(isolation.wrappedValue).tag(isolation.wrappedValue)
                }
            }.labelsHidden()
        }
        if isolation.wrappedValue == "worktree" {
            AgentNote("L’agent travaillera dans une copie isolée du dépôt Git.")
        }
        let schema = form.binding(.schema).wrappedValue
        VStack(alignment: .leading, spacing: 7) {
            SectionCaption(text: AgentField.schema.title)
            Button(action: editSchema) {
                HStack {
                    Image(systemName: "curlybraces")
                    Text(AppLocalization.text(schema.isEmpty ? "Ajouter un schéma" : "Modifier le schéma"))
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").foregroundStyle(Palette.muted)
                }
            }
            .buttonStyle(StudioButton())
            .feedbackTarget("agent.schema.open")
            if !schema.isEmpty {
                Text(schema).font(.system(size: 11, design: .monospaced))
                    .lineLimit(3).foregroundStyle(Palette.muted).help(schema)
            }
        }
    }
}

private struct AgentNote: View {
    let text: String
    var warning = false

    init(_ text: String, warning: Bool = false) {
        self.text = text
        self.warning = warning
    }

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: warning ? "exclamationmark.triangle" : "info.circle")
            Text(AppLocalization.viewText(text)).fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 11)).lineSpacing(2)
        .foregroundStyle(warning ? Palette.amber : Palette.muted)
    }
}
