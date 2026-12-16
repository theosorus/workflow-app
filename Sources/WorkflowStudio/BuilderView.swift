import SwiftUI

struct BuilderView: View {
    @Bindable var studio: Studio
    @Bindable var builder: WorkflowBuilder
    @State private var preview = true
    @State private var selectedNode: String?
    @State private var chooseModel = false
    @State private var showBrief: Bool

    init(studio: Studio) {
        self.studio = studio
        self.builder = studio.builder
        _showBrief = State(initialValue: studio.builder.conversation.messages.isEmpty)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(Palette.line)
            HStack(spacing: 0) {
                conversation
                    .frame(minWidth: 310, idealWidth: 365, maxWidth: 460)
                    .background(Palette.panel)
                Divider().overlay(Palette.line)
                proposal
            }
        }
        .onChange(of: builder.selectedID) {
            selectedNode = nil
            showBrief = builder.conversation.messages.isEmpty
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "text.bubble").foregroundStyle(Palette.mint)
                .font(.system(size: 17, weight: .semibold))
                .frame(width: 36, height: 36)
                .background(Palette.mint.opacity(0.1), in: RoundedRectangle(cornerRadius: 9))
            VStack(alignment: .leading, spacing: 4) {
                Text("Builder de workflows").font(.system(size: 19, weight: .semibold))
                Text(builder.conversation.origin.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "Nouveau workflow")
                    .font(.system(size: 11, design: .monospaced)).foregroundStyle(Palette.muted)
                    .lineLimit(1)
            }
            Spacer(minLength: 10)
            if builder.conversations.count > 1 {
                Picker("Conversation", selection: Binding(
                    get: { builder.selectedID },
                    set: { builder.select($0, runtime: studio.runtime) }
                )) {
                    ForEach(builder.conversations) { Text($0.title).tag($0.id) }
                }
                .labelsHidden().frame(maxWidth: 210)
                .disabled(builder.busy)
            }
            Button {
                builder.create(runtime: studio.runtime)
            } label: { Label("Nouvelle", systemImage: "plus") }
                .buttonStyle(StudioButton())
                .help("Nouvelle conversation")
                .accessibilityLabel("Nouvelle conversation")
                .disabled(builder.busy)
        }
        .padding(.horizontal, 18).frame(height: 65)
        .background(Palette.sidebar)
    }

    private var conversation: some View {
        VStack(spacing: 0) {
            builderSettings
            Divider().overlay(Palette.line)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if builder.conversation.messages.isEmpty {
                            Text("Que doit faire le workflow ?")
                                .font(.system(size: 16, weight: .semibold))
                            Text("Décris les entrées, les étapes et le résultat attendu. L’agent pourra poser des questions et proposer un script.")
                                .font(.system(size: 12)).foregroundStyle(Palette.muted)
                        }
                        ForEach(builder.conversation.messages) { message in
                            messageView(message).id(message.id)
                        }
                        if builder.busy {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text("L’agent prépare sa réponse…").font(.system(size: 12)).foregroundStyle(Palette.muted)
                            }
                        }
                        if let error = builder.error {
                            VStack(alignment: .leading, spacing: 6) {
                                Label(error, systemImage: "exclamationmark.circle")
                                    .font(.system(size: 12)).foregroundStyle(Palette.amber)
                                    .textSelection(.enabled)
                                if builder.canRetry {
                                    Button("Réessayer") { studio.sendToBuilder(retry: true) }
                                        .buttonStyle(StudioButton())
                                }
                            }
                        }
                        Color.clear.frame(height: 1).id("bottom")
                    }
                    .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChange(of: builder.conversation.messages.count) {
                    if builder.conversation.messages.count == 1 { showBrief = false }
                    scrollToLatest(using: proxy)
                }
                .onChange(of: builder.busy) { scrollToLatest(using: proxy) }
                .onAppear { scrollToLatest(using: proxy) }
            }
            Divider().overlay(Palette.line)
            composer
        }
    }

    private var builderSettings: some View {
        VStack(alignment: .leading, spacing: 9) {
            Button { chooseModel = true } label: {
                HStack(spacing: 9) {
                    Image(systemName: "cpu").foregroundStyle(Palette.mint)
                    VStack(alignment: .leading, spacing: 4) {
                        SectionCaption(text: "Modèle du builder")
                        Text(builder.modelChoice.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 10)).foregroundStyle(Palette.muted)
                }
                .padding(8)
                .background(Palette.card, in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .feedbackTarget("builder.model")
            .help(builder.modelChoice.title)
            .accessibilityLabel("Modèle du builder · \(builder.modelChoice.title)")
            .popover(isPresented: $chooseModel, arrowEdge: .bottom) { BuilderModelChooser(studio: studio) }
            DisclosureGroup("Cadrage de la demande", isExpanded: $showBrief) {
                VStack(alignment: .leading, spacing: 8) {
                    Picker("Taille du workflow", selection: Binding(
                        get: { builder.conversation.size },
                        set: { builder.updateBrief(size: $0) }
                    )) {
                        ForEach(WorkflowSize.allCases) { Text($0.title).tag($0) }
                    }
                    Toggle("Pose-moi des questions pour clarifier le besoin", isOn: Binding(
                        get: { builder.conversation.clarify },
                        set: { builder.updateBrief(clarify: $0) }
                    ))
                    ForEach(BuilderConstraint.allCases) { constraint in
                        Toggle(constraint.title, isOn: Binding(
                            get: { builder.conversation.constraints.contains(constraint) },
                            set: { _ in builder.updateBrief(constraint: constraint) }
                        ))
                    }
                }.padding(.top, 8)
            }
            .font(.system(size: 12))
        }
        .padding(12)
        .disabled(builder.busy)
    }

    private func scrollToLatest(using proxy: ScrollViewProxy) {
        if builder.questions.isEmpty {
            proxy.scrollTo("bottom", anchor: .bottom)
        } else {
            proxy.scrollTo("builder.questions", anchor: .top)
        }
    }

    private func messageView(_ message: BuilderMessage) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 7) {
                SectionCaption(text: message.role == .user ? "Toi" : "Agent builder")
                if let author = message.author {
                    Text(author.title).font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(Palette.muted).lineLimit(1).help(author.title)
                }
            }
            Text(message.role == .assistant
                 ? (try? AttributedString(markdown: message.content, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
                    ?? AttributedString(message.content)
                 : AttributedString(message.content))
                .font(.system(size: 13)).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            if message.id == builder.conversation.messages.last?.id, !builder.questions.isEmpty {
                questionChoices
                    .id("builder.questions")
            }
            if let diagnostics = message.diagnostics, !diagnostics.isEmpty {
                DisclosureGroup("Diagnostics du Builder") {
                    Text(diagnostics.joined(separator: "\n"))
                        .font(.system(size: 11)).foregroundStyle(Palette.muted).textSelection(.enabled)
                }
                .font(.system(size: 11)).foregroundStyle(Palette.muted)
            }
        }
        .padding(11)
        .background(message.role == .user ? Palette.card : Palette.background, in: RoundedRectangle(cornerRadius: 8))
    }

    private var questionChoices: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(builder.questions.enumerated()), id: \.offset) { index, question in
                VStack(alignment: .leading, spacing: 5) {
                    Text(question.prompt)
                        .font(.system(size: 12, weight: .semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(Array(question.choices.enumerated()), id: \.offset) { choiceIndex, choice in
                        let selected = builder.selectedAnswers[index] == choice
                        Button {
                            builder.chooseAnswer(choice, to: index)
                            if builder.questions.count == 1 { studio.sendToBuilder() }
                        } label: {
                            Label(choice, systemImage: selected ? "checkmark.circle.fill" : "circle")
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .buttonStyle(StudioButton(prominent: selected))
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .feedbackTarget("builder.answer.\(index).\(choiceIndex)")
                    }
                }
            }
        }
        .disabled(builder.busy)
    }

    private var composer: some View {
        VStack(alignment: .trailing, spacing: 8) {
            ZStack(alignment: .topLeading) {
                TextEditor(text: $builder.input)
                    .font(.system(size: 13))
                    .scrollContentBackground(.hidden)
                    .padding(6)
                    .frame(height: 63)
                    .accessibilityLabel("Message au builder")
                if builder.input.isEmpty {
                    Text("Écris au builder…").font(.system(size: 13)).foregroundStyle(Palette.muted)
                        .padding(.leading, 11).padding(.top, 8)
                        .allowsHitTesting(false)
                }
            }
            .background(Palette.background, in: RoundedRectangle(cornerRadius: 7))
            .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(Palette.line).allowsHitTesting(false) }
            HStack {
                if builder.conversation.outputTokens > 0 {
                    Text("\(builder.conversation.outputTokens) jetons de sortie")
                        .font(.system(size: 10, design: .monospaced)).foregroundStyle(Palette.muted)
                }
                Spacer()
                if builder.busy {
                    Button { builder.stop() } label: { Label("Arrêter", systemImage: "stop.fill") }
                        .buttonStyle(StudioButton())
                } else {
                    Button { studio.sendToBuilder() } label: {
                        Label(builder.selectedAnswers.isEmpty ? "Envoyer" : "Envoyer mes choix", systemImage: "arrow.up")
                    }
                        .buttonStyle(StudioButton(prominent: true))
                        .feedbackTarget("builder.send")
                        .keyboardShortcut(.return, modifiers: [.command])
                        .disabled(!builder.canSend)
                }
            }
        }.padding(12)
    }

    private var proposal: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(builder.conversation.hasProposal ? "Proposition" : builder.conversation.draft == nil ? "Brouillon" : "Script actuel")
                        .font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    if let node = builder.graph?.flattened.first(where: { $0.id == selectedNode }) {
                        Text("\(node.title) · ligne \(node.line)")
                            .font(.system(size: 10, design: .monospaced)).foregroundStyle(Palette.muted).lineLimit(1)
                    } else if let name = builder.graph?.meta.name {
                        Text(name).font(.system(size: 11)).foregroundStyle(Palette.muted).lineLimit(1)
                    }
                }
                Spacer()
                Picker("Vue du brouillon", selection: $preview) {
                    Text("Graphe").tag(true)
                    Text("Script").tag(false)
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 132)
                .disabled(builder.conversation.draft == nil)
            }
            .padding(12).background(Palette.panel)
            Divider().overlay(Palette.line)
            if preview, let graph = builder.graph {
                WorkflowCanvas(graph: graph, selection: $selectedNode)
            } else if let draft = builder.conversation.draft, !preview {
                JavaScriptEditor(text: .constant(draft), readOnly: true)
            } else if builder.analyzing {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error = builder.graphError {
                EmptyPanel(icon: "exclamationmark.circle", title: "Aperçu indisponible", message: error)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                EmptyPanel(icon: "doc.badge.gearshape", title: "Le script apparaîtra ici",
                           message: "Tu peux demander des changements avant d’ajouter la proposition à la bibliothèque.")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if builder.conversation.hasProposal {
                Divider().overlay(Palette.line)
                HStack(spacing: 7) {
                    Spacer(minLength: 0)
                    if let origin = builder.conversation.origin, studio.library.files.contains(where: { $0.path == origin }) {
                        Button("Appliquer") { studio.applyBuilderDraft(createNew: false) }
                            .buttonStyle(StudioButton())
                            .feedbackTarget("builder.apply")
                            .help("Appliquer au script ouvert")
                            .accessibilityLabel("Appliquer au script")
                    }
                    Button("Nouveau fichier…") { studio.applyBuilderDraft(createNew: true) }
                        .buttonStyle(StudioButton(prominent: true))
                        .help("Enregistrer comme nouveau workflow")
                }
                .padding(10).background(Palette.panel)
                .disabled(builder.graph == nil || builder.busy || builder.analyzing)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

}

struct BuilderModelChooser: View {
    let studio: Studio
    @Environment(\.dismiss) private var dismiss
    @State private var harness: Harness
    @State private var providerID: UUID?

    init(studio: Studio) {
        self.studio = studio
        _harness = State(initialValue: studio.builder.modelChoice.harness)
        _providerID = State(initialValue: studio.builder.modelChoice.providerID)
    }

    var body: some View {
        let current = studio.builder.modelChoice
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text("Modèle du builder").font(.system(size: 16, weight: .semibold))
                Spacer()
                Button("Connexions…") {
                    dismiss()
                    studio.settingsOpen = true
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .medium)).foregroundStyle(Palette.mint)
            }
            Picker("Harnais", selection: $harness) {
                ForEach([.fake] + HarnessProfiles.supported) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()
            .onChange(of: harness) { providerID = harness == current.harness ? current.providerID : nil }
            if harness == .fake {
                Text("Réponses de démonstration sans fournisseur.").font(.system(size: 12)).foregroundStyle(Palette.muted)
                Button("Utiliser la simulation") { select(BuilderModel()) }.buttonStyle(StudioButton(prominent: true))
            } else {
                ConnectionPicker(profiles: studio.profiles, harness: harness, providerID: $providerID)
                ModelList(studio: studio, harness: harness, providerID: providerID,
                          selected: current.harness == harness && current.providerID == providerID ? current.model.map { [$0] } ?? [] : [],
                          multiple: false) { model in
                    select(BuilderModel(harness: harness, providerID: providerID, model: model.id))
                }
            }
        }
        .padding(14)
        .frame(width: 380)
        .background(Palette.panel)
    }

    private func select(_ model: BuilderModel) {
        studio.builder.chooseModel(model)
        dismiss()
    }
}
