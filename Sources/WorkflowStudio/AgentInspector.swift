import SwiftUI

struct AgentInspector: View {
    private enum Page: String {
        case details, access, options, schema, javascript

        var title: String {
            switch self {
            case .details: AppLocalization.text("Agent")
            case .access: AppLocalization.text("Accès")
            case .options: AppLocalization.text("Options")
            case .schema: AppLocalization.text("Schéma de sortie")
            case .javascript: "JS"
            }
        }
    }

    let studio: Studio
    let node: GraphNode
    private let form: AgentForm?
    @State private var page: Page
    @State private var renaming = false
    @State private var expandedPrompt = false
    @State private var showPromptCode = false
    @FocusState private var editingPrompt: Bool
    @FocusState private var focusedTab: Page?

    init(studio: Studio, node: GraphNode) {
        self.studio = studio
        self.node = node
        form = node.agent.map {
            AgentForm(studio: studio, id: node.id, parameters: AgentParameters(source: studio.source, agent: $0))
        }
        let draft = studio.agentDrafts[node.id]
        let start: Page
        if draft?.rawOptions != nil {
            start = .javascript
        } else if draft?.fields[.schema] != nil && studio.agentDraftErrorID == node.id {
            start = .schema
        } else if draft?.fields.keys.contains(where: { [.schema, .effort, .isolation, .agentType].contains($0) }) == true {
            start = .options
        } else {
            start = .details
        }
        _page = State(initialValue: start)
    }

    private var draft: AgentDraft { studio.agentDrafts[node.id] ?? AgentDraft() }

    var body: some View {
        VStack(spacing: 0) {
            identity
            if let form, form.parameters.agent.options != nil {
                if form.parameters.available {
                    tabs([.details, .access, .options, .javascript]).feedbackTarget("agent.mode")
                } else {
                    tabs([.details, .javascript])
                }
            }
            GeometryReader { viewport in
                if let form, page == .javascript {
                    javascript(form)
                } else if let form, page == .schema {
                    schemaEditor(form)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 13) {
                            if let form {
                                switch page {
                                case .details:
                                    promptEditor(form, viewport: viewport.size.height)
                                    if !expandedPrompt {
                                        if draft.rawOptions != nil {
                                            codeLink("Options modifiées en JavaScript")
                                        } else if form.parameters.available {
                                            AgentRoutingFields(form: form) { page = .access }
                                        } else if form.parameters.agent.options != nil {
                                            codeLink("Options définies par le script")
                                        }
                                    }
                                case .access: AgentAccessFields(form: form) { page = .javascript }
                                case .options: AgentOptionFields(form: form) { page = .schema }
                                case .javascript, .schema: EmptyView()
                                }
                            } else {
                                Text(node.displayDetail ?? explanation).lineSpacing(3).foregroundStyle(Palette.muted)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14).padding(.vertical, 12)
                    }
                    .id(page)
                }
            }
            Divider().overlay(Palette.line)
            actions
        }
        .font(.system(size: 13))
        .disabled(studio.analyzing)
        // Leave room for the native find/replace bar and line-number gutter in compact editors.
        .preference(key: InspectorWidth.self, value: page == .javascript || page == .schema ? 378 : 0)
    }

    private var identity: some View {
        let harness = form?.harness.flatMap { $0.isReal ? $0 : nil }
        let tint = harness?.tint ?? node.tint
        return HStack(spacing: 10) {
            Group {
                if let harness {
                    HarnessLogo(harness: harness, size: 27)
                } else {
                    Image(systemName: node.icon).foregroundStyle(node.tint)
                        .font(.system(size: 15, weight: .semibold))
                }
            }
            .frame(width: 36, height: 36)
            .background(tint.opacity(harness == nil ? 0.12 : 0.16), in: RoundedRectangle(cornerRadius: 10))
            .overlay {
                if harness != nil {
                    RoundedRectangle(cornerRadius: 10).strokeBorder(tint.opacity(0.28))
                }
            }
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                if let form, form.parameters.available, draft.rawOptions == nil {
                    let name = form.binding(.label)
                    let fallback = draft.fields[.label] == "" ? AppLocalization.text("Nom de l’agent") : node.displayTitle
                    let placeholder = form.parameters.isExpression(.label) ? AppLocalization.text("Nom calculé") : fallback
                    HStack(spacing: 5) {
                        AgentTextField(field: .label, placeholder: placeholder, text: name, editing: $renaming)
                            .frame(minWidth: 0, maxWidth: .infinity)
                            .feedbackTarget("agent.name")
                        Button { renaming = true } label: { Image(systemName: "pencil").frame(width: 20, height: 20) }
                            .buttonStyle(StudioPlainButton())
                            .localizedAccessibilityLabel("Renommer l’agent")
                            .feedbackTarget("agent.rename")
                    }
                    .help(name.wrappedValue.isEmpty ? placeholder : name.wrappedValue)
                    .overlay(alignment: .bottom) {
                        if renaming { Rectangle().fill(Palette.accent).frame(height: 1) }
                    }
                } else {
                    Text(node.displayTitle).font(.system(size: 14, weight: .semibold)).lineLimit(2).help(node.displayTitle)
                }
                HStack(spacing: 7) {
                    Text(AppLocalization.text("runtime.lineNumber", params: ["line": AppLocalization.number(node.line)])).foregroundStyle(Palette.muted)
                    if !draft.isEmpty { Text("Modifié").foregroundStyle(Palette.amber) }
                }
                .font(.system(size: 11, weight: .medium))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14).padding(.vertical, 11)
    }

    private func tabs(_ choices: [Page]) -> some View {
        let available = choices.filter { draft.rawOptions == nil || ($0 != .access && $0 != .options) }
        let selected: Page = page == .schema ? .options : page
        return HStack(spacing: 3) {
            ForEach(choices, id: \.self) { item in
                let blocked = !available.contains(item)
                StudioKeyButton { page = item } label: {
                    Text(item == .javascript && choices.count == 2 ? "JavaScript" : item.title)
                        .font(.system(size: 12, weight: .semibold)).lineLimit(1)
                        .frame(maxWidth: .infinity).frame(height: 28)
                }
                .studioTab(selected: item == selected)
                .focused($focusedTab, equals: item)
                .accessibilityLabel(item == .javascript ? AppLocalization.text("Options JavaScript") : item.title)
                .help(blocked ? AppLocalization.text("Applique ou annule les options JavaScript pour retrouver les champs.")
                      : item == .javascript ? AppLocalization.text("Modifier les options JavaScript") : item.title)
                .feedbackTarget("agent.section.\(item.rawValue)")
                .disabled(blocked)
            }
        }
        .padding(3)
        .onKeyPress(keys: [.leftArrow, .rightArrow]) { event in
            guard event.modifiers.isDisjoint(with: [.command, .control, .option, .shift]),
                  let focusedTab, let position = available.firstIndex(of: focusedTab) else { return .ignored }
            let next = position + (event.key == .rightArrow ? 1 : -1)
            self.focusedTab = available[(next + available.count) % available.count]
            return .handled
        }
        .accessibilityElement(children: .contain)
        .localizedAccessibilityLabel("Réglages de l’agent")
        .localizedAccessibilityHint("Flèches pour parcourir les onglets, Entrée pour ouvrir.")
        .background(Palette.background, in: RoundedRectangle(cornerRadius: 10))
        .padding(.horizontal, 12)
    }

    private var explanation: String {
        let key = switch node.kind {
        case .phase: "Cette phase regroupe les appels qui suivent dans le journal d’exécution."
        case .parallel: "Les branches s’exécutent en parallèle. La suite attend leur fin."
        case .pipeline: "Chaque entrée avance dans ses étapes indépendamment des autres."
        case .condition: "La condition du script détermine quelle branche sera exécutée."
        case .loop: "Le script détermine combien de fois répéter ces étapes."
        case .function: "La fonction s’exécute à chaque appel depuis le script."
        case .workflow: "Le script lance un workflow imbriqué à cet endroit."
        case .lane: "Cette branche regroupe les étapes d’un même chemin."
        case .agent: "Cet appel est défini dans le script."
        }
        return AppLocalization.text(key)
    }

    private var actions: some View {
        let count = studio.agentDrafts.count
        let blocked = studio.validatingAgentDrafts || studio.agentDraftError != nil
        return VStack(alignment: .leading, spacing: 8) {
            if let error = studio.agentDraftError { draftIssue(error) }
            if count > 0 {
                HStack(spacing: 5) {
                    if studio.validatingAgentDrafts {
                        ProgressView().controlSize(.small)
                        Text("Vérification…").foregroundStyle(Palette.muted)
                    } else {
                        pending(count)
                    }
                    Spacer(minLength: 0)
                    if !draft.isEmpty {
                        Button("Rétablir cet agent") {
                            studio.changeAgent(node.id) { $0 = AgentDraft() }
                            page = .details
                        }
                        .buttonStyle(.plain).foregroundStyle(Palette.muted)
                        .feedbackTarget("agent.reset")
                    }
                }
                .font(.system(size: 11, weight: .medium))
            }
            HStack(spacing: 7) {
                StudioKeyButton { studio.revealAgentSource(line: node.line) } label: {
                    Label("Voir la ligne", systemImage: "chevron.left.forwardslash.chevron.right")
                }
                .buttonStyle(StudioButton())
                .help(AppLocalization.text("agent.openScriptLine", params: ["line": AppLocalization.number(node.line)]))
                .feedbackTarget("agent.reveal")
                .disabled(blocked)
                Spacer(minLength: 0)
                if node.agent != nil || count > 0 {
                    Button { studio.save() } label: {
                        Label(AppLocalization.text(count > 1 ? "Tout appliquer" : "Appliquer"), systemImage: "checkmark")
                    }
                    .buttonStyle(StudioButton(prominent: count > 0))
                    .localizedHelp("Reporter les modifications dans le script et enregistrer le fichier")
                    .feedbackTarget("agent.apply")
                    .disabled(blocked || count == 0)
                }
            }
        }
        .padding(11).background(Palette.panel)
    }

    private func draftIssue(_ error: String) -> some View {
        let target: Page = draft.rawOptions == nil ? .schema : .javascript
        return VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "exclamationmark.triangle")
                Text(error).lineLimit(3).help(error).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .foregroundStyle(Palette.amber)
            if let id = studio.agentDraftErrorID, id != node.id || page != target {
                let owner = studio.graph?.flattened.first(where: { $0.id == id })
                let title = id == node.id
                    ? AppLocalization.text(target == .schema ? "agent.fixSchema" : "agent.fixJavaScript")
                    : AppLocalization.text("agent.fixOwner", params: ["owner": owner?.displayTitle ?? AppLocalization.text("Agent")])
                Button {
                    if id != node.id { studio.revealNode(id) }
                    else { page = target }
                } label: {
                    Label(title, systemImage: "arrow.right.circle")
                        .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(Palette.accent)
                .help(title)
                .feedbackTarget("agent.fix")
            }
        }
        .font(.system(size: 11, weight: .medium))
        .feedbackTarget("agent.error")
    }

    @ViewBuilder
    private func pending(_ count: Int) -> some View {
        let ids = studio.graph?.flattened.filter { studio.agentDrafts[$0.id] != nil } ?? []
        let next = (ids.firstIndex { $0.id == node.id } ?? -1) + 1
        let title = AppLocalization.plural("agent.modified", count: count)
        if !ids.isEmpty, count > 1 || draft.isEmpty {
            let item = ids[next % ids.count]
            Button { studio.revealNode(item.id) } label: {
                HStack(spacing: 4) {
                    Text(title)
                    Image(systemName: "arrow.right")
                }
            }
            .buttonStyle(.plain).foregroundStyle(Palette.amber)
            .help(AppLocalization.text("agent.findDraft", params: ["title": item.title]))
            .accessibilityLabel(AppLocalization.text("agent.showDraft", params: ["title": item.title]))
            .feedbackTarget("agent.pending")
        } else {
            Text(title).foregroundStyle(Palette.amber)
        }
    }

    private func promptEditor(_ form: AgentForm, viewport: CGFloat) -> some View {
        let remaining = viewport - (form.defaultHarness == .fake ? 222 : 204)
        let height = expandedPrompt ? max(74, viewport - 50) : min(246, max(56, remaining))
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                SectionCaption(text: "Consigne")
                Spacer(minLength: 0)
                if form.parameters.agent.prompt?.text != nil {
                    let label = AppLocalization.viewText(expandedPrompt ? "Réduire la consigne" : "Agrandir la consigne")
                    Button { expandedPrompt.toggle() } label: {
                        Image(systemName: expandedPrompt ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 12)).frame(width: 22, height: 20)
                    }
                    .buttonStyle(StudioPlainButton(selected: expandedPrompt))
                    .accessibilityLabel(label).help(label)
                    .feedbackTarget("agent.prompt.expand")
                } else if form.parameters.agent.promptPreview != nil {
                    Button { showPromptCode.toggle() } label: {
                        Label(AppLocalization.text(showPromptCode ? "Aperçu" : "Expression JS"), systemImage: showPromptCode ? "eye" : "curlybraces")
                            .font(.system(size: 12, weight: .medium)).frame(minHeight: 20)
                    }
                    .buttonStyle(.plain).foregroundStyle(Palette.accent)
                    .feedbackTarget("agent.prompt.toggle")
                }
            }
            if let span = form.parameters.agent.prompt, let original = span.text {
                let prompt = Binding(get: { draft.prompt ?? original }, set: { text in
                    studio.changeAgent(node.id) { $0.prompt = text.utf8.elementsEqual(original.utf8) ? nil : text }
                })
                TextEditor(text: prompt)
                    .focused($editingPrompt)
                    .scrollContentBackground(.hidden)
                    .padding(7).frame(height: height)
                    .background(Palette.background, in: RoundedRectangle(cornerRadius: 8))
                    .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(editingPrompt ? Palette.accent : Palette.line).allowsHitTesting(false) }
                    .studioProseField("Consigne de l’agent")
                    .feedbackTarget("agent.prompt")
            } else {
                PromptPreview(agent: form.parameters.agent, source: studio.source, showCode: $showPromptCode)
            }
        }
    }

    private func codeLink(_ title: String) -> some View {
        Button { page = .javascript } label: {
            Label(AppLocalization.viewText(title), systemImage: "curlybraces")
                .font(.system(size: 12, weight: .medium))
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(StudioButton())
        .feedbackTarget("agent.code")
    }

    private func schemaEditor(_ form: AgentForm) -> some View {
        let schema = form.binding(.schema)
        return VStack(alignment: .leading, spacing: 9) {
            HStack {
                Button { page = .options } label: {
                    Label(Page.schema.title, systemImage: "chevron.left")
                }
                .localizedAccessibilityLabel("Revenir aux options")
                .localizedHelp("Revenir aux options")
                .feedbackTarget("agent.schema.close")
                Spacer(minLength: 0)
                if draft.fields[.schema] != nil {
                    Button("Rétablir") { schema.wrappedValue = form.parameters.text(for: .schema) }
                        .feedbackTarget("agent.schema.reset")
                } else if !schema.wrappedValue.isEmpty {
                    Button("Retirer") { schema.wrappedValue = "" }
                        .feedbackTarget("agent.schema.remove")
                }
            }
            .font(.system(size: 12, weight: .medium))
            .buttonStyle(.plain).foregroundStyle(Palette.accent)
            .padding(.horizontal, 14)
            JavaScriptEditor(text: schema, line: 1, compact: true, editorLabel: "Schéma de sortie")
                .feedbackTarget("agent.schema")
        }
        .padding(.top, 12)
    }

    @ViewBuilder
    private func javascript(_ form: AgentForm) -> some View {
        let parameters = form.parameters
        switch Result(catching: { try parameters.options(changes: draft.fields) }) {
        case let .success(generated):
            let defaults = generated.isEmpty ? "{}" : generated
            let raw = Binding(get: { draft.rawOptions ?? defaults }, set: { value in
                studio.changeAgent(node.id) { $0.rawOptions = value.utf8.elementsEqual(defaults.utf8) ? nil : value }
            })
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    SectionCaption(text: "Options JavaScript")
                    Spacer(minLength: 0)
                    if draft.rawOptions != nil {
                        Button("Rétablir") {
                            studio.changeAgent(node.id) { $0.rawOptions = nil }
                            page = .details
                        }
                        .buttonStyle(.plain).font(.system(size: 11, weight: .medium)).foregroundStyle(Palette.accent)
                        .localizedHelp("Annuler les modifications JavaScript et conserver les champs de l’agent")
                        .feedbackTarget("agent.raw.cancel")
                    }
                }
                .padding(.horizontal, 14)
                JavaScriptEditor(text: raw, line: 1, compact: true, editorLabel: "Options JavaScript de l’agent")
                    .feedbackTarget("agent.raw")
            }
            .padding(.top, 12)
        case let .failure(error):
            Text(error.localizedDescription).foregroundStyle(Palette.amber).padding(14)
        }
    }
}
