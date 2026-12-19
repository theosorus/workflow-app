import SwiftUI

struct BuilderView: View {
    @Bindable var studio: Studio
    @Bindable private var builder: WorkflowBuilder
    @State private var chooseModel = false
    @State private var showBrief = false
    @State private var dropping = false
    @FocusState private var composing: Bool

    init(studio: Studio) {
        self.studio = studio
        self.builder = studio.builder
    }

    private var isNew: Bool {
        builder.conversation.draft == nil && builder.conversation.messages.isEmpty
    }

    var body: some View {
        GeometryReader { viewport in
            if isNew {
                welcome(height: viewport.size.height)
            } else if builder.conversation.draft == nil {
                conversation(compact: false)
                    .frame(maxWidth: 720)
                    .frame(maxWidth: .infinity)
            } else {
                let width = min(max(350, viewport.size.width * 0.44), 460)
                HStack(spacing: 0) {
                    conversation(compact: true)
                        .frame(width: width)
                    Divider().overlay(Palette.line)
                    BuilderPreview(studio: studio, compact: viewport.size.width - width < 400) {
                        chooseModel = true
                    }
                    .id(builder.selectedID)
                }
            }
        }
        .environment(\.locale, AppLocalization.locale)
        .onChange(of: builder.selectedID) {
            chooseModel = false
            showBrief = false
        }
    }

    // MARK: First request

    private func welcome(height: CGFloat) -> some View {
        let compact = height < 590
        return ScrollView {
            VStack(spacing: 0) {
                if builder.conversations.count > 1 {
                    conversationBar
                }
                Spacer(minLength: 16).frame(maxHeight: 92)
                HStack(spacing: 14) {
                    ForEach(HarnessProfiles.supported) { HarnessLogo(harness: $0, size: 30) }
                }
                Text("Que doivent faire tes agents ?")
                    .font(.system(size: compact ? 24 : 27, weight: .semibold))
                    .tracking(-0.5)
                    .multilineTextAlignment(.center)
                    .padding(.top, compact ? 12 : 18)
                    .accessibilityAddTraits(.isHeader)
                Text("Choisis le dossier du projet : le Builder s’appuie sur sa structure, et tes agents y travailleront. Clique sur un harnais pour l’imposer au workflow, ou nomme-le pour un rôle : « Codex code, Claude Code relit ».")
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.muted)
                    .multilineTextAlignment(.center)
                    .padding(.top, 7)
                if builder.error != nil { recovery.padding(.top, 12) }
                composer(welcome: true, compact: false)
                    .padding(.top, compact ? 18 : 26)
                BuilderModeSummary(model: builder.modelChoice) { chooseModel = true }
                    .padding(.top, 10)
                HStack(spacing: 10) {
                    ForEach(BuilderStarter.creation) { starter in
                        starterButton(starter, compact: false)
                    }
                }
                .padding(.top, compact ? 22 : 32)
                Spacer(minLength: 24)
            }
            .frame(maxWidth: 660)
            .padding(.horizontal, 28)
            .frame(maxWidth: .infinity, minHeight: height)
        }
    }

    private func starterButton(_ starter: BuilderStarter, compact: Bool) -> some View {
        Button {
            let current = builder.input.trimmingCharacters(in: .whitespacesAndNewlines)
            let examples = compact ? BuilderStarter.revision : BuilderStarter.creation
            if current.isEmpty || examples.contains(where: { $0.matches(current) }) {
                builder.input = starter.prompt
            } else {
                builder.input += "\n" + starter.prompt
            }
            for constraint in starter.constraints where !builder.conversation.constraints.contains(constraint) {
                builder.updateBrief(constraint: constraint)
            }
            composing = true
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: starter.symbol).font(.system(size: 14)).foregroundStyle(Palette.muted).frame(width: 18, height: 18)
                VStack(alignment: .leading, spacing: 5) {
                    Text(starter.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.ink)
                    if !compact {
                        Text(starter.detail).font(.system(size: 12)).foregroundStyle(Palette.muted)
                            .lineLimit(2, reservesSpace: true).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            .multilineTextAlignment(.leading)
            .padding(compact ? 10 : 13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .studioCard(radius: 10)
        }
        .buttonStyle(.plain)
        .feedbackTarget("builder.starter.\(starter.id)")
        .help(starter.prompt)
        .accessibilityLabel(starter.title)
        .localizedAccessibilityHint("Insère une demande que tu peux modifier avant de l’envoyer")
    }

    // MARK: Conversation

    private func conversation(compact: Bool) -> some View {
        VStack(spacing: 0) {
            conversationBar
            Divider().overlay(Palette.line)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if builder.conversation.messages.isEmpty {
                            revisionWelcome
                        }
                        ForEach(builder.conversation.messages) { message in
                            messageView(message).id(message.id)
                        }
                        if builder.busy {
                            BuilderWork(builder: builder)
                        } else if builder.error != nil || builder.canRetry {
                            recovery
                        }
                        BuilderThreadEnd {
                            if builder.questions.isEmpty { proxy.scrollTo("bottom", anchor: .bottom) }
                        }
                        .feedbackTarget("builder.bottom").id("bottom")
                    }
                    .padding(.horizontal, 16).padding(.top, 16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .feedbackTarget("builder.thread")
                .onChange(of: builder.conversation.messages.last?.id) { scrollToLatest(using: proxy) }
                .onChange(of: builder.busy) { scrollToLatest(using: proxy) }
                .onChange(of: builder.error) { scrollToLatest(using: proxy) }
                .onAppear { scrollToLatest(using: proxy) }
                if builder.questions.count > 1 {
                    answerProgress(proxy)
                }
            }
            composer(welcome: false, compact: compact)
                .padding(.horizontal, 12).padding(.bottom, 12)
        }
    }

    private var conversationBar: some View {
        HStack(spacing: 8) {
            if builder.conversations.count > 1 {
                Menu {
                    Picker("Conversation", selection: Binding(
                        get: { builder.selectedID },
                        set: { builder.select($0, runtime: studio.runtime) }
                    )) {
                        ForEach(builder.conversations) { Text($0.title).tag($0.id) }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Label("Conversations", systemImage: "clock.arrow.circlepath")
                }
                .menuStyle(.borderlessButton).fixedSize()
                .feedbackTarget("builder.history")
                .localizedAccessibilityLabel("Choisir une conversation")
            } else {
                Label("Conversation", systemImage: "bubble.left.and.bubble.right")
            }
            Spacer(minLength: 2)
            let tokens = builder.conversation.outputTokens
            if tokens > 0 {
                Text(AppLocalization.plural("builder.tokenCount", count: tokens))
                    .font(.system(size: 11)).monospacedDigit().lineLimit(1)
                    .foregroundStyle(Palette.muted)
                    .help(AppLocalization.plural("builder.outputTokensConversation", count: tokens))
                    .accessibilityLabel(AppLocalization.plural("builder.outputTokens", count: tokens))
            }
            if !isNew || !builder.input.isEmpty {
                Button {
                    builder.create(runtime: studio.runtime)
                } label: {
                    Label("Nouvelle", systemImage: "plus")
                        .fixedSize()
                        .font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 8).frame(height: 32)
                }
                .buttonStyle(StudioPlainButton())
                .feedbackTarget("builder.new")
                .localizedHelp("Nouvelle conversation  ⌘N")
                .localizedAccessibilityLabel("Nouvelle conversation")
            }
        }
        .font(.system(size: 13, weight: .semibold))
        .padding(.leading, 16).padding(.trailing, 8)
        .frame(height: 50)
        .disabled(builder.busy)
    }

    private var revisionWelcome: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Que veux-tu modifier ?")
                .font(.system(size: 18, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            Text(AppLocalization.text(builder.modelChoice.harness == .fake
                 ? "En simulation, le Builder ajoute ta demande en commentaire. Choisis un modèle pour modifier les étapes."
                 : "Le Builder prépare une proposition. Tu pourras l’examiner avant de l’appliquer."))
                .font(.system(size: 13)).lineSpacing(2)
                .foregroundStyle(Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 5)
            ForEach(BuilderStarter.revision) { starter in
                starterButton(starter, compact: true)
            }
        }
    }

    private var recovery: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(builder.error ?? AppLocalization.text("La dernière demande est restée sans réponse."), systemImage: "exclamationmark.circle")
                .font(.system(size: 13)).foregroundStyle(Palette.amber)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                if builder.canRetry {
                    Button("Réessayer") { studio.sendToBuilder(retry: true) }
                        .buttonStyle(StudioButton())
                        .feedbackTarget("builder.retry")
                }
                if builder.issue?.needsRuntimeSetup == true || studio.runtime.pathIssue != nil {
                    RuntimeSetupButton(studio: studio, target: "builder.runtime")
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.amber.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
    }

    private func scrollToLatest(using proxy: ScrollViewProxy) {
        if !builder.questions.isEmpty && builder.error == nil {
            proxy.scrollTo("builder.questions", anchor: .top)
        } else if !builder.conversation.messages.isEmpty {
            proxy.scrollTo("bottom", anchor: .bottom)
        }
    }

    @ViewBuilder private func messageView(_ message: BuilderMessage) -> some View {
        if message.role == .user {
            VStack(alignment: .trailing, spacing: 8) {
                Text(message.displayContent ?? message.content)
                    .font(.system(size: 13)).lineSpacing(2)
                    .textSelection(.enabled)
                if let harnesses = message.harnesses, !harnesses.isEmpty {
                    HStack(spacing: 5) {
                        Text(AppLocalization.plural("builder.imposedHarnesses", count: harnesses.count)).foregroundStyle(Palette.muted)
                        ForEach(harnesses) { harness in
                            HStack(spacing: 4) {
                                HarnessLogo(harness: harness, size: 13)
                                Text(harness.title)
                            }
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(harness.tint.opacity(0.16), in: Capsule())
                        }
                    }
                    .font(.system(size: 11, weight: .medium))
                    .accessibilityElement(children: .combine)
                }
            }
                .padding(.horizontal, 13).padding(.vertical, 10)
                .background(Palette.elevated, in: RoundedRectangle(cornerRadius: 12))
                .padding(.leading, 24)
                .frame(maxWidth: .infinity, alignment: .trailing)
        } else {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 6) {
                    HarnessLogo(harness: message.author?.harness ?? .fake, size: 16)
                    Text("Builder").font(.system(size: 13, weight: .semibold))
                    if let author = message.author {
                        Text(author.title).font(.system(size: 11))
                            .foregroundStyle(Palette.muted).lineLimit(1).help(author.title)
                    }
                }
                BuilderReplyText(content: message.content).equatable()
                if message.id == builder.conversation.messages.last?.id, !builder.questions.isEmpty {
                    questionChoices.id("builder.questions")
                } else if let questions = message.questions, !questions.isEmpty {
                    ForEach(Array(questions.enumerated()), id: \.offset) { index, question in
                        let prefix = questions.count == 1 ? "" : "\(index + 1). "
                        Text(prefix + question.prompt)
                            .font(.system(size: 13, weight: .medium))
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                BuilderNotices(message: message)
            }
        }
    }

    // MARK: Clarifications

    private var questionChoices: some View {
        VStack(alignment: .leading, spacing: 18) {
            ForEach(Array(builder.questions.enumerated()), id: \.offset) { index, question in
                VStack(alignment: .leading, spacing: 7) {
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        if builder.questions.count > 1 {
                            Text("\(index + 1)").foregroundStyle(Palette.accent)
                                .frame(width: 22, height: 22)
                                .background(Palette.accent.opacity(0.12), in: Circle())
                        }
                        Text(question.prompt)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .padding(.bottom, 2)
                    ForEach(Array(question.choices.enumerated()), id: \.offset) { choiceIndex, choice in
                        answer(choice, index: index, choiceIndex: choiceIndex)
                    }
                }
                .id("question.\(index)")
            }
        }
        .padding(.top, 5)
        .disabled(builder.busy)
    }

    private func answer(_ choice: String, index: Int, choiceIndex: Int) -> some View {
        let selected = builder.selectedAnswers[index] == choice
        let immediate = builder.questions.count == 1
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        return Button {
            builder.chooseAnswer(choice, to: index)
            if immediate { studio.sendToBuilder() }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                if !immediate {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                }
                Text(choice)
                    .font(.system(size: 13, weight: selected ? .semibold : .regular))
                    .foregroundStyle(Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if immediate {
                    Image(systemName: "arrow.up.right").foregroundStyle(Palette.accent)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
        }
        .buttonStyle(StudioPlainButton(selected: selected))
        .background(shape.fill(Palette.card))
        .overlay { shape.strokeBorder(selected ? Palette.accent : Palette.line).allowsHitTesting(false) }
        .accessibilityLabel(choice)
        .accessibilityHint(AppLocalization.text(immediate ? "Envoie cette réponse" : "Sélectionne cette réponse"))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(AppLocalization.text(immediate ? "Envoyer cette réponse" : "Sélectionner cette réponse"))
        .feedbackTarget("builder.answer.\(index).\(choiceIndex)")
    }

    private func answerProgress(_ proxy: ScrollViewProxy) -> some View {
        HStack {
            Text(AppLocalization.text("Réponses · {answered} / {total}", params: [
                "answered": AppLocalization.number(builder.selectedAnswers.count),
                "total": AppLocalization.number(builder.questions.count),
            ]))
                .monospacedDigit()
            Spacer()
            if let missing = builder.questions.indices.first(where: { builder.selectedAnswers[$0] == nil }) {
                Button(AppLocalization.text("Voir la question {number}", params: ["number": AppLocalization.number(missing + 1)])) {
                    proxy.scrollTo("question.\(missing)", anchor: .top)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Palette.accent)
                .feedbackTarget("builder.next")
            } else {
                Label("Prêt à envoyer", systemImage: "checkmark.circle").foregroundStyle(Palette.mint)
            }
        }
        .font(.system(size: 12, weight: .medium)).foregroundStyle(Palette.muted)
        .padding(.horizontal, 16).frame(height: 34)
    }

    // MARK: Composer

    private func composer(welcome: Bool, compact: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: welcome ? 16 : 12, style: .continuous)
        return VStack(spacing: 4) {
            ZStack(alignment: .topLeading) {
                TextEditor(text: $builder.input)
                    .font(.system(size: welcome ? 15 : 13))
                    .scrollContentBackground(.hidden)
                    .focused($composing)
                    .studioProseField("Message au Builder")
                    .feedbackTarget("builder.input")
                    .id(builder.selectedID)
                if builder.input.isEmpty {
                    Text(placeholder)
                        .font(.system(size: welcome ? 15 : 13))
                        .foregroundStyle(Palette.muted)
                        .padding(.leading, 5)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .frame(height: welcome ? 74 : 53)
            .padding(.horizontal, 3).padding(.top, 5)
            .onChange(of: builder.input, initial: true) { studio.prepareBuilderCatalogs() }
            HStack(spacing: 6) {
                modelButton
                briefButton(compact: compact)
                folderButton
                Divider().overlay(Palette.line).frame(height: 16).padding(.horizontal, 2)
                HarnessRequest(chosen: builder.conversation.harnesses ?? [], toggle: builder.toggleHarness).disabled(builder.busy)
                Spacer(minLength: 0)
                if builder.busy {
                    Button { builder.stop() } label: { Label("Arrêter", systemImage: "stop.fill") }
                        .buttonStyle(StudioButton())
                        .feedbackTarget("builder.stop")
                } else {
                    Button { studio.sendToBuilder() } label: {
                        HStack(spacing: 6) {
                            if compact { Image(systemName: "arrow.up") }
                            if !compact || !builder.selectedAnswers.isEmpty { Text(AppLocalization.text(welcome && builder.modelChoice.harness == .fake ? "Essayer le Builder" :
                                 builder.selectedAnswers.isEmpty ? "Envoyer" : "Envoyer mes choix")) }
                            if !compact {
                                Text("⌘↩").font(.system(size: 11, weight: .medium)).accessibilityHidden(true)
                            }
                        }
                        .fixedSize()
                    }
                    .buttonStyle(StudioButton(prominent: true))
                    .feedbackTarget("builder.send")
                    .keyboardShortcut(.return, modifiers: [.command])
                    .localizedHelp("Envoyer  ⌘↩").accessibilityLabel(AppLocalization.text(builder.selectedAnswers.isEmpty ? "Envoyer" : "Envoyer mes choix"))
                    .disabled(!builder.canSend)
                }
            }
        }
        .padding(welcome ? 12 : 8)
        .background(shape.fill(Palette.panel))
        .overlay { shape.strokeBorder(dropping ? Palette.accent : Color.white.opacity(composing ? 0.3 : 0.12), lineWidth: dropping ? 2 : 1).allowsHitTesting(false) }
        // Like a terminal agent: drop the project folder, or one of its files, on the request.
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first else { return false }
            return builder.adopt(dropped: url)
        } isTargeted: { dropping = $0 && !builder.busy }
        .task(id: builder.selectedID) {
            if builder.conversation.messages.isEmpty { composing = true }
        }
    }

    private var folderButton: some View {
        let path = builder.conversation.directory
        let name = path.map { URL(fileURLWithPath: $0).lastPathComponent }
        let missing = path.map { !WorkflowBuilder.isFolder($0) } ?? false
        let help = path.map { path in
            missing ? AppLocalization.text("builder.folderMissingHelp", params: ["path": path])
                : AppLocalization.text("builder.folderProjectHelp", params: ["path": path])
        } ?? AppLocalization.text("Choisir le dossier du projet. Tu peux aussi y glisser un dossier.")
        let accessibility = path.map { path in
            AppLocalization.text(missing ? "builder.folderMissingAccessibility" : "builder.folderProjectAccessibility", params: ["path": path])
        } ?? AppLocalization.text("Choisir le dossier du projet")
        return Menu {
            Button("Choisir un dossier…") { chooseFolder() }
            let recent = studio.recentProjects.filter { $0 != path && WorkflowBuilder.isFolder($0) }.prefix(6)
            if !recent.isEmpty {
                Section("Récents") {
                    ForEach(Array(recent), id: \.self) { folder in
                        let url = URL(fileURLWithPath: folder)
                        // Two projects often share a name: the parent tells them apart.
                        Button("\(url.lastPathComponent)  ·  \(NSString(string: url.deletingLastPathComponent().path).abbreviatingWithTildeInPath)") {
                            builder.setDirectory(folder)
                        }
                    }
                }
            }
            if let path, !missing {
                Divider()
                Button("Afficher dans le Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
            }
            if path != nil {
                Divider()
                Button("Ne plus utiliser de dossier") { builder.setDirectory(nil) }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: path == nil ? "folder.badge.plus" : missing ? "exclamationmark.triangle" : "folder")
                if let name { Text(name).lineLimit(1).truncationMode(.middle).frame(maxWidth: 130) }
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(missing ? Palette.amber : Palette.ink)
        }
        .menuStyle(.borderlessButton).fixedSize()
        .disabled(builder.busy)
        .help(help)
        .accessibilityLabel(accessibility)
        .feedbackTarget("builder.folder")
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.title = AppLocalization.text("Dossier de travail du Builder")
        panel.prompt = AppLocalization.text("Choisir")
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        if let path = builder.conversation.directory { panel.directoryURL = URL(fileURLWithPath: path) }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        builder.setDirectory(url.path)
    }

    private var placeholder: String {
        if isNew { return AppLocalization.text("Décris les étapes à automatiser et le résultat attendu…") }
        if !builder.questions.isEmpty {
            return AppLocalization.text(builder.selectedAnswers.isEmpty ? "Ou donne une réponse libre…" : "Ajoute une précision si besoin…")
        }
        return AppLocalization.text(builder.conversation.draft == nil ? "Écris au Builder…" : "Décris les changements souhaités…")
    }

    private var modelButton: some View {
        let choice = builder.modelChoice
        return StudioKeyButton { chooseModel = true } label: {
            HStack(spacing: 6) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        HarnessLogo(harness: choice.harness, size: 19)
                        Text(choice.title)
                    }
                    .fixedSize()
                    HStack(spacing: 6) {
                        HarnessLogo(harness: choice.harness, size: 17)
                        Text(choice.model ?? choice.harness.title)
                    }
                    .fixedSize()
                    VStack(alignment: .leading, spacing: 0) {
                        Text(choice.harness.title).font(.system(size: 11, weight: .semibold))
                        if let model = choice.model {
                            Text(model).font(.system(size: 10)).foregroundStyle(Palette.muted)
                        }
                    }
                    .lineLimit(1).truncationMode(.middle)
                }
                .foregroundStyle(Palette.ink)
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .medium))
            }
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 8).frame(height: 32)
        }
        .buttonStyle(StudioPlainButton())
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 8))
        .feedbackTarget("builder.model")
        .help(AppLocalization.text("builder.modelTitle", params: ["model": builder.modelChoice.title]))
        .accessibilityLabel(AppLocalization.text("builder.modelTitle", params: ["model": builder.modelChoice.title]))
        .popover(isPresented: $chooseModel, arrowEdge: .top) { BuilderModelChooser(studio: studio) }
        .disabled(builder.busy)
    }

    private func briefButton(compact: Bool) -> some View {
        let brief = builder.conversation
        let custom = !brief.clarify || !brief.constraints.isEmpty || brief.size != .unrestricted
        let readOnly = brief.constraints.contains(.readOnly)
        let label = AppLocalization.text(readOnly ? "Lecture seule demandée" : "Cadrage")
        return Button { showBrief = true } label: {
            HStack(spacing: 6) {
                Image(systemName: readOnly ? "lock.shield" : "slider.horizontal.3")
                if !compact { Text(label) }
            }
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 9).frame(height: 32)
        }
        .buttonStyle(StudioPlainButton(selected: custom))
        .accessibilityLabel(AppLocalization.text(readOnly ? "Cadrage · Lecture seule demandée" : "Cadrage de la demande"))
        .help(AppLocalization.text(readOnly ? "Le Builder reçoit la consigne. Vérifie les permissions avant le lancement." : "Cadrage de la demande"))
        .feedbackTarget("builder.brief")
        .popover(isPresented: $showBrief, arrowEdge: .top) { BuilderBrief(builder: builder) }
        .disabled(builder.busy)
    }
}

struct BuilderModeSummary: View {
    let model: BuilderModel
    let chooseModel: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            if model.harness == .fake {
                Label("La simulation écrit un exemple sans appeler de modèle.", systemImage: "flask")
                Button("Choisir un modèle", action: chooseModel)
                    .buttonStyle(.plain)
                    .foregroundStyle(Palette.accent)
                    .fontWeight(.semibold)
                    .feedbackTarget("builder.chooseModel")
            } else {
                HarnessLogo(harness: model.harness, size: 13)
                Text(AppLocalization.text("builder.modelWritesScript", params: ["harness": model.harness.title]))
            }
        }
        .font(.system(size: 12)).foregroundStyle(Palette.muted)
    }
}

// Keep the most recent reply in view on resize without interrupting a reader browsing history.
private struct BuilderThreadEnd: View {
    let reveal: () -> Void
    @State private var previous: Position?

    private struct Position: Equatable {
        let size: CGSize
        let visible: Bool
    }

    var body: some View {
        Color.clear.frame(height: 1)
            .onGeometryChange(for: Position?.self) { proxy in
                guard let viewport = proxy.bounds(of: .scrollView) else { return nil }
                return Position(size: viewport.size, visible: viewport.maxY >= 0)
            } action: { current in
                defer { previous = current }
                if let previous, let current, previous.size != current.size, previous.visible, !current.visible {
                    reveal()
                }
            }
    }
}

// Keep historical Markdown independent from the text being typed.
private struct BuilderReplyText: View, Equatable {
    let content: String

    var body: some View {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        Text((try? AttributedString(markdown: content, options: options)) ?? AttributedString(content))
            .font(.system(size: 13)).lineSpacing(2).textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct BuilderPreview: View {
    let studio: Studio
    let compact: Bool
    let chooseModel: () -> Void
    private var builder: WorkflowBuilder { studio.builder }
    @State private var preview = true
    @State private var selectedNode: String?

    private var simulated: Bool {
        builder.conversation.hasProposal && builder.conversation.proposalAuthor?.harness == .fake
    }

    var body: some View {
        let node = builder.graph?.flattened.first { $0.id == selectedNode }
        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(AppLocalization.text(simulated ? "Exemple simulé" : builder.conversation.hasProposal ? "Proposition" : "Script actuel"))
                        .font(.system(size: 13, weight: .medium)).lineLimit(1)
                    if let node {
                        Text(AppLocalization.text("builder.nodeLine", params: [
                            "node": node.displayTitle,
                            "line": AppLocalization.number(node.line),
                        ]))
                            .font(.system(size: 11)).foregroundStyle(Palette.muted).lineLimit(1)
                    } else if simulated && builder.conversation.origin == nil {
                        Text("Démonstration locale").font(.system(size: 11)).foregroundStyle(Palette.muted)
                    } else if let name = builder.graph?.meta.name {
                        Text(name).font(.system(size: 11)).foregroundStyle(Palette.muted).lineLimit(1).help(name)
                    }
                }
                Spacer(minLength: 0)
                if let draft = builder.conversation.draft {
                    let used = ScriptProfile(source: draft)
                    if !used.harnesses.isEmpty { HarnessStack(harnesses: used.harnesses, size: 24) }
                    if !compact, used.agents > 0 {
                        Text(AppLocalization.plural("builder.agentCount", count: used.agents)).font(.system(size: 12)).foregroundStyle(Palette.muted)
                    }
                }
                Picker("Vue de la proposition", selection: $preview) {
                    Text("Graphe").tag(true)
                    Text("Script").tag(false)
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 132)
            }
            .padding(.horizontal, 15).frame(height: 50)
            Divider().overlay(Palette.line)
            if !preview, let draft = builder.conversation.draft {
                JavaScriptEditor(text: .constant(draft), readOnly: true, line: node?.line)
            } else if let graph = builder.graph {
                let file = studio.library.files.first { $0.path == builder.conversation.origin }
                WorkflowCanvas(graph: graph, selection: $selectedNode,
                               defaultHarness: builder.conversation.hasProposal ? builder.conversation.proposalAuthor?.harness : file?.launch?.harness ?? .fake,
                               openScript: { preview = false })
            } else if builder.analyzing {
                ProgressView("Analyse du script…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    EmptyPanel(icon: "exclamationmark.circle", title: "Aperçu indisponible",
                               message: builder.graphError ?? "Analyse le script pour afficher le graphe.")
                    if builder.graphIssue?.needsRuntimeSetup == true {
                        RuntimeSetupButton(studio: studio, target: "builder.preview.runtime")
                    }
                    Button("Relancer l’analyse") { builder.analyze(runtime: studio.runtime) }
                        .buttonStyle(StudioButton())
                        .feedbackTarget("builder.analyze")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if builder.conversation.hasProposal {
                Divider().overlay(Palette.line)
                proposalNotes
                proposalActions
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: builder.conversation.draft) { selectedNode = nil }
    }

    @ViewBuilder
    private var proposalNotes: some View {
        let readOnly = builder.conversation.draftReadOnly == true
        if simulated || readOnly {
            VStack(alignment: .leading, spacing: 6) {
                if simulated {
                    if builder.modelChoice.harness == .fake {
                        Button(action: chooseModel) {
                            Label("Choisir un modèle pour adapter les étapes", systemImage: "cpu")
                                .fontWeight(.medium)
                        }
                        .buttonStyle(.plain).foregroundStyle(Palette.accent)
                        .feedbackTarget("builder.example.model")
                        .disabled(builder.busy)
                    } else {
                        Label(AppLocalization.text("builder.adaptExample", params: ["harness": builder.modelChoice.harness.title]),
                              systemImage: "flask")
                    }
                }
                if readOnly {
                    Label("Lecture seule demandée pour ce workflow. Réglable dans Permissions.", systemImage: "lock.shield")
                        .feedbackTarget("builder.preview.read-only")
                }
            }
            .font(.system(size: 12)).foregroundStyle(Palette.muted)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 14).padding(.top, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var proposalActions: some View {
        let editing = studio.library.files.contains { $0.path == builder.conversation.origin }
        return HStack(spacing: 8) {
            Spacer(minLength: 0)
            Button { studio.applyBuilderDraft(createNew: true) } label: {
                HStack(spacing: 6) {
                    if !compact { Image(systemName: "folder") }
                    Text("Enregistrer sous…")
                }
            }
            .buttonStyle(StudioButton())
            .feedbackTarget("builder.saveAs")
            .localizedHelp("Enregistrer la proposition dans un nouveau fichier")
            .localizedAccessibilityLabel("Enregistrer sous")
            if editing {
                Button("Appliquer au script") { studio.applyBuilderDraft(createNew: false) }
                    .buttonStyle(StudioButton(prominent: true))
                    .feedbackTarget("builder.apply")
                    .localizedHelp("Appliquer au script d’origine avant de l’enregistrer")
            } else {
                Button("Créer le workflow") { studio.createBuilderWorkflow() }
                    .buttonStyle(StudioButton(prominent: true))
                    .feedbackTarget("builder.create")
            }
        }
        .padding(12)
        .disabled(builder.graph == nil || builder.busy || builder.analyzing)
    }
}

private struct BuilderStarter: Identifiable {
    let id: String
    let symbol: String
    let titleKey: String
    let detailKey: String
    var constraints: [BuilderConstraint] = []
    let promptKey: String

    var title: String { AppLocalization.text(titleKey) }
    var detail: String { detailKey.isEmpty ? "" : AppLocalization.text(detailKey) }
    var prompt: String { AppLocalization.text(promptKey) }

    func matches(_ text: String) -> Bool {
        AppLocalization.Language.allCases.contains { prompt(for: $0) == text }
    }

    private func prompt(for language: AppLocalization.Language) -> String {
        AppLocalization.text(promptKey, language: language)
    }

    static var creation: [BuilderStarter] {
        [
            Self(id: "review", symbol: "doc.text.magnifyingglass", titleKey: "Auditer un projet",
                 detailKey: "Repérer les fragilités et proposer des correctifs.", constraints: [.readOnly],
                 promptKey: "Analyse mon projet en lecture seule. Examine le code et les tests en parallèle, puis classe les problèmes par impact avec des pistes de correction."),
            Self(id: "release", symbol: "shippingbox", titleKey: "Préparer une livraison",
                 detailKey: "Vérifier les changements, puis rédiger la note.",
                 promptKey: "Prépare une livraison. Examine les changements, propose un plan de vérification et rédige une note de version destinée aux utilisateurs."),
            Self(id: "notes", symbol: "list.bullet.rectangle", titleKey: "Synthétiser des notes",
                 detailKey: "Extraire les décisions et les prochaines actions.",
                 promptKey: "À partir des notes fournies au lancement, résume les décisions, identifie les questions ouvertes et classe les prochaines actions par priorité."),
        ]
    }

    static var revision: [BuilderStarter] {
        [
            Self(id: "verify", symbol: "checkmark.circle", titleKey: "Ajouter une vérification", detailKey: "",
                 promptKey: "Ajoute une étape qui vérifie le résultat final et précise si une correction est nécessaire."),
            Self(id: "inputs", symbol: "slider.horizontal.3", titleKey: "Paramétrer les entrées", detailKey: "",
                 promptKey: "Repère les données qui varient et rends-les configurables au lancement avec des valeurs par défaut."),
            Self(id: "parallel", symbol: "arrow.triangle.branch", titleKey: "Paralléliser les tâches", detailKey: "",
                 promptKey: "Repère les étapes indépendantes et exécute-les en parallèle en préservant les dépendances."),
        ]
    }
}

/// Show which harnesses the request names, and add one in a click. The text
/// stays the only source: what the user reads is what the Builder receives.
/// The harnesses the workflow may use. A choice travels beside the text and
/// dw checks every agent of the proposal against it.
private struct HarnessRequest: View {
    let chosen: [Harness]
    let toggle: (Harness) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(HarnessProfiles.supported) { harness in
                let active = chosen.contains(harness)
                Button { toggle(harness) } label: {
                    HarnessLogo(harness: harness, size: 16)
                        .saturation(active ? 1 : 0.15).opacity(active ? 1 : 0.55)
                        .frame(width: 30, height: 30)
                        .background(active ? harness.tint.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(StudioPlainButton())
                .help(active ? AppLocalization.text("builder.harnessImposedActive", params: ["harness": harness.title])
                      : chosen.isEmpty ? AppLocalization.text("builder.harnessImposeOnly", params: ["harness": harness.title])
                      : AppLocalization.text("builder.harnessAlsoAllow", params: ["harness": harness.title]))
                .accessibilityLabel(AppLocalization.text(active ? "builder.harnessImposedAccessibility" : "builder.harnessImposeAccessibility",
                                                           params: ["harness": harness.title]))
                .accessibilityAddTraits(active ? .isSelected : [])
                .feedbackTarget("builder.request.\(harness.rawValue)")
            }
        }
        .animation(.easeOut(duration: 0.15), value: chosen)
    }
}

/// A real turn can take a minute or more. Say who works, on what, since when.
private struct BuilderWork: View {
    let builder: WorkflowBuilder

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                HarnessLogo(harness: builder.modelChoice.harness, size: 16)
                Text("Builder").font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 0)
                if let start = builder.requestStarted { ElapsedTime(since: start).font(.system(size: 12)).foregroundStyle(Palette.muted) }
            }
            HStack(spacing: 9) {
                WorkSpinner()
                Text(builder.progress ?? AppLocalization.text("Prépare sa réponse")).font(.system(size: 13)).foregroundStyle(Palette.sky)
                    .lineLimit(1).truncationMode(.middle)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct BuilderBrief: View {
    let builder: WorkflowBuilder
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text("Cadrage de la demande").font(.system(size: 15, weight: .semibold))
                Spacer()
                Button("Terminé") { dismiss() }
                    .buttonStyle(.plain).foregroundStyle(Palette.accent)
            }
            Picker("Taille du workflow", selection: Binding(
                get: { builder.conversation.size },
                set: { builder.updateBrief(size: $0) }
            )) {
                ForEach(WorkflowSize.allCases) { Text($0.title).tag($0) }
            }
            Toggle("Clarifier le besoin avant de proposer un script", isOn: Binding(
                get: { builder.conversation.clarify },
                set: { builder.updateBrief(clarify: $0) }
            ))
            Divider().overlay(Palette.line)
            ForEach(BuilderConstraint.allCases) { constraint in
                Toggle(constraint == .readOnly ? AppLocalization.text("Demander la lecture seule aux agents") : constraint.title, isOn: Binding(
                    get: { builder.conversation.constraints.contains(constraint) },
                    set: { _ in builder.updateBrief(constraint: constraint) }
                ))
                .feedbackTarget("builder.constraint.\(constraint.id)")
            }
            if builder.conversation.constraints.contains(.readOnly) {
                Text("La prochaine proposition demandera la lecture seule au lancement. Les limites dépendent de la connexion et des outils.")
                    .font(.system(size: 12)).foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.system(size: 13)).padding(16).frame(width: 340)
        .foregroundStyle(Palette.ink)
        .background(Palette.panel)
        .environment(\.locale, AppLocalization.locale)
    }
}

struct BuilderModelChooser: View {
    let studio: Studio
    @Environment(\.dismiss) private var dismiss
    @State private var harness: Harness?
    @State private var providerID: UUID?

    init(studio: Studio) {
        self.studio = studio
        let current = studio.builder.modelChoice
        _harness = State(initialValue: current.harness == .fake ? nil : current.harness)
        _providerID = State(initialValue: current.providerID)
    }

    private var current: BuilderModel { studio.builder.modelChoice }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if let harness { models(for: harness) }
            else { sessions }
        }
        .padding(14).frame(width: 380)
        .foregroundStyle(Palette.ink)
        .background(Palette.panel)
        .environment(\.locale, AppLocalization.locale)
    }

    private var sessions: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Modèle du Builder").font(.system(size: 16, weight: .semibold))
                Spacer()
                StudioIconButton(icon: "xmark", label: "Fermer le choix du modèle") { dismiss() }
            }
            Text("Choisis une application. Tu pourras tester sa session locale ou configurer un profil.")
                .font(.system(size: 12)).foregroundStyle(Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 3)
            ForEach(HarnessProfiles.supported) { candidate in
                Button {
                    providerID = candidate == current.harness ? current.providerID : nil
                    harness = candidate
                } label: {
                    HStack(spacing: 9) {
                        HarnessLogo(harness: candidate, size: 22)
                        Text(candidate.title).fontWeight(.medium).foregroundStyle(Palette.ink)
                        Spacer(minLength: 6)
                        let configured = !studio.profiles[candidate].providers.isEmpty
                        Text(AppLocalization.text(configured ? "Session ou profil" : "Session locale"))
                            .font(.system(size: 11))
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .medium))
                    }
                    .padding(.horizontal, 10).frame(height: 36)
                }
                .buttonStyle(StudioPlainButton(selected: current.harness == candidate))
                .background(Palette.card, in: RoundedRectangle(cornerRadius: 8))
                .feedbackTarget("builder.model.harness.\(candidate.rawValue)")
            }
            Divider().overlay(Palette.line).padding(.vertical, 4)
            Button { select(BuilderModel()) } label: {
                HStack(spacing: 9) {
                    HarnessLogo(harness: .fake, size: 22)
                    Text("Simulation").fontWeight(.medium)
                    Spacer()
                    Text("Exemple sans compte").font(.system(size: 11))
                    if current.harness == .fake { Image(systemName: "checkmark") }
                }
                .padding(.horizontal, 10).frame(height: 36)
            }
            .buttonStyle(StudioPlainButton(selected: current.harness == .fake))
            .accessibilityAddTraits(current.harness == .fake ? .isSelected : [])
            .feedbackTarget("builder.model.simulation")
        }
        .font(.system(size: 13))
    }

    @ViewBuilder
    private func models(for selected: Harness) -> some View {
        HStack(spacing: 5) {
            StudioIconButton(icon: "chevron.left", label: "Changer de session ou revenir à la simulation") { harness = nil }
                .feedbackTarget("builder.model.back")
            HarnessLogo(harness: selected, size: 24)
            Text(selected.title).font(.system(size: 16, weight: .semibold))
            Spacer(minLength: 0)
            Button {
                dismiss()
                studio.showConnections(for: selected, providerID: providerID)
            } label: {
                Label("Connexions…", systemImage: "gearshape")
                    .font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, 7).frame(height: 32)
            }
            .buttonStyle(StudioPlainButton())
            .help(AppLocalization.text("builder.testSessionHelp", params: ["harness": selected.title]))
            .feedbackTarget("builder.model.connections")
        }
        ConnectionPicker(profiles: studio.profiles, harness: selected, providerID: $providerID)
        if providerID == nil {
            let automatic = current.harness == selected && current.providerID == nil && current.model == nil
            Button { select(BuilderModel(harness: selected)) } label: {
                HStack(spacing: 9) {
                    Image(systemName: automatic ? "checkmark.circle.fill" : "circle").font(.system(size: 14))
                    Text(AppLocalization.text("Modèle réglé dans {harness}", params: ["harness": selected.title])).font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.ink)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10).frame(height: 34)
            }
            .buttonStyle(StudioPlainButton(selected: automatic))
            .accessibilityAddTraits(automatic ? .isSelected : [])
            .feedbackTarget("builder.model.automatic")
        }
        ModelList(studio: studio, harness: selected, providerID: providerID,
                  selected: current.harness == selected && current.providerID == providerID ? current.model.map { [$0] } ?? [] : [],
                  multiple: false) { model in
            select(BuilderModel(harness: selected, providerID: providerID, model: model.id))
        }
    }

    private func select(_ model: BuilderModel) {
        studio.builder.chooseModel(model)
        dismiss()
    }
}
